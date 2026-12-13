import Foundation
import GRDB
import XCTest
@testable import Openfy

private final class FakeTokenStore: SyncTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private(set) var saveCallCount = 0

    init(initialToken: String? = nil) {
        self.token = initialToken
    }

    func save(_ token: String) throws {
        lock.withLock {
            self.token = token
            self.saveCallCount += 1
        }
    }

    func load() throws -> String? {
        lock.withLock { token }
    }

    func delete() throws {
        lock.withLock { token = nil }
    }
}

final class SQLiteSyncStoreTests: XCTestCase {
    private let validPin = "l+bikX5CVfuXi2cxnp1zlRjZMiFfxXexF18KBu7zGjk="
    private let serviceId = "6f1c2b0e-5d4a-4c3b-9a8e-1f2d3c4b5a69"
    private let deviceId = "11111111-2222-4333-8444-555555555555"
    private let secretToken = "super-secret-bearer-token-0123456789"

    @MainActor
    private func makeFixture() throws -> (LibraryDatabase, LibraryRepository, SQLiteSyncStore, FakeTokenStore) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-sync-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        let tokenStore = FakeTokenStore()
        let store = SQLiteSyncStore(database: db, library: repo, tokenStore: tokenStore)
        return (db, repo, store, tokenStore)
    }

    private func sampleLink(syncTelemetry: Bool = false) -> SyncLink {
        SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: secretToken,
            cursor: 4,
            telemetryCursor: 2,
            syncLibrary: true,
            syncTelemetry: syncTelemetry,
            telemetryConfirmedAt: 0,
            preferencesUpdatedAt: 100
        )
    }

    private func sampleSong(videoId: String = "dQw4w9WgXcQ", title: String = "Never Gonna Give You Up") -> YouTubeSong {
        YouTubeSong(
            videoId: videoId,
            title: title,
            artists: ["Rick Astley"],
            album: "Whenever You Need Somebody",
            artwork: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
            duration: 213
        )
    }

    @MainActor
    func testLinkStoredInSyncMetaWithoutToken() async throws {
        let (db, _, store, tokenStore) = try makeFixture()
        let expected = sampleLink()

        await store.saveLink(expected)

        // Token must live only in the token store, never in SQLite sync_meta.
        XCTAssertEqual(try tokenStore.load(), secretToken)
        let rawMeta: String? = try await db.writer.read { db in
            try String.fetchOne(
                db,
                sql: "SELECT value FROM sync_meta WHERE key = ?",
                arguments: [SQLiteSyncStore.linkMetaKey]
            )
        }
        let metaJson = try XCTUnwrap(rawMeta)
        XCTAssertFalse(metaJson.contains(secretToken))
        XCTAssertFalse(metaJson.contains("\"token\""))

        let loaded = await store.link()
        XCTAssertEqual(loaded, expected)

        // If the Keychain token is missing, link() must return nil.
        try tokenStore.delete()
        let missingTokenLink = await store.link()
        XCTAssertNil(missingTokenLink)
    }

    @MainActor
    func testTelemetryDisabledByDefaultAndToggleUpdatesState() async throws {
        let (_, _, store, _) = try makeFixture()

        let unlinkedTelemetry = await store.telemetryEnabled()
        XCTAssertFalse(unlinkedTelemetry)

        await store.saveLink(sampleLink(syncTelemetry: false))
        let initialTelemetry = await store.telemetryEnabled()
        XCTAssertFalse(initialTelemetry)

        let enabledLink = await store.setTelemetryEnabled(true)
        XCTAssertEqual(enabledLink?.syncTelemetry, true)
        XCTAssertEqual(enabledLink?.telemetryCursor, 0)
        XCTAssertGreaterThan(enabledLink?.preferencesUpdatedAt ?? 0, 100)
        XCTAssertGreaterThan(enabledLink?.telemetryConfirmedAt ?? 0, 0)
        let afterEnable = await store.telemetryEnabled()
        XCTAssertTrue(afterEnable)

        let disabledLink = await store.setTelemetryEnabled(false)
        XCTAssertEqual(disabledLink?.syncTelemetry, false)
        let afterDisable = await store.telemetryEnabled()
        XCTAssertFalse(afterDisable)
    }

    @MainActor
    func testApplyRemoteChangesDoesNotEnqueueOutbox() async throws {
        let (_, repo, store, _) = try makeFixture()
        let song = sampleSong(videoId: "abc12345678", title: "Remota")
        let playlistId = UUID().uuidString.lowercased()

        let changes: [SyncChange] = [
            SyncChange(
                cursor: 1,
                kind: .favorite,
                entityId: SongRecord.youtubeId(song.videoId),
                revision: 2,
                deleted: false,
                payload: .favorite(SyncFavoritePayload(song: song, favorite: true))
            ),
            SyncChange(
                cursor: 2,
                kind: .playlist,
                entityId: playlistId,
                revision: 5,
                deleted: false,
                payload: .playlist(SyncPlaylistPayload(
                    name: "Desde Windows",
                    trackIds: [SongRecord.youtubeId(song.videoId)],
                    songs: [song]
                ))
            ),
        ]

        await store.apply(changes)

        let pending = await store.pendingOperations(limit: 50)
        XCTAssertTrue(pending.isEmpty)

        let savedSong = repo.song(id: SongRecord.youtubeId(song.videoId))
        XCTAssertEqual(savedSong?.title, "Remota")
        XCTAssertEqual(savedSong?.favorite, true)
        XCTAssertEqual(savedSong?.saved, true)

        let playlistSongs = repo.playlistSongs(id: playlistId)
        XCTAssertEqual(playlistSongs.map(\.id), [SongRecord.youtubeId(song.videoId)])
    }

    @MainActor
    func testUnlinkClearsTokenLinkCursorsRevisionsAndRemoteSessionsPreservingOutbox() async throws {
        let (db, repo, store, tokenStore) = try makeFixture()
        await store.saveLink(sampleLink(syncTelemetry: true))

        // Enqueue a local outbox operation.
        _ = try repo.createPlaylist(name: "Pendiente")
        let beforeOps = await store.pendingOperations(limit: 50)
        XCTAssertEqual(beforeOps.count, 1)

        // Apply a remote change to populate revision:* in sync_meta.
        let remoteSong = sampleSong(videoId: "xyz98765432", title: "De PC")
        await store.apply([
            SyncChange(
                cursor: 1,
                kind: .favorite,
                entityId: SongRecord.youtubeId(remoteSong.videoId),
                revision: 1,
                deleted: false,
                payload: .favorite(SyncFavoritePayload(song: remoteSong, favorite: true))
            ),
        ])

        // Apply a remote listening session.
        let remoteSession = ListeningSessionWire(
            id: UUID().uuidString.lowercased(),
            deviceId: UUID().uuidString.lowercased(),
            sequence: 1,
            entry: .youtube(remoteSong),
            startedAt: 1_700_000_000_000,
            updatedAt: 1_700_000_200_000,
            durationMs: 213_000,
            listenedMs: 200_000,
            days: ["2026-12-10": 200_000],
            qualifiedAt: 1_700_000_195_000,
            context: .song
        )
        await store.applyRemoteSessions([remoteSession])

        // Unlink via SyncClient-equivalent sequence.
        await store.saveLink(nil)
        await store.purgeRemoteSessions()

        XCTAssertNil(try tokenStore.load())
        let clearedLink = await store.link()
        XCTAssertNil(clearedLink)
        // Outbox is preserved across unlink, matching Android behavior.
        let afterOps = await store.pendingOperations(limit: 50)
        XCTAssertEqual(afterOps.count, 1)

        let remainingMetaKeys: [String] = try await db.writer.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT key FROM sync_meta WHERE key = ? OR key = 'cursor' OR key LIKE 'revision:%'",
                arguments: [SQLiteSyncStore.linkMetaKey]
            )
        }
        XCTAssertTrue(remainingMetaKeys.isEmpty)

        let remoteCount: Int = try await db.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM listening_sessions WHERE remote = 1") ?? 0
        }
        XCTAssertEqual(remoteCount, 0)

        let listeningCount: Int = try await db.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM listening") ?? 0
        }
        XCTAssertEqual(listeningCount, 0)
    }

    @MainActor
    func testCommitExchangeLinkIsConditionalAndMergesConcurrentPreferencesWithoutRewritingKeychain() async throws {
        let (_, _, store, tokenStore) = try makeFixture()
        await store.saveLink(sampleLink(syncTelemetry: false))
        XCTAssertEqual(tokenStore.saveCallCount, 1)

        // User toggles telemetry ON while an exchange with older server preferences is in flight.
        let toggled = await store.setTelemetryEnabled(true)
        XCTAssertEqual(toggled?.syncTelemetry, true)
        XCTAssertEqual(tokenStore.saveCallCount, 1)

        let staleServerPrefs = SyncPreferences(
            syncLibrary: true,
            syncTelemetry: false,
            telemetryConfirmedAt: 0,
            preferencesUpdatedAt: 100
        )
        let committed = await store.commitExchangeLink(
            expectedDeviceId: deviceId,
            cursor: 9,
            telemetryCursor: 5,
            incomingPreferences: staleServerPrefs
        )
        XCTAssertEqual(committed?.syncTelemetry, true)
        XCTAssertEqual(committed?.cursor, 9)
        XCTAssertEqual(tokenStore.saveCallCount, 1)

        // After unlink, commitExchangeLink must not resurrect the link.
        await store.saveLink(nil)
        let afterUnlink = await store.commitExchangeLink(
            expectedDeviceId: deviceId,
            cursor: 10,
            telemetryCursor: 6,
            incomingPreferences: staleServerPrefs
        )
        XCTAssertNil(afterUnlink)
        let storedAfter = await store.link()
        XCTAssertNil(storedAfter)
    }

    @MainActor
    func testOrphanedKeychainTokenIsDeletedOnInitAndSyncLinkExcludesTokenFromJSON() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-sync-orphan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let db = try LibraryDatabase.inMemory()
        let repo = LibraryRepository(database: db, filesRoot: root)
        let tokenStore = FakeTokenStore(initialToken: "orphaned-token-after-reinstall")

        _ = SQLiteSyncStore(database: db, library: repo, tokenStore: tokenStore)
        XCTAssertNil(try tokenStore.load())

        let encoded = try JSONEncoder().encode(sampleLink())
        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(json.contains(secretToken))
        XCTAssertFalse(json.contains("\"token\""))
    }

    @MainActor
    func testLibrarySyncToggleClearsAndReseedsOutbox() async throws {
        let (_, repo, store, _) = try makeFixture()
        await store.saveLink(sampleLink())
        _ = try repo.createPlaylist(name: "Lista")
        let initialOps = await store.pendingOperations(limit: 50)
        XCTAssertEqual(initialOps.count, 1)

        let disabled = await store.setLibrarySyncEnabled(false)
        XCTAssertEqual(disabled?.syncLibrary, false)
        let opsAfterDisable = await store.pendingOperations(limit: 50)
        XCTAssertTrue(opsAfterDisable.isEmpty)

        let reenabled = await store.setLibrarySyncEnabled(true)
        XCTAssertEqual(reenabled?.syncLibrary, true)
        XCTAssertEqual(reenabled?.cursor, 0)
        let opsAfterReenable = await store.pendingOperations(limit: 50)
        XCTAssertEqual(opsAfterReenable.count, 1)
    }
}
