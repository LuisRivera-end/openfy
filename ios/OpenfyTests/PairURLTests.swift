#if os(iOS)
import Foundation
import XCTest
@testable import Openfy

final class PairURLTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 12345)
    private func uri(_ changes: [String: Any] = [:]) throws -> URL {
        var payload: [String: Any] = [
            "v": 1, "id": UUID().uuidString, "name": "Mac", "ips": ["192.168.1.3"], "port": 37421,
            "pin": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=", "code": "ABCD2345", "expiresAtMs": 12346000
        ]
        payload.merge(changes) { _, new in new }
        let encoded = try JSONSerialization.data(withJSONObject: payload).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return try XCTUnwrap(URL(string: "openfy://pair?d=" + encoded))
    }

    func testRequiresPrivateAddressesAndFreshCode() throws {
        let link = try XCTUnwrap(PairURL.parse(try uri(), now: now))
        XCTAssertEqual(link.kind, .mac)
        XCTAssertEqual(link.payload.code, "ABCD2345")
        XCTAssertEqual(link.expiresAt, now.addingTimeInterval(1))
        XCTAssertNil(PairURL.parse(try uri(["expiresAtMs": 12345000]), now: now))
        for ip in ["172.15.0.1", "172.32.0.1", "127.0.0.1", "10.00.1.2", "169.254.1.1", "8.8.8.8", "::1"] {
            XCTAssertNil(PairURL.parse(try uri(["ips": ["10.0.0.2", ip]]), now: now))
        }
        for ip in ["172.16.0.1", "172.31.0.1", "10.255.0.1", "192.168.1.1"] {
            XCTAssertTrue(PairURL.isPrivate(ip))
        }
    }

    func testNoOtherRouteDuplicateParameterOversizeOrInvalidNumbers() throws {
        let text = try uri().absoluteString
        for bad in [text + "&d=x", text + "#x", text.replacingOccurrences(of: "pair?", with: "pair/other?"),
                    text.replacingOccurrences(of: "openfy:", with: "https:"), text + String(repeating: "A", count: 16384)] {
            XCTAssertNil(PairURL.scan(bad, now: now))
        }
        for changes: [String: Any] in [["port": UInt64.max], ["port": 1.5], ["v": true], ["v": 2],
                                      ["pin": "short"], ["name": String(repeating: "a", count: 101)]] {
            XCTAssertNil(PairURL.parse(try uri(changes), now: now))
        }
    }
}
#endif
