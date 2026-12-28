import SwiftUI
import WebKit
import XCTest
@testable import Openfy

/// The handler behind `openfy-recap://`: its lifetime when a story closes, cancellations and what it serves.
@MainActor
final class RecapSchemeHandlerTests: XCTestCase {
    /// Raises like WebKit does if the handler answers a task that was already stopped.
    private final class FakeTask: NSObject, WKURLSchemeTask {
        let request: URLRequest
        let done: XCTestExpectation
        private(set) var status: Int?
        private(set) var headers: [String: String] = [:]
        private(set) var body = Data()
        var stopped = false

        init(_ path: String, method: String = "GET", done: XCTestExpectation = XCTestExpectation(description: "answered")) {
            var request = URLRequest(url: URL(string: path.hasPrefix("/") ? "openfy-recap://app\(path)" : path)!)
            request.httpMethod = method
            self.request = request
            self.done = done
            done.assertForOverFulfill = true
        }

        func didReceive(_ response: URLResponse) {
            XCTAssertFalse(stopped, "WebKit raises an exception for a stopped task")
            status = (response as? HTTPURLResponse)?.statusCode
            headers = (response as? HTTPURLResponse)?.allHeaderFields as? [String: String] ?? [:]
        }
        func didReceive(_ data: Data) {
            XCTAssertFalse(stopped)
            body.append(data)
        }
        func didFinish() {
            XCTAssertFalse(stopped)
            done.fulfill()
        }
        func didFailWithError(_ error: any Error) {
            XCTFail("\(error)")
            done.fulfill()
        }
    }

    /// Answers the cover requests of one test without network.
    private final class CoverServer: URLProtocol {
        enum Reply { case answer(Int, String, Data), failure, never }
        private static let lock = NSLock()
        nonisolated(unsafe) private static var reply: ((URL) -> Reply)?
        nonisolated(unsafe) private static var asked: [String] = []
        nonisolated(unsafe) private static var started: XCTestExpectation?
        nonisolated(unsafe) private static var cancelled: XCTestExpectation?

        static func serve(
            started: XCTestExpectation? = nil, cancelled: XCTestExpectation? = nil, _ reply: ((URL) -> Reply)?
        ) {
            lock.withLock {
                self.reply = reply
                self.started = started
                self.cancelled = cancelled
                asked = []
            }
        }
        static var requests: [String] { lock.withLock { asked } }
        static var configuration: URLSessionConfiguration {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [CoverServer.self]
            return configuration
        }

