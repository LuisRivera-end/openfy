import XCTest
@testable import Openfy

final class UpdateChannelContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Case: Decodable {
            let name: String
            let installed: UpdateChannel.Installed
            let candidate: UpdateChannel.Candidate
            let offered: Bool
        }
        let cases: [Case]
    }

    func testSharedCases() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "update-channel-contract", withExtension: "json", subdirectory: "fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty)
        for item in fixture.cases {
            XCTAssertEqual(UpdateChannel.offers(installed: item.installed, candidate: item.candidate), item.offered, item.name)
        }
    }
}
