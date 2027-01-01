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
        let paired = try await hub.device(tokenHash: digest)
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
        let missing = try await hub.device(tokenHash: digest)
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
        let devices = try await hub.devices()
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
    func testACancelledRequestIsNotAnEmptyListOfDevices() async throws {
        let db = try LibraryDatabase.inMemory()
        let hub = SQLiteSyncHubStore(database: db, library: LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory))
        try await hub.pair(deviceId: UUID().uuidString, name: "Phone", tokenHash: Data(repeating: 1, count: 32), now: 1)
        let request = Task { () -> Int? in
            withUnsafeCurrentTask { $0?.cancel() }
            return try? await hub.devices().count
        }
        let count = await request.value
        XCTAssertNotEqual(count, 0)
    }

    @MainActor
    func testLargeChangesTravelInSeveralPages() async throws {
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: FileManager.default.temporaryDirectory)
        let hub = SQLiteSyncHubStore(database: db, library: repo)
        let device = UUID().uuidString
        try await hub.pair(deviceId: device, name: "Phone", tokenHash: Data(repeating: 1, count: 32), now: 1)
        let text = String(repeating: "x", count: 1_500_000)
        try await db.writer.write { db in
            for _ in 0..<4 {
                let payload = try SyncJournal.encode(SyncPlaylistPayload(name: text, trackIds: [], songs: []))
                try SyncJournal.append(db, kind: .playlist, id: UUID().uuidString, payload: payload, now: 1)
            }
        }
        var cursor: Int64 = 0, pages: [Int] = [], more = true
        while more && pages.count < 5 {
            let answer = try await hub.exchange(.init(deviceId: device, cursor: cursor, operations: []), from: device, now: 2)
            pages.append(answer.changes.count)
            cursor = answer.cursor
            more = answer.hasMore
        }
        XCTAssertEqual(pages, [2, 2])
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
    func testEditWhilePullIsInFlightReturnsMergedPlaylistAndCopyToServerWithoutEcho() async throws {
        let phoneDB = try LibraryDatabase.inMemory()
        let pcDB = try LibraryDatabase.inMemory()
        let root = FileManager.default.temporaryDirectory
        let phone = LibraryRepository(database: phoneDB, filesRoot: root)
        let pc = LibraryRepository(database: pcDB, filesRoot: root)
        let store = SQLiteSyncStore(database: phoneDB, library: phone, tokenStore: LinkTestTokens())
        let hub = SQLiteSyncHubStore(database: pcDB, library: pc)
        let device = UUID().uuidString
        try await hub.pair(deviceId: device, name: "Phone", tokenHash: Data(repeating: 1, count: 32), now: 1)
        await store.saveLink(SyncLink(serviceId: "pc", pin: "pin", host: "host", port: 1,
                                      name: "PC", deviceId: device, token: "test"))
        let id = try pc.createPlaylist(name: "Base").id
        let base = try await hub.exchange(.init(deviceId: device, cursor: 0, operations: []), from: device, now: 2)
        await store.apply(base.changes, from: "pc")
        try pc.renamePlaylist(id: id, name: "A")
        let sent = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertTrue(sent.isEmpty)
        let pull = try await hub.exchange(.init(deviceId: device, cursor: base.cursor, operations: sent), from: device, now: 3)
        try phone.renamePlaylist(id: id, name: "B")
        await store.apply(pull.changes, from: "pc")

        let merged = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(Set(merged.map(\.entityId)).count, 2)
        XCTAssertTrue(merged.contains { $0.entityId == id })
        let remoteClock = try XCTUnwrap(pull.changes.first?.stamp)
        for op in merged {
            XCTAssertEqual(op.stamp?.compare(remoteClock), .newer)
            XCTAssertEqual(op.stamp, merged.first?.stamp)
        }
        let reply = try await hub.exchange(.init(deviceId: device, cursor: pull.cursor, operations: merged), from: device, now: 4)
        XCTAssertEqual(reply.changes.count, 2)
        XCTAssertTrue(reply.acknowledgements.allSatisfy { $0.conflictId == nil })
        await store.acknowledge(reply.acknowledgements, sent: merged, for: "pc")
        await store.apply(reply.changes + reply.changes, from: "pc")
        let echo = await store.pendingOperations(for: "pc", limit: 100)
        XCTAssertTrue(echo.isEmpty)
        let phoneRows = try await phoneDB.writer.read { try PlaylistRecord.fetchAll($0, sql: "SELECT * FROM playlists ORDER BY id") }
        let pcRows = try await pcDB.writer.read { try PlaylistRecord.fetchAll($0, sql: "SELECT * FROM playlists ORDER BY id") }
        XCTAssertEqual(phoneRows.count, 2)
        XCTAssertEqual(phoneRows.map(\.id), pcRows.map(\.id))
        XCTAssertEqual(phoneRows.map(\.name), pcRows.map(\.name))
        let count = try await phoneDB.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_journal") }
        XCTAssertEqual(count, 2) // Conflict copy and merged original: superseded rows are dropped.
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
                let link = SyncLink(serviceId: "peer", pin: "pin", host: "host", port: 1,
                                    name: "Peer", deviceId: "device", token: "test")
                try SyncJournal.save(db, link, kind: .pc)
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
                    // Two replicas edit opposite branches during an empty exchange. The third
                    // observes both edits through the original disordered delivery schedule.
                    if replica < 2 {
                        let local = replica + 1, remote = 3 - local
                        func change(_ index: Int) -> SyncChange {
                            let revision: Int64 = index == 0 ? 1 : 2
                            return SyncChange(cursor: revision, kind: .playlist, entityId: id, revision: revision, deleted: false,
                                              payload: .playlist(.init(name: String(index), trackIds: [], songs: [])), stamp: stamps[index])
                        }
                        try SyncJournal.apply(db, changes: [change(0)], service: link.serviceId, root: root)
                        XCTAssertTrue(try SyncJournal.pending(db, service: link.serviceId, limit: 100).isEmpty)
                        var list = try XCTUnwrap(PlaylistRecord.fetchOne(db, key: id))
                        list.name = String(local)
                        try list.save(db)
                        let payload = try LibraryRepository.playlistPayload(db: db, playlist: list)
                        try SyncJournal.append(db, kind: .playlist, id: id, payload: SyncJournal.encode(payload),
                                               now: stamps[local].editedAt, author: stamps[local].by)
                        let deliveries = packets.filter { $0 != local } + [remote,0]
                        try SyncJournal.apply(db, changes: deliveries.map(change), service: link.serviceId, root: root)
                        let outgoing = try SyncJournal.pending(db, service: link.serviceId, limit: 100)
                        XCTAssertEqual(Set(outgoing.map(\.entityId)), Set([id,copy]), "Seed \(seed)")
                        XCTAssertEqual(try SyncJournal.pending(db, service: link.serviceId, limit: 100), outgoing)
                        let acks = outgoing.map { SyncAcknowledgement(operationId: $0.operationId, entityId: $0.entityId,
                                                                      revision: $0.baseRevision + 1) }
                        try SyncJournal.acknowledge(db, service: link.serviceId, acks: acks, sent: outgoing)
                    } else {
                        for index in packets + [1,2,0] {
                            let stamp = stamps[index]
                            let op = SyncOperation(operationId: UUID().uuidString, sequence: Int64(index + 1),
                                                   kind: .playlist, entityId: id, baseRevision: 0,
                                                   payload: .playlist(.init(name: String(index), trackIds: [], songs: [])), stamp: stamp)
                            _ = try SyncJournal.resolve(db, op: op, origin: "link:" + stamp.by, author: stamp.by,
                                                        label: stamp.by, root: root, now: 4)
                        }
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

    /// 60 s on one device and 30 s on the other count a 100 s song once, but the wire only accepts plays heard whole.
    func testPlaySharedByTwoDevicesTravelsWithoutItsCount() throws {
        let song = YouTubeSong(videoId: "abcdefghijk", title: "A", artists: ["A"])
        let entry = String(decoding: try JSONEncoder().encode(ListeningEntryWire.youtube(song)), as: UTF8.self)
        let start: Int64 = 1_798_329_600_000
        func sent(_ listened: Int64) throws -> ListeningSessionWire {
            let day = SyncHistory.listeningDay(epochMs: start)
            let row = ListeningSessionRecord(id: UUID().uuidString, deviceId: UUID().uuidString, sequence: 1,
                                             trackKey: "youtube:abcdefghijk", entryJson: entry, startedAt: start,
                                             updatedAt: start + listened, durationMs: 100_000, listenedMs: listened,
                                             daysJson: "{\"\(day)\":\(listened)}", qualifiedAt: start + listened)
            return try XCTUnwrap(SyncHistory.toWireSession(row, localOnlyPlaylistIds: []))
        }
        let shared = try sent(30_000)
        XCTAssertNil(shared.qualifiedAt)
        XCTAssertEqual(shared.listenedMs, 30_000)
        XCTAssertTrue(SyncValidation.session(shared, now: start + 60_000))
        let whole = try sent(90_000)
        XCTAssertEqual(whole.qualifiedAt, start + 90_000)
        XCTAssertTrue(SyncValidation.session(whole, now: start + 90_000))
    }
}
