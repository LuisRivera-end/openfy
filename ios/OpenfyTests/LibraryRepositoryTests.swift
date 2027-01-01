import XCTest
@testable import Openfy

final class LibraryRepositoryTests: XCTestCase {
    @MainActor
    private func makeRepository() throws -> (LibraryRepository, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-ios-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        return (LibraryRepository(database: db, filesRoot: root), root)
    }

    private func sampleSong(videoId: String = "abcdefghijk", title: String = "Horizonte") -> YouTubeSong {
        YouTubeSong(
            videoId: videoId,
            title: title,
            artists: ["Openfy", "Invitado"],
            album: "Álbum de prueba",
            artwork: "https://lh3.googleusercontent.com/sample=w544-h544-l90-rj",
            duration: 185.5,
            artistRefs: [YouTubeArtistRef(id: "UCartist123", name: "Openfy")],
            albumId: "MPREb_test"
        )
    }

    @MainActor
    func testLibraryBackupMergesWithoutDuplicatingEntries() throws {
        let (source, _) = try makeRepository()
        let (target, _) = try makeRepository()
        let favorite = sampleSong()
        let other = sampleSong(videoId: "backup00002")
        try source.toggleFavorite(favorite)
        let list = try source.createPlaylist(name: "Viaje")
        try source.addToPlaylist(id: list.id, song: other)
        try source.addToPlaylist(id: list.id, song: favorite)
        try target.toggleFavorite(sampleSong(videoId: "backup00003"))
        let data = try source.exportLibrary()
        try target.importLibrary(data)
        try target.importLibrary(data)
        XCTAssertEqual(target.favoriteIds, ["youtube:abcdefghijk", "youtube:backup00003"])
        XCTAssertEqual(target.playlists.count, 1)
        XCTAssertEqual(target.playlists.first?.entryIds, ["youtube:backup00002", "youtube:abcdefghijk"])
    }

    @MainActor
    func testFavoriteSetsSavedAndToggles() throws {
        let (repo, _) = try makeRepository()
        let song = sampleSong()
        let id = SongRecord.youtubeId(song.videoId)

        try repo.toggleFavorite(song)
        XCTAssertTrue(repo.isFavorite(id))
        XCTAssertEqual(repo.favorites.map(\.id), [id])
        XCTAssertEqual(repo.favoriteIds, [id])
        XCTAssertEqual(repo.song(id: id)?.saved, true)
        XCTAssertEqual(repo.song(id: id)?.favorite, true)

        try repo.toggleFavorite(id: id)
        XCTAssertFalse(repo.isFavorite(id))
        XCTAssertTrue(repo.favorites.isEmpty)
        XCTAssertEqual(repo.song(id: id)?.saved, true)
        XCTAssertEqual(repo.song(id: id)?.favorite, false)
    }

    @MainActor
    func testSaveRemotePreservesFlagsAndMetadata() throws {
        let (repo, _) = try makeRepository()
        let original = sampleSong(videoId: "12345678901", title: "Original")
        let id = SongRecord.youtubeId(original.videoId)

        let inserted = try repo.saveRemote(original)
        XCTAssertEqual(inserted.videoId, "12345678901")
        XCTAssertEqual(inserted.artists, ["Openfy", "Invitado"])
        XCTAssertEqual(inserted.duration, 185_500)

        try repo.toggleFavorite(id: id)
        try repo.setDownload(DownloadRecord(id: id, state: DownloadState.ready.rawValue, bytes: 1024, total: 1024, hash: "abc", error: nil, updatedAt: 10))

        let updated = try repo.saveRemote(sampleSong(videoId: "12345678901", title: "Remaster"))
        XCTAssertEqual(updated.title, "Remaster")
        XCTAssertTrue(updated.favorite)
        XCTAssertTrue(updated.saved)
        XCTAssertTrue(updated.offlineReady)
        XCTAssertEqual(updated.addedAt, inserted.addedAt)
    }

