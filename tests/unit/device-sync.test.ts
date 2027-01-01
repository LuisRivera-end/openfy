import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer, request as httpRequest } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import Database from 'better-sqlite3'
import { createApp, createEvent, createError, createRouter, eventHandler, getHeader, readValidatedBody, toNodeListener } from 'h3'
import { closeDatabase, dataPaths, getDatabase, libraryConnection, librarySchema } from '../../server/database'
import {
  applyPortable,
  authenticateDevice,
  capturePlaylist,
  createPairing,
  exchangeSync,
  listSyncDevices,
  pairDevice,
  privateLanIps,
  revokeSyncDevice,
  SyncError,
  updateSyncDevice,
} from '../../server/utils/device-sync'
import { saveYouTubeSong } from '../../server/utils/saved-music'
import {
  ingestListening,
  listeningSessionSchema,
  listeningStats,
  mostPlayed,
  recentlyPlayed,
  wireListeningSessionSchema,
} from '../../server/utils/telemetry'
import { clearRecapCache, recapPeriods, recapSummary } from '../../server/utils/recap'
import { notifyDesktop } from '../../server/utils/desktop-events'
import { requireLoopback } from '../../server/utils/loopback'
import { isValidPairingCode, parsePairingPayload } from '../../shared/utils/lan-sync'
import { listeningDay } from '../../shared/utils/telemetry'
import type { ListeningSessionWire, SyncOperation } from '../../shared/types/sync'
import type { ListeningSession } from '../../shared/types/telemetry'
import contractFixture from '../fixtures/lan-sync-contract.json'
import recapFixture from '../fixtures/recap-contract.json'

let root: string
const originalOrigin = process.env.OPENFY_ORIGIN
const originalData = process.env.OPENFY_DATA_DIR
const originalLanMode = process.env.OPENFY_SYNC_LAN
const originalServiceId = process.env.OPENFY_SYNC_SERVICE_ID
const originalPin = process.env.OPENFY_SYNC_PIN
const originalPort = process.env.OPENFY_SYNC_PORT
const originalName = process.env.OPENFY_SYNC_NAME

const serviceId = randomUUID()
const testPin = contractFixture.pin.cases[0]!.pin
const id = randomUUID()
const deviceId = randomUUID()
const a = { videoId: 'abcdefghijk', title: 'Canción A', artists: ['Openfy'], album: null, artwork: null, duration: 120 }
const b = { ...a, videoId: '12345678901', title: 'Canción B' }
let token = ''
let sequence = 0
const operation = (
  kind: SyncOperation['kind'],
  entityId: string,
  payload: SyncOperation['payload'],
  baseRevision = 0,
): SyncOperation => ({ operationId: randomUUID(), sequence: ++sequence, kind, entityId, payload, baseRevision })

function configureDesktopEnv(mode: 'desktop' | 'off' = 'desktop') {
  process.env.OPENFY_SYNC_LAN = mode
  process.env.OPENFY_SYNC_SERVICE_ID = serviceId
  process.env.OPENFY_SYNC_PIN = testPin
  process.env.OPENFY_SYNC_PORT = '37421'
  process.env.OPENFY_SYNC_NAME = 'PC-TEST'
}

function restoreEnv(key: string, value: string | undefined) {
  if (value === undefined) delete process.env[key]
  else process.env[key] = value
}

beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-sync-'))
  process.env.OPENFY_DATA_DIR = root
  delete process.env.OPENFY_ORIGIN
  configureDesktopEnv('desktop')
})

afterAll(async () => {
  closeDatabase()
  restoreEnv('OPENFY_DATA_DIR', originalData)
  restoreEnv('OPENFY_ORIGIN', originalOrigin)
  restoreEnv('OPENFY_SYNC_LAN', originalLanMode)
  restoreEnv('OPENFY_SYNC_SERVICE_ID', originalServiceId)
  restoreEnv('OPENFY_SYNC_PIN', originalPin)
  restoreEnv('OPENFY_SYNC_PORT', originalPort)
  restoreEnv('OPENFY_SYNC_NAME', originalName)
  await rm(root, { recursive: true, force: true })
})

