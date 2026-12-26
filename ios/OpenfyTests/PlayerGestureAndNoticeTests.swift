import XCTest
@testable import Openfy

final class PlayerGestureAndNoticeTests: XCTestCase {
    private func move(_ x: CGFloat, _ y: CGFloat) -> CGSize { CGSize(width: x, height: y) }

    func testAxisLocksAfterTheSlop() {
        XCTAssertNil(PlayerGesture.axis(for: move(6, 9), allowsSkip: true))
        XCTAssertEqual(PlayerGesture.axis(for: move(-20, 8), allowsSkip: true), .horizontal)
        XCTAssertEqual(PlayerGesture.axis(for: move(8, 20), allowsSkip: true), .vertical)
        XCTAssertNil(PlayerGesture.axis(for: move(20, 8), allowsSkip: false))
    }

    func testDismissNeedsTheThresholdOrAFastFlick() {
        XCTAssertFalse(PlayerGesture.dismisses(59, predicted: 80))
        XCTAssertTrue(PlayerGesture.dismisses(60, predicted: 60))
        XCTAssertTrue(PlayerGesture.dismisses(30, predicted: 300))
        XCTAssertFalse(PlayerGesture.dismisses(10, predicted: 300))
        XCTAssertFalse(PlayerGesture.dismisses(-90, predicted: -400))
        XCTAssertEqual(PlayerGesture.dismissOffset(120), 120)
        XCTAssertEqual(PlayerGesture.dismissOffset(-40), -6, accuracy: 0.001)
        XCTAssertEqual(PlayerGesture.dismissOffset(-400), -14)
    }

    func testSkipDirectionThresholdAndDamping() {
        XCTAssertNil(PlayerGesture.skip(for: -71, hasNext: true))
        XCTAssertEqual(PlayerGesture.skip(for: -72, hasNext: true), .next)
        XCTAssertNil(PlayerGesture.skip(for: -200, hasNext: false))
        XCTAssertEqual(PlayerGesture.skip(for: 72, hasNext: false), .previous)
        XCTAssertEqual(PlayerGesture.skipOffset(50, hasNext: true), 50)
        XCTAssertEqual(PlayerGesture.skipOffset(-172, hasNext: true), -107, accuracy: 0.001)
        XCTAssertEqual(PlayerGesture.skipOffset(-172, hasNext: false), -14)
    }

    func testMiniPlayerOpensOnlyWithAnUpwardSwipe() {
        XCTAssertTrue(PlayerGesture.opens(move(20, -60)))
        XCTAssertFalse(PlayerGesture.opens(move(20, -59)))
        XCTAssertFalse(PlayerGesture.opens(move(-90, -70)))
        XCTAssertFalse(PlayerGesture.opens(move(0, 90)))
        XCTAssertEqual(PlayerGesture.openOffset(move(0, 40)), 0)
        XCTAssertEqual(PlayerGesture.openOffset(move(0, -20)), -20)
        XCTAssertEqual(PlayerGesture.openOffset(move(0, -400)), -48)
    }

    func testNoticeTextDependsOnTheActionAndCount() throws {
        XCTAssertNil(OpenfyNotice.enqueued(count: 0, next: true))
        let spanish = Locale(identifier: "es-MX"), english = Locale(identifier: "en-US")
        let cases: [(OpenfyNotice?, String, String)] = [
            (OpenfyNotice.enqueued(count: 1, next: true), "Sonará a continuación", "Playing next"),
            (OpenfyNotice.enqueued(count: 1, next: false), "Añadida a la cola", "Added to queue"),
            (OpenfyNotice.enqueued(count: 3, next: true), "3 canciones sonarán a continuación", "3 songs playing next"),
            (OpenfyNotice.enqueued(count: 3, next: false), "3 canciones añadidas a la cola", "3 songs added to queue"),
            (.removedFromPlaylist, "Quitada de esta playlist", "Removed from this playlist"),
            (.addedToPlaylist("Gym 100%"), "Añadida a Gym 100%", "Added to Gym 100%"),
            (.imported(1), "Se añadió 1 archivo a tu biblioteca", "1 file added to your library"),
            (.imported(3), "Se añadieron 3 archivos a tu biblioteca", "3 files added to your library"),
        ]
        for (notice, es, en) in cases {
            let notice = try XCTUnwrap(notice)
            XCTAssertEqual(notice.text(locale: spanish), es)
            XCTAssertEqual(notice.text(locale: english), en)
        }
    }

