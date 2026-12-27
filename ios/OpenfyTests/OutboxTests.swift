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
