import XCTest
@testable import Openfy

final class MacImportTests: XCTestCase {
    func testRegularFilesOnlyAndChunkCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let data = Data(repeating: 17, count: 1_048_577)
        for ext in ["MP3", "m4a", "aac", "flac"] {
            let file = root.appendingPathComponent("input." + ext)
            try data.write(to: file)
            let copy = try MacAudioImport.stage(file, in: root)
            XCTAssertEqual(try Data(contentsOf: copy), data)
            XCTAssertEqual(file.lastPathComponent, copy.lastPathComponent)
        }
        let folder = root.appendingPathComponent("folder.mp3")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        XCTAssertThrowsError(try MacAudioImport.stage(folder, in: root))
        let link = root.appendingPathComponent("link.mp3")
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("input.MP3"))
        XCTAssertThrowsError(try MacAudioImport.stage(link, in: root))
        let other = root.appendingPathComponent("input.wav")
        try data.write(to: other)
        XCTAssertThrowsError(try MacAudioImport.stage(other, in: root))
    }

    func testLogsDiscardUntrustedText() {
        XCTAssertEqual(DiagnosticsLog.safeEvent("query=Private song Bearer secret https://x.y/?token=q body={} code=403"), "code=403")
        let history = DiagnosticsLog.safeHistory("2026-12-26T10:00:00Z W/Catalog: token=abc code=403\nPrivate song")
        XCTAssertEqual(history, "2026-12-26T10:00:00Z W/Catalog: code=403")
        XCTAssertEqual(DiagnosticsLog.safeEvent("Title\nsecret"), "event")
    }
}
