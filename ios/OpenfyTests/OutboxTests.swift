import Foundation
import GRDB
import XCTest
@testable import Openfy

final class OutboxTests: XCTestCase {
    @MainActor
    private func makeFixture() throws -> (LibraryDatabase, LibraryRepository) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-outbox-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        return (db, repo)
    }

    private func sampleSong(videoId: String = "dQw4w9WgXcQ", title: String = "Horizonte") -> YouTubeSong {
        YouTubeSong(
            videoId: videoId,
            title: title,
            artists: ["Openfy"],
            album: "Álbum",
            artwork: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
            duration: 185
        )
    }

    @MainActor
    func testFavoriteToggleEnqueuesCoalescedOperation() throws {
        let (_, repo) = try makeFixture()
        let song = sampleSong(videoId: "aaaaaaaaaaa", title: "Primera")
        let songId = SongRecord.youtubeId(song.videoId)

        try repo.toggleFavorite(song)
        let firstBatch = try repo.pendingOperations()
        XCTAssertEqual(firstBatch.count, 1)
        let firstOp = firstBatch[0]
        XCTAssertEqual(firstOp.kind, .favorite)
        XCTAssertEqual(firstOp.entityId, songId)
        XCTAssertEqual(firstOp.baseRevision, 0)
        XCTAssertEqual(firstOp.sequence, 1)
        if case .favorite(let payload) = firstOp.payload {
            XCTAssertTrue(payload.favorite)
            XCTAssertEqual(payload.song.videoId, song.videoId)
            XCTAssertEqual(payload.song.title, song.title)
        } else {
            XCTFail("Expected .favorite payload")
        }

        // Toggling again coalesces the outbox row for the same entityId and increments sequence.
        try repo.toggleFavorite(id: songId)
        let secondBatch = try repo.pendingOperations()
        XCTAssertEqual(secondBatch.count, 1)
        let secondOp = secondBatch[0]
        XCTAssertEqual(secondOp.kind, .favorite)
        XCTAssertEqual(secondOp.entityId, songId)
        XCTAssertEqual(secondOp.sequence, 2)
        if case .favorite(let payload) = secondOp.payload {
            XCTAssertFalse(payload.favorite)
        } else {
            XCTFail("Expected .favorite payload")
        }

        // Verify wire JSON round-trip matches SyncOperation contract.
        let encoded = try JSONEncoder().encode(secondOp)
        let decoded = try JSONDecoder().decode(SyncOperation.self, from: encoded)
        XCTAssertEqual(decoded, secondOp)
    }

    @MainActor
    func testLocalSongFavoriteDoesNotEnqueue() throws {
        let (db, repo) = try makeFixture()
        let localSong = SongRecord(
            id: UUID().uuidString.lowercased(),
            title: "Archivo local",
            artist: "Local",
            source: "local",
            path: "originals/local.mp3",
            hash: "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
            saved: true,
            offlineReady: true
        )
        try db.writer.write { db in
            try localSong.save(db)
        }

        try repo.toggleFavorite(id: localSong.id)
        XCTAssertTrue(try repo.pendingOperations().isEmpty)
    }

    @MainActor
    func testPlaylistOperationsEnqueueContractPayloadsAndAcknowledgeUpdatesRevision() throws {
        let (db, repo) = try makeFixture()

        let created = try repo.createPlaylist(name: "Noche")
        var ops = try repo.pendingOperations()
        XCTAssertEqual(ops.count, 1)
        XCTAssertEqual(ops[0].kind, .playlist)
        XCTAssertEqual(ops[0].entityId, created.id)
        XCTAssertEqual(ops[0].baseRevision, 0)
        if case .playlist(let payload) = ops[0].payload {
            XCTAssertEqual(payload.name, "Noche")
            XCTAssertEqual(payload.trackIds, [])
            XCTAssertEqual(payload.songs, [])
        } else {
            XCTFail("Expected .playlist payload")
        }

        // Acknowledge creation at revision 3 and verify syncRevision updates.
        try repo.acknowledge([
            SyncAcknowledgement(operationId: ops[0].operationId, entityId: created.id, revision: 3),
        ], sentOperations: ops)
        XCTAssertTrue(try repo.pendingOperations().isEmpty)
        let syncedRevision: Int64? = try db.writer.read { db in
            try PlaylistRecord.fetchOne(db, sql: "SELECT * FROM playlists WHERE id = ?", arguments: [created.id])?.syncRevision
        }
        XCTAssertEqual(syncedRevision, 3)

        // Rename uses baseRevision == syncRevision (3).
        try repo.renamePlaylist(id: created.id, name: "Madrugada")
        ops = try repo.pendingOperations()
        XCTAssertEqual(ops.count, 1)
        XCTAssertEqual(ops[0].baseRevision, 3)
        if case .playlist(let payload) = ops[0].payload {
            XCTAssertEqual(payload.name, "Madrugada")
        } else {
            XCTFail("Expected .playlist payload")
        }

        // Add two YouTube songs and one local song; portable payload must include only YouTube songs.
        let songA = sampleSong(videoId: "aaaaaaaaaaa", title: "Uno")
        let songB = sampleSong(videoId: "bbbbbbbbbbb", title: "Dos")
        let localSong = SongRecord(
            id: UUID().uuidString.lowercased(),
            title: "Local",
            source: "local",
            saved: true
        )
        try db.writer.write { db in
            try localSong.save(db)
        }
        try repo.addToPlaylist(id: created.id, song: songA)
        try repo.addToPlaylist(id: created.id, songId: localSong.id)
        try repo.addToPlaylist(id: created.id, song: songB)

        ops = try repo.pendingOperations()
        XCTAssertEqual(ops.count, 1)
        if case .playlist(let payload) = ops[0].payload {
            XCTAssertEqual(payload.trackIds, ["youtube:aaaaaaaaaaa", "youtube:bbbbbbbbbbb"])
            XCTAssertEqual(payload.songs.map(\.videoId), ["aaaaaaaaaaa", "bbbbbbbbbbb"])
        } else {
            XCTFail("Expected .playlist payload")
        }

        // Move and remove entries update portable order.
        try repo.movePlaylistEntry(id: created.id, from: 2, to: 0)
        ops = try repo.pendingOperations()
        if case .playlist(let payload) = ops[0].payload {
            XCTAssertEqual(payload.trackIds, ["youtube:bbbbbbbbbbb", "youtube:aaaaaaaaaaa"])
        } else {
            XCTFail("Expected .playlist payload")
        }

        try repo.removeFromPlaylist(id: created.id, at: 0)
        ops = try repo.pendingOperations()
        if case .playlist(let payload) = ops[0].payload {
            XCTAssertEqual(payload.trackIds, ["youtube:aaaaaaaaaaa"])
        } else {
            XCTFail("Expected .playlist payload")
        }

        // Delete enqueues deletePlaylist with empty payload and preserves local track in a localOnly copy.
        try repo.deletePlaylist(id: created.id)
        ops = try repo.pendingOperations()
        XCTAssertEqual(ops.count, 1)
        XCTAssertEqual(ops[0].kind, .deletePlaylist)
        XCTAssertEqual(ops[0].entityId, created.id)
        XCTAssertEqual(ops[0].baseRevision, 3)
        XCTAssertEqual(ops[0].payload, .deletePlaylist)

        let preservedLocal = repo.playlists.first { $0.localOnly }
        XCTAssertEqual(preservedLocal?.name, "Madrugada (local)")
        XCTAssertEqual(preservedLocal?.entryIds, [localSong.id])
    }

    @MainActor
    func testLocalOnlyPlaylistNeverEnqueues() throws {
        let (_, repo) = try makeFixture()
        let localOnly = try repo.createPlaylist(name: "Solo iPhone", localOnly: true)
        XCTAssertTrue(try repo.pendingOperations().isEmpty)

        try repo.renamePlaylist(id: localOnly.id, name: "Solo aquí")
        XCTAssertTrue(try repo.pendingOperations().isEmpty)

        let songA = sampleSong(videoId: "ccccccccccc", title: "A")
        let songB = sampleSong(videoId: "ddddddddddd", title: "B")
        try repo.addToPlaylist(id: localOnly.id, song: songA)
        try repo.addToPlaylist(id: localOnly.id, song: songB)
        try repo.movePlaylistEntry(id: localOnly.id, from: 1, to: 0)
        try repo.removeFromPlaylist(id: localOnly.id, at: 0)
        try repo.deletePlaylist(id: localOnly.id)

        XCTAssertTrue(try repo.pendingOperations().isEmpty)
    }

    @MainActor
    func testAcknowledgeRebasesReplacedPendingOperationAndIgnoresUnknownAcks() throws {
        let (db, repo) = try makeFixture()
        let playlist = try repo.createPlaylist(name: "Original")
        let sentBatch = try repo.pendingOperations()
        XCTAssertEqual(sentBatch.count, 1)
        XCTAssertEqual(sentBatch[0].baseRevision, 0)
        XCTAssertEqual(sentBatch[0].sequence, 1)

        // While the first operation is in flight, a new edit replaces the outbox row for the same entityId.
        try repo.renamePlaylist(id: playlist.id, name: "Renombrada mientras sincroniza")
        let pendingBeforeAck = try repo.pendingOperations()
        XCTAssertEqual(pendingBeforeAck.count, 1)
        XCTAssertNotEqual(pendingBeforeAck[0].operationId, sentBatch[0].operationId)
        XCTAssertEqual(pendingBeforeAck[0].sequence, 2)
        XCTAssertEqual(pendingBeforeAck[0].baseRevision, 0)

        // Acknowledging the sent operation must rebase the newer pending operation to revision 4.
        try repo.acknowledge([
            SyncAcknowledgement(operationId: sentBatch[0].operationId, entityId: playlist.id, revision: 4),
            SyncAcknowledgement(operationId: UUID().uuidString.lowercased(), entityId: playlist.id, revision: 99),
        ], sentOperations: sentBatch)

        let pendingAfterAck = try repo.pendingOperations()
        XCTAssertEqual(pendingAfterAck.count, 1)
        XCTAssertEqual(pendingAfterAck[0].operationId, pendingBeforeAck[0].operationId)
        XCTAssertEqual(pendingAfterAck[0].baseRevision, 4)

        let syncedRevision: Int64? = try db.writer.read { db in
            try PlaylistRecord.fetchOne(db, sql: "SELECT * FROM playlists WHERE id = ?", arguments: [playlist.id])?.syncRevision
        }
        XCTAssertEqual(syncedRevision, 4)
    }
}

