import XCTest
import AppKit
@testable import Openfy

@MainActor final class ShortcutsMacTests: XCTestCase {
    private struct Contract: Decodable {
        struct Input: Decodable {
            let key: String
            let ctrl, shift, alt, meta, editable, control: Bool?
        }
        struct Example: Decodable { let name: String; let input: Input; let command: String? }
        struct Row: Decodable { let keys: String; let label: String }
        struct Section: Decodable { let cases: [Example]; let guide: [Row] }
        let mac: Section
    }

    func testContract() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "shortcuts-contract", withExtension: "json",
                                                           subdirectory: "fixtures"))
        let mac = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: file)).mac
        for example in mac.cases {
            let input = example.input
            var flags: NSEvent.ModifierFlags = []
            if input.ctrl == true { flags.insert(.control) }
            if input.alt == true { flags.insert(.option) }
            if input.meta == true { flags.insert(.command) }
            if input.shift == true { flags.insert(.shift) }
            XCTAssertEqual(ShortcutRouter.command(input.key, flags: flags, editable: input.editable ?? false,
                                                  control: input.control ?? false), example.command, example.name)
        }
        XCTAssertEqual(ShortcutRouter.guide.map(\.keys), mac.guide.map(\.keys))
        XCTAssertEqual(ShortcutRouter.guide.map(\.label), mac.guide.map(\.label))
        XCTAssertEqual(ShortcutRouter.command("ArrowRight", flags: [.numericPad, .function, .command]), "next")
    }

    func testPanelSizesAndBanner() {
        XCTAssertEqual(MiniLayout(pinned: false, artwork: false, banner: false).height, 96)
        XCTAssertEqual(MiniLayout(pinned: true, artwork: true, banner: false).height, 320)
        XCTAssertEqual(MiniLayout(pinned: true, artwork: true, banner: true).height, 380)
    }
}
