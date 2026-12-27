import AppKit
import XCTest
@testable import Openfy

final class AudioOutputTests: XCTestCase {
    @MainActor
    func testSleepPausesOnceAndWakeDoesNotAutoplay() {
        let center = NotificationCenter()
        let route = AudioOutputCoordinator(workspaceNotifications: center)
        var events: [AudioRouteEvent] = []
        route.onEvent = { events.append($0) }
        route.activate()
        route.activate()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        center.post(name: NSWorkspace.didWakeNotification, object: nil)
        route.deactivate()
        center.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(events, [.interruptionBegan, .interruptionEnded(shouldResume: false)])
    }

    func testOnlyLossOfTheActiveDeviceInterruptsPlayback() {
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: nil, alive: 0))
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: 5, alive: nil))
        XCTAssertFalse(AudioOutputCoordinator.lostOutput(previous: 5, alive: 1))
        XCTAssertTrue(AudioOutputCoordinator.lostOutput(previous: 5, alive: 0))
    }
}
