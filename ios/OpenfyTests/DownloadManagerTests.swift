import AVFoundation
#if os(macOS)
import AppKit
#endif
import XCTest
@testable import Openfy

final class DownloadManagerTests: XCTestCase {
    private final class StubURLProtocol: URLProtocol {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

        static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
            lock.withLock { handler = newHandler }
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let currentHandler = Self.lock.withLock { Self.handler }
            guard let currentHandler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            do {
                let (response, data) = try currentHandler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}
    }

    override func tearDown() {
        StubURLProtocol.setHandler(nil)
        super.tearDown()
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-download-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeStubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    // MARK: - Pure range & host tests

    func testNextRangeChunksInFourMiBSteps() {
        let mib: Int64 = 1 << 20
        let chunk = DownloadManager.chunkSize
        XCTAssertEqual(chunk, 4 * mib)

        let total = 10 * mib
        XCTAssertEqual(DownloadManager.nextRange(have: 0, total: total, chunk: chunk), 0...(4 * mib - 1))
        XCTAssertEqual(DownloadManager.nextRange(have: 4 * mib, total: total, chunk: chunk), (4 * mib)...(8 * mib - 1))
        XCTAssertEqual(DownloadManager.nextRange(have: 8 * mib, total: total, chunk: chunk), (8 * mib)...(10 * mib - 1))
        XCTAssertNil(DownloadManager.nextRange(have: 10 * mib, total: total, chunk: chunk))
        XCTAssertNil(DownloadManager.nextRange(have: 11 * mib, total: total, chunk: chunk))
    }

    func testNextRangeWithUnknownTotalAdvancesByChunk() {
        let mib: Int64 = 1 << 20
        let chunk = DownloadManager.chunkSize
        XCTAssertEqual(DownloadManager.nextRange(have: 1024, total: nil, chunk: chunk), 1024...(1024 + 4 * mib - 1))
    }

    func testHostValidationOnlyAllowsHTTPSGoogleVideoSubdomains() {
        XCTAssertTrue(DownloadManager.isAllowedAudioURL(URL(string: "https://rr1---sn-4g5e6nze.googlevideo.com/videoplayback?id=1")))
        XCTAssertTrue(DownloadManager.isAllowedAudioURL(URL(string: "https://rr2.googlevideo.com/videoplayback")))

        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "http://rr1.googlevideo.com/videoplayback")))
        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "https://googlevideo.com/videoplayback")))
        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "https://evil.com/videoplayback")))
        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "https://rr1.googlevideo.com.evil.com/videoplayback")))
        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "https://rr1.googlevideo.com:8443/videoplayback")))
        XCTAssertFalse(DownloadManager.isAllowedAudioURL(URL(string: "https://user:pass@rr1.googlevideo.com/videoplayback")))
    }

    private final class LockedBox<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value

        init(_ value: Value) { self.value = value }

        func withValue<T>(_ body: (inout Value) -> T) -> T {
            lock.withLock { body(&value) }
        }
    }

    // MARK: - DownloadManager integration tests

    @MainActor
    func testTwoConcurrentTransfersProduceVerifiedPlayableFiles() async throws {
        let root = try makeTempDir()
        let source = root.appendingPathComponent("fixture.m4a")
        do {
            let file = try AVAudioFile(forWriting: source, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128000
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
            buffer.frameLength = buffer.frameCapacity
            try XCTUnwrap(buffer.floatChannelData)[0].update(repeating: 0, count: Int(buffer.frameLength))
            try file.write(from: buffer)
        }
        let payload = try Data(contentsOf: source)
        let size = Int64(payload.count)
        XCTAssertGreaterThan(size, 0)
        StubURLProtocol.setHandler { request in
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 206, httpVersion: nil,
                headerFields: ["Content-Range": "bytes 0-\(size - 1)/\(size)"]
            ))
            return (response, payload)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        let ids = ["youtube:abcdefghijk", "youtube:01234567890"]
        let started = LockedBox<Set<String>>([])
        #if os(macOS)
        let window = MacTestHost.show(NSView())
        let windowClosed = LockedBox(false)
        defer { if !windowClosed.withValue({ $0 }) { MacTestHost.close(window) } }
        #endif
        let manager = DownloadManager(resolve: { videoId, _ in
            _ = started.withValue { $0.insert(videoId) }
            for _ in 0..<200 {
                if started.withValue({ $0.count }) == 2 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard started.withValue({ $0.count }) == 2 else { throw URLError(.timedOut) }
            #if os(macOS)
            for _ in 0..<200 {
                if windowClosed.withValue({ $0 }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard windowClosed.withValue({ $0 }) else { throw URLError(.timedOut) }
            #endif
            return ResolvedAudio(url: "https://fixture.googlevideo.com/\(videoId)",
                                 mime: "audio/mp4", bytes: size, expires: 0, resource: videoId)
        }, library: repo, filesRoot: root, session: makeStubSession())
        defer { manager.close() }
        manager.enqueue(songIds: ids)
        #if os(macOS)
        for _ in 0..<200 {
            if started.withValue({ $0.count }) == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(started.withValue({ $0.count }), 2)
        MacTestHost.close(window)
        windowClosed.withValue { $0 = true }
        #endif
        for _ in 0..<500 {
            if ids.allSatisfy({ repo.downloadRow($0)?.downloadState == .ready }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        for id in ids {
            let record = try XCTUnwrap(repo.downloadRow(id))
            XCTAssertEqual(record.downloadState, .ready, record.error ?? id)
            XCTAssertEqual(record.hash?.count, 64)
            let file = try XCTUnwrap(manager.fileURL(forSongId: id))
            XCTAssertEqual(try Data(contentsOf: file), payload)
            let duration = try await AVURLAsset(url: file).load(.duration)
            XCTAssertGreaterThan(duration.seconds, 0)
        }
        await manager.removeAll()
        XCTAssertTrue(repo.downloads.isEmpty)
        let remaining = await manager.usedBytes()
        XCTAssertEqual(remaining, 0)
    }

    @MainActor
    func testResumesFromPartialFileInFourMiBChunks() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)

        let mib: Int64 = 1 << 20
        let partialBytes = mib // 1 MiB already downloaded
        let totalBytes = 6 * mib // 6 MiB total -> expects 2 ranged requests: [1..5 MiB), [5..6 MiB)
        let videoId = "abcdefghijk"
        let songId = "youtube:\(videoId)"

        let downloadsDir = tmp.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let partialURL = downloadsDir.appendingPathComponent("\(videoId).m4a.partial")
        try Data(repeating: 0xAA, count: Int(partialBytes)).write(to: partialURL)

        let recordedRanges = LockedBox<[String]>([])
        StubURLProtocol.setHandler { request in
            let rangeHeader = request.value(forHTTPHeaderField: "Range") ?? ""
            recordedRanges.withValue { $0.append(rangeHeader) }
            let bounds = rangeHeader.replacingOccurrences(of: "bytes=", with: "").split(separator: "-")
            let start = Int64(bounds[0]) ?? 0
            let end = Int64(bounds[1]) ?? start
            let count = Int(end - start + 1)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 206,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Range": "bytes \(start)-\(end)/\(totalBytes)"]
            )!
            return (response, Data(repeating: 0xBB, count: count))
        }

        let manager = DownloadManager(
            resolve: { _, _ in
                ResolvedAudio(
                    url: "https://rr1.googlevideo.com/videoplayback?id=1",
                    mime: "audio/mp4; codecs=\"mp4a.40.2\"",
                    bytes: totalBytes,
                    expires: 0,
                    resource: "\(videoId):140:1:\(totalBytes):audio/mp4"
                )
            },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        manager.enqueue(songId: songId)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if let state = library.download(id: songId)?.downloadState, state == .error || state == .ready {
                break
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let ranges = recordedRanges.withValue { $0 }
        XCTAssertEqual(ranges, [
            "bytes=\(mib)-\(5 * mib - 1)",
            "bytes=\(5 * mib)-\(6 * mib - 1)",
        ])
        // Synthetic non-M4A bytes must fail AVURLAsset verification cleanly.
        let record = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(record.downloadState, .error)
        XCTAssertEqual(record.error, "No se pudo verificar el audio descargado.")
    }

    @MainActor
    func testRejectsNonGoogleVideoHostDuringDownload() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)

        let requestCount = LockedBox(0)
        StubURLProtocol.setHandler { request in
            requestCount.withValue { $0 += 1 }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (response, Data())
        }

        let manager = DownloadManager(
            resolve: { _, _ in
                ResolvedAudio(
                    url: "https://example.com/audio.m4a",
                    mime: "audio/mp4; codecs=\"mp4a.40.2\"",
                    bytes: 1024,
                    expires: 0,
                    resource: "hosttest123:140:1:1024:audio/mp4"
                )
            },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        let songId = "youtube:hosttest123"
        manager.enqueue(songId: songId)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if library.download(id: songId)?.downloadState == .error { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let record = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(record.downloadState, .error)
        XCTAssertEqual(record.error, "No se pudo validar el origen del audio.")
        XCTAssertEqual(requestCount.withValue { $0 }, 0)
        XCTAssertNil(manager.fileURL(forSongId: songId))
    }

    @MainActor
    func testRejectsUnsupportedMimeType() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)

        let manager = DownloadManager(
            resolve: { _, _ in
                ResolvedAudio(
                    url: "https://rr1.googlevideo.com/videoplayback?id=2",
                    mime: "audio/webm; codecs=\"opus\"",
                    bytes: 1024,
                    expires: 0,
                    resource: "mimetest123:251:1:1024:audio/webm"
                )
            },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        let songId = "youtube:mimetest123"
        manager.enqueue(songId: songId)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if library.download(id: songId)?.downloadState == .error { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let record = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(record.downloadState, .error)
        XCTAssertEqual(record.error, "Este audio no se puede descargar en el iPhone.")
    }

    @MainActor
    func testUsedBytesFileURLAndReconcile() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)
        let manager = DownloadManager(
            resolve: { _, _ in throw URLError(.notConnectedToInternet) },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        let songId = "youtube:readytrack1"
        let initialSize = await manager.usedBytes()
        XCTAssertEqual(initialSize, 0)
        XCTAssertNil(manager.fileURL(forSongId: songId))

        let downloadsDir = tmp.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let finalURL = downloadsDir.appendingPathComponent("readytrack1.m4a")
        let partialURL = downloadsDir.appendingPathComponent("othertrack2.m4a.partial")
        try Data(repeating: 1, count: 2048).write(to: finalURL)
        try Data(repeating: 2, count: 512).write(to: partialURL)

        let verifying = downloadsDir.appendingPathComponent("othertrack2.verifying.m4a")
        try FileManager.default.linkItem(at: partialURL, to: verifying)
        let storedSize = await manager.usedBytes()
        XCTAssertEqual(storedSize, 2560)
        // Not yet marked ready in the repository.
        XCTAssertNil(manager.fileURL(forSongId: songId))

        try library.setDownload(DownloadRecord(
            id: songId,
            state: DownloadState.ready.rawValue,
            bytes: 2048,
            total: 2048,
            hash: "abc123",
            error: nil,
            updatedAt: 1_700_000_000_000
        ))
        XCTAssertEqual(manager.fileURL(forSongId: songId), finalURL)

        // Removing the underlying file and reconciling must mark the row as error,
        // and orphan files without a database row must be deleted.
        try FileManager.default.removeItem(at: finalURL)
        await manager.reconcile().value

        let reconciled = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(reconciled.downloadState, .error)
        XCTAssertNil(manager.fileURL(forSongId: songId))
        XCTAssertFalse(FileManager.default.fileExists(atPath: partialURL.path))
    }

    func testDefaultSessionUsesEphemeralPrivacyConfiguration() {
        let config = DownloadManager.defaultSession.configuration
        XCTAssertNil(config.urlCache)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertNil(config.httpCookieStorage)
    }

    func testParseContentRangeValidatesStartEndAndTotal() {
        let full = DownloadManager.parseContentRange("bytes 1024-2047/4096")
        XCTAssertEqual(full?.start, 1024)
        XCTAssertEqual(full?.end, 2047)
        XCTAssertEqual(full?.total, 4096)

        let unknown = DownloadManager.parseContentRange("bytes 0-511/*")
        XCTAssertEqual(unknown?.start, 0)
        XCTAssertEqual(unknown?.end, 511)
        XCTAssertNil(unknown?.total)

        XCTAssertNil(DownloadManager.parseContentRange(nil))
        XCTAssertNil(DownloadManager.parseContentRange("items 0-10/20"))
        XCTAssertNil(DownloadManager.parseContentRange("bytes 500-100/1000"))
        XCTAssertNil(DownloadManager.parseContentRange("bytes 0-100/100"))
    }

    @MainActor
    func testRejectsMismatchedContentRangeAndDeletesPartial() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)

        let videoId = "rangetest11"
        let songId = "youtube:\(videoId)"
        let downloadsDir = tmp.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let partialURL = downloadsDir.appendingPathComponent("\(videoId).m4a.partial")
        try Data(repeating: 0xAA, count: 1024).write(to: partialURL)

        StubURLProtocol.setHandler { request in
            // Mismatched start offset (0 instead of 1024).
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 206,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Range": "bytes 0-1023/4096"]
            )!
            return (response, Data(repeating: 0xBB, count: 1024))
        }

        let manager = DownloadManager(
            resolve: { _, _ in
                ResolvedAudio(
                    url: "https://rr1.googlevideo.com/videoplayback?id=3",
                    mime: "audio/mp4; codecs=\"mp4a.40.2\"",
                    bytes: 4096,
                    expires: 0,
                    resource: "\(videoId):140:1:4096:audio/mp4"
                )
            },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        manager.enqueue(songId: songId)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if library.download(id: songId)?.downloadState == .error { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        let record = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(record.downloadState, .error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partialURL.path))
    }

    @MainActor
    func testHttp200WithExistingPartialRestartsFromZero() async throws {
        let tmp = try makeTempDir()
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: tmp)

        let videoId = "full200test"
        let songId = "youtube:\(videoId)"
        let downloadsDir = tmp.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let partialURL = downloadsDir.appendingPathComponent("\(videoId).m4a.partial")
        try Data(repeating: 0xAA, count: 1024).write(to: partialURL)

        let requestCount = LockedBox(0)
        StubURLProtocol.setHandler { request in
            requestCount.withValue { $0 += 1 }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Length": "2048"]
            )!
            return (response, Data(repeating: 0xCC, count: 2048))
        }

        let manager = DownloadManager(
            resolve: { _, _ in
                ResolvedAudio(
                    url: "https://rr1.googlevideo.com/videoplayback?id=4",
                    mime: "audio/mp4; codecs=\"mp4a.40.2\"",
                    bytes: 4096,
                    expires: 0,
                    resource: "\(videoId):140:1:4096:audio/mp4"
                )
            },
            library: library,
            filesRoot: tmp,
            session: makeStubSession()
        )

        manager.enqueue(songId: songId)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if library.download(id: songId)?.downloadState == .error { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }

        // Single request completed via 200 (restarted from 0 instead of failing with HTTP 200)
        // and then failed only at AVURLAsset verification because bytes are synthetic.
        XCTAssertEqual(requestCount.withValue { $0 }, 1)
        let record = try XCTUnwrap(library.download(id: songId))
        XCTAssertEqual(record.downloadState, .error)
        XCTAssertEqual(record.error, "No se pudo verificar el audio descargado.")
    }
}
