import { advanced, compare, conflictName, merged, wins } from '../../shared/utils/sync-clock'
import { createHash, randomBytes, randomInt, randomUUID, timingSafeEqual } from 'node:crypto'
import { hostname, networkInterfaces } from 'node:os'
import QRCode from 'qrcode'
import { z } from 'zod'
import { libraryConnection } from '../database'
import { notifyDesktop } from './desktop-events'
import { closeSyncEventStreams } from './sync-events'
import { bumpListeningGeneration, ingestListeningDetailed, wireListeningSessionSchema } from './telemetry'
import { exchangeSavedAlbums } from './saved-albums'
import { getStandaloneSyncState, readExistingSyncIdentity } from './sync-lan'
import { translate } from '../../shared/utils/locale'
import { listeningDay } from '../../shared/utils/telemetry'
import {
  PAIRING_CODE_ALPHABET,
  PAIRING_CODE_LENGTH,
  buildPairingPayload,
  formatPairingCode,
  isPrivateIpv4,
  isValidPairingCode,
  mergeSyncPreferences,
  normalizePairingCode,
  toPortableEntry,
} from '../../shared/utils/lan-sync'
import type { LocaleId } from '../../shared/types/locale'
import type { YouTubeSong } from '../../shared/types/music'
import type {
  ListeningSessionWire,
  PairingInfo,
  SyncAcknowledgement,
  SyncChange,
  SyncDeviceInfo,
  SyncExchange,
  SyncFavorite,
  SyncOperation,
  SyncPlaylist,
  SyncPreferences,
  SyncStamp,
} from '../../shared/types/sync'
import type { ListeningContext, StoredListeningSession } from '../../shared/types/telemetry'
import { withRealLength } from './song-length'

/** Phones read answers of up to 8 MiB. */
const MAX_CHANGES_BYTES = 4 * 1024 * 1024

export class SyncError extends Error {
  constructor(message: string, public statusCode = 400) { super(message) }
}

interface Entity { stamp: string | null; revision: number; payload: string | null; deleted: number }
interface SyncDeviceRow {
  id: string
  name: string
  created_at: number
  last_seen: number
  sync_library: number
  sync_telemetry: number
  telemetry_confirmed_at: number
  preferences_updated_at: number
  telemetry_cursor: number
  listening_device_id: string | null
}

const hash = (text: string) => createHash('sha256').update(text).digest('hex')
const codes = new Map<string, { expires: number }>()
let attempts = { at: 0, count: 0 }
const portable = (ids: string[]) => [...new Set(ids.filter(id => /^youtube:[A-Za-z0-9_-]{11}$/.test(id)))]

const VIRTUAL_INTERFACE_PATTERN = /vEthernet|WSL|Hyper-V|Docker|VirtualBox|VMware|vboxnet|virbr|br-|docker|Loopback|Tailscale|ZeroTier/i
const PREFERRED_INTERFACE_PATTERN = /wi-?fi|wlan|wireless|ethernet|^en|^eth|^wl/i

export function privateLanIps(interfaces: ReturnType<typeof networkInterfaces> = networkInterfaces()): string[] {
  const realPreferred = new Set<string>()
  const realOther = new Set<string>()
  const virtualFallback = new Set<string>()

  for (const [name, entries] of Object.entries(interfaces)) {
    if (!entries) continue
    const isVirtual = VIRTUAL_INTERFACE_PATTERN.test(name)
    const isPreferred = PREFERRED_INTERFACE_PATTERN.test(name)
    for (const entry of entries) {
      if ((entry.family !== 'IPv4' && (entry.family as unknown) !== 4) || entry.internal) continue
      if (!isPrivateIpv4(entry.address)) continue
      if (isVirtual) {
        virtualFallback.add(entry.address)
      } else if (isPreferred) {
        realPreferred.add(entry.address)
      } else {
        realOther.add(entry.address)
      }
    }
  }

  const preferredAndOther = [...new Set([...realPreferred, ...realOther])]
  return preferredAndOther.length > 0 ? preferredAndOther : [...virtualFallback]
}

function getSyncIdentityInfo(): { serviceId: string; name: string; port: number; pin: string; disabled: boolean } {
  const mode = process.env.OPENFY_SYNC_LAN
  if (mode === 'off') {
    return { serviceId: '', name: hostname(), port: 0, pin: '', disabled: true }
  }
  if (mode === 'desktop') {
    return {
      serviceId: process.env.OPENFY_SYNC_SERVICE_ID || '',
      name: process.env.OPENFY_SYNC_NAME || hostname(),
      port: Number(process.env.OPENFY_SYNC_PORT || 0),
      pin: process.env.OPENFY_SYNC_PIN || '',
      disabled: false,
    }
  }
  const standalone = getStandaloneSyncState()
  if (standalone) {
    return { ...standalone, disabled: false }
  }
  const persisted = readExistingSyncIdentity()
  return {
    serviceId: persisted?.serviceId || '',
    name: hostname(),
    port: 0,
    pin: persisted?.pin || '',
    disabled: false,
  }
}

function devicePreferences(row: SyncDeviceRow): SyncPreferences {
  return {
    syncLibrary: Boolean(row.sync_library),
    syncTelemetry: Boolean(row.sync_telemetry),
    telemetryConfirmedAt: row.telemetry_confirmed_at,
    preferencesUpdatedAt: row.preferences_updated_at,
  }
}

