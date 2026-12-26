import Foundation
import GRDB
import XCTest
@testable import Openfy

final class LinkTestTokens: SyncTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    func load() throws -> String? { lock.withLock { value } }
    func save(_ token: String) throws { lock.withLock { value = token } }
    func delete() throws { lock.withLock { value = nil } }
}

final class SyncLinksMigrationTests: XCTestCase {
    private func v8(linked: Bool) throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try LibraryDatabase.migrator.migrate(queue, upTo: "v8-mix-grids")
        if linked {
            try queue.write { db in
                let link = SyncLink(serviceId: "pc", pin: "pin", host: "192.168.1.1", port: 37421, name: "PC",
                                    deviceId: UUID().uuidString, token: "not-stored", cursor: 72, telemetryCursor: 51,
                                    syncTelemetry: true, telemetryConfirmedAt: 10, preferencesUpdatedAt: 42)
                try db.execute(sql: "INSERT INTO sync_meta VALUES('sync:link',?),('sequence','850'),('savedAlbumsCursor','37')",
                               arguments: [try SyncJournal.encode(link)])
            }
        }
        return queue
    }

    func testNoLinkSeedsExistingLibraryOnlyOnce() throws {
        let queue = try v8(linked: false)
        try queue.write { db in
            try PlaylistRecord(id: UUID().uuidString, name: "Uno").save(db)
            try PlaylistRecord(id: UUID().uuidString, name: "Local", localOnly: true).save(db)
        }
        try LibraryDatabase.migrator.migrate(queue)
        try LibraryDatabase.migrator.migrate(queue)
        try queue.read { db in
            XCTAssertFalse(try db.tableExists("outbox"))
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_links"), 0)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sync_journal"), 1)
        }
    }

    func testFirstPairingAdoptsUnlinkedOperationsAndStillSendsSeed() throws {
        let queue = try v8(linked: false)
        let id = UUID().uuidString
        try queue.write { db in
            try PlaylistRecord(id: UUID().uuidString, name: "Seed").save(db)
            try OutboxRecord(operationId: id, sequence: 31, kind: "playlist", entityId: UUID().uuidString,
                             baseRevision: 0, payload: #"{"name":"Edit","trackIds":[],"songs":[]}"#).save(db)
        }
        try LibraryDatabase.migrator.migrate(queue)
        try queue.write { db in
            let link = SyncLink(serviceId: "new", pin: "pin", host: "host", port: 1, name: "PC", deviceId: "p", token: "test")
            try SyncJournal.save(db, link, kind: .pc)
            let batch = try SyncJournal.pending(db, service: "new", limit: 100)
            let op = try XCTUnwrap(batch.first)
            XCTAssertEqual(op.sequence, 31)
            XCTAssertEqual(op.operationId, id)
            try SyncJournal.acknowledge(db, service: "new", acks: [.init(operationId: id, entityId: op.entityId, revision: 1)], sent: batch)
            XCTAssertEqual(try SyncJournal.pending(db, service: "new", limit: 100).first?.sequence, 32)
        }
    }

    func testFirstPostUpgradeEditUsesKnownRevisionUntilThePCSuppliesAClock() throws {
        let queue = try v8(linked: true)
        let id = UUID().uuidString
        try queue.write { db in
            try PlaylistRecord(id: id, name: "First", syncRevision: 4).save(db)
        }
        try LibraryDatabase.migrator.migrate(queue)
        try queue.write { db in
            let payload = SyncPlaylistPayload(name: "Edited", trackIds: [], songs: [])
            try SyncJournal.append(db, kind: .playlist, id: id, payload: SyncJournal.encode(payload), now: 3)
            let ops = try SyncJournal.pending(db, service: "pc", limit: 100)
            let first = try XCTUnwrap(ops.first)
            XCTAssertNil(first.stamp)
            XCTAssertEqual(first.baseRevision, 4)
            try SyncJournal.acknowledge(db, service: "pc", acks: [.init(operationId: first.operationId, entityId: id, revision: 5)], sent: ops)
            let change = SyncChange(cursor: 73, kind: .playlist, entityId: id, revision: 5, deleted: false,
                                    payload: .playlist(payload), stamp: .init(clock: ["server":5], editedAt: 4, by: "server"))
            try SyncJournal.apply(db, changes: [change], service: "pc", root: FileManager.default.temporaryDirectory)
            try SyncJournal.append(db, kind: .playlist, id: id, payload: SyncJournal.encode(payload), now: 5)
            let next = try SyncJournal.pending(db, service: "pc", limit: 100)
            XCTAssertEqual(next.first?.stamp?.clock["server"], 5)
            XCTAssertEqual(try PlaylistRecord.fetchCount(db), 1)
        }
    }

    func testFullOutboxKeepsIdentitiesOrderingAndRetries() throws {
        let queue = try v8(linked: true)
        let ids = (1...205).map { _ in UUID().uuidString }
        try queue.write { db in
            for (i,id) in ids.enumerated() {
                try OutboxRecord(operationId: id, sequence: Int64(500 + i), kind: "playlist",
                                 entityId: UUID().uuidString, baseRevision: 17,
                                 payload: #"{"name":"Lista","trackIds":[],"songs":[]}"#).save(db)
            }
        }
        try LibraryDatabase.migrator.migrate(queue)
        try queue.write { db in
            let first = try SyncJournal.pending(db, service: "pc", limit: 100)
            XCTAssertEqual(first.count, 100)
            XCTAssertEqual(first, try SyncJournal.pending(db, service: "pc", limit: 100))
            XCTAssertTrue(first.allSatisfy { $0.baseRevision == 17 && $0.stamp == nil })
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT operationId FROM sync_sent ORDER BY sequence"), ids)
            XCTAssertEqual(try Int.fetchAll(db, sql: "SELECT sequence FROM sync_sent ORDER BY sequence"), Array(500...704))
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT lastSequence FROM sync_links"), 850)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT savedAlbumsCursor FROM sync_links"), 37)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT cursor FROM sync_links"), 72)
            try SyncJournal.acknowledge(db, service: "pc", acks: first.map {
                .init(operationId: $0.operationId, entityId: $0.entityId, revision: 18)
            }, sent: first)
            XCTAssertEqual(try SyncJournal.pending(db, service: "pc", limit: 100).first?.sequence, 600)
        }
    }

    func testSharedHistoryKeepsOwnershipCursorsAndLocalAcks() throws {
        let queue = try v8(linked: true)
        try queue.write { db in
            for remote in [false,true] {
                try ListeningSessionRecord(id: UUID().uuidString, deviceId: UUID().uuidString, sequence: 9,
                                           trackKey: "youtube:abcdefghijk", entryJson: "{}", startedAt: 1, updatedAt: 20,
                                           remote: remote, syncedSequence: 7).save(db)
            }
            try ListeningRecord(id: "day:song", songId: "song", day: "day", listenedMs: 300).save(db)
        }
        try LibraryDatabase.migrator.migrate(queue)
        try queue.read { db in
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM listening_journal"), 2)
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT origin FROM listening_sources"), ["link:pc"])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT sequence FROM listening_sent"), 7)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT listenedMs FROM listening"), 300)
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT telemetryCursor FROM sync_links WHERE syncTelemetry=1"), 51)
        }
    }

    func testInterruptedMigrationRollsBackAndCanRetry() throws {
        let queue = try v8(linked: true)
        try queue.write { db in
            try db.execute(sql: "CREATE TRIGGER interrupt BEFORE DELETE ON sync_meta BEGIN SELECT RAISE(ABORT,'stop'); END")
        }
        XCTAssertThrowsError(try LibraryDatabase.migrator.migrate(queue))
        try queue.write { db in
            XCTAssertTrue(try db.tableExists("outbox"))
            XCTAssertFalse(try db.tableExists("sync_links"))
            XCTAssertNotNil(try String.fetchOne(db, sql: "SELECT value FROM sync_meta WHERE key='sync:link'"))
            try db.execute(sql: "DROP TRIGGER interrupt")
        }
        try LibraryDatabase.migrator.migrate(queue)
        XCTAssertEqual(try queue.read { try String.fetchOne($0, sql: "SELECT serviceId FROM sync_links") }, "pc")
    }

    @MainActor
    func testTokenMoveIsResumableAndIndependentOfOtherPairings() async throws {
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let old = LinkTestTokens(), pc = LinkTestTokens(), mac = LinkTestTokens()
        try old.save("old")
        try pc.save("stale")
        let store = SQLiteSyncStore(database: db, library: library, tokenStore: old, tokenFactory: { $0 == "pc" ? pc : mac })
        let prior = SyncLink(serviceId: "pc", pin: "pin", host: "host", port: 37421, name: "PC", deviceId: "p", token: "old")
        try await db.writer.write { database in
            try SyncJournal.save(database, prior, kind: .pc)
            try database.execute(sql: "UPDATE sync_links SET legacyToken=1")
        }
        let restored = await store.link("pc")
        XCTAssertEqual(restored, prior)
        XCTAssertNil(try old.load())
        XCTAssertEqual(try pc.load(), "old")
        await store.saveLink(SyncLink(serviceId: "mac", kind: .mac, pin: "pin", host: "mac", port: 37421,
                                      name: "Mac", deviceId: "m", token: "new"))
        let all = await store.links()
        XCTAssertEqual(Set(all.map(\.kind)), [.mac,.pc])
        let list = try library.createPlaylist(name: "Uno")
        let first = await store.pendingOperations(for: "pc", limit: 100)
        let second = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertNotEqual(first.first?.operationId, second.first?.operationId)
        try library.renamePlaylist(id: list.id, name: "Dos")
        let retry = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertEqual(first, retry)
        await store.removeLink("pc")
        XCTAssertNil(try pc.load())
        XCTAssertEqual(try mac.load(), "new")
        let remaining = await store.links()
        XCTAssertEqual(remaining.map(\.serviceId), ["mac"])
        await store.removeLink("mac")
    }

    #if os(macOS)
    func testMacTokenPermissions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let account = MacSyncTokenStore(root: root, serviceId: "../test")
        try account.save("first")
        try account.save("second")
        XCTAssertEqual(try account.load(), "second")
        let path = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
        let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        try account.delete()
        XCTAssertNil(try account.load())
    }
    #endif
}
