import CryptoKit
import XCTest
@testable import Openfy

final class GitHubUpdatesTests: XCTestCase {
    private static let bytes = Data("fixture".utf8)

    private func sample(version: String = "0.20.0", build: String = "100",
                        url: URL? = nil, minimum: String = "17.0") -> IOSRelease {
        IOSRelease(version: version, buildVersion: build, bundleIdentifier: "app.openfy.ios",
                   size: Self.bytes.count,
                   sha256: SHA256.hash(data: Self.bytes).map { String(format: "%02x", $0) }.joined(),
                   minOSVersion: minimum,
                   downloadURL: url ?? IOSRelease.asset(IOSRelease.ipaName, tag: "v\(version)-build.\(build)"),
                   localizedDescription: "Cambios")
    }

    private func release(_ entry: IOSRelease, preview: Bool = false, broken: Bool = false) throws -> [String: Any] {
        let descriptor = try JSONEncoder().encode(entry)
        let assets: [[String: Any]] = [
            ["name": IOSRelease.ipaName, "size": entry.size, "state": "uploaded",
             "browser_download_url": entry.downloadURL.absoluteString,
             "digest": "sha256:" + (broken ? "wrong" : entry.sha256)],
            ["name": IOSRelease.manifestName, "size": descriptor.count, "state": "uploaded",
             "browser_download_url": IOSRelease.asset(IOSRelease.manifestName, tag: entry.tag).absoluteString]
        ]
        return ["tag_name": entry.tag, "draft": false, "prerelease": preview, "assets": assets]
    }

    func testVersionBuildAndInstallerHandoff() throws {
        let entry = sample()
        XCTAssertTrue(entry.valid)
        XCTAssertTrue(entry.newer(than: "0.9.0", build: "999"))
        XCTAssertTrue(entry.newer(than: entry.version, build: "99"))
        XCTAssertFalse(entry.newer(than: entry.version, build: "100"))
        XCTAssertFalse(entry.newer(than: "0.21.0", build: "1"))
        for installer in IOSRelease.Installer.allCases {
            let url = try XCTUnwrap(entry.installerURL(installer))
            let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            XCTAssertEqual(parts.scheme, installer.rawValue)
            XCTAssertEqual(parts.host, "install")
            XCTAssertEqual(parts.queryItems, [URLQueryItem(name: "url", value: entry.downloadURL.absoluteString)])
        }
    }

    func testRejectsOtherOriginsOrTamperedFiles() throws {
        for text in ["https://github.com.attacker.invalid/a.ipa", "http://github.com/a.ipa",
                     "https://github.com@attacker.invalid/a.ipa", "https://github.com:8080/a.ipa"] {
            let url = try XCTUnwrap(URL(string: text))
            XCTAssertFalse(GitHubUpdates.allowed(url))
            XCTAssertNil(sample(url: url).installerURL(.sideStore))
        }
        XCTAssertFalse(sample(build: "1/other").valid)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.bytes.write(to: file)
        XCTAssertNoThrow(try sample().verify(file))
        try Data("fixturX".utf8).write(to: file)
        XCTAssertThrowsError(try sample().verify(file))
        try Data().write(to: file)
        XCTAssertThrowsError(try sample().verify(file))
    }

    func testLatestSkipsOtherPlatformsPreviewsInvalidAndIncompatibleReleases() async throws {
        let expected = sample()
        let entries = [expected, sample(version: "0.21.0", minimum: "28.0"), sample(version: "0.22.0")]
        let index = try JSONSerialization.data(withJSONObject: [
            release(entries[0]), release(entries[1]), release(entries[2], broken: true),
            release(sample(version: "0.25.0"), preview: true),
            ["tag_name": "v0.26.0-build.300", "draft": false, "prerelease": false, "assets": []]
        ])
        let result = try await GitHubUpdates.latest(installed: .init(version: "0.19.5", build: 1, channel: .stable), os: .init(majorVersion: 17, minorVersion: 0, patchVersion: 0)) { url, _ in
            if url.host == "api.github.com" { return index }
            let match = try XCTUnwrap(entries.first { url == IOSRelease.asset(IOSRelease.manifestName, tag: $0.tag) })
            return try JSONEncoder().encode(match)
        }
        XCTAssertEqual(result, expected)
        let none = try await GitHubUpdates.latest { _, _ in Data("[]".utf8) }
        XCTAssertNil(none)
    }

    func testChannelSelection() async throws {
        let entry = sample(version: "1.0.0", build: "201")
        for (channel, version) in [(UpdateChannel.stable, "0.9.0"), (.stable, "0.19.5"),
                                   (.stable, "1.0.0"), (.beta, "1.0.0")] {
            for preview in [true, false] {
                let index = try JSONSerialization.data(withJSONObject: [release(entry, preview: preview)])
                let installed = UpdateChannel.Installed(version: version,
                                                       build: 200, channel: channel)
                let result = try await GitHubUpdates.latest(installed: installed) { url, _ in
                    if url.host == "api.github.com" { return index }
                    return try JSONEncoder().encode(entry)
                }
                XCTAssertEqual(result, preview && channel == .stable ? nil : entry)
            }
        }
    }

    func testGitHubRateLimitIsNotReportedAsUpToDate() throws {
        let response = try XCTUnwrap(HTTPURLResponse(url: IOSRelease.releases, statusCode: 429,
                                                     httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(try GitHubUpdates.validate(response)) { error in
            guard case UpdateFailure.throttled = error else { return XCTFail("Unexpected error") }
        }
    }
}