function toDeviceInfo(row: SyncDeviceRow): SyncDeviceInfo {
  return {
    id: row.id,
    name: row.name,
    createdAt: row.created_at,
    lastSeen: row.last_seen,
    ...devicePreferences(row),
  }
}

export function applyPortable(existing: string[], incoming: string[]) {
  const next = portable(incoming), last = existing.findLastIndex(id => id.startsWith('youtube:'))
  if (last < 0) return [...existing, ...next]
  let index = 0
  return existing.flatMap((id, at) => {
    const values = id.startsWith('youtube:') ? index < next.length ? [next[index++]!] : [] : [id]
    if (at === last) while (index < next.length) values.push(next[index++]!)
    return values
  })
}

function entityFor(kind: SyncChange['kind'], id: string) {
  return libraryConnection().prepare('SELECT revision,payload,deleted,stamp FROM sync_entities WHERE kind=? AND entity_id=?').get(kind, id) as Entity | undefined
}

function revokedDevices() {
  const rows = libraryConnection().prepare('SELECT id FROM sync_devices WHERE revoked=1').all() as { id: string }[]
  return new Set(rows.map(row => row.id))
}

function record(kind: SyncChange['kind'], id: string, value: unknown, device = 'windows', deleted = false, stamp?: SyncStamp) {
  const db = libraryConnection(), payload = deleted ? null : JSON.stringify(value)
  const prior = entityFor(kind, id)
  const previous = prior?.stamp ? JSON.parse(prior.stamp) as SyncStamp : undefined
  if (prior && prior.payload === payload && !!prior.deleted === deleted && (!stamp || (previous && compare(previous, stamp) === 'equal'))) return prior.revision
  const revision = (prior?.revision || 0) + 1
  const author = device === 'windows' ? (db.prepare('SELECT id FROM sync_identity').get() as { id: string }).id : device
  const encoded = JSON.stringify(stamp ?? advanced(previous, author, Date.now(), revokedDevices()))
  db.prepare(`INSERT INTO sync_entities(kind,entity_id,revision,deleted,payload,stamp) VALUES(?,?,?,?,?,?)
    ON CONFLICT(kind,entity_id) DO UPDATE SET revision=excluded.revision,deleted=excluded.deleted,payload=excluded.payload,stamp=excluded.stamp`).run(kind, id, revision, +deleted, payload, encoded)
  db.prepare('INSERT INTO sync_changes(kind,entity_id,revision,deleted,payload,device_id,stamp) VALUES(?,?,?,?,?,?,?)').run(kind, id, revision, +deleted, payload, device, encoded)
  return revision
}

export function captureFavorite(videoId: string, device = 'windows', stamp?: SyncStamp) {
  const db = libraryConnection()
  const row = db.prepare('SELECT song,favorite FROM youtube_songs WHERE video_id=?').get(videoId) as { song: string; favorite: number } | undefined
  if (!row) return 0
  if (!stamp && !row.favorite && !db.prepare("SELECT 1 FROM sync_entities WHERE kind='favorite' AND entity_id=?").get(`youtube:${videoId}`)) return 0
  return record('favorite', `youtube:${videoId}`, { song: JSON.parse(row.song), favorite: !!row.favorite }, device, false, stamp)
}

export function capturePlaylist(id: string, device = 'windows', stamp?: SyncStamp) {
  const db = libraryConnection()
  if (db.prepare('SELECT 1 FROM sync_local_playlists WHERE id=?').get(id)) return 0
  const row = db.prepare('SELECT name,track_ids FROM playlists WHERE id=?').get(id) as { name: string; track_ids: string } | undefined
  if (!row) return record('playlist', id, null, device, true, stamp)
  const trackIds = portable(JSON.parse(row.track_ids))
  const songs = trackIds.map(key => db.prepare('SELECT song FROM youtube_songs WHERE video_id=?').get(key.slice(8)) as { song: string } | undefined)
    .filter((item): item is { song: string } => !!item).map(item => JSON.parse(item.song))
  return record('playlist', id, { name: row.name, trackIds, songs }, device, false, stamp)
}

/**
 * Libraries saved before the Safari length fix can hold songs at twice their length. The file downloaded to the PC
 * tells the real one; a corrected song reaches the phones as an ordinary change.
 */
export function repairDoubledLengths(videoId?: string) {
  const db = libraryConnection()
  return db.transaction(() => {
    const rows = db.prepare(`SELECT s.video_id AS id, s.song FROM youtube_songs s JOIN youtube_audio a ON a.video_id=s.video_id
      ${videoId ? 'WHERE s.video_id=?' : ''}`).all(...(videoId ? [videoId] : [])) as { id: string; song: string }[]
    const repaired = rows.flatMap(row => {
      const song = JSON.parse(row.song) as YouTubeSong, fixed = withRealLength(song)
      if (fixed === song) return []
      db.prepare('UPDATE youtube_songs SET song=? WHERE video_id=?').run(JSON.stringify(fixed), row.id)
      return [`youtube:${row.id}`]
    })
    if (!repaired.length) return 0
    for (const key of repaired) captureFavorite(key.slice(8))
    for (const list of db.prepare('SELECT id,track_ids FROM playlists').all() as { id: string; track_ids: string }[]) {
      if ((JSON.parse(list.track_ids) as string[]).some(key => repaired.includes(key))) capturePlaylist(list.id)
    }
    return repaired.length
  })()
}

