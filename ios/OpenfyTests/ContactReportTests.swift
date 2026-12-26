import XCTest
@testable import Openfy

final class ContactReportTests: XCTestCase {
    private struct Contract: Decodable {
        struct Subject: Decodable { let kind, area, platform, version, build, result: String }
        struct Redact: Decodable { let name, input, output: String }
        struct Message: Decodable { let fields: [[String]]; let result: String }
        struct Errors: Decodable { let input: String; let result: [String] }
        struct Tail: Decodable { let input: String; let limit: Int; let result: String }
        struct Report: Decodable { let subject, message: String; let technical, logs: [[String]]; let result: String }
        struct Mailto: Decodable {
            let name, subject, message: String
            let technical: [[String]]
            let errors: [String]
            let url: String
            let truncated: Bool
        }
        let address: String
        let maxMailto, maxLogChars: Int
        let platforms, areas, frequencies: [String]
        let subject: [Subject]
        let redact: [Redact]
        let message: [Message]
        let errors: [Errors]
        let tail: [Tail]
        let report: [Report]
        let mailto: [Mailto]
    }

    private func lines(_ values: [[String]]) -> [ContactLine] { values.map { (label: $0[0], value: $0[1]) } }

    func testMatchesSharedContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "contact-report-contract", withExtension: "json", subdirectory: "fixtures"))
        let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: url))
        XCTAssertEqual(ContactReport.address, contract.address)
        XCTAssertEqual(ContactReport.maxMailto, contract.maxMailto)
        XCTAssertEqual(ContactReport.maxLogChars, contract.maxLogChars)
        XCTAssertEqual(ContactReport.platforms, contract.platforms)
        XCTAssertTrue(ContactReport.platforms.contains("macOS"))
        XCTAssertEqual(ContactReport.areas.map(\.id), contract.areas)
        XCTAssertEqual(ContactReport.frequencies, contract.frequencies)
        for item in contract.subject {
            XCTAssertEqual(ContactReport.subject(bug: item.kind == "bug", area: item.area, platform: item.platform,
                                                 version: item.version, build: item.build), item.result)
        }
        for item in contract.redact {
            XCTAssertEqual(ContactReport.redact(item.input), item.output, item.name)
            XCTAssertEqual(ContactReport.redact(item.output), item.output, item.name)
        }
        for item in contract.message { XCTAssertEqual(ContactReport.message(lines(item.fields)), item.result) }
        for item in contract.errors { XCTAssertEqual(ContactReport.recentErrors(item.input), item.result) }
        for item in contract.tail { XCTAssertEqual(ContactReport.tail(item.input, limit: item.limit), item.result) }
        for item in contract.report {
            XCTAssertEqual(ContactReport.report(subject: item.subject, message: item.message, technical: lines(item.technical),
                                                logs: lines(item.logs)), item.result)
        }
        for item in contract.mailto {
            let draft = ContactReport.mailto(subject: item.subject, message: item.message, technical: lines(item.technical), errors: item.errors)
            XCTAssertEqual(draft.url, item.url, item.name)
            XCTAssertEqual(draft.truncated, item.truncated, item.name)
            XCTAssertNotNil(URL(string: draft.url), item.name)
        }
    }

    func testEveryAreaAndFrequencyIsTranslated() {
        for language in ["es", "en"] {
            let locale = Locale(identifier: language)
            for key in ContactReport.areas.map({ "contact.areas.\($0.id)" }) + ContactReport.frequencies.map({ "contact.frequencies.\($0)" }) {
                XCTAssertNotEqual(AppearancePreferences.localized(key, locale: locale), key)
            }
        }
    }
}
