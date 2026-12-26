import XCTest
@testable import Openfy

final class AudioOutputTests: XCTestCase {
    func testOnlyLossOfTheActiveDeviceInterruptsPlayback() {
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: nil, alive: 0))
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: 5, alive: nil))
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: 5, alive: 1))
        XCTAssertTrue(AudioOutputCoordinator.lostOutput(previous: 5, alive: 0))
    }
}
