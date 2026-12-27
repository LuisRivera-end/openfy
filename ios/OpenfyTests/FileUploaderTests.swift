#if os(iOS)
import Foundation
import XCTest
@testable import Openfy

final class FileUploaderTests: XCTestCase {
    func testBatteryThresholdAndCurrentItemException() {
        XCTAssertFalse(FileUploader.allowed(level: 0.19, charging: false, current: false))
        XCTAssertTrue(FileUploader.allowed(level: 0.20, charging: false, current: false))
        XCTAssertTrue(FileUploader.allowed(level: 0.01, charging: true, current: false))
        XCTAssertTrue(FileUploader.allowed(level: 0.01, charging: false, current: true))
        XCTAssertTrue(FileUploader.allowed(level: -1, charging: false, current: false))
    }

    func testBoundedReadsRestartAtServerOffsetAndRejectReplacedFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("test.m4a")
        let chunk = LinkLimits.chunk
        let bytes = Data(repeating: 1, count: chunk) + Data([2, 3])
        try bytes.write(to: url)
        let hash = String(repeating: "b", count: 64)
        let song = Track(videoId: "", title: "Local", artists: [], album: nil, artwork: nil, duration: 12,
                         songId: "portable:" + hash, source: "local")
        let file = PhoneFile(hash: hash, url: url, size: Int64(bytes.count), track: song, part: .localFiles)
        XCTAssertEqual(try file.chunk(at: 0).count, chunk)
        XCTAssertEqual(try file.chunk(at: Int64(chunk)), Data([2, 3]))
        XCTAssertThrowsError(try file.chunk(at: .max))
        XCTAssertThrowsError(try file.chunk(at: -1))
        try FileManager.default.moveItem(at: url, to: dir.appendingPathComponent("original"))
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: dir.appendingPathComponent("original"))
        XCTAssertThrowsError(try file.chunk(at: 0))
    }

    func testRangeBoundariesAndNoCredentialsInURL() throws {
        XCTAssertEqual(try PhoneFileHTTP.range(9, 1, total: 10), "bytes 9-9/10")
        XCTAssertThrowsError(try PhoneFileHTTP.range(.max, 1, total: .max))
        XCTAssertThrowsError(try PhoneFileHTTP.range(0, 1_048_577, total: 2_000_000))
        XCTAssertThrowsError(try PhoneFileHTTP.range(1, 2, total: 2))
        let link = SyncLink(serviceId: "mac", kind: .mac, pin: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
                            host: "10.0.0.2", port: 37421, name: "Mac", deviceId: UUID().uuidString,
                            token: String(repeating: "x", count: 43))
        let hash = String(repeating: "a", count: 64)
        let request = try PhoneFileHTTP.request(link, hash: hash, method: "HEAD")
        XCTAssertEqual(request.url?.absoluteString, "https://10.0.0.2:37421/api/link/v1/files/" + hash)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + link.token)
        XCTAssertThrowsError(try PhoneFileHTTP.request(link, hash: "../private", method: "GET"))
    }
}
#endif