extension OutboxTests {
    @MainActor
    func testIndependentFrozenBatchesAndScopedUnlink() async throws {
        let (db, repo) = try makeFixture()
        let pc = LinkTestTokens(), mac = LinkTestTokens()
        let store = SQLiteSyncStore(database: db, library: repo, tokenFactory: { $0 == "pc" ? pc : mac })
        for id in ["pc", "mac"] {
            await store.saveLink(SyncLink(serviceId: id, kind: id == "mac" ? .mac : .pc, pin: "pin",
                                          host: "192.168.1.2", port: 37421, name: id,
                                          deviceId: UUID().uuidString, token: id))
        }
        try repo.toggleFavorite(sampleSong())
        let windows = await store.pendingOperations(for: "pc", limit: 100)
        let apple = await store.pendingOperations(for: "mac", limit: 100)
        let first = try XCTUnwrap(windows.first)
        let other = try XCTUnwrap(apple.first)
        XCTAssertEqual(first.entityId, other.entityId)
        XCTAssertNotEqual(first.operationId, other.operationId)
        await store.acknowledge([.init(operationId: other.operationId, entityId: other.entityId, revision: 1)],
                                sent: apple, for: "mac")
        let drained = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertTrue(drained.isEmpty)
        await store.removeLink("mac")
        let retry = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertEqual(retry, windows)
        XCTAssertEqual(try pc.load(), "pc")
        XCTAssertNil(try mac.load())
    }

