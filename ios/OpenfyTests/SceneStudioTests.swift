import SwiftUI
import WebKit
import XCTest
@testable import Openfy

final class SceneStudioTests: XCTestCase {
    func testContractAndBundledCatalogue() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "scenes-studio-contract", withExtension: "json", subdirectory: "fixtures"))
        let contract = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let native = try XCTUnwrap(contract["native"] as? [String: Any])
        let mobile = try XCTUnwrap(native["mobile"] as? [String: Any])
        XCTAssertEqual(native["clockHz"] as? Int, SceneStudioContract.clockHz)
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

    @MainActor
    func testLocalStudioOpensAndPersistsAnEdit() async throws {
        let defaults = UserDefaults.standard
        let key = SceneStudioContract.preferences
        let old = defaults.string(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(old, forKey: key) }
        let ready = expectation(description: "Local scene studio")
        let loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
        let player = PlaybackController(loader: loader)
        let view = SceneStudio(settings: true, onReady: { ready.fulfill() }, onFailure: { XCTFail("Studio failed") })
            .environmentObject(player)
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
        await fulfillment(of: [ready], timeout: 20)
        func find(_ view: UIView) -> WKWebView? {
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
        try await Task.sleep(for: .milliseconds(650))
        let selection = try await web.evaluateJavaScript("document.querySelector('.scenes').dataset.variant")
        XCTAssertEqual(selection as? String, "spiral-galaxy")
        XCTAssertTrue(defaults.string(forKey: key)?.contains("spiral-galaxy") == true)
        let image = try await web.takeSnapshot(configuration: nil)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Escenas-iOS"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
