import AppKit
import WebKit
import XCTest
@testable import Openfy

@MainActor
final class RecapWindowTests: XCTestCase {
    func testFiftyPresentationsReleaseTheBridgeContentAndWindow() async throws {
        let host = PlaybackWindowHost(show: false)
        let recap = RecapWindow(host: host)
        for cycle in 1...50 {
            weak var panel: NSWindow?
            weak var session: RecapPresentation?
            weak var bridge: RecapWebController?
            weak var root: NSView?
            autoreleasepool {
                let story = RecapPresentation()
                let view = NSView(frame: .zero)
                recap.present(story, content: view)
                panel = host.window
                session = story
                bridge = story.controller
                root = view
                XCTAssertNotNil(panel)
                recap.present(story, content: NSView(frame: .zero))
                XCTAssertTrue(host.window === panel)
                XCTAssertTrue(host.window?.contentView === view)
                if cycle.isMultiple(of: 2) { story.dismiss() } else { recap.close() }
                recap.close()
                XCTAssertTrue(story.closed)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(1))
            while panel != nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertNil(panel, "window \(cycle)")
            XCTAssertNil(root, "content \(cycle)")
            XCTAssertNil(session, "session \(cycle)")
            XCTAssertNil(bridge, "controller \(cycle)")
        }
    }

    func testClosingDetachesRealWebKitHandlersAndCancelsStartup() {
        let controller = RecapWebController()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        weak var released: RecapWebView.Coordinator?
        autoreleasepool {
            let coordinator = RecapWebView.Coordinator(controller: controller, onMessage: { _ in
                XCTFail("Unexpected message")
            }, onFailure: { _ in XCTFail("Unexpected navigation") })
            released = coordinator
            let messages = web.configuration.userContentController
            messages.add(WeakScriptHandler(coordinator), name: RecapBridgeConstants.messageHandlerName)
            messages.add(WeakScriptHandler(coordinator), contentWorld: RecapWindowLayout.world,
                         name: RecapWindowLayout.handler)
            web.navigationDelegate = coordinator
            controller.bind(coordinator, to: web)
            let task = Task { @MainActor in try? await Task.sleep(for: .seconds(5)); return () }
            coordinator.startup = task
            controller.close()
            controller.close()
            XCTAssertTrue(task.isCancelled)
            XCTAssertTrue(coordinator.stopped)
            XCTAssertNil(coordinator.startup)
            XCTAssertNil(web.navigationDelegate)
        }
        XCTAssertNil(released)
    }

    func testCommandsAndBackgroundPause() {
        XCTAssertEqual(RecapPresentation.command(123), .prev)
        XCTAssertEqual(RecapPresentation.command(124), .next)
        XCTAssertEqual(RecapPresentation.command(49), .togglePause)
        XCTAssertEqual(RecapPresentation.command(53), .close)
        XCTAssertNil(RecapPresentation.command(48))
        XCTAssertTrue(RecapPresentation.held(visible: false, voiceOver: false, checking: false))
        XCTAssertTrue(RecapPresentation.held(visible: true, voiceOver: true, checking: false))
        XCTAssertTrue(RecapPresentation.held(visible: true, voiceOver: false, checking: true))
        XCTAssertFalse(RecapPresentation.held(visible: true, voiceOver: false, checking: false))
    }

    func testTransferRejectsOutOfOrderStaleOrUnsafeChunksAndRemovesItsDirectory() async throws {
        let transfer = RecapTransfer()
        let name = "Openfy-2026-720p.mp4"
        let part = Data([1, 2, 3]).base64EncodedString()
        let url = try await transfer.append(id: "12-0", name: name, offset: 0, base64: part)
        for (id, filename, offset) in [("12-3", "../escape.mp4", 3), ("13-3", name, 3),
                                       ("12-4", name, 4), ("12-3", name, 1), ("12-3", name, -1)] {
            do {
                _ = try await transfer.append(id: id, name: filename, offset: offset, base64: part)
                XCTFail("Accepted invalid chunk \(id)")
            } catch {}
        }
        let final = try await transfer.append(id: "12-3", name: name, offset: 3, base64: part)
        XCTAssertEqual(final, url)
        XCTAssertEqual(try Data(contentsOf: final), Data([1, 2, 3, 1, 2, 3]))
        await transfer.close()
        await transfer.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: final.deletingLastPathComponent().path))
        do {
            _ = try await transfer.append(id: "14-0", name: name, offset: 0, base64: part)
            XCTFail("Reused cancelled transfer")
        } catch {}
    }

    func testSaveAndCleanupKeepUserCopy() async throws {
        let transfer = RecapTransfer()
        let png = MacTestHost.png(CGSize(width: 8, height: 8))
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: destination) }
        let file = try await transfer.append(id: "image", name: "Openfy-2026.png", offset: 0,
                                             base64: png.base64EncodedString(), legacy: true)
        try await transfer.save(to: destination)
        await transfer.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: destination), png)
    }
}