    @MainActor
    func testRepeatedExchangeIsForwardedOnlyToTheOtherPeer() async throws {
        let (db, repo) = try makeFixture()
        let pc = LinkTestTokens(), mac = LinkTestTokens()
        let store = SQLiteSyncStore(database: db, library: repo, tokenFactory: { $0 == "pc" ? pc : mac })
        for id in ["pc", "mac"] {
            await store.saveLink(SyncLink(serviceId: id, kind: id == "mac" ? .mac : .pc, pin: "pin",
                                          host: "10.0.0.2", port: 37421, name: id, deviceId: UUID().uuidString, token: id))
        }
        let song = sampleSong()
        let change = SyncChange(cursor: 1, kind: .favorite, entityId: SongRecord.youtubeId(song.videoId),
                                revision: 1, deleted: false, payload: .favorite(.init(song: song, favorite: true)),
                                stamp: .init(clock: ["mac": 1], editedAt: 1, by: "mac"))
        await store.apply([change], from: "mac")
        await store.apply([change], from: "mac")
        let echo = await store.pendingOperations(for: "mac", limit: 100)
        let forward = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertTrue(echo.isEmpty)
        XCTAssertEqual(forward.map(\.entityId), [change.entityId])
        XCTAssertEqual(forward.first?.stamp, change.stamp)
    }

    #if os(iOS)
    @MainActor
    func testInitialCopySkipsOldPlaylistsButIncludesSubsequentChanges() async throws {
        let (db, repo) = try makeFixture()
        let tokens = LinkTestTokens()
        let store = SQLiteSyncStore(database: db, library: repo, tokenFactory: { _ in tokens })
        let mac = SyncLink(serviceId: "mac", kind: .mac, pin: "pin", host: "192.168.1.1", port: 37421,
                           name: "Mac", deviceId: UUID().uuidString, token: "mac", syncLibrary: false)
        await store.saveLink(mac)
        try repo.toggleFavorite(sampleSong())
        _ = try repo.createPlaylist(name: "Old")
        _ = try repo.createPlaylist(name: "Private", localOnly: true)
        try await PhoneImport.select([.favorites], link: mac, database: db)
        let first = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertEqual(first.map(\.kind), [.favorite])
        let op = try XCTUnwrap(first.first)
        await store.acknowledge([.init(operationId: op.operationId, entityId: op.entityId, revision: 1)],
                                sent: first, for: "mac")
        _ = try repo.createPlaylist(name: "New")
        let after = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertEqual(after.map(\.kind), [.playlist])
        let saved = await store.link("mac")
        XCTAssertEqual(saved?.syncTelemetry, false)
        await store.acknowledge(after.map { .init(operationId: $0.operationId, entityId: $0.entityId, revision: 1) },
                                sent: after, for: "mac")

        // A later copy brings only what was left out.
        try await PhoneImport.select([.favorites, .playlists, .history], link: mac, database: db)
        let later = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertEqual(later.map(\.kind), [.playlist])
        guard case .playlist(let old)? = later.first?.payload else { return XCTFail("Missing playlist") }
        XCTAssertEqual(old.name, "Old")
        let both = await store.link("mac")
        XCTAssertEqual(both?.syncTelemetry, true)
        XCTAssertEqual(both?.syncLibrary, true)
    }
    #endif
}