export function seedSync() {
  const db = libraryConnection()
  db.transaction(() => {
    for (const row of db.prepare('SELECT video_id FROM youtube_songs WHERE favorite=1').all() as { video_id: string }[]) captureFavorite(row.video_id)
    for (const row of db.prepare('SELECT id FROM playlists').all() as { id: string }[]) capturePlaylist(row.id)
  })()
}

export function createPairing(now = Date.now(), locale: LocaleId = 'es-MX'): PairingInfo {
  const info = getSyncIdentityInfo()
  const ips = info.disabled ? [] : privateLanIps()
  const available = !info.disabled && Boolean(info.serviceId && info.pin && info.port >= 1 && info.port <= 65535 && ips.length > 0)
  if (!available) throw new SyncError(translate(locale, 'errors.syncLanUnavailable'), 503)

  for (const [key, value] of codes) if (value.expires <= now) codes.delete(key)
  if (codes.size >= 10) codes.delete(codes.keys().next().value!)

  let rawCode = ''
  for (let i = 0; i < PAIRING_CODE_LENGTH; i++) {
    rawCode += PAIRING_CODE_ALPHABET[randomInt(PAIRING_CODE_ALPHABET.length)]
  }
  const expiresAt = now + 5 * 60_000
  codes.set(hash(rawCode), { expires: expiresAt })
  seedSync()

  const payload = buildPairingPayload({
    id: info.serviceId,
    name: info.name,
    ips,
    port: info.port,
    pin: info.pin,
    code: rawCode,
  })
  const matrix = QRCode.create(payload, { errorCorrectionLevel: 'M' })
  let modules = ''
  for (let i = 0; i < matrix.modules.data.length; i++) modules += matrix.modules.data[i] ? '1' : '0'

  return {
    code: formatPairingCode(rawCode),
    expiresAt,
    payload,
    qr: { size: matrix.modules.size, modules },
    lan: {
      available: true,
      serviceId: info.serviceId,
      name: info.name,
      ips,
      port: info.port,
    },
  }
}

export function pairDevice(code: string, deviceId: string, name: string, now = Date.now(), locale: LocaleId = 'es-MX') {
  if (now - attempts.at > 60_000) attempts = { at: now, count: 0 }
  if (++attempts.count > 20) throw new SyncError('Espera un minuto antes de volver a intentar vincular.', 429)

  const normalized = normalizePairingCode(code)
  const key = hash(normalized), pending = codes.get(key)
  if (!isValidPairingCode(normalized) || !pending || pending.expires <= now) {
    throw new SyncError(translate(locale, 'errors.syncCodeInvalid'), 400)
  }

  const db = libraryConnection()
  // Do not allow a pairing request to overwrite another installation's credentials or sequence.
  if (db.prepare('SELECT 1 FROM sync_devices WHERE id=?').get(deviceId)) throw new SyncError('Genera una vinculación nueva para este dispositivo.', 409)
  const token = randomBytes(32).toString('base64url')
  db.prepare('INSERT INTO sync_devices(id,name,token_hash,created_at) VALUES(?,?,?,?)').run(deviceId, name, hash(token), now)
  codes.delete(key)

  const info = getSyncIdentityInfo()
  return {
    token,
    deviceId,
    protocol: 1,
    serviceId: info.serviceId,
    name: info.name,
  }
}

export function authenticateDevice(token: string, deviceId: string) {
  const db = libraryConnection()
  const device = db.prepare('SELECT token_hash,revoked FROM sync_devices WHERE id=?').get(deviceId) as { token_hash: string; revoked: number } | undefined
  if (!device || device.revoked || !timingSafeEqual(Buffer.from(device.token_hash, 'hex'), Buffer.from(hash(token), 'hex'))) throw new SyncError('El dispositivo no está vinculado o su acceso fue revocado.', 401)
}

export function authenticateBearerToken(token: string): string {
  const db = libraryConnection()
  const digest = hash(token)
  const device = db.prepare('SELECT id,token_hash,revoked FROM sync_devices WHERE token_hash=?').get(digest) as { id: string; token_hash: string; revoked: number } | undefined
  if (!device || device.revoked || !timingSafeEqual(Buffer.from(device.token_hash, 'hex'), Buffer.from(digest, 'hex'))) {
    throw new SyncError('El dispositivo no está vinculado o su acceso fue revocado.', 401)
  }
  return device.id
}

export function listSyncDevices(): { devices: SyncDeviceInfo[] } {
  const rows = libraryConnection().prepare(`
    SELECT id,name,created_at,last_seen,sync_library,sync_telemetry,telemetry_confirmed_at,preferences_updated_at,telemetry_cursor,listening_device_id
    FROM sync_devices WHERE revoked=0 ORDER BY created_at DESC
  `).all() as SyncDeviceRow[]
  return { devices: rows.map(toDeviceInfo) }
}

