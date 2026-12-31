import AppKit
import WebKit
import XCTest
@testable import Openfy

@MainActor
final class BigPictureWindowTests: XCTestCase {
    func testFiftyClosuresReleaseWindowSessionContentAndDisplayActivity() async throws {
        let host = PlaybackWindowHost(show: false)
        let picture = BigPictureWindow(host: host)
        for cycle in 1...50 {
            weak var panel: NSWindow?
            weak var root: NSView?
            weak var running: PictureSession?
            autoreleasepool {
                let session = PictureSession(cursor: { _ in })
                let view = NSView(frame: .zero)
                picture.present(session, content: view)
                panel = host.window
                root = view
                running = session
                XCTAssertTrue(picture.isOpen)
                XCTAssertNotNil(panel)
                picture.present(session, content: NSView(frame: .zero))
                XCTAssertTrue(panel === host.window)
                XCTAssertTrue(host.window?.contentView === view)
                session.update(PictureVisibility(visible: true, playing: true))
                XCTAssertTrue(session.holdingDisplay)
                if cycle.isMultiple(of: 2) { host.escape() } else { picture.close() }
                picture.close()
                XCTAssertFalse(picture.isOpen)
                XCTAssertTrue(session.closed)
                XCTAssertFalse(session.holdingDisplay)
            }
            // AppKit may drain a pending event on the next main run-loop turn.
            let deadline = ContinuousClock.now.advanced(by: .seconds(1))
            while panel != nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertNil(panel, "window \(cycle)")
            XCTAssertNil(root, "content \(cycle)")
            XCTAssertNil(running, "session \(cycle)")
        }
    }

    func testTerminationDuringEntryRestoresCursorAndReleasesDisplayImmediately() {
        let host = PlaybackWindowHost(show: false)
        let picture = BigPictureWindow(host: host)
        var hidden: [Bool] = []
        let session = PictureSession(cursor: { hidden.append($0) })
        picture.present(session, content: NSView(frame: .zero))
        session.update(PictureVisibility(visible: true, playing: true))
        session.moved(to: NSPoint(x: 40, y: 20))
        session.expire(at: .now.advanced(by: .seconds(5)), buttonsDown: false)
        host.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
        host.terminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(host.terminating)
        XCTAssertTrue(session.closed)
        XCTAssertFalse(session.holdingDisplay)
        XCTAssertEqual(hidden, [true, false])
        XCTAssertNil(host.window)
    }

