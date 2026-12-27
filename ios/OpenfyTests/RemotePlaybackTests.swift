import MediaPlayer
import XCTest
@testable import Openfy

final class RemotePlaybackTests: XCTestCase {
    func testSystemModesRoundTripWithoutDowngradingSmartShuffle() {
        for mode in [RepeatMode.off, .all, .one] {
            XCTAssertEqual(RepeatMode(remoteType: mode.remoteType), mode)
        }
        XCTAssertEqual(RepeatMode.one.remoteType, .one)
        XCTAssertEqual(RepeatMode.all.remoteType, .all)
        XCTAssertEqual(ShuffleMode.off.applying(.items), .shuffle)
        XCTAssertEqual(ShuffleMode.smart.remoteType, .items)
        XCTAssertEqual(ShuffleMode.smart.applying(.items), .smart)
        XCTAssertEqual(ShuffleMode.smart.applying(.off), .off)
    }

    @MainActor
    func testRemoteFavoriteSavesNewSongAndHonorsRepeatedFeedback() throws {
        let library = LibraryRepository(database: try LibraryDatabase.inMemory(),
                                        filesRoot: FileManager.default.temporaryDirectory)
        let track = Track(videoId: "abcdefghijk", title: "Horizonte", artists: ["Openfy"],
                          album: nil, artwork: nil, duration: 120)
        try library.setRemoteFavorite(true, for: track)
        try library.setRemoteFavorite(true, for: track)
        XCTAssertEqual(library.favoriteIds, [track.songId])
        try library.setRemoteFavorite(false, for: track)
        try library.setRemoteFavorite(false, for: track)
        XCTAssertTrue(library.favoriteIds.isEmpty)
        XCTAssertEqual(library.song(id: track.songId)?.saved, true)
    }
}