function purgeDeviceTelemetry(syncDeviceId: string, listeningDeviceId: string | null): boolean {
  const db = libraryConnection()
  db.prepare('UPDATE sync_devices SET telemetry_cursor=0 WHERE id=?').run(syncDeviceId)
  if (!listeningDeviceId) return false

  const removed = db.prepare("SELECT id,track_key FROM listening_sessions WHERE json_extract(snapshot, '$.deviceId')=?").all(listeningDeviceId) as { id: string; track_key: string }[]
  db.prepare('DELETE FROM listening_changes WHERE device_id=?').run(listeningDeviceId)
  if (!removed.length) return false

  const affectedKeys = new Set(removed.map(row => row.track_key))
  db.prepare("DELETE FROM listening_sessions WHERE json_extract(snapshot, '$.deviceId')=?").run(listeningDeviceId)

  const selectByTrack = db.prepare('SELECT snapshot FROM listening_sessions WHERE track_key=?')
  const deleteDays = db.prepare('DELETE FROM listening_days WHERE track_key=?')
  const insertDay = db.prepare('INSERT INTO listening_days(key,track_key,day,listened_ms,plays,last_played_at) VALUES(?,?,?,?,?,?)')

  for (const trackKey of affectedKeys) {
    deleteDays.run(trackKey)
    const remaining = selectByTrack.all(trackKey) as { snapshot: string }[]
    const byDay = new Map<string, { listenedMs: number; plays: number; lastPlayedAt: number }>()
    for (const row of remaining) {
      const session = JSON.parse(row.snapshot) as StoredListeningSession
      // listening_sessions only keeps the latest snapshot per session, so rebuilding uses
      // session.updatedAt for every active day (unlike incremental writes which preserve prior day checkpoints).
      for (const [day, ms] of Object.entries(session.days)) {
        if (ms <= 0) continue
        const agg = byDay.get(day) ?? { listenedMs: 0, plays: 0, lastPlayedAt: 0 }
        agg.listenedMs += ms
        agg.lastPlayedAt = Math.max(agg.lastPlayedAt, session.updatedAt)
        byDay.set(day, agg)
      }
      if (session.qualifiedAt !== null) {
        const playDay = listeningDay(session.qualifiedAt)
        const agg = byDay.get(playDay) ?? { listenedMs: 0, plays: 0, lastPlayedAt: 0 }
        agg.plays += 1
        agg.lastPlayedAt = Math.max(agg.lastPlayedAt, session.updatedAt)
        byDay.set(playDay, agg)
      }
    }
    for (const [day, agg] of byDay) {
      if (agg.listenedMs > 0 || agg.plays > 0) {
        insertDay.run(`${trackKey}|${day}`, trackKey, day, agg.listenedMs, agg.plays, agg.lastPlayedAt)
      }
    }
  }

  bumpListeningGeneration()
  return true
}

export function updateSyncDevice(
  id: string,
  patch: { syncLibrary?: boolean; syncTelemetry?: boolean },
  now = Date.now(),
  _locale: LocaleId = 'es-MX',
): SyncDeviceInfo {
  const db = libraryConnection()
  let purged = false
  const updated = db.transaction(() => {
    const row = db.prepare(`
      SELECT id,name,created_at,last_seen,sync_library,sync_telemetry,telemetry_confirmed_at,preferences_updated_at,telemetry_cursor,listening_device_id
      FROM sync_devices WHERE id=? AND revoked=0
    `).get(id) as SyncDeviceRow | undefined
    if (!row) throw new SyncError('El dispositivo no está vinculado o su acceso fue revocado.', 404)

    const prevSyncTelemetry = Boolean(row.sync_telemetry)
    const nextSyncLibrary = patch.syncLibrary ?? Boolean(row.sync_library)
    const nextSyncTelemetry = patch.syncTelemetry ?? prevSyncTelemetry
    const hasChanges = patch.syncLibrary !== undefined || patch.syncTelemetry !== undefined
    const confirmedTelemetry = patch.syncTelemetry !== undefined && (nextSyncTelemetry !== prevSyncTelemetry || row.telemetry_confirmed_at === 0)
    const telemetryConfirmedAt = confirmedTelemetry ? now : row.telemetry_confirmed_at
    const preferencesUpdatedAt = hasChanges ? Math.max(now, row.preferences_updated_at + 1) : row.preferences_updated_at

    db.prepare(`
      UPDATE sync_devices
      SET sync_library=?, sync_telemetry=?, telemetry_confirmed_at=?, preferences_updated_at=?
      WHERE id=?
    `).run(+nextSyncLibrary, +nextSyncTelemetry, telemetryConfirmedAt, preferencesUpdatedAt, id)

    if (prevSyncTelemetry && !nextSyncTelemetry) {
      purged = purgeDeviceTelemetry(id, row.listening_device_id)
    } else if (!prevSyncTelemetry && nextSyncTelemetry) {
      db.prepare('UPDATE sync_devices SET telemetry_cursor=0 WHERE id=?').run(id)
    }

    const fresh = db.prepare(`
      SELECT id,name,created_at,last_seen,sync_library,sync_telemetry,telemetry_confirmed_at,preferences_updated_at,telemetry_cursor,listening_device_id
      FROM sync_devices WHERE id=?
    `).get(id) as SyncDeviceRow
    return toDeviceInfo(fresh)
  })()

  if (purged) notifyDesktop('telemetryChanged')
  return updated
}

export function revokeSyncDevice(id: string) {
  libraryConnection().prepare('UPDATE sync_devices SET revoked=1 WHERE id=?').run(id)
  closeSyncEventStreams(id)
  return { ok: true }
}

function saveSong(received: YouTubeSong) {
  const previous = libraryConnection().prepare('SELECT song FROM youtube_songs WHERE video_id=?').get(received.videoId) as { song: string } | undefined
  const song = withRealLength(received, previous && JSON.parse(previous.song))
  libraryConnection().prepare(`INSERT INTO youtube_songs(video_id,song,favorite,added_at) VALUES(?,?,0,?)
    ON CONFLICT(video_id) DO UPDATE SET song=excluded.song`).run(song.videoId, JSON.stringify(song), Date.now())
}

