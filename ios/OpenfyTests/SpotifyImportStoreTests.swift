import SwiftUI
import XCTest
@testable import Openfy

final class SpotifyImportStoreTests: XCTestCase {
    private func makeStore() throws -> (SpotifyImportStore, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-spotify-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return (SpotifyImportStore(root: root), root)
    }

    private func samplePlan() -> SpotifyImportPlan {
        let tracks = [
            SpotifyTrack(title: "Horizonte", artists: ["Openfy"], album: "Norte", uri: "spotify:track:aaa", saved: true),
            SpotifyTrack(title: "Brisa", artists: ["Nube"], album: "Sur", uri: "spotify:track:bbb", saved: false),
        ]
        let playlists = [
            SpotifyPlaylist(name: "Favoritas del viaje", tracks: [0, 1]),
        ]
        return SpotifyImportPlan(
            id: UUID().uuidString.lowercased(),
            library: SpotifyLibrary(tracks: tracks, playlists: playlists)
        )
    }

    func testSaveLoadResumeAndClearCheckpoints() throws {
        let (store, _) = try makeStore()
        XCTAssertNil(try store.loadPlan())

        let plan = samplePlan()
        try store.savePlan(plan)
        XCTAssertEqual(try store.loadPlan(), plan)
        XCTAssertFalse(try store.isComplete(for: plan))

        let candidate = YouTubeSong(videoId: "abcdefghijk", title: "Horizonte", artists: ["Openfy"], album: "Norte", duration: 190)
        let accepted = SpotifyTrackResult(status: .accepted, candidates: [candidate])
        try store.saveResult(accepted, for: plan, at: 0)
        XCTAssertEqual(try store.loadResult(for: plan, at: 0), accepted)

        // Atomic overwrite from accepted to matched.
        let matched = SpotifyTrackResult(status: .matched, songId: "youtube:abcdefghijk")
        try store.saveResult(matched, for: plan, at: 0)

        let review = SpotifyTrackResult(status: .review, candidates: [candidate])
        try store.saveResult(review, for: plan, at: 1)

        let allResults = try store.loadResults(for: plan)
        XCTAssertEqual(allResults[0], matched)
        XCTAssertEqual(allResults[1], review)
        XCTAssertEqual(allResults.count, 2)

        try store.savePlaylistIds([0: "playlist-uuid-1"], for: plan)
        XCTAssertEqual(try store.loadPlaylistIds(for: plan), [0: "playlist-uuid-1"])

        try store.setComplete(for: plan)
        XCTAssertTrue(try store.isComplete(for: plan))

        try store.clearPlan()
        XCTAssertNil(try store.loadPlan())
        XCTAssertTrue(try store.loadResults(for: plan).isEmpty)
        XCTAssertFalse(try store.isComplete(for: plan))
    }

    @MainActor
    func testImporterCreatesFavoritesPlaylistsAndResolvesReviewInOrder() async throws {
        let (store, root) = try makeStore()
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root)

        // Pre-create a playlist with the same name to verify "(Spotify)" deduplication.
        _ = try library.createPlaylist(name: "Mezcla")

        let track0 = SpotifyTrack(title: "Primera", artists: ["Artista A"], saved: true)
        let track1 = SpotifyTrack(title: "Segunda", artists: ["Artista B"], saved: true)
        let track2 = SpotifyTrack(title: "Tercera", artists: ["Artista C"], saved: false)
        let exportLibrary = SpotifyLibrary(
            tracks: [track0, track1, track2],
            playlists: [SpotifyPlaylist(name: "Mezcla", tracks: [0, 1, 2])]
        )

        let song0 = YouTubeSong(videoId: "aaaaaaaaaaa", title: "Primera", artists: ["Artista A"], duration: 180)
        let song1 = YouTubeSong(videoId: "bbbbbbbbbbb", title: "Segunda", artists: ["Artista B"], duration: 200)
        let song2 = YouTubeSong(videoId: "ccccccccccc", title: "Tercera", artists: ["Artista C"], duration: 210)

        let importer = SpotifyImporter(
            library: library,
            store: store,
            searchSpacingNanoseconds: 0
        ) { track in
            switch track.title {
            case "Primera":
                return SpotifyMatchResponse(status: .matched, song: song0, candidates: [song0], score: 90)
            case "Segunda":
                return SpotifyMatchResponse(status: .review, song: nil, candidates: [song1], score: 62)
            default:
                return SpotifyMatchResponse(status: .matched, song: song2, candidates: [song2], score: 88)
            }
        }

        let plan = SpotifyImportPlan(id: UUID().uuidString.lowercased(), library: exportLibrary)
        try store.savePlan(plan)