    @MainActor
    func testPlaylistsValidationOrderAndMutations() throws {
        let (repo, _) = try makeRepository()

        XCTAssertThrowsError(try repo.createPlaylist(name: "   ")) { error in
            XCTAssertEqual(error as? LibraryError, .invalidName)
        }
        XCTAssertThrowsError(try repo.createPlaylist(name: String(repeating: "a", count: 101))) { error in
            XCTAssertEqual(error as? LibraryError, .invalidName)
        }

        let created = try repo.createPlaylist(name: "  Viaje nocturno  ")
        XCTAssertEqual(created.name, "Viaje nocturno")
        XCTAssertEqual(created.revision, 1)

        try repo.renamePlaylist(id: created.id, name: "Carretera")
        XCTAssertEqual(repo.playlists.first(where: { $0.id == created.id })?.name, "Carretera")
        XCTAssertEqual(repo.playlists.first(where: { $0.id == created.id })?.revision, 2)

        let songA = sampleSong(videoId: "aaaaaaaaaaa", title: "Uno")
        let songB = sampleSong(videoId: "bbbbbbbbbbb", title: "Dos")
        let songC = sampleSong(videoId: "ccccccccccc", title: "Tres")

        try repo.addToPlaylist(id: created.id, song: songA)
        try repo.addToPlaylist(id: created.id, song: songA) // no duplicate
        try repo.addToPlaylist(id: created.id, song: songB)
        try repo.addToPlaylist(id: created.id, song: songC)

        XCTAssertEqual(repo.playlistSongs(id: created.id).map(\.title), ["Uno", "Dos", "Tres"])
        XCTAssertEqual(repo.song(id: SongRecord.youtubeId(songA.videoId))?.saved, true)

        try repo.movePlaylistEntry(id: created.id, from: 2, to: 0)
        XCTAssertEqual(repo.playlistSongs(id: created.id).map(\.title), ["Tres", "Uno", "Dos"])

        try repo.removeFromPlaylist(id: created.id, at: 1)
        XCTAssertEqual(repo.playlistSongs(id: created.id).map(\.title), ["Tres", "Dos"])

        try repo.deletePlaylist(id: created.id)
        XCTAssertTrue(repo.playlists.isEmpty)
        XCTAssertTrue(repo.playlistSongs(id: created.id).isEmpty)
    }

    @MainActor
    func testRecordListeningAndRecentSongs() throws {
        let (repo, _) = try makeRepository()
        let songA = try repo.saveRemote(sampleSong(videoId: "aaaaaaaaaaa", title: "Primera"))
        let songB = try repo.saveRemote(sampleSong(videoId: "bbbbbbbbbbb", title: "Segunda"))

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_500)
        let t3 = Date(timeIntervalSince1970: 1_700_001_000)

        try repo.recordListening(songId: songA.id, day: "2026-12-10", deltaMs: 30_000, counted: false, at: t1)
        try repo.recordListening(songId: songB.id, day: "2026-12-10", deltaMs: 95_000, counted: true, at: t2)
        try repo.recordListening(songId: songA.id, day: "2026-12-10", deltaMs: 70_000, counted: true, at: t3)

        let recent = repo.recentSongs(limit: 12)
        XCTAssertEqual(recent.map(\.id), [songA.id, songB.id])
        XCTAssertEqual(repo.recentSongs(limit: 1).map(\.id), [songA.id])

