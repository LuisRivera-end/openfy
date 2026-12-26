import XCTest
import CryptoKit
@testable import Openfy

final class MacUpdatesTests: XCTestCase {
    private let installed = UpdateChannel.Installed(version: "1.0.0", build: 1, channel: .beta)
    private let os = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
    private let bytes = Data("synthetic".utf8)

    private func release(channel: UpdateChannel = .beta, bundle: String = "app.openfy.macos",
                         minimum: String = "14.0", hash: String? = nil) -> MacRelease {
        MacRelease(version: "1.0.0", buildVersion: "2", bundleIdentifier: bundle, channel: channel,
                   minOSVersion: minimum, size: bytes.count, sha256: hash ?? MacFeed.hex(SHA256.hash(data: bytes)),
                   downloadURL: IOSRelease.asset(MacRelease.image, tag: "v1.0.0-build.2"))
    }

    func testVersionOriginIdentityAndHash() throws {
        XCTAssertTrue(release().valid(for: installed, os: os))
        for invalid in [release(channel: .stable), release(bundle: "app.openfy.ios"), release(minimum: "14.0.1"),
                        release(minimum: "14..0"), release(hash: "bad")] {
            XCTAssertFalse(invalid.valid(for: installed, os: os))
        }
        for url in ["http://github.com/a", "https://github.com.evil.org/a", "https://a@github.com/a",
                    "https://github.com:8443/a", "https://api.github.com/a", "https://example.com/"] {
            XCTAssertFalse(MacFeed.allowed(try XCTUnwrap(URL(string: url))))
        }
        XCTAssertTrue(MacFeed.allowed(release().downloadURL))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.write(to: file)
        try release().verify(file)
        try Data(repeating: 0, count: bytes.count).write(to: file)
        XCTAssertThrowsError(try release().verify(file))
        try Data().write(to: file)
        XCTAssertThrowsError(try release().verify(file))
    }

    func testOnlyMacPrereleases() async throws {
        let entry = release()
        let manifest = try JSONEncoder().encode(entry)
        func asset(_ name: String, _ size: Int) -> [String: Any] {
            ["state": "uploaded", "name": name, "size": size,
             "browser_download_url": IOSRelease.asset(name, tag: entry.tag).absoluteString]
        }
        for (draft, beta, mac) in [(false,true,true), (true,true,true), (false,false,true), (false,true,false)] {
            let assets = [asset(mac ? MacRelease.image : "Openfy-ios.ipa", bytes.count), asset(MacRelease.manifest, manifest.count)]
            let record: [String: Any] = ["tag_name": entry.tag, "draft": draft, "prerelease": beta, "assets": assets]
            let data = try JSONSerialization.data(withJSONObject: [record])
            let actual = try await MacFeed.latest(installed: installed, os: os) { url, _ in
                if url.host == "api.github.com" { return data }
                XCTAssertEqual(url, IOSRelease.asset(MacRelease.manifest, tag: entry.tag))
                return manifest
            }
            XCTAssertEqual(actual, !draft && beta && mac ? entry : nil)
        }
    }

    func testResumeOnlyAppendsTheRequestedRange() throws {
        XCTAssertEqual(try MacFeed.expectedBytes(status: 206, range: "bytes 4-7/9", offset: 4, end: 7, size: 9), 4)
        XCTAssertEqual(try MacFeed.expectedBytes(status: 200, range: nil, offset: 4, end: 7, size: 9), 9)
        for range in ["bytes 0-3/9", "bytes 4-7/10", "bytes 4-8/9", ""] {
            XCTAssertThrowsError(try MacFeed.expectedBytes(status: 206, range: range, offset: 4, end: 7, size: 9))
        }
        XCTAssertThrowsError(try MacFeed.expectedBytes(status: 416, range: nil, offset: 4, end: 7, size: 9))
    }

    @MainActor func testDailyCheckAndFailureBackoff() {
        let now = Date()
        XCTAssertEqual(MacUpdates.delay(now: now, checked: now, attempted: nil), 86400)
        XCTAssertEqual(MacUpdates.delay(now: now, checked: nil, attempted: now), 3600)
        XCTAssertEqual(MacUpdates.delay(now: now, checked: now.addingTimeInterval(-86400), attempted: nil), 0)
    }
}