        // Restore automatically runs the incomplete plan to completion.
        await importer.restoreIfNeeded()
        // Wait for the background Task created by restoreIfNeeded to finish.
        for _ in 0..<100 {
            if importer.phase == .completed { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(importer.phase, .completed)
        XCTAssertEqual(importer.matchedIndices, [0, 2])
        XCTAssertEqual(importer.reviewIndices, [1])
        XCTAssertTrue(library.isFavorite("youtube:aaaaaaaaaaa"))
        XCTAssertFalse(library.isFavorite("youtube:ccccccccccc"))

        let importedPlaylist = try XCTUnwrap(library.playlists.first { $0.name == "Mezcla (Spotify)" })
        XCTAssertEqual(importedPlaylist.id, SpotifyImporter.deterministicPlaylistId(planId: plan.id, index: 0))
        XCTAssertEqual(importedPlaylist.entryIds, ["youtube:aaaaaaaaaaa", "youtube:ccccccccccc"])

        // Resolve the review track: it should become favorite and be inserted between song0 and song2.
        await importer.resolveReview(trackIndex: 1, candidate: song1)

        XCTAssertEqual(importer.matchedIndices, [0, 1, 2])
        XCTAssertTrue(importer.reviewIndices.isEmpty)
        XCTAssertTrue(library.isFavorite("youtube:bbbbbbbbbbb"))
        let updatedPlaylist = try XCTUnwrap(library.playlists.first { $0.id == importedPlaylist.id })
        XCTAssertEqual(
            updatedPlaylist.entryIds,
            ["youtube:aaaaaaaaaaa", "youtube:bbbbbbbbbbb", "youtube:ccccccccccc"]
        )

        await importer.cancelAndDiscard()
        XCTAssertEqual(importer.phase, .idle)
        XCTAssertNil(try store.loadPlan())
    }

    @MainActor
    func testDuplicateEmojiPlaylistNameStaysWithinUTF16Limit() async throws {
        let (store, root) = try makeStore()
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root)

        let fullEmojiName = String(repeating: "🎵", count: 50) // 100 UTF-16 units
        _ = try library.createPlaylist(name: fullEmojiName)

        let track = SpotifyTrack(title: "Unica", artists: ["Artista"], saved: false)
        let exportLibrary = SpotifyLibrary(
            tracks: [track],
            playlists: [SpotifyPlaylist(name: fullEmojiName, tracks: [0])]
        )
        let song = YouTubeSong(videoId: "ddddddddddd", title: "Unica", artists: ["Artista"], duration: 180)

        let importer = SpotifyImporter(
            library: library,
            store: store,
            searchSpacingNanoseconds: 0
        ) { _ in
            SpotifyMatchResponse(status: .matched, song: song, candidates: [song], score: 95)
        }

        let plan = SpotifyImportPlan(id: UUID().uuidString.lowercased(), library: exportLibrary)
        try store.savePlan(plan)

        await importer.restoreIfNeeded()
        for _ in 0..<100 {
            if importer.phase == .completed { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(importer.phase, .completed)
        let expectedId = SpotifyImporter.deterministicPlaylistId(planId: plan.id, index: 0)
        let importedPlaylist = try XCTUnwrap(library.playlists.first { $0.id == expectedId })
        XCTAssertTrue(importedPlaylist.name.hasSuffix(" (Spotify)"))
        XCTAssertLessThanOrEqual(importedPlaylist.name.utf16.count, 100)
        XCTAssertEqual(importedPlaylist.entryIds, ["youtube:ddddddddddd"])
    }

    @MainActor
    func testBackgroundExpirationPausesAndAutoResumesOnActive() async throws {
        actor PauseOnceGate {
            private var firstCalled = false
            private var shouldDelaySecond = true
            private var firstWaiter: CheckedContinuation<Void, Never>?

            func recordFirst() {
                firstCalled = true
                firstWaiter?.resume()
                firstWaiter = nil
            }

            func waitForFirst() async {
                if firstCalled { return }
                await withCheckedContinuation { continuation in
                    firstWaiter = continuation
                }
            }

            func consumeSecondDelay() -> Bool {
                if shouldDelaySecond {
                    shouldDelaySecond = false
                    return true
                }
                return false
            }
        }

        let (store, root) = try makeStore()
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root)
        let gate = PauseOnceGate()

        let tracks = [
            SpotifyTrack(title: "Primera", artists: ["Artista A"], saved: false),
            SpotifyTrack(title: "Segunda", artists: ["Artista B"], saved: false),
        ]
        let song0 = YouTubeSong(videoId: "eeeeeeeeeee", title: "Primera", artists: ["Artista A"], duration: 180)
        let song1 = YouTubeSong(videoId: "fffffffffff", title: "Segunda", artists: ["Artista B"], duration: 190)

        let importer = SpotifyImporter(
            library: library,
            store: store,
            searchSpacingNanoseconds: 0
        ) { track in
            if track.title == "Primera" {
                await gate.recordFirst()
                return SpotifyMatchResponse(status: .matched, song: song0, candidates: [song0], score: 90)
            }
            if await gate.consumeSecondDelay() {
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
            return SpotifyMatchResponse(status: .matched, song: song1, candidates: [song1], score: 90)
        }

        let plan = SpotifyImportPlan(
            id: UUID().uuidString.lowercased(),
            library: SpotifyLibrary(tracks: tracks, playlists: [])
        )
        try store.savePlan(plan)

        await importer.restoreIfNeeded()
        await gate.waitForFirst()
        for _ in 0..<100 {
            if importer.processedCount >= 1 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(importer.processedCount, 1)

        importer.handleBackgroundExpiration()
        XCTAssertEqual(importer.phase, .paused(processed: 1, total: 2))

        importer.handleScenePhase(.active)
        for _ in 0..<100 {
            if importer.phase == .completed { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(importer.phase, .completed)
        XCTAssertEqual(importer.matchedIndices, [0, 1])
    }
}
