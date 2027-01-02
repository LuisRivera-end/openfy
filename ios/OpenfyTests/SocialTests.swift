import XCTest
@testable import Openfy

final class SocialTests: XCTestCase {
    @MainActor
    func testInstallationKeyIsStableAndRefusesCorruptData() throws {
        let vault = LinkTestTokens()
        let first = try SocialInstallationKey.open(vault)
        XCTAssertEqual(Data(base64Encoded: first.key)?.count, 32)
        XCTAssertTrue(first.created)
        let second = try SocialInstallationKey.open(vault)
        XCTAssertTrue(second.key == first.key)
        XCTAssertFalse(second.created)
        try vault.save("invalid")
        XCTAssertThrowsError(try SocialInstallationKey.open(vault))
        XCTAssertEqual(try vault.load(), "invalid")
    }

    func testInvitationsCatalogAndNearbyWire() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "social-contract", withExtension: "json", subdirectory: "fixtures"))
        let data = try Data(contentsOf: url)
        let contract = try XCTUnwrap(try SocialWire.object(data) as? [String: Any])
        let qr = try XCTUnwrap(contract["invite"] as? String)
        XCTAssertTrue(SocialWire.invitation(qr))
        let sharing = try XCTUnwrap(contract["sharing"] as? [String: Any])
        let origin = try XCTUnwrap(sharing["origin"] as? String)
        for item in try XCTUnwrap(sharing["examples"] as? [[String: String]]) {
            let reference = try XCTUnwrap(item["reference"])
            let native = try XCTUnwrap(item["native"])
            XCTAssertTrue(SocialWire.socialLink(native))
            XCTAssertEqual(reference, native.replacingOccurrences(of: "openfy-social://", with: "openfy-").replacingOccurrences(of: "/", with: ":v1:"))
            XCTAssertFalse(SocialWire.socialLink(origin + "/open#" + reference))
        }
        for link in try XCTUnwrap(contract["links"] as? [String]) { XCTAssertTrue(SocialWire.socialLink(link)) }
        for link in try XCTUnwrap(contract["invalidLinks"] as? [String]) { XCTAssertFalse(SocialWire.socialLink(link)) }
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
        let cache = try XCTUnwrap(contract["playlistCache"] as? [String: Any])
        let order = try XCTUnwrap(cache["order"] as? [String])
        XCTAssertEqual(lists.first?["trackIds"] as? [String], order.map { "youtube:" + $0 })
        XCTAssertEqual(cache["accessCheckMs"] as? Int, 0)
        let panel = try XCTUnwrap(contract["friendsPanel"] as? [String: Any])
        XCTAssertEqual(panel["styles"] as? [String], ThemeStyle.allCases.map { $0.rawValue })
        XCTAssertEqual(panel["profilePalette"] as? Bool, true)
        let contrast = try XCTUnwrap(panel["contrast"] as? [String: Any])
        XCTAssertEqual(contrast["text"] as? Double, 4.5)
        XCTAssertEqual(contrast["boundary"] as? Int, 3)
        XCTAssertEqual(contrast["lightInk"] as? String, "#000000")
        XCTAssertEqual(contrast["darkInk"] as? String, "#FFFFFF")
        XCTAssertEqual(panel["keepsPage"] as? Bool, true)
        XCTAssertEqual(panel["width"] as? Int, SocialWire.drawerWidth)
        let anthem = try XCTUnwrap(contract["profileSong"] as? [String: Any])
        XCTAssertEqual(anthem["autoplay"] as? Bool, false)
        XCTAssertEqual(anthem["resumeOnRelease"] as? Bool, true)
        XCTAssertEqual(anthem["progressMs"] as? Int, SocialWire.progressMs)
        XCTAssertEqual(anthem["clipSeconds"] as? Int, SocialWire.clipSeconds)
        let maxCue = try XCTUnwrap(anthem["maxCue"] as? Int)
        XCTAssertTrue(SocialWire.validCue(maxCue))
        XCTAssertFalse(SocialWire.validCue(maxCue + 1))
        XCTAssertFalse(SocialWire.validCue(-1))
        XCTAssertTrue(SocialWire.cover(try XCTUnwrap(anthem["cover"] as? String)))
        XCTAssertFalse(SocialWire.cover(try XCTUnwrap(anthem["blocked"] as? String)))
        let candidate = Track(videoId: try XCTUnwrap(anthem["videoId"] as? String), title: "Río",
                              artists: ["Eva"], album: nil, artwork: anthem["cover"] as? String, duration: 194, source: "youtube")
        XCTAssertEqual(SocialWire.song(candidate)?.videoId, "cat11111111")
        let events = try XCTUnwrap(contract["events"] as? [String: Any])
        XCTAssertEqual(events["protocol"] as? Int, 1)
        XCTAssertEqual(events["maxTrackMs"] as? Int, 3600000)
        let local = Track(videoId: "cat11111111", title: "PERSONAL", artists: [], album: nil, artwork: nil,
                          duration: 8, source: "local", localPath: "PERSONAL")
        XCTAssertNil(SocialWire.song(local))
    }
}