function clampedName(value: string, limit: number) {
  const name = value.trim()
  if (name.length <= limit) return name
  let result = ''
  for (const { segment } of new Intl.Segmenter().segment(name)) {
    if (result.length + segment.length > limit) break
    result += segment
  }
  return result.trimEnd()
}

function preserveLocals(id: string) {
  const db = libraryConnection()
  const row = db.prepare('SELECT name,track_ids FROM playlists WHERE id=?').get(id) as { name: string; track_ids: string } | undefined
  if (!row) return
  const local = (JSON.parse(row.track_ids) as string[]).filter(key => !key.startsWith('youtube:'))
  if (!local.length) return
  const localId = randomUUID()
  db.prepare('INSERT INTO playlists(id,name,track_ids,revision,updated_at) VALUES(?,?,?,1,?)').run(localId, `${clampedName(row.name, 92)} (local)`, JSON.stringify(local), Date.now())
  db.prepare('INSERT INTO sync_local_playlists(id) VALUES(?)').run(localId)
}

function conflictUUID(id: string, a: SyncStamp, b: SyncStamp) {
  const bytes = createHash('sha1').update(Buffer.from(id.replaceAll('-', ''), 'hex')).update(conflictName(a, b)).digest()
  bytes[6] = (bytes[6]! & 15) | 80
  bytes[8] = (bytes[8]! & 63) | 128
  const hex = bytes.subarray(0, 16).toString('hex')
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-')
}

function conflictTitle(name: string, label: string) {
  const suffix = ` (conflicto ${clampedName(label, 40) || 'Android'})`
  const base = clampedName(name, 100 - suffix.length)
  return base ? base + suffix : suffix.trimStart()
}

function putPlaylist(id: string, payload: SyncPlaylist, deviceId: string, stamp?: SyncStamp, existing?: string[]) {
  const db = libraryConnection()
  payload.songs.forEach(saveSong)
  for (const key of payload.trackIds) if (!db.prepare('SELECT 1 FROM youtube_songs WHERE video_id=?').get(key.slice(8))) throw new SyncError('Faltan los metadatos de una canción de la playlist.')
  const row = db.prepare('SELECT track_ids FROM playlists WHERE id=?').get(id) as { track_ids: string } | undefined
  const combined = applyPortable(existing ?? (row ? JSON.parse(row.track_ids) : []), payload.trackIds)
  db.prepare(`INSERT INTO playlists(id,name,track_ids,revision,updated_at) VALUES(?,?,?,1,?)
    ON CONFLICT(id) DO UPDATE SET name=excluded.name,track_ids=excluded.track_ids,revision=playlists.revision+1,updated_at=excluded.updated_at`)
    .run(id, payload.name, JSON.stringify(combined), Date.now())
  return capturePlaylist(id, deviceId, stamp)
}

function resolveOperation(deviceId: string, label: string, op: SyncOperation): Pick<SyncAcknowledgement, 'revision' | 'conflictId'> {
  const db = libraryConnection(), id = op.entityId
  const kind = op.kind === 'favorite' ? 'favorite' : 'playlist'
  if (kind === 'playlist' && db.prepare('SELECT 1 FROM sync_local_playlists WHERE id=?').get(id)) throw new SyncError('La lista es local.', 409)
  const prior = entityFor(kind, id)
  const stored: SyncStamp | undefined = prior?.stamp ? JSON.parse(prior.stamp) : undefined
  const incoming = op.stamp
  const order = incoming && stored ? compare(incoming, stored) : undefined
  if (order === 'older' || order === 'equal') return { revision: prior!.revision }
  const concurrent = order === 'concurrent' && incoming && stored
  const stamp = concurrent ? merged(incoming!, concurrent, revokedDevices()) : incoming
  const current = prior?.payload ? JSON.parse(prior.payload) : null
  const retain = () => record(kind, id, current, deviceId, !!prior?.deleted, stamp)

  if (kind === 'favorite') {
    const payload = op.payload as SyncFavorite
    if (id !== `youtube:${payload.song.videoId}`) throw new SyncError('La identidad de la canción no coincide.')
    if (concurrent && !wins(incoming!, concurrent)) return { revision: retain() }
    saveSong(payload.song)
    db.prepare('UPDATE youtube_songs SET favorite=? WHERE video_id=?').run(+payload.favorite, payload.song.videoId)
    return { revision: captureFavorite(payload.song.videoId, deviceId, stamp) }
  }

  const deleting = op.kind === 'deletePlaylist'
  const payload = op.payload as SyncPlaylist
  const normalized = deleting ? null : { name: payload.name, trackIds: portable(payload.trackIds), songs: payload.songs }
  const differs = deleting ? !prior?.deleted : !current || current.name !== normalized?.name
    || JSON.stringify(current.trackIds) !== JSON.stringify(normalized?.trackIds)
  const conflict = prior && (concurrent ? differs : !incoming && op.baseRevision !== prior.revision
    && (deleting ? !prior.deleted : prior.deleted || prior.payload !== JSON.stringify(normalized)))
  let conflictId: string | undefined
  if (conflict) {
    conflictId = concurrent ? conflictUUID(id, concurrent, incoming!) : randomUUID()
    // Tombstones stay on the original id. For two edits, every replica chooses the same winner.
    const keepIncoming = deleting || (!!concurrent && !prior.deleted && wins(incoming!, concurrent))
    const loser: SyncPlaylist = keepIncoming ? current : normalized!
    const author = concurrent ? (keepIncoming ? concurrent.by : incoming!.by) : label
    const name = deleting && !concurrent ? clampedName(loser.name, 75) + ' (conflicto Windows)' : conflictTitle(loser.name, author)
    if (!entityFor('playlist', conflictId)) {
      const existing = keepIncoming && deleting ? db.prepare('SELECT track_ids FROM playlists WHERE id=?').get(id) as { track_ids: string } | undefined : undefined
      putPlaylist(conflictId, { ...loser, name }, deviceId, stamp, existing ? JSON.parse(existing.track_ids) : undefined)
    }
    if (!keepIncoming) return { revision: concurrent ? retain() : prior.revision, conflictId }
  }
  if (!normalized) {
    if (!conflictId) preserveLocals(id)
    db.prepare('DELETE FROM playlists WHERE id=?').run(id)
    return { revision: record('playlist', id, null, deviceId, true, stamp), ...(conflictId ? { conflictId } : {}) }
  }
  return { revision: putPlaylist(id, normalized, deviceId, stamp), ...(conflictId ? { conflictId } : {}) }
}