        private var finished = false
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            let (reply, started) = Self.lock.withLock { () -> (Reply, XCTestExpectation?) in
                Self.asked.append(url.absoluteString)
                return (Self.reply?(url) ?? .failure, Self.started)
            }
            switch reply {
            case let .answer(status, mime, data):
                finished = true
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": mime])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case .failure:
                finished = true
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            case .never:
                break
            }
            started?.fulfill()
        }
        override func stopLoading() {
            if !finished { Self.lock.withLock { Self.cancelled }?.fulfill() }
        }
    }

    private lazy var web = WKWebView()

    override func tearDown() async throws {
        CoverServer.serve(nil)
    }

    private func cover(_ url: String, size: Int = 512) -> String {
        "/artwork?src=\(url.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)&size=\(size)"
    }

    private func answer(_ handler: RecapSchemeHandler, _ path: String, method: String = "GET") async -> FakeTask {
        let task = FakeTask(path, method: method)
        handler.webView(web, start: task)
        await fulfillment(of: [task.done], timeout: 10)
        return task
    }

    // MARK: - Lifetime

    /// The handler used to create its URLSession, which retains its delegate, inside its own deinit. The process
    /// crashed a moment later, in whatever ran next. Each round waits until its session is really gone.
    func testClosingWithoutRemoteArtworkReleasesTheHandlerSafely() async {
        for round in 0..<40 {
            weak var released: RecapSchemeHandler?
            autoreleasepool {
                let handler = RecapSchemeHandler()
                released = handler
            }
            XCTAssertNil(released, "round \(round)")
            await withCheckedContinuation { next in
                URLSession.shared.getAllTasks { _ in DispatchQueue.main.async { next.resume() } }
            }
        }
    }

    /// The other face of the same defect: once a cover had been requested, the session kept the handler forever.
    func testClosingWhileACoverLoadsCancelsItAndReleasesTheHandler() async {
        let started = expectation(description: "cover requested")
        let cancelled = expectation(description: "cover cancelled")
        CoverServer.serve(started: started, cancelled: cancelled) { _ in .never }
        weak var released: RecapSchemeHandler?
        var handler: RecapSchemeHandler? = RecapSchemeHandler(artworkConfiguration: CoverServer.configuration)
        released = handler
        let task = FakeTask(cover("https://i.ytimg.com/vi/aaaaaaaaaaa/hqdefault.jpg"))
        autoreleasepool { handler?.webView(web, start: task) }
        await fulfillment(of: [started], timeout: 10)
        handler = nil
        await fulfillment(of: [cancelled], timeout: 10)
        XCTAssertNil(released)
        XCTAssertNil(task.status)
    }

    // MARK: - Cancellation

    func testStoppedCoverIsCancelledAndNeverAnswered() async {
        let started = expectation(description: "cover requested")
        let cancelled = expectation(description: "cover cancelled")
        CoverServer.serve(started: started, cancelled: cancelled) { _ in .never }
        let handler = RecapSchemeHandler(artworkConfiguration: CoverServer.configuration)
        let task = FakeTask(cover("https://i.ytimg.com/vi/aaaaaaaaaaa/hqdefault.jpg"))
        handler.webView(web, start: task)
        await fulfillment(of: [started], timeout: 10)
        handler.webView(web, stop: task)
        task.stopped = true
        await fulfillment(of: [cancelled], timeout: 10)
        // A later request goes through the same queues, so a stray answer would have arrived by now.
        let next = await answer(handler, "/index.html")
        XCTAssertEqual(next.status, 200)
        XCTAssertNil(task.status)
    }

    /// WebKit can hand out the same task address again. The audio of the abandoned request must not answer the new one.
    func testLateAudioNeverAnswersTheRequestThatReusedItsTask() async {
        let handler = RecapSchemeHandler()
        var gates: [CheckedContinuation<Data, Never>] = []
        let waiting = [expectation(description: "first cut requested"), expectation(description: "second cut requested")]
        handler.exportAudio = { _, _, _ in
            await withCheckedContinuation { gate in
                gates.append(gate)
                waiting[gates.count - 1].fulfill()
            }
        }
        let task = FakeTask("/audio?key=a&cue=0&ms=1000")
        handler.webView(web, start: task)
        await fulfillment(of: [waiting[0]], timeout: 10)
        handler.webView(web, stop: task)
        handler.webView(web, start: task)
        await fulfillment(of: [waiting[1]], timeout: 10)
        gates[0].resume(returning: Data("old".utf8))
        // Runs after the continuation of the first request, which was enqueued on the main actor before this one.
        let other = await answer(handler, "/index.html")
        XCTAssertEqual(other.status, 200)
        XCTAssertNil(task.status)
        gates[1].resume(returning: Data("new".utf8))
        await fulfillment(of: [task.done], timeout: 10)
        XCTAssertEqual(String(decoding: task.body, as: UTF8.self), "new")
    }

    func testStoppingAnUnknownOrFinishedTaskIsHarmless() async {
        let handler = RecapSchemeHandler()
        handler.webView(web, stop: FakeTask("/index.html"))
        let task = await answer(handler, "/index.html")
        handler.webView(web, stop: task)
        XCTAssertEqual(task.status, 200)
    }

    // MARK: - What it serves

    func testRejectsWhatThePlayerNeverAsksFor() async {
        let handler = RecapSchemeHandler()
        let cases: [(String, String, Int)] = [
            ("GET", "openfy-recap://other/index.html", 403), ("POST", "/index.html", 403), ("GET", "/favicon.ico", 204),
            ("GET", "/unknown.js", 404), ("GET", "/fonts/missing.woff2", 404), ("GET", "/fonts/player.js", 404),
            ("GET", "/fonts/..%2Findex.html", 403), ("GET", "/artwork", 400), ("GET", cover("http://i.ytimg.com/a.jpg"), 403),
            ("GET", cover("https://example.com/a.jpg"), 403), ("GET", cover("https://ytimg.com.example.com/a.jpg"), 403),
            ("GET", cover("https://user:pass@i.ytimg.com/a.jpg"), 403), ("GET", cover("https://i.ytimg.com:8443/a.jpg"), 403),
            ("GET", cover("https://openfy-fixture.invalid/a.jpg"), 403), ("GET", cover("data:image/png;base64,AA"), 403),
            ("GET", cover("/api/artwork/../library.db"), 403), ("GET", cover("/etc/hosts.png"), 403),
            // No exporter is attached yet, so audio is not available.
            ("GET", "/audio?key=a&cue=0&ms=1000", 400),
        ]
        for (method, path, status) in cases {
            let task = await answer(handler, path, method: method)
            XCTAssertEqual(task.status, status, "\(method) \(path)")
        }
    }

    func testAudioLimitsAndFailures() async {
        let handler = RecapSchemeHandler()
        handler.exportAudio = { key, _, _ in
            if key == "gone" { throw URLError(.resourceUnavailable) }
            return Data([1, 2])
        }
        let cases = [
            ("key=a&cue=0&ms=1", 200), ("key=a&cue=950&ms=12000", 200), ("key=a&cue=951&ms=1000", 400), ("key=a&cue=-1&ms=1000", 400),
            ("key=a&cue=0&ms=0", 400), ("key=a&cue=0&ms=12001", 400), ("key=a&cue=x&ms=1000", 400), ("key=a", 400),
            ("key=gone&cue=0&ms=1000", 404),
            // Staging needs the soundtrack of a story that is still open.
            ("key=a&cue=0&ms=1000&exportId=1&index=0&count=1", 404),
        ]
        for (query, status) in cases {
            let task = await answer(handler, "/audio?\(query)")
            XCTAssertEqual(task.status, status, query)
        }
    }

    func testLocalCoversAndHeadRequests() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("a.webp"))
        let handler = RecapSchemeHandler(artworkRoot: root)
        let found = await answer(handler, cover("/api/artwork/a.webp"))
        XCTAssertEqual(found.status, 200)
        XCTAssertEqual(found.headers["Content-Type"], "image/webp")
        XCTAssertEqual(found.body, Data([1, 2, 3]))
        let head = await answer(handler, cover("/api/artwork/a.webp"), method: "HEAD")
        XCTAssertEqual(head.headers["Content-Length"], "3")
        XCTAssertTrue(head.body.isEmpty)
        let missing = await answer(handler, cover("/api/artwork/deleted.webp"))
        XCTAssertEqual(missing.status, 404)
    }

    func testRemoteCoverFallbackAndUnusableAnswers() async {
        let handler = RecapSchemeHandler(artworkConfiguration: CoverServer.configuration)
        let base = "https://i.ytimg.com/vi/aaaaaaaaaaa/"
        // YouTube has no maxresdefault for every video.
        CoverServer.serve { $0.lastPathComponent == "maxresdefault.jpg" ? .answer(404, "text/html", Data([0])) : .answer(200, "image/jpeg", Data([9])) }
        let smaller = await answer(handler, cover(base + "hqdefault.jpg", size: 1024))
        XCTAssertEqual(smaller.status, 200)
        XCTAssertEqual(smaller.body, Data([9]))
        XCTAssertEqual(CoverServer.requests, [base + "maxresdefault.jpg", base + "hqdefault.jpg"])

        let google = "https://lh3.googleusercontent.com/cover"
        let replies: [(CoverServer.Reply, Int)] = [
            (.answer(404, "text/html", Data([0])), 404), (.answer(500, "text/html", Data([0])), 502), (.failure, 502),
            (.answer(200, "text/html", Data([0])), 502), (.answer(200, "image/png", Data()), 502),
            (.answer(200, "image/png", Data(count: 12 * 1024 * 1024 + 1)), 502),
        ]
        for (index, (reply, status)) in replies.enumerated() {
            CoverServer.serve { _ in reply }
            let task = await answer(handler, cover(google))
            XCTAssertEqual(task.status, status, "reply \(index)")
        }
    }

    func testRedirectsStayInsideTheAllowedCoverHosts() throws {
        let policy = RecapSchemeHandler.ArtworkRedirectGuard(allowFixtureHost: false)
        let origin = try XCTUnwrap(URL(string: "https://i.ytimg.com/a.jpg"))
        let response = try XCTUnwrap(HTTPURLResponse(url: origin, statusCode: 302, httpVersion: nil, headerFields: nil))
        let task = URLSession.shared.dataTask(with: origin)
        defer { task.cancel() }
        for (target, allowed) in [("https://lh3.ggpht.com/a.jpg", true), ("http://i.ytimg.com/a.jpg", false),
                                  ("https://127.0.0.1/a.jpg", false), ("https://openfy-fixture.invalid/a.jpg", false)] {
            var followed: URLRequest?
            policy.urlSession(.shared, task: task, willPerformHTTPRedirection: response,
                              newRequest: URLRequest(url: try XCTUnwrap(URL(string: target)))) { followed = $0 }
            XCTAssertEqual(followed != nil, allowed, target)
        }
    }

    // MARK: - The whole player

    /// Opens a story and closes it before WebKit finishes loading, as an impatient tap does.
    func testClosingTheStoryWhileItLoadsReleasesEverything() async throws {
        executionTimeAllowance = 120
        final class Box { weak var controller: RecapWebController?; weak var web: WKWebView? }
        var boxes: [Box] = []
        var closed = false
        for _ in 0..<5 {
            let box = Box()
            autoreleasepool {
                let controller = RecapWebController()
                let player = RecapWebView(
                    controller: controller, safeAreaInsets: .init(top: 0, bottom: 0, left: 0, right: 0),
                    isPaused: true, checkMode: true, allowFixtureArtwork: false,
                    exportAudio: { _, _, _ in Data() },
                    onMessage: { _ in XCTAssertFalse(closed, "a closed story must stay silent") },
                    onFailure: { XCTFail($0) }
                )
                #if os(macOS)
                let host = NSHostingController(rootView: player)
                let window = MacTestHost.show(host.view)
                #else
                let host = UIHostingController(rootView: player)
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
                window.rootViewController = host
                window.isHidden = false
                host.view.layoutIfNeeded()
                #endif
                box.controller = controller
                box.web = Self.webView(in: host.view)
                XCTAssertNotNil(box.web)
                #if os(macOS)
                MacTestHost.close(window)
                #else
                window.isHidden = true
                window.rootViewController = nil
                #endif
            }
            boxes.append(box)
        }
        closed = true
        let released = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in boxes.allSatisfy { $0.controller == nil && $0.web == nil } }, object: nil
        )
        // WebKit keeps a view until its content process has launched, which has taken 32 s on a busy simulator.
        await fulfillment(of: [released], timeout: 75)
    }

    private static func webView(in view: PlatformView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { webView(in: $0) }.first
    }
}
