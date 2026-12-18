import XCTest
@testable import Openfy

final class PlaybackAppearancePreferencesTests: XCTestCase {
    func testPlaybackOptionValuesMatchStoredPreferenceContract() {
        XCTAssertEqual(PlaybackAppearanceView.queueOptions.map(\.value), ["end", "next"])
        XCTAssertEqual(PlaybackAppearanceView.bigPictureOptions.map(\.value), ["classic", "scenes"])
        XCTAssertEqual(Set(PlaybackAppearanceView.queueOptions.map(\.value)).count, 2)
        XCTAssertEqual(Set(PlaybackAppearanceView.bigPictureOptions.map(\.value)).count, 2)
    }
}