        let session = ListeningSessionRecord(
            id: UUID().uuidString.lowercased(),
            deviceId: "device-1",
            sequence: 1,
            trackKey: songA.id,
            entryJson: "{}",
            startedAt: 1_700_000_000_000,
            updatedAt: 1_700_001_000_000,
            durationMs: 185_500,
            listenedMs: 100_000,
            daysJson: "{\"2026-12-10\":100000}",
            qualifiedAt: 1_700_000_900_000
        )
        try repo.upsertSession(session)
    }

    @MainActor
    func testSetDownloadSyncsOfflineReady() throws {
        let (repo, _) = try makeRepository()
        let song = try repo.saveRemote(sampleSong(videoId: "ddddddddddd", title: "Descarga"))

        try repo.setDownload(
            DownloadRecord(id: song.id, state: DownloadState.downloading.rawValue, bytes: 500, total: 1000, updatedAt: 1)
        )
        XCTAssertEqual(repo.song(id: song.id)?.offlineReady, false)
        XCTAssertEqual(repo.download(id: song.id)?.downloadState, .downloading)

        try repo.setDownload(
            DownloadRecord(id: song.id, state: DownloadState.ready.rawValue, bytes: 1000, total: 1000, hash: "sha256", updatedAt: 2)
        )
        XCTAssertEqual(repo.song(id: song.id)?.offlineReady, true)
        XCTAssertEqual(repo.downloads[song.id]?.downloadState, .ready)

        try repo.removeDownload(id: song.id)
        XCTAssertNil(repo.download(id: song.id))
        XCTAssertEqual(repo.song(id: song.id)?.offlineReady, false)
    }

    func testSongLengthContract() throws {
        struct Contract: Decodable {
            struct Case: Decodable { let name: String; let seconds, known: Double?; let doubled: Bool }
            let cases: [Case]
        }
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "song-length-contract", withExtension: "json", subdirectory: "fixtures")
        )
        for item in try JSONDecoder().decode(Contract.self, from: Data(contentsOf: url)).cases {
            XCTAssertEqual(SongLength.isDoubled(item.seconds, known: item.known), item.doubled, item.name)
        }
    }

    @MainActor
    func testADoubledLengthIsNotSavedAndAStoredOneIsCorrected() throws {
        let (repo, root) = try makeRepository()
        func song(_ seconds: Double) -> YouTubeSong {
            YouTubeSong(videoId: "abcdefghijk", title: "Horizonte", artists: ["Openfy"], duration: seconds)
        }
        XCTAssertEqual(try repo.saveRemote(song(260.5)).duration, 260_500)
        XCTAssertEqual(try repo.saveRemote(song(520.97)).duration, 260_500)

        let id = SongRecord.youtubeId("abcdefghijk")
        try repo.database.writer.write { db in
            try db.execute(sql: "UPDATE songs SET duration = 520970, metadata = json_set(metadata, '$.duration', 520.97)")
        }
        let reopened = LibraryRepository(database: repo.database, filesRoot: root)
        XCTAssertEqual(reopened.song(id: id)?.duration, 520_970)
        reopened.correctLength(songId: id, seconds: 260.55)
        let record = try XCTUnwrap(reopened.song(id: id))
        XCTAssertEqual(record.duration, 260_550)
        let metadata = try JSONDecoder().decode(YouTubeSong.self, from: Data(record.metadata.utf8))
        XCTAssertEqual(metadata.duration, 260.55)
    }

    @MainActor
    func testImportKeepsTheRealLengthOfAFragmentedDownload() async throws {
        let (repo, _) = try makeRepository()
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "youtube-download", withExtension: "m4a", subdirectory: "fixtures")
        )
        let summary = await repo.importFiles([url])
        XCTAssertEqual(summary.imported, 1)
        let song = try XCTUnwrap(repo.songs.first { $0.source == "local" })
        XCTAssertEqual(Double(song.duration), 100_000, accuracy: 500)
    }

    @MainActor
    func testImportFilesRejectsFakeM4aAndUnsupportedExtension() async throws {
        let (repo, root) = try makeRepository()
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let fakeM4a = staging.appendingPathComponent("broken.m4a")
        try Data("not a valid m4a container".utf8).write(to: fakeM4a)

        let unsupported = staging.appendingPathComponent("notes.txt")
        try Data("plain text".utf8).write(to: unsupported)

        let summary = await repo.importFiles([fakeM4a, unsupported])
        XCTAssertEqual(summary.imported, 0)
        XCTAssertEqual(summary.duplicates, 0)
        XCTAssertEqual(summary.failed, ["broken.m4a", "notes.txt"])
        XCTAssertTrue(repo.songs.isEmpty)
    }

    @MainActor
    func testPlaylistEntriesPreserveRawIndicesWithMissingSongs() throws {
        let (repo, _) = try makeRepository()
        let playlist = try repo.createPlaylist(name: "Con huecos")

        let songA = sampleSong(videoId: "aaaaaaaaaaa", title: "Primera")
        let songB = sampleSong(videoId: "bbbbbbbbbbb", title: "Tercera")
        let songAId = SongRecord.youtubeId(songA.videoId)
        let songBId = SongRecord.youtubeId(songB.videoId)
        let missingId = "youtube:missing0001"

        try repo.addToPlaylist(id: playlist.id, song: songA)
        try repo.addToPlaylist(id: playlist.id, songId: missingId)
        try repo.addToPlaylist(id: playlist.id, song: songB)

        let entries = repo.playlistEntries(id: playlist.id)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.index), [0, 2])
        XCTAssertEqual(entries.map(\.song.id), [songAId, songBId])
        XCTAssertEqual(entries.map(\.id), ["0:\(songAId)", "2:\(songBId)"])

        try repo.removeFromPlaylist(id: playlist.id, at: entries[1].index)

        let remaining = repo.playlistEntries(id: playlist.id)
        XCTAssertEqual(remaining.map(\.index), [0])
        XCTAssertEqual(remaining.map(\.song.id), [songAId])
        XCTAssertEqual(
            repo.playlists.first(where: { $0.id == playlist.id })?.entryIds,
            [songAId, missingId]
        )
    }

    @MainActor
    func testSongsByIdIncludesUnsavedRows() throws {
        let (repo, _) = try makeRepository()
        let unsaved = try repo.saveRemote(sampleSong(videoId: "eeeeeeeeeee", title: "Sin guardar"))

        XCTAssertFalse(repo.songs.contains(where: { $0.id == unsaved.id }))
        XCTAssertEqual(repo.songsById[unsaved.id]?.title, "Sin guardar")

        try repo.toggleFavorite(id: unsaved.id)
        XCTAssertEqual(repo.songsById[unsaved.id]?.favorite, true)
        XCTAssertTrue(repo.songs.contains(where: { $0.id == unsaved.id }))
    }

    @MainActor
    func testListeningSessionDurationAndDeviceId() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-ios-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)

        let deviceId = repo.listeningDeviceId()
        XCTAssertNotNil(UUID(uuidString: deviceId))
        XCTAssertEqual(deviceId, deviceId.lowercased())
        XCTAssertEqual(repo.listeningDeviceId(), deviceId)

        let secondRepo = LibraryRepository(database: db, filesRoot: root)
        XCTAssertEqual(secondRepo.listeningDeviceId(), deviceId)

        let unknownDuration = ListeningSessionRecord(
            id: UUID().uuidString.lowercased(),
            deviceId: deviceId,
            sequence: 1,
            trackKey: "youtube:aaaaaaaaaaa",
            entryJson: "{}",
            startedAt: 1_700_000_000_000,
            updatedAt: 1_700_000_010_000,
            durationMs: nil,
            listenedMs: 10_000
        )
        XCTAssertNil(unknownDuration.durationMs)
        try repo.upsertSession(unknownDuration)

        let zeroDuration = ListeningSessionRecord(
            id: UUID().uuidString.lowercased(),
            deviceId: deviceId,
            sequence: 2,
            trackKey: "youtube:aaaaaaaaaaa",
            entryJson: "{}",
            startedAt: 1_700_000_020_000,
            updatedAt: 1_700_000_030_000,
            durationMs: 0,
            listenedMs: 10_000
        )
        XCTAssertNil(zeroDuration.durationMs)
        try repo.upsertSession(zeroDuration)

        let overflowDuration = ListeningSessionRecord(
            id: UUID().uuidString.lowercased(),
            deviceId: deviceId,
            sequence: 3,
            trackKey: "youtube:aaaaaaaaaaa",
            entryJson: "{}",
            startedAt: 1_700_000_040_000,
            updatedAt: 1_700_000_050_000,
            durationMs: 86_400_001,
            listenedMs: 10_000
        )
        XCTAssertNil(overflowDuration.durationMs)
        try repo.upsertSession(overflowDuration)
    }

    @MainActor
    func testClampedNameAndBulkCreatePlaylistIdempotencyAndSingleOutboxOp() throws {
        let (repo, _) = try makeRepository()

        // 51 musical note emojis = 102 UTF-16 code units -> must fail standard validation and clamp to 50 (100 UTF-16).
        let fiftyOneNotes = String(repeating: "🎵", count: 51)
        XCTAssertEqual(fiftyOneNotes.utf16.count, 102)
        XCTAssertThrowsError(try repo.createPlaylist(name: fiftyOneNotes)) { error in
            XCTAssertEqual(error as? LibraryError, .invalidName)
        }
        let clamped = LibraryRepository.clampedName(fiftyOneNotes)
        XCTAssertEqual(clamped.utf16.count, 100)
        XCTAssertEqual(clamped, String(repeating: "🎵", count: 50))

        // Trailing space exposed after cutting must be trimmed.
        let withTrailingSpace = String(repeating: "a", count: 99) + " b"
        XCTAssertEqual(LibraryRepository.clampedName(withTrailingSpace), String(repeating: "a", count: 99))

        let songA = try repo.saveRemote(sampleSong(videoId: "11111111111", title: "Uno"))
        let songB = try repo.saveRemote(sampleSong(videoId: "22222222222", title: "Dos"))

        let playlistId = UUID().uuidString.lowercased()
        let created = try repo.createPlaylist(
            id: playlistId,
            name: fiftyOneNotes,
            songIds: [songA.id, songB.id, songA.id]
        )
        XCTAssertEqual(created.id, playlistId)
        XCTAssertEqual(created.name, String(repeating: "🎵", count: 50))
        XCTAssertEqual(created.entryIds, [songA.id, songB.id])
        XCTAssertEqual(repo.song(id: songA.id)?.saved, true)
        XCTAssertEqual(repo.song(id: songB.id)?.saved, true)

        let opsAfterCreate = try repo.pendingOperations()
        XCTAssertEqual(opsAfterCreate.count, 1)
        XCTAssertEqual(opsAfterCreate[0].kind, .playlist)
        XCTAssertEqual(opsAfterCreate[0].entityId, playlistId)
        if case .playlist(let payload) = opsAfterCreate[0].payload {
            XCTAssertEqual(payload.trackIds, [songA.id, songB.id])
            XCTAssertEqual(payload.songs.map(\.videoId), ["11111111111", "22222222222"])
        } else {
            XCTFail("Expected .playlist payload")
        }

        // Calling again with the same id is idempotent: returns untouched playlist without adding outbox ops.
        let second = try repo.createPlaylist(id: playlistId, name: "Otro nombre", songIds: [songA.id])
        XCTAssertEqual(second, created)
        let opsAfterSecond = try repo.pendingOperations()
        XCTAssertEqual(opsAfterSecond.count, 1)
        XCTAssertEqual(opsAfterSecond[0].operationId, opsAfterCreate[0].operationId)
    }

    @MainActor
    func testDeleteLocalSongRemovesSongPlaylistsAndOwnedFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-ios-delete-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        let originals = root.appendingPathComponent("originals", isDirectory: true)
        let artworkDir = root.appendingPathComponent("artwork", isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)

        let audioURL = originals.appendingPathComponent("local-1.mp3")
        let artURL = artworkDir.appendingPathComponent("local-1.jpg")
        try Data("audio".utf8).write(to: audioURL)
        try Data("art".utf8).write(to: artURL)

        let local = SongRecord(
            id: "local-1",
            title: "Bang-Bang",
            artist: "Artista",
            album: "Álbum",
            duration: 180_000,
            artwork: "artwork/local-1.jpg",
            source: "local",
            path: "originals/local-1.mp3",
            hash: "hash-local-1",
            saved: true,
            offlineReady: true
        )
        let remote = try repo.saveRemote(sampleSong(videoId: "33333333333", title: "Remota"))
        try db.writer.write { db in
            try local.save(db)
        }
        let playlist = try repo.createPlaylist(name: "Mixta")
        try repo.addToPlaylist(id: playlist.id, songId: local.id)
        try repo.addToPlaylist(id: playlist.id, songId: remote.id)

        XCTAssertFalse(try repo.deleteLocalSong(id: remote.id))
        XCTAssertFalse(try repo.deleteLocalSong(id: "missing"))
        XCTAssertTrue(try repo.deleteLocalSong(id: local.id))

        XCTAssertNil(repo.song(id: local.id))
        XCTAssertNotNil(repo.song(id: remote.id))
        XCTAssertEqual(repo.playlists.first(where: { $0.id == playlist.id })?.entryIds, [remote.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: artURL.path))
    }

    @MainActor
    func testSelectionsAreOneChange() async throws {
        let (repo, db) = try makeRepository()
        let songs = (0..<40).map { sampleSong(videoId: String(format: "batch%06d", $0), title: "\($0)") }
        let ids = songs.map { SongRecord.youtubeId($0.videoId) }
        var sent = 0
        let changes = repo.localChanges.sink { sent += 1 }
        defer { changes.cancel() }

        try await repo.setFavorite(songs.map { .remote($0) }, favorite: true)
        XCTAssertEqual(repo.favoriteIds, Set(ids))
        XCTAssertEqual(sent, 1)
        try await repo.setFavorite([.saved(ids[0]), .saved(ids[1])], favorite: false)
        XCTAssertEqual(repo.favoriteIds.count, 38)
        do {
            try await repo.setFavorite([.saved(ids[2]), .saved("missing")], favorite: false)
            XCTFail("A missing song must cancel the whole change")
        } catch { XCTAssertEqual(error as? LibraryError, .notFound) }
        XCTAssertTrue(repo.isFavorite(ids[2]))

        let list = try repo.createPlaylist(name: "Lote")
        sent = 0
        try repo.addToPlaylist(id: list.id, songs: ids.map { .saved($0) } + [.saved(ids[0])])
        try repo.movePlaylistEntries(id: list.id, steps: [(0, 39), (0, 39)])
        try repo.removeFromPlaylist(id: list.id, at: IndexSet(1..<39))
        XCTAssertEqual(repo.playlists.first { $0.id == list.id }?.entryIds, [ids[2], ids[1]])
        XCTAssertEqual(sent, 3)
        let pending = try await db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_journal WHERE kind='playlist'") }
        XCTAssertEqual(pending, 1)
    }
}