describe('Android private synchronization', () => {
  it('migrates additively to schema 14 and pairs without OPENFY_ORIGIN', () => {
    expect(librarySchema()).toBe(14)

    process.env.OPENFY_SYNC_LAN = 'off'
    expect(() => createPairing()).toThrow(/red local/)
    configureDesktopEnv('desktop')

    const pairing = createPairing(1000)
    expect(isValidPairingCode(pairing.code)).toBe(true)
    expect(pairing.code).toMatch(/^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}$/)
    expect(pairing.qr.size).toBeGreaterThan(0)
    expect(pairing.qr.modules).toHaveLength(pairing.qr.size * pairing.qr.size)
    expect(pairing.qr.modules).toMatch(/^[01]+$/)
    expect(pairing.lan.available).toBe(true)
    expect(pairing.lan.serviceId).toBe(serviceId)
    expect(pairing.lan.ips.length).toBeGreaterThan(0)
    expect(parsePairingPayload(pairing.payload)?.id).toBe(serviceId)

    try {
      pairDevice(pairing.code, randomUUID(), 'Caducado', pairing.expiresAt)
      expect.unreachable('Expected expired code error')
    } catch (error) {
      expect(error).toBeInstanceOf(SyncError)
      expect((error as SyncError).statusCode).toBe(400)
      expect((error as SyncError).message).toMatch(/caduc/i)
    }

    const fresh = createPairing()
    const paired = pairDevice(fresh.code.toLowerCase().replace('-', ' '), deviceId, 'Android de prueba')
    token = paired.token
    expect(paired.serviceId).toBe(serviceId)
    expect(paired.name).toBe('PC-TEST')
    expect(paired.protocol).toBe(1)

    expect(() => pairDevice(fresh.code, randomUUID(), 'Repetido')).toThrow()
    expect(() => authenticateDevice('invalid', deviceId)).toThrow()
    expect(() => authenticateDevice(token, randomUUID())).toThrow()
  })

  it('matches the shared pair and complete exchange responses, including delayed and replayed edits', async () => {
    const previous = process.env.OPENFY_DATA_DIR
    const isolated = await mkdtemp(join(tmpdir(), 'openfy-link-'))
    closeDatabase()
    try {
      process.env.OPENFY_DATA_DIR = isolated
      const { pair, exchanges } = contractFixture
      process.env.OPENFY_SYNC_SERVICE_ID = pair.response.serviceId
      process.env.OPENFY_SYNC_NAME = pair.response.name
      const paired = pairDevice(createPairing().code, pair.request.deviceId, pair.request.name)
      expect(paired.token).toMatch(/^[A-Za-z0-9_-]{43}$/)
      expect({ ...paired, token: pair.response.token }).toEqual(pair.response)
      for (const { request, response } of exchanges) {
        const result = exchangeSync(request.deviceId, paired.token, request.cursor, request.operations as SyncOperation[], request)
        expect(result).toEqual(response)
      }
      const file = join(isolated, 'openfy.sqlite')
      closeDatabase()
      const old = new Database(file)
      old.exec('ALTER TABLE sync_changes DROP COLUMN stamp; ALTER TABLE sync_entities DROP COLUMN stamp; DROP TABLE sync_identity; PRAGMA user_version = 13')
      old.close()
      expect(librarySchema()).toBe(14)
      const before = libraryConnection().prepare('SELECT * FROM sync_changes ORDER BY cursor').all()
      expect(before).toHaveLength(3)
      expect(before.every(row => !!(row as { stamp: string }).stamp)).toBe(true)
      closeDatabase()
      const half = new Database(file)
      half.exec('ALTER TABLE sync_entities DROP COLUMN stamp; PRAGMA user_version = 13')
      half.close()
      expect(librarySchema()).toBe(14)
      expect(libraryConnection().prepare('SELECT * FROM sync_changes ORDER BY cursor').all()).toEqual(before)
    } finally {
      closeDatabase()
      configureDesktopEnv()
      restoreEnv('OPENFY_DATA_DIR', previous)
      await rm(isolated, { recursive: true, force: true })
    }
  })

  it('replaces only YouTube slots and preserves all local order', () => {
    expect(applyPortable(['local-1', 'youtube:abcdefghijk', 'local-2', 'youtube:12345678901', 'local-3'], ['youtube:12345678901', 'youtube:abcdefghijk', 'youtube:ABCDEFGHIJK']))
      .toEqual(['local-1', 'youtube:12345678901', 'local-2', 'youtube:abcdefghijk', 'youtube:ABCDEFGHIJK', 'local-3'])
    expect(applyPortable(['local-1', 'youtube:abcdefghijk', 'local-2'], [])).toEqual(['local-1', 'local-2'])
    expect(applyPortable(['local-1'], ['youtube:abcdefghijk'])).toEqual(['local-1', 'youtube:abcdefghijk'])
  })

  it('synchronizes only portable references and makes retries idempotent after reopening', () => {
    saveYouTubeSong({ song: a, favorite: true })
    saveYouTubeSong({ song: b })
    libraryConnection().prepare('INSERT INTO playlists(id,name,track_ids,revision,updated_at) VALUES(?,?,?,1,1)').run(id, 'Mixta', JSON.stringify(['local-1', 'youtube:abcdefghijk', 'local-2']))
    const revision = capturePlaylist(id)
    const op = operation('playlist', id, { name: 'Compartida', trackIds: ['youtube:12345678901', 'youtube:abcdefghijk'], songs: [b, a] }, revision)
    const first = exchangeSync(deviceId, token, 0, [op])
    const shared = first.changes.findLast(change => change.entityId === id)!
    expect(JSON.stringify(shared)).not.toContain('local-')
    expect(libraryConnection().prepare('SELECT track_ids FROM playlists WHERE id=?').get(id)).toEqual({ track_ids: JSON.stringify(['local-1', 'youtube:12345678901', 'youtube:abcdefghijk', 'local-2']) })
    closeDatabase()
    expect(exchangeSync(deviceId, token, first.cursor, [op]).acknowledgements).toEqual(first.acknowledgements)
    expect(() => exchangeSync(deviceId, token, 0, [{ ...op, payload: { name: 'Alterada', trackIds: [], songs: [] } }])).toThrow(/diferentes/)
  })

  it('keeps simultaneous playlist edits as a conflict copy', () => {
    const result = exchangeSync(deviceId, token, 0, [operation('playlist', id, { name: 'Editada offline', trackIds: ['youtube:abcdefghijk'], songs: [a] }, 0)])
    expect(result.acknowledgements[0]?.conflictId).toBeTruthy()
    expect(libraryConnection().prepare('SELECT name FROM playlists WHERE id=?').get(id)).toEqual({ name: 'Compartida' })
    expect(libraryConnection().prepare('SELECT name FROM playlists WHERE id=?').get(result.acknowledgements[0]!.conflictId!)).toEqual({ name: 'Editada offline (conflicto Android de prueba)' })
  })

  it('clamps conflict copy name to 100 UTF-16 characters with long playlist and device names', () => {
    const longDeviceId = randomUUID()
    const longDeviceName = 'iPhone 16 Pro Max de Alejandro con un nombre muy largo para probar recorte'
    const longPairing = createPairing()
    const longToken = pairDevice(longPairing.code, longDeviceId, longDeviceName).token
    const longPlaylistName = `${'A'.repeat(46)}   ${'B'.repeat(51)}`
    expect(longPlaylistName).toHaveLength(100)

    const result = exchangeSync(longDeviceId, longToken, 0, [
      {
        operationId: randomUUID(),
        sequence: 1,
        kind: 'playlist',
        entityId: id,
        baseRevision: 0,
        payload: { name: longPlaylistName, trackIds: ['youtube:abcdefghijk'], songs: [a] },
      },
    ])
    const conflictId = result.acknowledgements[0]?.conflictId
    expect(conflictId).toBeTruthy()
    const row = libraryConnection().prepare('SELECT name FROM playlists WHERE id=?').get(conflictId) as { name: string }
    const expectedLabel = longDeviceName.trim().slice(0, 40)
    const expectedSuffix = ` (conflicto ${expectedLabel})`
    expect(row.name.length).toBeLessThanOrEqual(100)
    expect(row.name.endsWith(expectedSuffix)).toBe(true)
    expect(row.name).toBe(`${'A'.repeat(46)}${expectedSuffix}`)
    expect(row.name).not.toContain('  (conflicto')
    // Follow-up exchange must succeed with the stored conflict playlist name.
    const followUp = exchangeSync(longDeviceId, longToken, 0, [])
    expect(followUp.changes.some(change => change.entityId === conflictId)).toBe(true)
  })

  it('splits changes by size so that a phone can always read the answer', () => {
    const db = libraryConnection()
    const start = (db.prepare('SELECT MAX(cursor) AS cursor FROM sync_changes').get() as { cursor: number }).cursor
    const insert = db.prepare("INSERT INTO sync_changes(kind,entity_id,revision,deleted,payload,device_id) VALUES('playlist',?,1,0,?,'pc')")
    const ids = Array.from({ length: 4 }, () => randomUUID())
    for (const entity of ids) insert.run(entity, JSON.stringify({ name: 'x'.repeat(1_500_000), trackIds: [], songs: [] }))
    const first = exchangeSync(deviceId, token, start, [])
    expect(first.changes).toHaveLength(2)
    expect(first.hasMore).toBe(true)
    const second = exchangeSync(deviceId, token, first.cursor, [])
    expect(second.changes.map(change => change.entityId)).toEqual(ids.slice(2))
    expect(second.hasMore).toBe(false)
    for (const entity of ids) db.prepare('DELETE FROM sync_changes WHERE entity_id=?').run(entity)
  })
  it('deletes the shared projection while preserving local music in an excluded playlist', () => {
    const current = libraryConnection().prepare("SELECT revision FROM sync_entities WHERE kind='playlist' AND entity_id=?").get(id) as { revision: number }
    exchangeSync(deviceId, token, 0, [operation('deletePlaylist', id, {}, current.revision)])
    expect(libraryConnection().prepare('SELECT 1 FROM playlists WHERE id=?').get(id)).toBeUndefined()
    const local = libraryConnection().prepare("SELECT id,track_ids FROM playlists WHERE name='Compartida (local)'").get() as { id: string; track_ids: string }
    expect(JSON.parse(local.track_ids)).toEqual(['local-1', 'local-2'])
    expect(exchangeSync(deviceId, token, 0, []).changes.some(change => change.entityId === local.id)).toBe(false)
  })

  it('recognizes a retried operation with reordered clock components after restart', () => {
    const op: SyncOperation = { ...operation('playlist', randomUUID(), { name: 'Orden', trackIds: [], songs: [] }),
      stamp: { clock: { phone: 1, mac: 2 }, by: 'phone', editedAt: 24 } }
    const first = exchangeSync(deviceId, token, 0, [op])
    closeDatabase()
    const retry = { ...op, stamp: { clock: { mac: 2, phone: 1 }, by: 'phone', editedAt: 24 } }
    expect(exchangeSync(deviceId, token, first.cursor, [retry]).acknowledgements).toEqual(first.acknowledgements)
    expect(() => exchangeSync(deviceId, token, first.cursor, [{ ...op, stamp: { ...retry.stamp, editedAt: 25 } }])).toThrow(/diferentes/)
  })

  it('uses server acceptance order for favorites and rejects revoked devices', () => {
    exchangeSync(deviceId, token, 0, [operation('favorite', 'youtube:abcdefghijk', { song: a, favorite: false })])
    expect(libraryConnection().prepare('SELECT favorite FROM youtube_songs WHERE video_id=?').get(a.videoId)).toEqual({ favorite: 0 })
    revokeSyncDevice(deviceId)
    expect(() => exchangeSync(deviceId, token, 0, [])).toThrow(/revocado/)
  })

  it('migrates v9 database to v10 idempotently and backfills listening_changes', async () => {
    const migDir = await mkdtemp(join(tmpdir(), 'openfy-mig10-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = migDir
      expect(librarySchema()).toBe(14)
      const filename = join(dataPaths().root, 'openfy.sqlite')
      const seededSessionId = randomUUID()
      const seededDeviceId = randomUUID()
      const now = Date.now()
      const session: ListeningSession = {
        id: seededSessionId,
        deviceId: seededDeviceId,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 100000,
        updatedAt: now - 1000,
        durationMs: 100000,
        listenedMs: 95000,
        days: { [listeningDay(now)]: 95000 },
        qualifiedAt: now - 5000,
      }
      ingestListening([session])
      closeDatabase()

      const v9 = new Database(filename)
      v9.exec(`
        DROP TABLE listening_changes;
        ALTER TABLE sync_devices DROP COLUMN sync_library;
        ALTER TABLE sync_devices DROP COLUMN sync_telemetry;
        ALTER TABLE sync_devices DROP COLUMN telemetry_confirmed_at;
        ALTER TABLE sync_devices DROP COLUMN preferences_updated_at;
        ALTER TABLE sync_devices DROP COLUMN telemetry_cursor;
        ALTER TABLE sync_devices DROP COLUMN listening_device_id;
        PRAGMA user_version = 9;
      `)
      v9.close()

      expect(librarySchema()).toBe(14)
      const conn = libraryConnection()
      const cols = (conn.pragma('table_info(sync_devices)') as { name: string }[]).map(c => c.name)
      expect(cols).toEqual(expect.arrayContaining([
        'sync_library', 'sync_telemetry', 'telemetry_confirmed_at',
        'preferences_updated_at', 'telemetry_cursor', 'listening_device_id',
      ]))
      const changes = conn.prepare('SELECT session_id, device_id FROM listening_changes').all() as { session_id: string; device_id: string }[]
      expect(changes).toEqual([{ session_id: seededSessionId, device_id: seededDeviceId }])

      // Re-running v10 migration on a half-migrated DB (version 9, columns present) must remain idempotent.
      closeDatabase()
      const half = new Database(filename)
      half.pragma('user_version = 9')
      half.close()
      expect(librarySchema()).toBe(14)
      const changesAfter = libraryConnection().prepare('SELECT session_id FROM listening_changes').all()
      expect(changesAfter).toHaveLength(1)
    } finally {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(migDir, { recursive: true, force: true })
    }
  })

  it('merges preferences, enforces syncLibrary=false (409), and handles bidirectional portable telemetry and purge', async () => {
    const telDir = await mkdtemp(join(tmpdir(), 'openfy-sync-tel-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = telDir
      const db = libraryConnection()
      const phoneSyncId = randomUUID()
      const phoneListeningId = randomUUID()
      const pcListeningId = randomUUID()
      const localTrackId = randomUUID()
      const localAssetId = randomUUID()
      const localHash = '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08'

      db.prepare('INSERT INTO assets(id,filename,mime,bytes,hash,variant) VALUES(?,?,?,?,?,?)').run(
        localAssetId, `${localAssetId}.mp3`, 'audio/mpeg', 1000, localHash, 'original',
      )
      db.prepare('INSERT INTO tracks(id,hash,metadata,original_id,favorite,conversion) VALUES(?,?,?,?,0,?)').run(
        localTrackId,
        localHash,
        JSON.stringify({
          id: localTrackId,
          title: 'Canción Local PC',
          artist: 'Artista PC',
          albumArtist: 'Artista PC',
          album: 'Álbum PC',
          albumId: 'abcdef0123456789abcdef01',
          duration: 200,
          trackNumber: 1,
          disc: 1,
          year: 2026,
          format: 'MP3',
          artwork: null,
          palette: ['#111111', '#222222', '#333333'],
          addedAt: 1000,
        }),
        localAssetId,
        'ready',
      )

      const pairing = createPairing()
      const phoneToken = pairDevice(pairing.code, phoneSyncId, 'Pixel').token
      expect(listSyncDevices().devices).toHaveLength(1)

      // Turn library sync off: operations must be ignored (no 409) while preferences are merged and saved.
      const disabledLib = updateSyncDevice(phoneSyncId, { syncLibrary: false }, 500)
      expect(disabledLib.syncLibrary).toBe(false)
      expect(disabledLib.preferencesUpdatedAt).toBe(500)

      const disabledOpResult = exchangeSync(
        phoneSyncId,
        phoneToken,
        0,
        [
          { operationId: randomUUID(), sequence: 1, kind: 'favorite', entityId: `youtube:${a.videoId}`, baseRevision: 0, payload: { song: a, favorite: true } },
        ],
        {
          listeningDeviceId: phoneListeningId,
          preferences: { syncLibrary: false, syncTelemetry: true, telemetryConfirmedAt: 600, preferencesUpdatedAt: 600 },
        },
      )
      expect(disabledOpResult.acknowledgements).toEqual([])
      expect(disabledOpResult.changes).toEqual([])
      expect(disabledOpResult.cursor).toBe(0)
      expect(disabledOpResult.hasMore).toBe(false)
      expect(disabledOpResult.preferences).toEqual({
        syncLibrary: false,
        syncTelemetry: true,
        telemetryConfirmedAt: 600,
        preferencesUpdatedAt: 600,
      })
      expect(db.prepare('SELECT 1 FROM youtube_songs WHERE video_id=?').get(a.videoId)).toBeUndefined()
      expect(db.prepare('SELECT COUNT(*) AS count FROM sync_operations').get()).toEqual({ count: 0 })

      // PC update uses Math.max(now, stored + 1) so it wins the next merge even if clock is behind stored preferencesUpdatedAt.
      const pcResetTelemetry = updateSyncDevice(phoneSyncId, { syncTelemetry: false }, 550)
      expect(pcResetTelemetry.syncTelemetry).toBe(false)
      expect(pcResetTelemetry.preferencesUpdatedAt).toBe(601)

      // When preferences tie on preferencesUpdatedAt, stored wins; newer incoming wins.
      const tieResult = exchangeSync(phoneSyncId, phoneToken, 0, [], {
        listeningDeviceId: phoneListeningId,
        preferences: { syncLibrary: true, syncTelemetry: true, telemetryConfirmedAt: 601, preferencesUpdatedAt: 601 },
      })
      expect(tieResult.preferences.syncLibrary).toBe(false)
      expect(tieResult.preferences.syncTelemetry).toBe(false)
      expect(tieResult.telemetry).toEqual({ accepted: [], sessions: [], cursor: 0, hasMore: false })

      // Reject changing listeningDeviceId once fixed.
      expect(() => exchangeSync(phoneSyncId, phoneToken, 0, [], { listeningDeviceId: randomUUID() })).toThrow()

      // An OLDER pairing cannot take a listeningDeviceId held by a newer live row.
      const collisionPairing = createPairing()
      const collisionSyncId = randomUUID()
      const collisionToken = pairDevice(collisionPairing.code, collisionSyncId, 'Other Phone').token
      db.prepare('UPDATE sync_devices SET created_at=created_at-100000 WHERE id=?').run(collisionSyncId)
      try {
        exchangeSync(collisionSyncId, collisionToken, 0, [], { listeningDeviceId: phoneListeningId })
        expect.unreachable('Expected 400 when listeningDeviceId is already claimed by another sync device')
      } catch (error) {
        expect(error).toBeInstanceOf(SyncError)
        expect((error as SyncError).statusCode).toBe(400)
      }

      // Seed PC listening: one local track (with local album context that must be stripped) and one YouTube track.
      const now = Date.now()
      const today = listeningDay(now)
      const pcLocalSession: ListeningSession = {
        id: randomUUID(),
        deviceId: pcListeningId,
        sequence: 1,
        entry: { source: 'local', trackId: localTrackId },
        startedAt: now - 190000,
        updatedAt: now - 5000,
        durationMs: 200000,
        listenedMs: 185000,
        days: { [today]: 185000 },
        qualifiedAt: now - 10000,
        context: { kind: 'album', id: 'abcdef0123456789abcdef01', title: 'Álbum PC', subtitle: 'Artista PC', artwork: '/api/assets/local/artwork' },
      }
      ingestListening([pcLocalSession])

      // Enable telemetry from phone with newer preferencesUpdatedAt + send 2 phone sessions (one matching localHash, one phone-only).
      const phoneMatchingSession: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListeningId,
        sequence: 1,
        entry: { source: 'portable', hash: localHash, title: 'Canción Local PC', artist: 'Artista PC', album: 'Álbum PC', durationMs: 200000 },
        startedAt: now - 195000,
        updatedAt: now - 4000,
        durationMs: 200000,
        listenedMs: 190000,
        days: { [today]: 190000 },
        qualifiedAt: now - 6000,
        context: { kind: 'song' },
      }
      const phoneOnlyHash = '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae'
      const phoneOnlySession: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListeningId,
        sequence: 1,
        entry: { source: 'portable', hash: phoneOnlyHash, title: 'Solo Teléfono', artist: 'Artista Móvil', album: 'Álbum Móvil', durationMs: 150000 },
        startedAt: now - 150000,
        updatedAt: now - 3000,
        durationMs: 150000,
        listenedMs: 140000,
        days: { [today]: 140000 },
        qualifiedAt: now - 5000,
        context: { kind: 'song' },
      }

      // Direct telemetry schema rejects portable entries; wire schema accepts them.
      expect(listeningSessionSchema.safeParse(phoneOnlySession).success).toBe(false)
      expect(wireListeningSessionSchema.safeParse(phoneOnlySession).success).toBe(true)

      const synced = exchangeSync(phoneSyncId, phoneToken, 0, [], {
        listeningDeviceId: phoneListeningId,
        preferences: { syncLibrary: false, syncTelemetry: true, telemetryConfirmedAt: 1000, preferencesUpdatedAt: 1000 },
        telemetryCursor: 0,
        sessions: [phoneMatchingSession, phoneOnlySession],
      })
      expect(synced.preferences.syncTelemetry).toBe(true)
      expect(synced.telemetry.accepted).toHaveLength(2)
      // Must return PC session converted to portable (without local trackId/path or local album context), and NOT return phone's own sessions.
      expect(synced.telemetry.sessions).toHaveLength(1)
      const returned = synced.telemetry.sessions[0]!
      expect(returned.id).toBe(pcLocalSession.id)
      expect(returned.entry).toEqual({
        source: 'portable',
        hash: localHash,
        title: 'Canción Local PC',
        artist: 'Artista PC',
        album: 'Álbum PC',
        durationMs: 200000,
      })
      expect(returned.context).toBeUndefined()
      expect(JSON.stringify(returned)).not.toContain(localTrackId)

      // Retry exact same sessions -> idempotent, does not duplicate listening_days.
      const retry = exchangeSync(phoneSyncId, phoneToken, 0, [], {
        listeningDeviceId: phoneListeningId,
        telemetryCursor: synced.telemetry.cursor,
        sessions: [phoneMatchingSession, phoneOnlySession],
      })
      expect(retry.telemetry.accepted).toEqual(synced.telemetry.accepted)
      expect(retry.telemetry.sessions).toEqual([])

      // Readers resolve matching portable hash to localTrackId and expose phone-only portable entries.
      const stats = listeningStats('all', now + 1000)
      expect(stats.byTrack[localTrackId]?.plays).toBe(2)
      expect(stats.byTrack[localTrackId]?.listenedMs).toBe(375000)
      expect(stats.byTrack[`portable:${phoneOnlyHash}`]?.plays).toBe(1)

      const top = mostPlayed('all')
      expect(top.items.map(r => r.item.id)).toEqual([localTrackId, `portable:${phoneOnlyHash}`])

      const recent = recentlyPlayed()
      expect(recent.items.some(card => card.id === localTrackId)).toBe(true)
      expect(recent.items.some(card => card.id === `portable:${phoneOnlyHash}`)).toBe(true)

      // Disable syncTelemetry -> purges phone sessions and rebuilds listening_days preserving PC plays.
      const afterPurge = updateSyncDevice(phoneSyncId, { syncTelemetry: false }, 2000)
      expect(afterPurge.syncTelemetry).toBe(false)
      expect(afterPurge.telemetryConfirmedAt).toBe(2000)

      const statsAfterPurge = listeningStats('all', now + 1000)
      expect(statsAfterPurge.byTrack[localTrackId]?.plays).toBe(1)
      expect(statsAfterPurge.byTrack[localTrackId]?.listenedMs).toBe(185000)
      expect(statsAfterPurge.byTrack[`portable:${phoneOnlyHash}`]).toBeUndefined()

      // Re-enabling sends PC sessions from cursor 0 again.
      updateSyncDevice(phoneSyncId, { syncTelemetry: true }, 3000)
      const resynced = exchangeSync(phoneSyncId, phoneToken, 0, [], {
        listeningDeviceId: phoneListeningId,
        telemetryCursor: 0,
        sessions: [phoneOnlySession],
      })
      expect(resynced.telemetry.sessions.some(s => s.id === pcLocalSession.id)).toBe(true)
      expect(listeningStats('all', now + 1000).byTrack[`portable:${phoneOnlyHash}`]?.plays).toBe(1)
    } finally {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(telDir, { recursive: true, force: true })
    }
  })

  it('counts portable sessions in Recap periods and summary', async () => {
    const recapDir = await mkdtemp(join(tmpdir(), 'openfy-sync-recap-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    try {
      closeDatabase()
      clearRecapCache()
      process.env.OPENFY_DATA_DIR = recapDir
      getDatabase()
      const recapNow = Date.parse(recapFixture.now)
      const baseDay = '2026-11-10'
      const t0 = Date.parse(`${baseDay}T18:00:00Z`)
      const device = randomUUID()
      const portableSessions: ListeningSessionWire[] = [0, 1, 2, 3, 4].map(index => {
        const day = `2026-11-${String(10 + index).padStart(2, '0')}`
        const started = Date.parse(`${day}T18:00:00Z`)
        const hash = String(index + 1).repeat(64).slice(0, 64)
        return {
          id: randomUUID(),
          deviceId: device,
          sequence: 1,
          entry: {
            source: 'portable',
            hash,
            title: `Pista ${index + 1}`,
            artist: `Artista ${index + 1}`,
            album: `Álbum ${index + 1}`,
            durationMs: 400000,
          },
          startedAt: started,
          updatedAt: started + 380000,
          durationMs: 400000,
          listenedMs: 380000,
          days: { [day]: 380000 },
          qualifiedAt: started + 360000,
        }
      })
      ingestListening(portableSessions)
      expect(recapPeriods(recapNow).periods.map(p => p.id)).toContain('2026-11')
      const summary = recapSummary('2026-11', recapNow)
      expect(summary).not.toBeNull()
      expect(summary!.totals.distinctTracks).toBe(5)
      expect(summary!.totals.plays).toBe(5)
      expect(summary!.top.tracks).toHaveLength(5)
      expect(t0).toBeGreaterThan(0)
    } finally {
      closeDatabase()
      clearRecapCache()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(recapDir, { recursive: true, force: true })
    }
  })

  it('enforces loopback guard on local sync management routes', () => {
    vi.stubGlobal('getHeader', getHeader)
    try {
      const loopbackReq = { headers: { host: '127.0.0.1:3000' } }
      const localhostReq = { headers: { host: 'localhost:3000' } }
      const ipv6Req = { headers: { host: '[::1]:3000' } }
      const remoteReq = { headers: { host: 'openfy.example.ts.net' } }

      expect(() => requireLoopback(createEvent(loopbackReq as never, {} as never))).not.toThrow()
      expect(() => requireLoopback(createEvent(localhostReq as never, {} as never))).not.toThrow()
      expect(() => requireLoopback(createEvent(ipv6Req as never, {} as never))).not.toThrow()
      expect(() => requireLoopback(createEvent(remoteReq as never, {} as never))).toThrow(/propio PC/)
    } finally {
      vi.unstubAllGlobals()
    }
  })

  it('streams coalesced syncAvailable SSE events after libraryChanged and cleans up listeners', async () => {
    const sseDir = await mkdtemp(join(tmpdir(), 'openfy-sync-sse-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    let server: ReturnType<typeof createServer> | undefined
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = sseDir
      getDatabase()
      const pairing = createPairing()
      const sseToken = pairDevice(pairing.code, randomUUID(), 'SSE Phone').token

      vi.stubGlobal('defineEventHandler', eventHandler)
      vi.stubGlobal('getHeader', getHeader)
      vi.stubGlobal('createError', createError)
      const eventsHandler = (await import('../../server/api/sync/v1/events.get')).default

      const router = createRouter()
      router.get('/api/sync/v1/events', eventsHandler)
      const app = createApp()
      app.use(router)
      server = createServer(toNodeListener(app))
      await new Promise<void>(resolve => server!.listen(0, '127.0.0.1', resolve))
      const address = server.address() as { port: number }

      const chunks: string[] = []
      await new Promise<void>((resolve, reject) => {
        const req = httpRequest(
          {
            hostname: '127.0.0.1',
            port: address.port,
            path: '/api/sync/v1/events',
            method: 'GET',
            headers: { Authorization: `Bearer ${sseToken}` },
          },
          res => {
            expect(res.statusCode).toBe(200)
            expect(res.headers['content-type']).toContain('text/event-stream')
            res.setEncoding('utf8')
            res.on('data', chunk => {
              chunks.push(chunk)
              if (chunks.join('').includes('event: syncAvailable')) {
                req.destroy()
                resolve()
              }
            })
            // Fire a burst of changes; they should coalesce into one syncAvailable event.
            notifyDesktop('libraryChanged')
            notifyDesktop('libraryChanged')
            notifyDesktop('telemetryChanged')
          },
        )
        req.on('error', err => {
          if ((err as NodeJS.ErrnoException).code !== 'ECONNRESET') reject(err)
        })
        req.end()
      })

      const body = chunks.join('')
      expect(body.startsWith(': ping\n\n')).toBe(true)
      const matches = body.match(/event: syncAvailable\ndata: \{"type":"syncAvailable","revision":\d+\}\n\n/g)
      expect(matches).toHaveLength(1)
    } finally {
      vi.unstubAllGlobals()
      server?.closeAllConnections?.()
      await new Promise<void>(resolve => (server ? server.close(() => resolve()) : resolve()))
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(sseDir, { recursive: true, force: true })
    }
  })

  it('closes open SSE streams immediately when revoking a sync device', async () => {
    const sseDir = await mkdtemp(join(tmpdir(), 'openfy-sync-sse-revoke-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    let server: ReturnType<typeof createServer> | undefined
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = sseDir
      getDatabase()
      const pairing = createPairing()
      const revokedId = randomUUID()
      const sseToken = pairDevice(pairing.code, revokedId, 'Revoked SSE Phone').token

      vi.stubGlobal('defineEventHandler', eventHandler)
      vi.stubGlobal('getHeader', getHeader)
      vi.stubGlobal('createError', createError)
      const eventsHandler = (await import('../../server/api/sync/v1/events.get')).default

      const router = createRouter()
      router.get('/api/sync/v1/events', eventsHandler)
      const app = createApp()
      app.use(router)
      server = createServer(toNodeListener(app))
      await new Promise<void>(resolve => server!.listen(0, '127.0.0.1', resolve))
      const address = server.address() as { port: number }

      const chunks: string[] = []
      await new Promise<void>((resolve, reject) => {
        const req = httpRequest(
          {
            hostname: '127.0.0.1',
            port: address.port,
            path: '/api/sync/v1/events',
            method: 'GET',
            headers: { Authorization: `Bearer ${sseToken}` },
          },
          res => {
            expect(res.statusCode).toBe(200)
            res.setEncoding('utf8')
            res.on('data', chunk => chunks.push(chunk))
            res.on('end', () => resolve())
            revokeSyncDevice(revokedId)
            notifyDesktop('libraryChanged')
          },
        )
        req.on('error', reject)
        req.end()
      })

      expect(chunks.join('')).not.toContain('event: syncAvailable')
    } finally {
      vi.unstubAllGlobals()
      server?.closeAllConnections?.()
      await new Promise<void>(resolve => (server ? server.close(() => resolve()) : resolve()))
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(sseDir, { recursive: true, force: true })
    }
  })

  it('filters virtual interfaces, prioritizes Wi-Fi/Ethernet, and falls back to virtual IPs if needed', () => {
    const iface = (address: string, internal = false) => [{
      address,
      netmask: '255.255.255.0',
      family: 'IPv4' as const,
      mac: '00:11:22:33:44:55',
      internal,
      cidr: `${address}/24`,
    }]

    expect(privateLanIps({
      'vEthernet (WSL)': iface('172.24.16.1'),
      'DockerNAT': iface('10.0.75.1'),
      'Tailscale': iface('100.64.0.1'),
      'Red local': iface('192.168.50.10'),
      'Wi-Fi': iface('192.168.1.25'),
      'Ethernet': iface('10.0.0.12'),
      'Loopback Pseudo-Interface 1': iface('127.0.0.1', true),
    })).toEqual(['192.168.1.25', '10.0.0.12', '192.168.50.10'])

    expect(privateLanIps({
      'vEthernet (Default Switch)': iface('172.28.0.1'),
      'VMware Network Adapter VMnet8': iface('192.168.133.1'),
    })).toEqual(['172.28.0.1', '192.168.133.1'])
  })

  it('lets a newer pairing of the same phone take over its listeningDeviceId from the older live row', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-sync-repair-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = dir
      const db = libraryConnection()
      saveYouTubeSong({ song: a })
      const phoneListening = randomUUID()
      const now = Date.now()
      const today = listeningDay(now)
      const session: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 120000,
        updatedAt: now - 10000,
        durationMs: 120000,
        listenedMs: 95000,
        days: { [today]: 95000 },
        qualifiedAt: null,
      }
      const telemetry = { syncLibrary: true, syncTelemetry: true, telemetryConfirmedAt: 1000, preferencesUpdatedAt: 1000 }

      const oldId = randomUUID()
      const oldToken = pairDevice(createPairing().code, oldId, 'Phone').token
      exchangeSync(oldId, oldToken, 0, [], { listeningDeviceId: phoneListening, preferences: telemetry, sessions: [session] })
      db.prepare('UPDATE sync_devices SET created_at=created_at-100000 WHERE id=?').run(oldId)
      const daysBefore = db.prepare('SELECT * FROM listening_days').all()
      expect(daysBefore.length).toBeGreaterThan(0)

      // The phone unlinked locally and paired again: new row, same stable listening id.
      const newId = randomUUID()
      const newToken = pairDevice(createPairing().code, newId, 'Phone').token
      const result = exchangeSync(newId, newToken, 0, [], { listeningDeviceId: phoneListening, preferences: telemetry, sessions: [session] })
      expect(result.telemetry.accepted).toHaveLength(1)
      expect(db.prepare('SELECT revoked,listening_device_id FROM sync_devices WHERE id=?').get(oldId)).toEqual({ revoked: 1, listening_device_id: null })
      expect(db.prepare('SELECT revoked,listening_device_id FROM sync_devices WHERE id=?').get(newId)).toEqual({ revoked: 0, listening_device_id: phoneListening })
      expect(db.prepare('SELECT * FROM listening_days').all()).toEqual(daysBefore)

      // The revoked older row can no longer exchange.
      expect(() => exchangeSync(oldId, oldToken, 0, [], {})).toThrow()

      // An older live row cannot take the id back from the newer one.
      const olderId = randomUUID()
      const olderToken = pairDevice(createPairing().code, olderId, 'Older').token
      db.prepare('UPDATE sync_devices SET created_at=created_at-200000 WHERE id=?').run(olderId)
      try {
        exchangeSync(olderId, olderToken, 0, [], { listeningDeviceId: phoneListening })
        expect.unreachable('Expected 400 for older row claiming a newer row id')
      } catch (error) {
        expect(error).toBeInstanceOf(SyncError)
        expect((error as SyncError).statusCode).toBe(400)
      }
      expect(db.prepare('SELECT revoked FROM sync_devices WHERE id=?').get(newId)).toEqual({ revoked: 0 })
    } finally {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(dir, { recursive: true, force: true })
    }
  })

  it('handles invalid listening sessions per-item without aborting library or valid sessions, and keeps listening_changes bounded', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-sync-tel-resilient-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    let server: ReturnType<typeof createServer> | undefined
    const warnSpy = vi.spyOn(console, 'warn').mockImplementation(() => {})
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = dir
      const db = libraryConnection()
      const pairing = createPairing()
      const syncId = randomUUID()
      const syncToken = pairDevice(pairing.code, syncId, 'Resilient Phone').token
      const phoneListening = randomUUID()
      const pcListening = randomUUID()
      const now = Date.now()
      const today = listeningDay(now)

      // Seed PC session and verify collision rejection when a separate device tries to claim PC's listeningDeviceId.
      const pcSession: ListeningSession = {
        id: randomUUID(),
        deviceId: pcListening,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 120000,
        updatedAt: now - 5000,
        durationMs: 120000,
        listenedMs: 110000,
        days: { [today]: 110000 },
        qualifiedAt: now - 10000,
      }
      ingestListening([pcSession])

      const thiefPairing = createPairing()
      const thiefId = randomUUID()
      const thiefToken = pairDevice(thiefPairing.code, thiefId, 'Thief').token
      try {
        exchangeSync(thiefId, thiefToken, 0, [], { listeningDeviceId: pcListening })
        expect.unreachable('Expected 400 for colliding listeningDeviceId from listening_sessions/changes')
      } catch (error) {
        expect(error).toBeInstanceOf(SyncError)
        expect((error as SyncError).statusCode).toBe(400)
      }

      // Enable telemetry and library sync on phone and send an initial valid session.
      const session1Id = randomUUID()
      const session1Initial: ListeningSessionWire = {
        id: session1Id,
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 120000,
        updatedAt: now - 10000,
        durationMs: 120000,
        listenedMs: 95000,
        days: { [today]: 95000 },
        qualifiedAt: now - 15000,
      }
      const initRes = exchangeSync(syncId, syncToken, 0, [], {
        listeningDeviceId: phoneListening,
        preferences: { syncLibrary: true, syncTelemetry: true, telemetryConfirmedAt: 1000, preferencesUpdatedAt: 1000 },
        sessions: [session1Initial],
      })
      expect(initRes.telemetry.accepted).toEqual([{ id: session1Id, sequence: 1 }])

      // Update session1 twice -> listening_changes must only keep 1 row for session1Id and cursor must advance.
      const session1Updated: ListeningSessionWire = {
        ...session1Initial,
        sequence: 2,
        updatedAt: now - 5000,
        listenedMs: 115000,
        days: { [today]: 115000 },
      }
      exchangeSync(syncId, syncToken, 0, [], {
        listeningDeviceId: phoneListening,
        sessions: [session1Updated],
      })
      const rowsForSession = db.prepare('SELECT cursor FROM listening_changes WHERE session_id=?').all(session1Id) as { cursor: number }[]
      expect(rowsForSession).toHaveLength(1)

      // Another observer device with cursor before the update should see the updated session with the newer cursor.
      const observerPairing = createPairing()
      const observerId = randomUUID()
      const observerToken = pairDevice(observerPairing.code, observerId, 'Observer').token
      const observerPage = exchangeSync(observerId, observerToken, 0, [], {
        listeningDeviceId: randomUUID(),
        preferences: { syncLibrary: true, syncTelemetry: true, telemetryConfirmedAt: 1000, preferencesUpdatedAt: 1000 },
        telemetryCursor: initRes.telemetry.cursor,
      })
      expect(observerPage.telemetry.sessions.some(s => s.id === session1Id && s.sequence === 2)).toBe(true)
      expect(observerPage.telemetry.cursor).toBe(rowsForSession[0]!.cursor)

      // Batch with one regressing session + one valid session + one library operation:
      // must succeed (no 500), apply library op, apply valid session, and acknowledge both sessions.
      const regressingSession: ListeningSessionWire = {
        ...session1Updated,
        sequence: 3,
        listenedMs: 50000,
        days: { [today]: 50000 },
      }
      const validSession2: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: b },
        startedAt: now - 130000,
        updatedAt: now - 2000,
        durationMs: 120000,
        listenedMs: 110000,
        days: { [today]: 110000 },
        qualifiedAt: now - 4000,
      }
      const favOp = operation('favorite', `youtube:${b.videoId}`, { song: b, favorite: true })
      const mixedResult = exchangeSync(syncId, syncToken, 0, [favOp], {
        listeningDeviceId: phoneListening,
        sessions: [regressingSession, validSession2],
      })
      expect(mixedResult.acknowledgements).toHaveLength(1)
      expect(mixedResult.telemetry.accepted).toEqual([
        { id: regressingSession.id, sequence: 3 },
        { id: validSession2.id, sequence: 1 },
      ])
      expect(db.prepare('SELECT favorite FROM youtube_songs WHERE video_id=?').get(b.videoId)).toEqual({ favorite: 1 })
      expect(listeningStats('all', now + 1000).byTrack[`youtube:${b.videoId}`]?.plays).toBe(1)
      expect(listeningStats('all', now + 1000).byTrack[`youtube:${a.videoId}`]?.listenedMs).toBe(225000)

      // Also verify HTTP exchange.post.ts authenticates before reading/validating the body,
      // and handles schema-invalid telemetry sessions per-item without aborting library ops.
      let bodyReadCount = 0
      const trackedReadValidatedBody: typeof readValidatedBody = async (event, validate) => {
        bodyReadCount++
        return readValidatedBody(event, validate)
      }
      vi.stubGlobal('defineEventHandler', eventHandler)
      vi.stubGlobal('getHeader', getHeader)
      vi.stubGlobal('createError', createError)
      vi.stubGlobal('readValidatedBody', trackedReadValidatedBody)
      const exchangeHandler = (await import('../../server/api/sync/v1/exchange.post')).default
      const router = createRouter()
      router.post('/api/sync/v1/exchange', exchangeHandler)
      const app = createApp()
      app.use(router)
      server = createServer(toNodeListener(app))
      await new Promise<void>(resolve => server!.listen(0, '127.0.0.1', resolve))
      const port = (server.address() as { port: number }).port

      const sendPost = (headers: Record<string, string>, rawBody: string) =>
        new Promise<{ status: number; body: string }>((resolve, reject) => {
          const req = httpRequest(
            { hostname: '127.0.0.1', port, path: '/api/sync/v1/exchange', method: 'POST', headers },
            res => {
              const chunks: Buffer[] = []
              res.on('data', c => chunks.push(c))
              res.on('end', () => resolve({ status: res.statusCode || 0, body: Buffer.concat(chunks).toString('utf8') }))
            },
          )
          req.on('error', reject)
          req.write(rawBody)
          req.end()
        })

      // Unauthenticated request with invalid JSON body must fail 401 BEFORE readValidatedBody runs.
      const unauth = await sendPost(
        { Authorization: `Bearer ${'a'.repeat(43)}`, 'Content-Type': 'application/json' },
        '{not-valid-json',
      )
      expect(unauth.status).toBe(401)
      expect(bodyReadCount).toBe(0)

      // Authenticated request with a schema-invalid session (days sum mismatch) + valid session + library op.
      const schemaBadSession = {
        id: randomUUID(),
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 10000,
        updatedAt: now - 1000,
        durationMs: 120000,
        listenedMs: 9000,
        days: { [today]: 1000 },
        qualifiedAt: now - 15000,
      }
      const validSession3: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: b },
        startedAt: now - 140000,
        updatedAt: now - 1000,
        durationMs: 120000,
        listenedMs: 115000,
        days: { [today]: 115000 },
        qualifiedAt: now - 2000,
      }
      const httpOp = operation('favorite', `youtube:${a.videoId}`, { song: a, favorite: true })
      const httpRes = await sendPost(
        { Authorization: `Bearer ${syncToken}`, 'Content-Type': 'application/json' },
        JSON.stringify({
          deviceId: syncId,
          cursor: 0,
          operations: [httpOp],
          listeningDeviceId: phoneListening,
          telemetryCursor: 0,
          sessions: [schemaBadSession, validSession3],
        }),
      )
      expect(httpRes.status).toBe(200)
      const parsedHttp = JSON.parse(httpRes.body)
      expect(parsedHttp.acknowledgements).toHaveLength(1)
      expect(parsedHttp.telemetry.accepted).toEqual([
        { id: schemaBadSession.id, sequence: 1 },
        { id: validSession3.id, sequence: 1 },
      ])
      expect(db.prepare('SELECT favorite FROM youtube_songs WHERE video_id=?').get(a.videoId)).toEqual({ favorite: 1 })
      expect(listeningStats('all', now + 1000).byTrack[`youtube:${b.videoId}`]?.plays).toBe(2)
    } finally {
      warnSpy.mockRestore()
      vi.unstubAllGlobals()
      server?.closeAllConnections?.()
      await new Promise<void>(resolve => (server ? server.close(() => resolve()) : resolve()))
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(dir, { recursive: true, force: true })
    }
  })

  it('lets the same phone pair again after revoke without duplicating its sessions', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-sync-repair-'))
    const priorDir = process.env.OPENFY_DATA_DIR
    try {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = dir
      const db = libraryConnection()
      saveYouTubeSong({ song: a })
      const phoneListening = randomUUID()
      const now = Date.now()
      const today = listeningDay(now)
      const session: ListeningSessionWire = {
        id: randomUUID(),
        deviceId: phoneListening,
        sequence: 1,
        entry: { source: 'youtube', song: a },
        startedAt: now - 120000,
        updatedAt: now - 10000,
        durationMs: 120000,
        listenedMs: 110000,
        days: { [today]: 110000 },
        qualifiedAt: now - 15000,
      }
      const prefs = { syncLibrary: true, syncTelemetry: true, telemetryConfirmedAt: 1000, preferencesUpdatedAt: 1000 }

      const firstId = randomUUID()
      const firstToken = pairDevice(createPairing().code, firstId, 'Phone').token
      const first = exchangeSync(firstId, firstToken, 0, [], { listeningDeviceId: phoneListening, preferences: prefs, sessions: [session] })
      expect(first.telemetry.accepted).toHaveLength(1)
      const daysBefore = db.prepare('SELECT * FROM listening_days').all()

      revokeSyncDevice(firstId)

      const secondId = randomUUID()
      const secondToken = pairDevice(createPairing().code, secondId, 'Phone').token
      const second = exchangeSync(secondId, secondToken, 0, [], { listeningDeviceId: phoneListening, preferences: prefs, sessions: [session] })
      expect(second.telemetry.accepted).toHaveLength(1)
      expect(db.prepare('SELECT * FROM listening_days').all()).toEqual(daysBefore)
      expect(listeningStats('all', now + 1000).byTrack[`youtube:${a.videoId}`]?.plays).toBe(1)
      expect(db.prepare('SELECT listening_device_id FROM sync_devices WHERE id=?').get(firstId)).toEqual({ listening_device_id: null })
      expect(db.prepare('SELECT listening_device_id FROM sync_devices WHERE id=?').get(secondId)).toEqual({ listening_device_id: phoneListening })
    } finally {
      closeDatabase()
      process.env.OPENFY_DATA_DIR = priorDir
      await rm(dir, { recursive: true, force: true })
    }
  })
})
