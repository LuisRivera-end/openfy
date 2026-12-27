import XCTest
import WebKit
import SwiftUI
@testable import Openfy

final class SocialTests: XCTestCase {
    func testInvitationsCatalogAndNearbyWire() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "social-contract", withExtension: "json", subdirectory: "fixtures"))
        let data = try Data(contentsOf: url)
        let contract = try XCTUnwrap(try SocialWire.object(data) as? [String: Any])
        let qr = try XCTUnwrap(contract["invite"] as? String)
        XCTAssertTrue(SocialWire.invitation(qr))
        for bad in try XCTUnwrap(contract["reject"] as? [String]) { XCTAssertFalse(SocialWire.invitation(bad)) }
        let ble = try XCTUnwrap(contract["bluetooth"] as? [String: Any])
        XCTAssertEqual(ble["service"] as? String, SocialWire.service)
        XCTAssertEqual(ble["value"] as? String, SocialWire.characteristic)
        XCTAssertEqual(SocialWire.token(String(qr.dropFirst(SocialWire.prefix.count)))?.count, ble["bytes"] as? Int)
        XCTAssertTrue(SocialWire.oauthURL(try XCTUnwrap(URL(string: "https://accounts.google.com/o/oauth2/v2/auth?state=test"))))
        XCTAssertFalse(SocialWire.oauthURL(try XCTUnwrap(URL(string: "https://accounts.google.com.example.org/o/oauth2/v2/auth?state=test"))))
        let contents = try SocialWire.catalog(data)
        let lists = try XCTUnwrap(contents["playlists"] as? [[String: Any]])
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?["trackIds"] as? [String], contract["expectedTrackIds"] as? [String])
        let local = Track(videoId: "cat11111111", title: "PERSONAL", artists: [], album: nil, artwork: nil,
                          duration: 8, source: "local", localPath: "PERSONAL")
        XCTAssertNil(SocialWire.song(local))
    }

    @MainActor
    func testBundledFriendsUsesLocalPageAndProtectedStorage() async throws {
        executionTimeAllowance = 120
        let index = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social"))
        let suite = "openfy.social.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = LibraryRepository(database: try LibraryDatabase.inMemory(), filesRoot: FileManager.default.temporaryDirectory,
                                        defaults: defaults)
        let loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(defaults: defaults))
        defer { playback.close() }
        let session = SocialSession()
        session.startupTimeout = .seconds(75)
        session.bind(library, playback, .classicDark, active: true)
        session.open()
        let web = try XCTUnwrap(session.web)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previous = scene?.keyWindow
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 720))
        window.rootViewController = UIHostingController(rootView: SocialPanel(session: session))
        window.makeKeyAndVisible()
        defer { session.presented = false; window.isHidden = true; previous?.makeKeyAndVisible(); web.stopLoading() }
        var ready = false
        for _ in 0..<625 {
            try await Task.sleep(for: .milliseconds(120))
            if session.loaded, (try? await web.evaluateJavaScript("!!document.querySelector('.of-welcome')")) as? Bool == true {
                ready = true; break
            }
        }
        XCTAssertTrue(ready)
        guard ready else { return }
        let supported: Bool = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("""
                const key = await crypto.subtle.generateKey({name:'AES-GCM', length:256}, false, ['encrypt','decrypt']);
                return !key.extractable && !!window.indexedDB && !!document.querySelector('.of-social');
                """, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value as? Bool == true)
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
        }
        XCTAssertTrue(supported)
        XCTAssertEqual(web.url?.resolvingSymlinksInPath(), index.resolvingSymlinksInPath())
        let capture = XCTAttachment(image: try await web.takeSnapshot(configuration: nil))
        capture.name = "Amigos-iOS"
        capture.lifetime = .keepAlways
        add(capture)
        _ = try await web.evaluateJavaScript("document.querySelector('[aria-label=\"Cerrar Amigos\"]').click(); true")
        for _ in 0..<30 where session.presented { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(session.presented)
    }
}