function applyOperation(deviceId: string, op: SyncOperation): SyncAcknowledgement {
  const db = libraryConnection()
  // The order of a Swift dictionary may change between attempts. Preserve v1 fingerprints exactly.
  const canonical = op.stamp ? {
    ...op, stamp: { clock: Object.fromEntries(Object.entries(op.stamp.clock).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)), editedAt: op.stamp.editedAt, by: op.stamp.by },
  } : op
  const fingerprint = hash(JSON.stringify(canonical))
  const prior = db.prepare('SELECT fingerprint,acknowledgement FROM sync_operations WHERE device_id=? AND operation_id=?').get(deviceId, op.operationId) as { fingerprint: string; acknowledgement: string } | undefined
  if (prior) {
    if (prior.fingerprint !== fingerprint) throw new SyncError('Una operación repetida contiene datos diferentes.', 409)
    return JSON.parse(prior.acknowledgement)
  }
  const device = db.prepare('SELECT last_sequence,name FROM sync_devices WHERE id=?').get(deviceId) as { last_sequence: number; name: string | null }
  if (op.sequence <= device.last_sequence) throw new SyncError('La secuencia de sincronización no es válida.', 409)
  const ack = { operationId: op.operationId, entityId: op.entityId, ...resolveOperation(deviceId, device.name ?? '', op) }
  db.prepare('INSERT INTO sync_operations(device_id,operation_id,sequence,fingerprint,acknowledgement) VALUES(?,?,?,?,?)').run(deviceId, op.operationId, op.sequence, fingerprint, JSON.stringify(ack))
  db.prepare('UPDATE sync_devices SET last_sequence=?,last_seen=? WHERE id=?').run(op.sequence, Date.now(), deviceId)
  return ack
}

function sanitizeWireContext(context: ListeningContext | undefined): ListeningContext | undefined {
  if (!context) return undefined
  if (context.kind === 'song' || context.kind === 'favorites') return context
  const db = libraryConnection()
  if (context.kind === 'playlist') {
    const isLocalOnly = db.prepare('SELECT 1 FROM sync_local_playlists WHERE id=?').get(context.id)
    if (isLocalOnly) return undefined
    const isShared = db.prepare("SELECT 1 FROM sync_entities WHERE kind='playlist' AND entity_id=?").get(context.id)
    return isShared ? { kind: 'playlist', id: context.id } : undefined
  }
  if (!context.id.startsWith('youtube:')) return undefined
  const safeArtwork = context.artwork && context.artwork.startsWith('https://') ? context.artwork : null
  return { ...context, artwork: safeArtwork }
}

function toWireSession(snapshot: StoredListeningSession): ListeningSessionWire | null {
  let wireEntry: ListeningSessionWire['entry']
  if (snapshot.entry.source === 'local') {
    const track = libraryConnection().prepare('SELECT hash, metadata FROM tracks WHERE id=?').get(snapshot.entry.trackId) as { hash: string; metadata: string } | undefined
    if (!track) return null
    const meta = JSON.parse(track.metadata) as { title?: string; artist?: string; album?: string; duration?: number }
    wireEntry = toPortableEntry({
      hash: track.hash,
      title: meta.title || 'Sin título',
      artist: meta.artist || 'Artista desconocido',
      album: meta.album || null,
      duration: meta.duration ?? null,
    })
  } else {
    wireEntry = snapshot.entry
  }
  const context = sanitizeWireContext(snapshot.context)
  const { context: _ignored, ...rest } = snapshot
  return { ...rest, entry: wireEntry, ...(context ? { context } : {}) }
}

const sessionAckFallbackSchema = z.object({
  id: z.string().uuid(),
  sequence: z.number().int().min(1).max(Number.MAX_SAFE_INTEGER),
})

export interface ExchangeSyncOptions {
  listeningDeviceId?: string
  preferences?: SyncPreferences
  telemetryCursor?: number
  sessions?: unknown[]
  savedAlbums?: unknown[]
  savedAlbumsCursor?: number
}

