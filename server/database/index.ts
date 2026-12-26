import { randomUUID } from 'node:crypto'
import Database from 'better-sqlite3'
import { drizzle } from 'drizzle-orm/better-sqlite3'
import { mkdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { resolve, join } from 'node:path'
import * as schema from './schema'
import { acquireLibraryLock, releaseLibraryLock } from '../utils/library-lock'

export function dataPaths() {
  const root = resolve(process.env.OPENFY_DATA_DIR || join(process.env.LOCALAPPDATA || homedir(), 'Openfy', 'data'))
  const paths = { root, originals: join(root, 'originals'), mobile: join(root, 'mobile'), artwork: join(root, 'artwork'), staging: join(root, 'staging') }
  for (const directory of Object.values(paths)) mkdirSync(directory, { recursive: true })
  return paths
}

let connection: Database.Database | undefined
let database: ReturnType<typeof drizzle<typeof schema>> | undefined

export function getDatabase() {
  if (database) return database
  const root = dataPaths().root
  acquireLibraryLock(root)
  try { connection = new Database(join(root, 'openfy.sqlite'), { fileMustExist: process.env.OPENFY_VERIFY_UPDATE === '1' }) }
  catch (error) { releaseLibraryLock(); throw error }
  connection.pragma('journal_mode = WAL')
  connection.pragma('foreign_keys = ON')
  // Versioned, idempotent initial migration. Never replace an existing library.
  if (Number(connection.pragma('user_version', { simple: true })) < 1) {
    connection.transaction(() => {
      connection!.exec(`
        CREATE TABLE tracks (id TEXT PRIMARY KEY, hash TEXT NOT NULL UNIQUE,
          metadata TEXT NOT NULL, original_id TEXT NOT NULL, mobile_id TEXT,
          favorite INTEGER NOT NULL DEFAULT 0, conversion TEXT NOT NULL,
          conversion_error TEXT, conversion_progress INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE assets (id TEXT PRIMARY KEY, filename TEXT NOT NULL, mime TEXT NOT NULL,
          bytes INTEGER NOT NULL, hash TEXT NOT NULL, variant TEXT NOT NULL);
        CREATE TABLE playlists (id TEXT PRIMARY KEY, name TEXT NOT NULL,
          track_ids TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 1, updated_at INTEGER NOT NULL);
        CREATE TABLE imports (id TEXT PRIMARY KEY, filename TEXT NOT NULL,
          staging_path TEXT NOT NULL, state TEXT NOT NULL, track_id TEXT, error TEXT, created_at INTEGER NOT NULL);
        PRAGMA user_version = 1;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 2) {
    connection.transaction(() => {
      connection!.exec(`
        ALTER TABLE tracks ADD COLUMN embedded_lyrics TEXT;
        ALTER TABLE tracks ADD COLUMN lyrics_scanned INTEGER NOT NULL DEFAULT 0;
        CREATE TABLE lyrics (key TEXT PRIMARY KEY, result TEXT NOT NULL);
        PRAGMA user_version = 2;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 3) {
    connection.transaction(() => {
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS youtube_songs (video_id TEXT PRIMARY KEY, song TEXT NOT NULL,
          favorite INTEGER NOT NULL DEFAULT 0, added_at INTEGER NOT NULL);
        PRAGMA user_version = 3;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 4) {
    connection.transaction(() => {
      const columns = connection!.pragma('table_info(tracks)') as { name: string }[]
      if (!columns.some(column => column.name === 'genres_scanned')) connection!.exec('ALTER TABLE tracks ADD COLUMN genres_scanned INTEGER NOT NULL DEFAULT 0')
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS listening_sessions (id TEXT PRIMARY KEY, track_key TEXT NOT NULL, snapshot TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS listening_sessions_track ON listening_sessions(track_key);
        CREATE TABLE IF NOT EXISTS listening_days (key TEXT PRIMARY KEY, track_key TEXT NOT NULL, day TEXT NOT NULL,
          listened_ms INTEGER NOT NULL DEFAULT 0, plays INTEGER NOT NULL DEFAULT 0, last_played_at INTEGER NOT NULL DEFAULT 0);
        CREATE INDEX IF NOT EXISTS listening_days_period ON listening_days(day, track_key);
        CREATE TABLE IF NOT EXISTS recommendation_cache (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        PRAGMA user_version = 4;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 5) {
    connection.transaction(() => {
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS youtube_audio (video_id TEXT PRIMARY KEY, asset_id TEXT NOT NULL,
          duration REAL NOT NULL, artwork TEXT, palette TEXT NOT NULL, downloaded_at INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS audio_downloads (id TEXT PRIMARY KEY, video_id TEXT NOT NULL UNIQUE,
          song TEXT NOT NULL, state TEXT NOT NULL, bytes INTEGER NOT NULL DEFAULT 0, total INTEGER NOT NULL DEFAULT 0,
          attempts INTEGER NOT NULL DEFAULT 0, error TEXT, error_code TEXT, suppressed INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS offline_collections (key TEXT PRIMARY KEY, kind TEXT NOT NULL, id TEXT NOT NULL,
          title TEXT NOT NULL, artwork TEXT, entries TEXT NOT NULL, revision INTEGER, enabled INTEGER NOT NULL, updated_at INTEGER NOT NULL);
        PRAGMA user_version = 5;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 6) {
    connection.transaction(() => {
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS sync_devices (id TEXT PRIMARY KEY, name TEXT NOT NULL, token_hash TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL, last_seen INTEGER NOT NULL DEFAULT 0, last_sequence INTEGER NOT NULL DEFAULT 0, revoked INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS sync_entities (kind TEXT NOT NULL, entity_id TEXT NOT NULL, revision INTEGER NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0, payload TEXT, PRIMARY KEY(kind,entity_id));
        CREATE TABLE IF NOT EXISTS sync_changes (cursor INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL,
          entity_id TEXT NOT NULL, revision INTEGER NOT NULL, deleted INTEGER NOT NULL, payload TEXT, device_id TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS sync_operations (device_id TEXT NOT NULL, operation_id TEXT NOT NULL, sequence INTEGER NOT NULL,
          fingerprint TEXT NOT NULL, acknowledgement TEXT NOT NULL, PRIMARY KEY(device_id,operation_id), UNIQUE(device_id,sequence));
        CREATE TABLE IF NOT EXISTS sync_local_playlists (id TEXT PRIMARY KEY);
        PRAGMA user_version = 6;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 7) {
    connection.transaction(() => {
      // loudness_scanned: 0 pending, 1 measured, 2 unmeasurable (silence or unreadable file).
      const columns = new Set((connection!.pragma('table_info(tracks)') as { name: string }[]).map(column => column.name))
      if (!columns.has('loudness_lufs')) connection!.exec('ALTER TABLE tracks ADD COLUMN loudness_lufs REAL')
      if (!columns.has('true_peak_db')) connection!.exec('ALTER TABLE tracks ADD COLUMN true_peak_db REAL')
      if (!columns.has('loudness_scanned')) connection!.exec('ALTER TABLE tracks ADD COLUMN loudness_scanned INTEGER NOT NULL DEFAULT 0')
      connection!.exec('PRAGMA user_version = 7')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 8) {
    connection.transaction(() => {
      // mix_scanned: 0 pending, 1 measured, 2 unmeasurable (silence, too short or unreadable file).
      const columns = new Set((connection!.pragma('table_info(tracks)') as { name: string }[]).map(column => column.name))
      if (!columns.has('bpm')) connection!.exec('ALTER TABLE tracks ADD COLUMN bpm REAL')
      if (!columns.has('beat_offset_ms')) connection!.exec('ALTER TABLE tracks ADD COLUMN beat_offset_ms REAL')
      if (!columns.has('camelot')) connection!.exec('ALTER TABLE tracks ADD COLUMN camelot TEXT')
      if (!columns.has('intro_end_ms')) connection!.exec('ALTER TABLE tracks ADD COLUMN intro_end_ms REAL')
      if (!columns.has('outro_start_ms')) connection!.exec('ALTER TABLE tracks ADD COLUMN outro_start_ms REAL')
      if (!columns.has('mix_analyzed_at')) connection!.exec('ALTER TABLE tracks ADD COLUMN mix_analyzed_at INTEGER')
      if (!columns.has('mix_scanned')) connection!.exec('ALTER TABLE tracks ADD COLUMN mix_scanned INTEGER NOT NULL DEFAULT 0')
      connection!.exec('PRAGMA user_version = 8')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 9) {
    connection.transaction(() => {
      const columns = new Set((connection!.pragma('table_info(tracks)') as { name: string }[]).map(column => column.name))
      if (!columns.has('intro_peak_ms')) connection!.exec('ALTER TABLE tracks ADD COLUMN intro_peak_ms REAL')
      if (!columns.has('outro_fade_start_ms')) connection!.exec('ALTER TABLE tracks ADD COLUMN outro_fade_start_ms REAL')
      connection!.exec('UPDATE tracks SET mix_scanned = 0 WHERE mix_scanned = 1 AND outro_fade_start_ms IS NULL')
      connection!.exec('PRAGMA user_version = 9')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 10) {
    connection.transaction(() => {
      const columns = new Set((connection!.pragma('table_info(sync_devices)') as { name: string }[]).map(column => column.name))
      if (!columns.has('sync_library')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN sync_library INTEGER NOT NULL DEFAULT 1')
      if (!columns.has('sync_telemetry')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN sync_telemetry INTEGER NOT NULL DEFAULT 0')
      if (!columns.has('telemetry_confirmed_at')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN telemetry_confirmed_at INTEGER NOT NULL DEFAULT 0')
      if (!columns.has('preferences_updated_at')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN preferences_updated_at INTEGER NOT NULL DEFAULT 0')
      if (!columns.has('telemetry_cursor')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN telemetry_cursor INTEGER NOT NULL DEFAULT 0')
      if (!columns.has('listening_device_id')) connection!.exec('ALTER TABLE sync_devices ADD COLUMN listening_device_id TEXT')
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS listening_changes (
          cursor INTEGER PRIMARY KEY AUTOINCREMENT,
          session_id TEXT NOT NULL,
          device_id TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS listening_changes_device_cursor ON listening_changes(device_id, cursor);
      `)
      const missing = connection!.prepare(`
        SELECT id, snapshot FROM listening_sessions
        WHERE NOT EXISTS (SELECT 1 FROM listening_changes WHERE session_id = listening_sessions.id)
      `).all() as { id: string; snapshot: string }[]
      if (missing.length) {
        const insert = connection!.prepare('INSERT INTO listening_changes(session_id, device_id) VALUES(?, ?)')
        for (const row of missing) {
          try {
            const parsed = JSON.parse(row.snapshot) as { deviceId?: string }
            if (parsed.deviceId) insert.run(row.id, parsed.deviceId)
          } catch { /* Ignore malformed legacy snapshot rows during migration. */ }
        }
      }
      connection!.exec('PRAGMA user_version = 10')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 11) {
    connection.transaction(() => {
      const columns = new Set((connection!.pragma('table_info(tracks)') as { name: string }[]).map(column => column.name))
      if (!columns.has('mix_bpm_confidence')) connection!.exec('ALTER TABLE tracks ADD COLUMN mix_bpm_confidence REAL')
      if (!columns.has('mix_key_confidence')) connection!.exec('ALTER TABLE tracks ADD COLUMN mix_key_confidence REAL')
      connection!.exec('UPDATE tracks SET mix_scanned = 0 WHERE mix_scanned = 1 AND (mix_bpm_confidence IS NULL OR mix_key_confidence IS NULL)')
      connection!.exec('PRAGMA user_version = 11')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 12) {
    connection.transaction(() => {
      connection!.exec(`
        CREATE TABLE IF NOT EXISTS saved_albums (
          id TEXT PRIMARY KEY NOT NULL,
          title TEXT NOT NULL,
          artists TEXT NOT NULL,
          artwork TEXT,
          year INTEGER,
          songs TEXT NOT NULL,
          saved_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          deleted INTEGER NOT NULL DEFAULT 0,
          cursor INTEGER NOT NULL
        );
        CREATE UNIQUE INDEX IF NOT EXISTS saved_albums_cursor ON saved_albums(cursor);
        PRAGMA user_version = 12;
      `)
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 13) {
    connection.transaction(() => {
      // Beat grids of both ends and the audible end (mix analyzer 4). Old analyses keep working until they are measured again.
      const columns = new Set((connection!.pragma('table_info(tracks)') as { name: string }[]).map(column => column.name))
      for (const column of ['audible_end_ms', 'intro_bpm', 'intro_downbeat_ms', 'intro_grid_confidence', 'outro_bpm', 'outro_downbeat_ms', 'outro_grid_confidence']) {
        if (!columns.has(column)) connection!.exec(`ALTER TABLE tracks ADD COLUMN ${column} REAL`)
      }
      connection!.exec('UPDATE tracks SET mix_scanned = 0 WHERE mix_scanned = 1 AND outro_grid_confidence IS NULL')
      connection!.exec('PRAGMA user_version = 13')
    })()
  }
  if (Number(connection.pragma('user_version', { simple: true })) < 14) {
    connection.transaction(() => {
      const db = connection!
      db.exec('CREATE TABLE IF NOT EXISTS sync_identity (singleton INTEGER PRIMARY KEY CHECK(singleton=1), id TEXT NOT NULL)')
      db.prepare('INSERT OR IGNORE INTO sync_identity VALUES(1,?)').run(randomUUID())
      const { id } = db.prepare('SELECT id FROM sync_identity').get() as { id: string }
      for (const table of ['sync_entities', 'sync_changes']) {
        const columns = db.pragma(`table_info(${table})`) as { name: string }[]
        if (!columns.some(column => column.name === 'stamp')) db.exec(`ALTER TABLE ${table} ADD COLUMN stamp TEXT`)
        db.prepare(`UPDATE ${table} SET stamp=json_object('clock',json_object(?,revision),'editedAt',0,'by',?) WHERE stamp IS NULL`).run(id, id)
      }
      db.exec('PRAGMA user_version = 14')
    })()
  }
  database = drizzle(connection, { schema })
  return database
}

export function librarySchema() { getDatabase(); return Number(connection!.pragma('user_version', { simple: true })) }
/** Internal transaction owner for the portable synchronization journal. Never expose this over HTTP. */
export function libraryConnection() { getDatabase(); return connection! }

export function closeDatabase() {
  connection?.close()
  connection = undefined
  database = undefined
  releaseLibraryLock()
}
