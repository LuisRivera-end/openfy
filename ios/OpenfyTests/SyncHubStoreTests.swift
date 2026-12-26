import Foundation
import GRDB
import XCTest
@testable import Openfy

final class SyncHubStoreTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Pair: Decodable { let request: SyncPairRequest; let response: SyncPairResponse }
        struct Round: Decodable { let request: SyncExchangeRequest; let response: SyncExchangeResponse }
        let pair: Pair
        let exchanges: [Round]
        let txt: [String:String]
    }

    @MainActor
    func testSameResponsesAsNode() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "lan-sync-contract", withExtension: "json", subdirectory: "fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let hub = SQLiteSyncHubStore(database: db, library: repo)
        let pair = fixture.pair
        let id = pair.request.deviceId
        let digest = LinkPairing.commitment(Data(pair.response.token.utf8))
        try await hub.pair(deviceId: id, name: pair.request.name, tokenHash: digest, now: 10)
        let paired = await hub.device(tokenHash: digest)
        XCTAssertEqual(paired?.id, pair.response.deviceId)
        XCTAssertEqual(paired?.name, pair.request.name)
        XCTAssertEqual(pair.response.protocolVersion, SyncProtocol.version)
        XCTAssertEqual(fixture.txt["os"], "mac")
        XCTAssertEqual(fixture.txt["link"], "1")
        for round in fixture.exchanges {
            let response = try await hub.exchange(round.request, from: id, now: 20)
            XCTAssertEqual(response, round.response)
            let encoded = try JSONEncoder().encode(response)
            XCTAssertEqual(try JSONDecoder().decode(SyncExchangeResponse.self, from: encoded), round.response)
        }
        let first = try XCTUnwrap(fixture.exchanges.first?.request.operations.first)
        for (operationID,expected) in [(first.operationId,SyncHubError.repeatedOperation),(UUID().uuidString,.sequence)] {
            let altered = SyncOperation(operationId: operationID, sequence: 1, kind: .deletePlaylist,
                                        entityId: first.entityId, baseRevision: 0, payload: .deletePlaylist)
            do {
                _ = try await hub.exchange(.init(deviceId: id, cursor: 0, operations: [altered]), from: id, now: 21)
                XCTFail("Invalid operation accepted")
            } catch { XCTAssertEqual(error as? SyncHubError, expected) }
        }
        await hub.revoke(id)
        let missing = await hub.device(tokenHash: digest)
        XCTAssertNil(missing)
    }

    @MainActor
    func testPhoneSeenThroughPCMayPairThenSupersedeItsOlderBinding() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let hub = SQLiteSyncHubStore(database: db, library: repo)
        let client = SQLiteSyncStore(database: db, library: repo, tokenStore: LinkTestTokens())
        let listening = UUID().uuidString, old = UUID().uuidString, new = UUID().uuidString
        await client.saveLink(.init(serviceId: "pc", pin: "test", host: "host", port: 37421,
                                    name: "PC", deviceId: UUID().uuidString, token: "test", syncTelemetry: true))
        let at: Int64 = 1_700_000_000_000
        let entry = YouTubeSong(videoId: "abcdefghijk", title: "Uno", artists: ["Openfy"])
        let session = ListeningSessionWire(id: UUID().uuidString, deviceId: listening, sequence: 1,
                                           entry: .youtube(entry), startedAt: at, updatedAt: at + 1000, durationMs: 120_000,
                                           listenedMs: 1000, days: [SyncHistory.listeningDay(epochMs: at): 1000], qualifiedAt: nil)
        await client.applyRemoteSessions([session], for: "pc")
        let enabled = SyncPreferences(syncTelemetry: true, telemetryConfirmedAt: 1, preferencesUpdatedAt: 1)
        for (index,id) in [old,new].enumerated() {
            try await hub.pair(deviceId: id, name: "Test", tokenHash: Data(repeating: UInt8(index), count: 32), now: Int64(index))
            let exchange = SyncExchangeRequest(deviceId: id, cursor: 0, operations: [], listeningDeviceId: listening,
                                               preferences: enabled, sessions: [session])
            let response = try await hub.exchange(exchange, from: id, now: at + 1000)
            XCTAssertEqual(response.telemetry?.accepted, [.init(id: session.id, sequence: 1)])
            XCTAssertEqual(response.telemetry?.sessions, [])
        }
        let devices = await hub.devices()
        XCTAssertEqual(devices.map(\.id), [new])
        let pending = await client.pendingSessions(limit: 100, for: "pc")
        XCTAssertTrue(pending.isEmpty)
        _ = await client.setTelemetryEnabled(false, for: "pc")
        let retained = try await db.writer.read { try Int.fetchOne($0, sql: "SELECT SUM(listenedMs) FROM listening") }
        XCTAssertEqual(retained, 1000)
        try await hub.update(new, syncLibrary: nil, syncTelemetry: false)
        let count = try await db.writer.read { try ListeningSessionRecord.fetchCount($0) }
        XCTAssertEqual(count, 0)
    }

    @MainActor
    func testLegacyConflictAndInterveningDeletePreserveLocalEntries() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let hub = SQLiteSyncHubStore(database: db, library: repo)
        let id = UUID().uuidString
        try await hub.pair(deviceId: id, name: String(repeating: "A", count: 80), tokenHash: Data(repeating: 1, count: 32), now: 10)
        let name = String(repeating: "B", count: 100)
        let list = try repo.createPlaylist(name: name)
        try await db.writer.write { try SongRecord(id: "file", title: "Local", source: "local").save($0) }
        try repo.addToPlaylist(id: list.id, songId: "file")
        let edit = SyncOperation(operationId: UUID().uuidString, sequence: 1, kind: .playlist, entityId: list.id,
                                 baseRevision: 0, payload: .playlist(.init(name: String(repeating: "C", count: 100), trackIds: [], songs: [])))
        let deletion = SyncOperation(operationId: UUID().uuidString, sequence: 2, kind: .deletePlaylist, entityId: list.id,
                                     baseRevision: 0, payload: .deletePlaylist)
        let response = try await hub.exchange(.init(deviceId: id, cursor: 0, operations: [edit,deletion]), from: id, now: 20)
        XCTAssertEqual(response.acknowledgements.compactMap(\.conflictId).count, 2)
        XCTAssertEqual(response.changes.last?.deleted, true)
        let lists = try await db.writer.read { try PlaylistRecord.fetchAll($0) }
        XCTAssertEqual(lists.count, 2)
        XCTAssertTrue(lists.allSatisfy { $0.name.utf16.count <= 100 })
        XCTAssertTrue(lists.contains { $0.entryIds == ["file"] })
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(response), as: UTF8.self).contains("\"file\""))
    }

    @MainActor
    func testPulledChangeIsForwardedOnlyToTheOtherLink() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let pc = LinkTestTokens(), mac = LinkTestTokens()
        let store: any SyncStore = SQLiteSyncStore(database: db, library: repo, tokenFactory: { $0 == "pc" ? pc : mac })
        for id in ["pc","mac"] {
            await store.saveLink(.init(serviceId: id, kind: id == "mac" ? .mac : .pc, pin: "pin", host: "host", port: 37421,
                                       name: id, deviceId: UUID().uuidString, token: id))
        }
        let change = SyncChange(cursor: 1, kind: .playlist, entityId: UUID().uuidString, revision: 1, deleted: false,
                                payload: .playlist(.init(name: "Uno", trackIds: [], songs: [])),
                                stamp: .init(clock: ["p":1], editedAt: 5, by: "p"))
        await store.apply([change,change], from: "pc")
        let echo = await store.pendingOperations(for: "pc", limit: 100)
        let forwarded = await store.pendingOperations(for: "mac", limit: 100)
        XCTAssertTrue(echo.isEmpty)
        XCTAssertEqual(forwarded.count, 1)
        XCTAssertEqual(forwarded.first?.stamp, change.stamp)
        let count = try await db.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_journal") }
        XCTAssertEqual(count, 1)
        await store.removeLink("mac")
    }

    @MainActor
    func testFailedApplyCannotAdvanceTheCursor() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let store = SQLiteSyncStore(database: db, library: repo, tokenStore: LinkTestTokens())
        let link = SyncLink(serviceId: "pc", pin: "pin", host: "host", port: 1, name: "PC", deviceId: "p", token: "test")
        await store.saveLink(link)
        let bad = SyncChange(cursor: 1, kind: .playlist, entityId: UUID().uuidString, revision: 1, deleted: false,
                             payload: .playlist(.init(name: "X", trackIds: ["youtube:abcdefghijk"], songs: [])))
        await store.apply([bad], from: "pc")
        let committed = await store.commitExchangeLink(expectedDeviceId: "p", cursor: 1, telemetryCursor: 0,
                                                       incomingPreferences: nil, for: "pc")
        XCTAssertNil(committed)
        let current = await store.link("pc")
        XCTAssertEqual(current?.cursor, 0)
    }

    func testThreeSQLiteReplicasWithReorderingLossAndRetriesOver1000Seeds() throws {
        let root = FileManager.default.temporaryDirectory
        for replica in 0..<3 {
            let database = try LibraryDatabase.inMemory()
            try database.writer.write { db in
                for seed in 1...1000 {
                    var random = UInt32(seed + 1000 * replica)
                    func pick(_ n: Int) -> Int {
                        random = random &* 1664525 &+ 1013904223
                        return Int(random >> 8) % n
                    }
                    let id = String(format: "00000000-0000-4000-8000-%012d", seed)
                    let stamps = [
                        SyncStamp(clock: ["p":1], editedAt: 1, by: "p"),
                        SyncStamp(clock: ["p":2], editedAt: 2, by: "p"),
                        SyncStamp(clock: ["p":1,"m":1], editedAt: 3, by: "m")
                    ]
                    let copy = try stamps[1].conflictID(entity: id, other: stamps[2])
                    var packets = [0,1,2,1,2,0]
                    for i in packets.indices.reversed() { packets.swapAt(i, pick(i + 1)) }
                    packets.removeLast(pick(6))
                    // The last two versions eventually arrive, then the stale ancestor is replayed.
                    for index in packets + [1,2,0] {
                        let stamp = stamps[index]
                        let op = SyncOperation(operationId: UUID().uuidString, sequence: Int64(index + 1),
                                               kind: .playlist, entityId: id, baseRevision: 0,
                                               payload: .playlist(.init(name: String(index), trackIds: [], songs: [])), stamp: stamp)
                        _ = try SyncJournal.resolve(db, op: op, origin: "link:" + stamp.by, author: stamp.by,
                                                    label: stamp.by, root: root, now: 4)
                    }
                    let row = try XCTUnwrap(Row.fetchOne(db, sql: "SELECT * FROM sync_entities WHERE entityId=?", arguments: [id]))
                    XCTAssertEqual(try SyncJournal.change(row).stamp, stamps[1].merged(stamps[2]), "Seed \(seed)")
                    XCTAssertEqual(try PlaylistRecord.fetchOne(db, key: id)?.name, "2")
                    XCTAssertEqual(try PlaylistRecord.fetchOne(db, key: copy)?.name, "1 (conflicto p)")
                }
                XCTAssertEqual(try PlaylistRecord.fetchCount(db), 2000)
            }
        }
    }

    @MainActor
    func testAlbumsPageTombstoneStaleRetryAndInvalidRows() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let hub = SQLiteSyncHubStore(database: db, library: repo)
        let id = UUID().uuidString
        try await hub.pair(deviceId: id, name: "Phone", tokenHash: Data(repeating: 1, count: 32), now: 1)
        let song = YouTubeSong(videoId: "abcdefghijk", title: "A", artists: ["A"])
        let albums = (1...21).map { number in
            SavedAlbumWire(SavedAlbumRecord(id: "a\(number)", title: "Test", artists: [], artwork: nil, year: nil,
                                             songs: [song], savedAt: 1, updatedAt: 1))
        }
        var invalid = albums[0]
        invalid.title = ""
        invalid.updatedAt = 3
        let request = SyncExchangeRequest(deviceId: id, cursor: 0, operations: [], savedAlbums: albums + [invalid], savedAlbumsCursor: 0)
        let first = try await hub.exchange(request, from: id, now: 2)
        XCTAssertEqual(first.savedAlbums?.accepted.count, 22)
        XCTAssertEqual(first.savedAlbums?.changes, Array(albums.prefix(20)))
        XCTAssertEqual(first.savedAlbums?.hasMore, true)
        var deleted = albums[0]
        deleted.updatedAt = 2
        deleted.deleted = true
        let retry = SyncExchangeRequest(deviceId: id, cursor: 0, operations: [], savedAlbums: [deleted,albums[0]], savedAlbumsCursor: 20)
        let second = try await hub.exchange(retry, from: id, now: 3)
        deleted.songs = []
        XCTAssertEqual(second.savedAlbums?.changes, [albums[20],deleted])
        XCTAssertEqual(second.savedAlbums?.hasMore, false)
        XCTAssertEqual(second.savedAlbums?.cursor, 22)
    }
}