export function exchangeSync(
  deviceId: string,
  token: string,
  cursor: number,
  operations: SyncOperation[],
  options: ExchangeSyncOptions = {},
  now = Date.now(),
  locale: LocaleId = 'es-MX',
): SyncExchange {
  authenticateDevice(token, deviceId)
  const db = libraryConnection()

  // 1) Persist presence, collision-checked listeningDeviceId, merged preferences, and optional telemetry purge
  // in their own transaction before library/telemetry steps.
  const { effectiveListeningDeviceId, preferences, purged } = db.transaction(() => {
    const device = db.prepare(`
      SELECT id,name,created_at,last_seen,sync_library,sync_telemetry,telemetry_confirmed_at,preferences_updated_at,telemetry_cursor,listening_device_id
      FROM sync_devices WHERE id=?
    `).get(deviceId) as SyncDeviceRow
    db.prepare('UPDATE sync_devices SET last_seen=? WHERE id=?').run(now, deviceId)

    let effectiveListeningDeviceId = device.listening_device_id
    if (options.listeningDeviceId) {
      if (effectiveListeningDeviceId && effectiveListeningDeviceId !== options.listeningDeviceId) {
        throw new SyncError('La identidad de escucha del dispositivo no coincide.', 409)
      }
      if (!effectiveListeningDeviceId) {
        const holders = db.prepare(
          'SELECT id,created_at FROM sync_devices WHERE listening_device_id=? AND id!=? AND revoked=0',
        ).all(options.listeningDeviceId, deviceId) as { id: string; created_at: number }[]
        // A phone that unlinked locally and paired again keeps its stable id: the newer pairing
        // supersedes the older live one. An older row never takes the id from a newer one.
        const usedByOtherDevice = holders.some(holder => holder.created_at >= device.created_at)
        const supersedes = holders.length > 0 && !usedByOtherDevice
        // A revoked pairing of the same phone keeps its binding; re-pairing moves it to this row.
        const boundToRevoked = supersedes || db.prepare(
          'SELECT 1 FROM sync_devices WHERE listening_device_id=? AND id!=? AND revoked=1 LIMIT 1',
        ).get(options.listeningDeviceId, deviceId)
        const usedInChanges = boundToRevoked ? undefined : db.prepare(
          'SELECT 1 FROM listening_changes WHERE device_id=? LIMIT 1',
        ).get(options.listeningDeviceId)
        const usedInSessions = boundToRevoked ? undefined : db.prepare(
          "SELECT 1 FROM listening_sessions WHERE json_extract(snapshot, '$.deviceId')=? LIMIT 1",
        ).get(options.listeningDeviceId)
        if (usedByOtherDevice || usedInChanges || usedInSessions) {
          throw new SyncError(translate(locale, 'errors.invalidRequest'), 400)
        }
        if (supersedes) {
          for (const holder of holders) {
            db.prepare('UPDATE sync_devices SET revoked=1 WHERE id=?').run(holder.id)
            closeSyncEventStreams(holder.id)
          }
        }
        if (boundToRevoked) {
          db.prepare('UPDATE sync_devices SET listening_device_id=NULL WHERE listening_device_id=? AND id!=? AND revoked=1')
            .run(options.listeningDeviceId, deviceId)
        }
        effectiveListeningDeviceId = options.listeningDeviceId
        db.prepare('UPDATE sync_devices SET listening_device_id=? WHERE id=?').run(effectiveListeningDeviceId, deviceId)
      }
    }

    if (options.sessions?.length) {
      if (!effectiveListeningDeviceId) {
        throw new SyncError('Falta listeningDeviceId para sincronizar sesiones.', 400)
      }
      for (const raw of options.sessions) {
        if (raw && typeof raw === 'object' && 'deviceId' in raw) {
          const rawDeviceId = (raw as { deviceId?: unknown }).deviceId
          if (typeof rawDeviceId === 'string' && rawDeviceId !== effectiveListeningDeviceId) {
            throw new SyncError('Todas las sesiones deben corresponder al mismo dispositivo.', 400)
          }
        }
      }
    }

    const storedPrefs = devicePreferences(device)
    const preferences = options.preferences ? mergeSyncPreferences(storedPrefs, options.preferences) : storedPrefs
    let purged = false
    if (options.preferences) {
      db.prepare(`
        UPDATE sync_devices
        SET sync_library=?, sync_telemetry=?, telemetry_confirmed_at=?, preferences_updated_at=?
        WHERE id=?
      `).run(
        +preferences.syncLibrary,
        +preferences.syncTelemetry,
        preferences.telemetryConfirmedAt,
        preferences.preferencesUpdatedAt,
        deviceId,
      )
      if (storedPrefs.syncTelemetry && !preferences.syncTelemetry) {
        purged = purgeDeviceTelemetry(deviceId, effectiveListeningDeviceId)
      } else if (!storedPrefs.syncTelemetry && preferences.syncTelemetry) {
        db.prepare('UPDATE sync_devices SET telemetry_cursor=0 WHERE id=?').run(deviceId)
      }
    }

    return { effectiveListeningDeviceId, preferences, purged }
  })()

  if (purged) notifyDesktop('telemetryChanged')

  // 2) Library sync (when syncLibrary is disabled, skip operations without throwing 409;
  // SyncAcknowledgement has no discarded flag in the contract so acknowledgements stays empty).
  let acknowledgements: SyncAcknowledgement[] = []
  let changes: SyncChange[] = []
  let nextCursor = cursor
  let hasMore = false
  let libraryChanged = false
  if (preferences.syncLibrary) {
    const libResult = db.transaction(() => {
      seedSync()
      const acks = operations.map(op => applyOperation(deviceId, op))
      const rows = db.prepare('SELECT cursor,kind,entity_id,revision,deleted,payload,stamp FROM sync_changes WHERE cursor>? ORDER BY cursor LIMIT 501').all(cursor) as { cursor: number; kind: SyncChange['kind']; entity_id: string; revision: number; deleted: number; payload: string | null; stamp: string | null }[]
      // One answer also has a size limit: a page of very large playlists would never fit, however often it is asked for.
      const page: typeof rows = []
      let bytes = 0
      for (const row of rows.slice(0, 500)) {
        bytes += Buffer.byteLength(row.payload ?? '') + Buffer.byteLength(row.stamp ?? '') + 512
        if (page.length && bytes > MAX_CHANGES_BYTES) break
        page.push(row)
      }
      const more = rows.length > page.length
      const mappedChanges = page.map(row => ({
        cursor: row.cursor,
        kind: row.kind,
        entityId: row.entity_id,
        revision: row.revision,
        deleted: !!row.deleted,
        payload: row.payload ? JSON.parse(row.payload) : null,
        ...(row.stamp ? { stamp: JSON.parse(row.stamp) as SyncStamp } : {}),
      }))
      const updatedCursor = mappedChanges.at(-1)?.cursor ?? cursor
      return { acks, mappedChanges, updatedCursor, more }
    })()
    acknowledgements = libResult.acks
    changes = libResult.mappedChanges
    nextCursor = libResult.updatedCursor
    hasMore = libResult.more
    libraryChanged = operations.length > 0
  }

  // Saved albums travel apart from the journal: older apps reject operation kinds they do not know.
  let savedAlbums: SyncExchange['savedAlbums']
  if (preferences.syncLibrary && options.savedAlbumsCursor !== undefined) {
    const result = exchangeSavedAlbums(options.savedAlbums ?? [], options.savedAlbumsCursor)
    savedAlbums = result.exchange
    libraryChanged ||= result.applied > 0
  }

  if (libraryChanged) notifyDesktop('libraryChanged')

  // 3) Telemetry sync (validate and ingest session by session so invalid entries never abort library or batch).
  const incomingTelemetryCursor = options.telemetryCursor ?? 0
  let telemetryApplied = 0
  let telemetry: SyncExchange['telemetry'] = {
    accepted: [],
    sessions: [],
    cursor: incomingTelemetryCursor,
    hasMore: false,
  }

  if (preferences.syncTelemetry) {
    const accepted: { id: string; sequence: number }[] = []
    if (options.sessions?.length) {
      const validSessions: ListeningSessionWire[] = []
      const validIndices: number[] = []
      const orderedSlots: ({ id: string; sequence: number } | null)[] = new Array(options.sessions.length).fill(null)

      for (let i = 0; i < options.sessions.length; i++) {
        const raw = options.sessions[i]
        const parsed = wireListeningSessionSchema.safeParse(raw)
        if (!parsed.success) {
          const fallback = sessionAckFallbackSchema.safeParse(raw)
          console.warn('[sync-telemetry] Skipping invalid session schema', {
            sessionId: fallback.success ? fallback.data.id : 'unknown',
            sequence: fallback.success ? fallback.data.sequence : null,
            issues: parsed.error.issues.map(issue => issue.path.join('.') || 'session'),
          })
          if (fallback.success) {
            orderedSlots[i] = { id: fallback.data.id, sequence: fallback.data.sequence }
          }
          continue
        }
        validSessions.push(parsed.data)
        validIndices.push(i)
      }

      if (validSessions.length) {
        const ingested = ingestListeningDetailed(validSessions, { tolerateInvalid: true })
        telemetryApplied = ingested.applied
        for (let j = 0; j < ingested.accepted.length; j++) {
          orderedSlots[validIndices[j]!] = ingested.accepted[j]!
        }
      }

      for (const slot of orderedSlots) {
        if (slot) accepted.push(slot)
      }
    }

    telemetry = db.transaction(() => {
      const changeRows = db.prepare(`
        SELECT MAX(cursor) AS maxCursor, session_id
        FROM listening_changes
        WHERE cursor > ? AND (? IS NULL OR device_id != ?)
        GROUP BY session_id
        ORDER BY maxCursor ASC
        LIMIT 201
      `).all(incomingTelemetryCursor, effectiveListeningDeviceId, effectiveListeningDeviceId) as { maxCursor: number; session_id: string }[]

      const telemetryHasMore = changeRows.length > 200
      const page = changeRows.slice(0, 200)
      const nextTelemetryCursor = page.at(-1)?.maxCursor ?? incomingTelemetryCursor

      const selectSession = db.prepare('SELECT snapshot FROM listening_sessions WHERE id=?')
      const outgoingSessions: ListeningSessionWire[] = []
      for (const row of page) {
        const sessionRow = selectSession.get(row.session_id) as { snapshot: string } | undefined
        if (!sessionRow) continue
        const wire = toWireSession(JSON.parse(sessionRow.snapshot) as StoredListeningSession)
        if (wire) outgoingSessions.push(wire)
      }

      db.prepare('UPDATE sync_devices SET telemetry_cursor=? WHERE id=?').run(nextTelemetryCursor, deviceId)
      return {
        accepted,
        sessions: outgoingSessions,
        cursor: nextTelemetryCursor,
        hasMore: telemetryHasMore,
      }
    })()
  }

  if (telemetryApplied > 0) notifyDesktop('telemetryChanged')
  return { acknowledgements, changes, cursor: nextCursor, hasMore, preferences, telemetry, ...(savedAlbums ? { savedAlbums } : {}) }
}
