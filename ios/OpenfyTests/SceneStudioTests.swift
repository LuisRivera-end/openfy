import SwiftUI
import WebKit
import XCTest
@testable import Openfy

final class SceneStudioTests: XCTestCase {
    func testContractAndBundledCatalogue() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "scenes-studio-contract", withExtension: "json", subdirectory: "fixtures"))
        let contract = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let native = try XCTUnwrap(contract["native"] as? [String: Any])
        #if os(macOS)
        let mobile = try XCTUnwrap(native["mac"] as? [String: Any])
        XCTAssertEqual((mobile["clockHz"] ?? mobile["maxFps"]) as? Int, SceneStudioContract.clockHz)
        #else
        let mobile = try XCTUnwrap(native["mobile"] as? [String: Any])
        XCTAssertEqual(native["clockHz"] as? Int, SceneStudioContract.clockHz)
        #endif
        XCTAssertEqual(mobile["settings"] as? [String], SceneStudioContract.shared)
        XCTAssertEqual(mobile["stage"] as? [String], SceneStudioContract.stage)
        XCTAssertTrue(SceneStudioContract.validPreferences(#"{"openfy-scenes-3d":"on"}"#))
        XCTAssertFalse(SceneStudioContract.validPreferences(#"{"artwork":"ignored"}"#))
        XCTAssertFalse(SceneStudioContract.validPreferences(String(repeating: "a", count: 65537)))
        let scenes = try XCTUnwrap(contract["scenes"] as? [String])
        let presets = try XCTUnwrap(contract["presets"] as? [[String: Any]])
        let root = try XCTUnwrap(SceneStudioContract.index()).deletingLastPathComponent()
        for id in scenes + presets.compactMap({ $0["id"] as? String }) {
            for prefix in ["", "3d-"] {
                let image = root.appendingPathComponent("scenes/\(prefix)\(id).webp")
                XCTAssertTrue(FileManager.default.fileExists(atPath: image.path), image.lastPathComponent)
            }
        }
    }

    func testAudibleBandsAndSilence() {
        for (index, hz) in [93.75, 750.0, 6000.0].enumerated() {
            let meter = SceneSpectrum()
            meter.capture(frames: 2048, time: 2, rate: 48000) { x in
                Float(sin(2 * Double.pi * hz * Double(x) / 48000)) * 0.4
            }
            XCTAssertEqual(meter.sample(at: 2), .zero)
            let bands = meter.sample(at: 2.05)
            let energy = [bands.bass, bands.mid, bands.high]
            XCTAssertGreaterThan(energy[index], 0.2)
            XCTAssertEqual(energy.max(), energy[index])
            XCTAssertEqual(meter.sample(at: 3), .zero)
        }
    }

    func testRewindDoesNotWaitForOldDecodedAudio() {
        let meter = SceneSpectrum()
        meter.capture(frames: 4096, time: 2, rate: 48000) { _ in 0 }
        XCTAssertEqual(meter.sample(at: 2.05), .zero)
        meter.capture(frames: 2048, time: 1, rate: 48000) { index in
            Float(sin(2 * Double.pi * 750 * Double(index) / 48000)) * 0.4
        }
        XCTAssertGreaterThan(meter.sample(at: 1.05).mid, 0.2)
    }

    @MainActor
    private func visibleThumbnails(in web: WKWebView) async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("""
                const frame = () => new Promise(resolve => requestAnimationFrame(resolve));
                // A still is visible before the spatial shaders finish compiling.
                // Wait for the renderer's first frame in both the preview and the restored stage.
                const deadline = performance.now() + 16000;
                const isReady = () => document.querySelector('.scene-tile img') &&
                    document.querySelector('.scenes[data-variant="spiral-galaxy"][data-spatial="3d"][data-renderer="webgl"]');
                while (!isReady() && performance.now() < deadline) await frame();
                if (!isReady()) throw new Error('Missing spatial frame: ' + JSON.stringify(document.querySelector('.scenes')?.dataset));
                const tiles = [...document.querySelectorAll('.scene-tile img')];
                await Promise.all(tiles.map(image => image.decode()));
                await document.fonts.ready;
                await frame();
                const transitions = document.getAnimations().filter(animation =>
                    animation.playState === 'running' && animation.effect?.getComputedTiming().endTime < 1500);
                await Promise.allSettled(transitions.map(animation => animation.finished));
                await frame();
                await frame();
                return tiles.filter(img => img.complete && img.naturalWidth > 0).length;
                """, arguments: [:], in: nil, in: .page) { result in
                    continuation.resume(with: result.map { $0 as? Int ?? -1 })
                }
        }
    }

    @MainActor
    func testLocalStudioOpensAndPersistsAnEdit() async throws {
        // The simulator can take more than 15 seconds just to spawn WebContent.
        // Give XCTest a cold-start budget without changing the app's fallback time.
        executionTimeAllowance = 120
        let startup: Duration = .seconds(75)
        let defaults = UserDefaults.standard
        let key = SceneStudioContract.preferences
        let old = defaults.string(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(old, forKey: key) }
        let ready = expectation(description: "Local scene studio")
        let loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
        let player = PlaybackController(loader: loader, store: PlaybackSessionStore(key: "scene-test-\(UUID())"))
        defer { player.close() }
        var editorLoaded = false
        let view = SceneStudio(settings: true, startupTimeout: startup,
                               onReady: { editorLoaded = true; ready.fulfill() },
                               onFailure: {
                                   XCTFail("Studio failed")
                                   if !editorLoaded { ready.fulfill() }
                               })
            .environmentObject(player)
        #if os(macOS)
        let host = NSHostingController(rootView: view.windowPhase())
        let window = MacTestHost.show(host.view)
        defer { MacTestHost.close(window) }
        #else
        let host = UIHostingController(rootView: view)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previous = scene?.keyWindow
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        host.view.layoutIfNeeded()
        #endif
        await fulfillment(of: [ready], timeout: 80)
        guard editorLoaded else { return }
        func find(_ view: PlatformView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews {
                if let web = find(child) { return web }
            }
            return nil
        }
        let web = try XCTUnwrap(find(host.view))
        for id in ["scene-tile-nebula", "studio-preset-spiral-galaxy", "scene-spatial-3d"] {
            _ = try await web.evaluateJavaScript("document.querySelector('[data-testid=\(id)]').click()")
        }
        let images = try await visibleThumbnails(in: web)
        XCTAssertEqual(images, 3)
        let selection = try await web.evaluateJavaScript("document.querySelector('.scenes').dataset.variant")
        XCTAssertEqual(selection as? String, "spiral-galaxy")
        XCTAssertTrue(defaults.string(forKey: key)?.contains("spiral-galaxy") == true)
        let image = try await web.takeSnapshot(configuration: nil)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Escenas\(SceneStudioContract.suffix)"
        attachment.lifetime = .keepAlways
        add(attachment)

        // A loaded WebP can still be absent from a composited snapshot. Check the
        // right side of each button, away from the label, tick and focus border.
        let frames = try await web.evaluateJavaScript("""
            Array.from(document.querySelectorAll('.scene-variant'), tile => {
                const rect = tile.getBoundingClientRect()
                return [rect.left + rect.width * 0.60, rect.top + rect.height * 0.24, rect.width * 0.34, rect.height * 0.6]
            })
            """)
        let bounds = try XCTUnwrap(frames as? [[Double]])
        let bitmap = try XCTUnwrap(image.cgImage)
        let scale = CGFloat(bitmap.width) / web.bounds.width
        XCTAssertEqual(bounds.count, 3)
        for rect in bounds {
            let crop = CGRect(x: rect[0] * scale, y: rect[1] * scale, width: rect[2] * scale, height: rect[3] * scale)
            let tile = try XCTUnwrap(bitmap.cropping(to: crop))
            let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 32,
                                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(tile, in: CGRect(x: 0, y: 0, width: 32, height: 16))
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let pixels = UnsafeBufferPointer(start: bytes, count: 512)
            let contrast = withExtendedLifetime(context) { Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0) }
            XCTAssertGreaterThan(contrast, 25, "Missing scene thumbnail")
        }

        // Recreate WebKit just as the application does when opening Big Picture.
        let stageReady = expectation(description: "Local scene stage")
        let dismissed = expectation(description: "Native menu dismissed")
        var stageLoaded = false
        let stage = SceneStudio(lines: [LyricsLine(time: 0, text: "La noche se ilumina")], editing: true,
                                startupTimeout: startup, onMenu: { if !$0 { dismissed.fulfill() } },
                                onReady: { stageLoaded = true; stageReady.fulfill() },
                                onFailure: {
                                    XCTFail("Stage failed")
                                    if !stageLoaded { stageReady.fulfill() }
                                })
            .environmentObject(player)
        #if os(macOS)
        let stageHost = NSHostingController(rootView: stage.windowPhase())
        window.contentView = stageHost.view
        stageHost.view.layoutSubtreeIfNeeded()
        #else
        let stageHost = UIHostingController(rootView: stage)
        window.rootViewController = stageHost
        stageHost.view.layoutIfNeeded()
        #endif
        await fulfillment(of: [stageReady], timeout: 80)
        guard stageLoaded else { return }
        let live = try XCTUnwrap(find(stageHost.view))
        let thumbnails = try await visibleThumbnails(in: live)
        XCTAssertEqual(thumbnails, 9)
        let restored = try await live.evaluateJavaScript("document.querySelector('.native-stage .scenes').dataset.variant")
        XCTAssertEqual(restored as? String, "spiral-galaxy")
        let height = try await live.evaluateJavaScript("document.querySelector('.scenes-menu').clientHeight")
        XCTAssertGreaterThan(height as? Int ?? 0, 150)
        let menuImage = try await live.takeSnapshot(configuration: nil)
        let menuCapture = XCTAttachment(image: menuImage)
        menuCapture.name = "Escenas\(SceneStudioContract.suffix)-menu"
        menuCapture.lifetime = .keepAlways
        add(menuCapture)
        for id in ["studio-tab-style", "popover-layout-center", "popover-layout-cinema"] {
            _ = try await live.evaluateJavaScript("document.querySelector('[data-testid=\(id)]').click()")
            let width = try await live.evaluateJavaScript("document.querySelector('.scenes-stack').clientWidth")
            XCTAssertGreaterThan(width as? Int ?? 0, 100)
        }
        #if os(macOS)
        _ = try await live.evaluateJavaScript("window.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true}))")
        #else
        _ = try await live.evaluateJavaScript("document.querySelector('.mobile-close').click()")
        #endif
        await fulfillment(of: [dismissed], timeout: 5)
    }
}