    func testUnfinishedDownloadsAreCancelledNotDeleted() {
        for state in [DownloadState.queued, .downloading, .paused, .verifying, .error] {
            XCTAssertEqual(DownloadRemoval.title(for: state), "Cancelar descarga")
        }
        XCTAssertEqual(DownloadRemoval.title(for: .ready), "Eliminar descarga")
    }

    // MARK: - Filter pickers, same rule as shared/utils/library-filters.ts

    private func song(_ id: String, artist: String, album: String?, genres: [String] = []) -> SongRecord {
        let list = genres.map { "\"\($0)\"" }.joined(separator: ",")
        return SongRecord(id: id, title: id, artist: artist, album: album, metadata: "{\"genres\":[\(list)]}")
    }

    func testFilterOptionsAreTheDistinctFullValues() {
        let songs = [
            song("1", artist: "Zoé", album: "Reptilectric", genres: ["Rock"]),
            song("2", artist: "Ángela Aguilar, Zoé", album: "Bolero", genres: ["Pop", "Rock"]),
            song("3", artist: "Zoé", album: nil),
            song("4", artist: "Beta", album: " "),
        ]
        let options = SongFilterOptions(
            songs: songs.map(SongFilterOptions.Song.init(record:)), locale: Locale(identifier: "es-MX")
        )
        XCTAssertEqual(options.artists, ["Ángela Aguilar, Zoé", "Beta", "Zoé"])
        XCTAssertEqual(options.albums, ["Bolero", "Reptilectric"])
        XCTAssertEqual(options.genres, ["Pop", "Rock", "Sin género"])
    }

    func testFiltersMatchTheWholeNormalizedValue() {
        let songs = [
            song("1", artist: "Zoé", album: "Azul", genres: ["Rock"]),
            song("2", artist: "Zoé, Beta", album: "Azul claro", genres: ["Indie Rock"]),
            song("3", artist: "Beta", album: nil),
        ]
        func ids(_ change: (inout LibraryFilters) -> Void) -> [String] {
            var filters = LibraryFilters.default
            change(&filters)
            return LibraryQuery.filterAndSort(songs: songs, filters: filters).map(\.id)
        }
        XCTAssertEqual(ids { $0.artist = " ZOE " }, ["1"])
        XCTAssertEqual(ids { $0.album = "azul" }, ["1"])
        XCTAssertEqual(ids { $0.genre = "rock" }, ["1"])
        XCTAssertEqual(ids { $0.genre = "Sin género" }, ["3"])

        var state = CollectionFilterState()
        state.artist = "zoe"
        XCTAssertEqual(CollectionFilterEngine.apply(records: songs, state: state, downloads: [:]).map(\.id), ["1"])
        XCTAssertEqual(LibraryQuery.filterAndSort(songs: songs, searchQuery: "zoe").map(\.id), ["1", "2"])
    }

    func testPickerKeepsASavedValueThatIsNoLongerInTheCollection() {
        let values = ["Beta", "Zoé"]
        XCTAssertEqual(SongFilterOptions.visible(values, selection: "zoe", search: ""), values)
        XCTAssertEqual(SongFilterOptions.visible(values, selection: "Otro", search: ""), ["Otro", "Beta", "Zoé"])
        XCTAssertEqual(SongFilterOptions.visible(values, selection: "Otro", search: "zo"), ["Zoé"])
    }
}