    func testCloseDuringSpaceTransitionReleasesContentBeforeAppKitSettles() {
        let host = PlaybackWindowHost(show: false)
        let picture = BigPictureWindow(host: host)
        let session = PictureSession(cursor: { _ in })
        picture.present(session, content: NSView(frame: .zero))
        session.update(PictureVisibility(visible: true, playing: true))
        host.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
        picture.close()
        XCTAssertNil(host.window?.contentView)
        XCTAssertFalse(session.holdingDisplay)
        XCTAssertFalse(picture.isOpen)
        host.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification))
        XCTAssertNil(host.window)
    }

    func testReopeningDuringExitFinishesOnlyTheOldPresentation() {
        let host = PlaybackWindowHost(show: false)
        let picture = BigPictureWindow(host: host)
        let old = PictureSession(cursor: { _ in })
        let next = PictureSession(cursor: { _ in })
        picture.present(old, content: NSView(frame: .zero))
        host.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification))
        picture.close()
        XCTAssertTrue(old.closed)
        let oldPanel = host.window
        picture.present(next, content: NSView(frame: .zero))
        XCTAssertFalse(oldPanel === host.window)
        XCTAssertTrue(picture.isOpen)
        XCTAssertFalse(next.closed)
        XCTAssertNil(oldPanel?.delegate)
        XCTAssertNil(oldPanel?.contentView)
        picture.close()
        XCTAssertTrue(next.closed)
    }

    func testWindowDrawnSmallerThanItsFrameIsCut() {
        let screen = NSSize(width: 1600, height: 1200)
        XCTAssertTrue(PlaybackWindowHost.isCut(screen, drawn: NSSize(width: 1284, height: 844)))
        XCTAssertTrue(PlaybackWindowHost.isCut(screen, drawn: NSSize(width: 1600, height: 1168)))
        XCTAssertFalse(PlaybackWindowHost.isCut(screen, drawn: screen))
        XCTAssertFalse(PlaybackWindowHost.isCut(NSSize(width: 1180.5, height: 760), drawn: NSSize(width: 1181, height: 760)))
        XCTAssertFalse(PlaybackWindowHost.isCut(screen, drawn: nil))
    }

    func testEscapeDuringEntranceExitsThenClosesAndDoesNotDoubleToggle() {
        var transition = PresentationTransition()
        transition.phase = .entering
        XCTAssertEqual(transition.escape(), .wait)
        XCTAssertEqual(transition.settled(full: true), .leaveFullScreen)
        XCTAssertEqual(transition.escape(), .wait)
        XCTAssertEqual(transition.settled(full: false), .wait)
        XCTAssertEqual(transition.escape(), .close)
        transition.phase = .full
        XCTAssertEqual(transition.escape(), .leaveFullScreen)
    }

    func testDisconnectOnlyRelocatesIfTheOriginalDisplayWentAway() {
        let main = NSNumber(value: 1)
        let external = NSNumber(value: 2)
        XCTAssertTrue(PlaybackWindowHost.lostDisplay(external, available: [main]))
        XCTAssertFalse(PlaybackWindowHost.lostDisplay(external, available: [main, external]))
        XCTAssertFalse(PlaybackWindowHost.lostDisplay(nil, available: []))
    }

    func testProcessLossStopsWebKitAndRequiresAnExplicitRetry() {
        let session = PictureSession(cursor: { _ in })
        var failures = 0
        weak var released: SceneStudio.Coordinator?
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        autoreleasepool {
            let stage = SceneStudio(session: session, onFailure: {
                failures += 1
                session.studioFailed = true
            })
            let coordinator = stage.makeCoordinator()
            released = coordinator
            session.studio = coordinator
            web.configuration.userContentController.add(WeakScriptHandler(coordinator), name: "scenes")
            coordinator.start(web)
            coordinator.webViewWebContentProcessDidTerminate(web)
            coordinator.webViewWebContentProcessDidTerminate(web)
            XCTAssertTrue(session.studioFailed)
            XCTAssertEqual(failures, 1)
            XCTAssertNil(web.navigationDelegate)
            XCTAssertNil(coordinator.web)
            session.close()
        }
        XCTAssertNil(released)
    }

    func testFrameFitsAnotherScreenWithNegativeOrigin() {
        let small = NSRect(x: -1024, y: -200, width: 1024, height: 720)
        XCTAssertEqual(PlaybackWindowHost.frame(on: small), small)
        let main = NSRect(x: 0, y: 30, width: 1800, height: 900)
        let frame = PlaybackWindowHost.frame(on: main)
        XCTAssertTrue(main.contains(frame))
        XCTAssertEqual(frame.midX, main.midX)
        XCTAssertEqual(frame.midY, main.midY)
    }

    func testPointerOnlyWakesOnMovementAndIsRestoredOnLeaveHideAndClose() {
        var hidden: [Bool] = []
        let session = PictureSession(cursor: { hidden.append($0) })
        let point = NSPoint(x: 80, y: 100)
        let visible = PictureVisibility(visible: true, playing: false)
        session.update(visible)
        session.moved(to: point)
        XCTAssertFalse(session.expire(at: .now, buttonsDown: false))
        XCTAssertTrue(session.expire(at: .now.advanced(by: .seconds(5)), buttonsDown: false))
        XCTAssertTrue(session.resting)
        session.moved(to: point)
        XCTAssertTrue(session.resting)
        session.left()
        session.moved(to: point)
        XCTAssertFalse(session.resting)
        session.expire(at: .now.advanced(by: .seconds(5)), buttonsDown: false)
        session.moved(to: NSPoint(x: 81, y: 100))
        XCTAssertFalse(session.resting)
        session.expire(at: .now.advanced(by: .seconds(5)), buttonsDown: false)
        session.update(PictureVisibility())
        session.update(visible)
        session.moved(to: point)
        session.expire(at: .now.advanced(by: .seconds(5)), buttonsDown: false)
        session.close()
        XCTAssertEqual(hidden, [true, false, true, false, true, false, true, false])
    }

    func testHiddenPausedRemoteReducedAndAccessibleStates() {
        let session = PictureSession(cursor: { _ in })
        defer { session.close() }
        for visible in [true, false] {
            for playing in [true, false] {
                let state = PictureVisibility(visible: visible, playing: playing, video: true)
                session.update(state)
                XCTAssertEqual(session.holdingDisplay, visible && playing)
                XCTAssertEqual(state.hidesControls, visible && playing)
                for effects in [true, false] {
                    for local in [true, false] {
                        let scene = SceneActivity(visible: visible, playing: playing, effects: effects, local: local)
                        XCTAssertEqual(scene.clock, visible && playing)
                        XCTAssertEqual(scene.analysis, visible && playing && effects && local)
                    }
                }
            }
        }
        XCTAssertFalse(PictureVisibility(visible: true, playing: true, voiceOver: true).hidesControls)
        XCTAssertEqual(PictureVisibility().delay, .seconds(4))
        XCTAssertEqual(PictureVisibility(video: true).delay, .seconds(3))
    }

    func testBackpressureKeepsLatestClockAndDropsObsoleteArtwork() {
        var queue = SceneOutbox()
        XCTAssertNotNil(queue.offer(["type": "setup"]))
        XCTAssertNil(queue.offer(["type": "cover", "id": "old"]))
        XCTAssertNil(queue.offer(["type": "track", "id": "new"]))
        for i in 0..<600 { XCTAssertNil(queue.offer(["type": "clock", "position": i])) }
        XCTAssertNil(queue.offer(["type": "open"]))
        XCTAssertNil(queue.offer(["type": "dismiss"]))
        let batch = queue.complete()
        XCTAssertEqual(batch?.compactMap { $0["type"] as? String }, ["track", "dismiss", "clock"])
        XCTAssertEqual(batch?.last?["position"] as? Int, 599)
        XCTAssertNil(queue.complete())
        XCTAssertFalse(queue.sending)
    }

    func testBackpressureKeepsTheLastChosenScene() {
        var queue = SceneOutbox()
        XCTAssertNotNil(queue.offer(["type": "clock"]))
        for scene in ["aurora", "relief", "orbit"] {
            XCTAssertNil(queue.offer(["type": "preferences", "preferences": scene]))
        }
        XCTAssertNil(queue.offer(["type": "clock"]))
        let batch = queue.complete()
        XCTAssertEqual(batch?.compactMap { $0["type"] as? String }, ["preferences", "clock"])
        XCTAssertEqual(batch?.first?["preferences"] as? String, "orbit")
    }

    func testRemoteVariantRestoresEachEditedLook() throws {
        let suite = "looks-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SceneStudioContract.preferences
        func read() throws -> [String: String] {
            let source = try XCTUnwrap(defaults.string(forKey: key))
            return try JSONDecoder().decode([String: String].self, from: Data(source.utf8))
        }
        defaults.set("{\"openfy-scenes-layout\":\"cinema\",\"openfy-scenes-hue-shift\":\"23\"}", forKey: key)
        XCTAssertTrue(SceneSelection.apply("cosmic-eclipse", to: defaults))
        var look = try read()
        XCTAssertEqual(look["openfy-scenes-layout"], "poster")
        XCTAssertEqual(look["openfy-scenes-typography"], "condensed")
        look["openfy-scenes-context-line"] = "off"
        defaults.set(String(decoding: try JSONEncoder().encode(look), as: UTF8.self), forKey: key)
        XCTAssertTrue(SceneSelection.apply("aurora", to: defaults))
        XCTAssertEqual(try read()["openfy-scenes-layout"], "cinema")
        XCTAssertEqual(try read()["openfy-scenes-hue-shift"], "23")
        XCTAssertTrue(SceneSelection.apply("cosmic-eclipse", to: defaults))
        XCTAssertEqual(try read()["openfy-scenes-context-line"], "off")
    }

    func testAllRemoteSelectionsUseTheEditorStore() throws {
        let suite = "picture-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "scenes-studio-contract",
                                                          withExtension: "json", subdirectory: "fixtures"))
        let fixture = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(fixture["scenes"] as? [String], SceneSelection.backgrounds)
        let navigation = try XCTUnwrap(fixture["navigation"] as? [String: Any])
        let variants = try XCTUnwrap(navigation["variants"] as? [String: [String]])
        let presets = try XCTUnwrap(fixture["presets"] as? [[String: Any]])
        XCTAssertEqual(SceneSelection.variants.count, 22)
        let style = "openfy.bigPictureStyle"
        let key = SceneStudioContract.preferences
        defaults.set("{\"openfy-scenes-3d\":\"on\"}", forKey: key)
        for (background, ids) in variants {
            for id in ids {
                XCTAssertEqual(SceneSelection.variants[id], background)
                XCTAssertTrue(SceneSelection.apply(id, to: defaults))
                let json = try XCTUnwrap(defaults.string(forKey: key))
                let stored = try JSONDecoder().decode([String: String].self, from: Data(json.utf8))
                XCTAssertEqual(stored["openfy-scenes-3d"], "on")
                XCTAssertEqual(stored["openfy-scenes-variant"], id)
                let preset = try XCTUnwrap(presets.first { ($0["id"] as? String) == id })
                XCTAssertEqual(stored["openfy-scenes-layout"], preset["layout"] as? String)
                XCTAssertEqual(stored["openfy-scenes-typography"], preset["type"] as? String)
                XCTAssertEqual(stored["openfy-scenes-hud-style"], preset["hud"] as? String)
                XCTAssertEqual(stored["openfy-big-picture-single-scene"], background)
                XCTAssertEqual(defaults.string(forKey: style), "scenes")
            }
        }
        XCTAssertTrue(SceneSelection.apply("concert", to: defaults))
        let before = defaults.string(forKey: key)
        XCTAssertTrue(SceneSelection.apply("classic", to: defaults))
        XCTAssertFalse(SceneSelection.apply("unknown", to: defaults))
        XCTAssertEqual(defaults.string(forKey: key), before)
        XCTAssertEqual(defaults.string(forKey: style), "classic")
    }

    func testScenesAreServedOnlyFromTheirFolder() throws {
        let root = URL(fileURLWithPath: "/bundle/scenes-player", isDirectory: true)
        func file(_ address: String) throws -> (url: URL, type: String)? {
            SceneSchemeHandler.file(for: try XCTUnwrap(URL(string: address)), root: root)
        }
        XCTAssertEqual(try file("openfy-scenes://app/scenes/aurora.webp")?.url.path, "/bundle/scenes-player/scenes/aurora.webp")
        XCTAssertEqual(try file("openfy-scenes://app/index.html#stage-mac")?.type, "text/html; charset=utf-8")
        XCTAssertNil(try file("openfy-scenes://app/../secret.html"))
        XCTAssertNil(try file("openfy-scenes://app/%2e%2e/secret.html"))
        XCTAssertNil(try file("openfy-scenes://other/index.html"))
        XCTAssertNil(try file("openfy-scenes://app/library.sqlite"))
        XCTAssertTrue(SceneStudioContract.isPage(URL(string: "openfy-scenes://app/index.html#settings-mac")))
        XCTAssertFalse(SceneStudioContract.isPage(URL(string: "file:///bundle/scenes-player/index.html")))
    }
}
