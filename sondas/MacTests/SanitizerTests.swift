import XCTest

final class SanitizerTests: XCTestCase {
    private var mode: String { ProcessInfo.processInfo.environment["SONDA_BAD"] ?? "" }

    func testClean() { XCTAssertEqual(1 + 1, 2) }

    func testDeliberate() throws {
        switch mode {
        case "race": probe_race()
        case "heap": probe_heap()
        case "ub": _ = probe_ub(1)
        default: throw XCTSkip("no deliberate defect requested")
        }
    }
}
