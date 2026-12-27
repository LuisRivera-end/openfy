import XCTest
import WebKit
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
        let index = try XCTUnwrap(Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "social"))
        let config = WKWebViewConfiguration()
        let stub = "window.OpenfySocial = { postMessage: raw => { if(JSON.parse(raw).action === 'ready') window.socialReady = true } }"
        config.userContentController.addUserScript(WKUserScript(source: stub, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 375, height: 720), configuration: config)
        let window = UIWindow(frame: web.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(web)
        window.isHidden = false
        defer { window.isHidden = true; web.stopLoading() }
        web.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        var ready = false
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(120))
            if (try? await web.evaluateJavaScript("window.socialReady === true")) as? Bool == true { ready = true; break }
        }
        XCTAssertTrue(ready)
        guard ready else { return }
        _ = try await web.evaluateJavaScript("window.openfyReceiveSocial({v:1,action:'visibility',visible:true,foreground:true}); true")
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
        XCTAssertEqual(web.url?.standardizedFileURL, index.standardizedFileURL)
    }
}
