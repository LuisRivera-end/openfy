import type { PlaybackEntry, SavedAlbumRecord, YouTubeSong } from './music'
import type { ListeningSession } from './telemetry'

export interface SyncStamp { clock: Record<string, number>; editedAt: number; by: string }
export interface SyncPlaylist { name: string; trackIds: string[]; songs: YouTubeSong[] }
export interface SyncFavorite { song: YouTubeSong; favorite: boolean }
export interface SyncOperation {
  stamp?: SyncStamp
  operationId: string; sequence: number; kind: 'favorite' | 'playlist' | 'deletePlaylist'
  entityId: string; baseRevision: number; payload: SyncFavorite | SyncPlaylist | Record<string, never>
}
export interface SyncChange {
  stamp?: SyncStamp
  cursor: number; kind: 'favorite' | 'playlist'; entityId: string; revision: number
  deleted: boolean; payload: SyncFavorite | SyncPlaylist | null
}
export interface SyncAcknowledgement { operationId: string; entityId: string; revision: number; conflictId?: string }

export interface SyncPreferences {
  syncLibrary: boolean
  syncTelemetry: boolean
  telemetryConfirmedAt: number
  preferencesUpdatedAt: number
}
export interface SyncDeviceInfo extends SyncPreferences {
  id: string
  name: string
  createdAt: number
  lastSeen: number
}
export interface SyncLanInfo {
  available: boolean
  serviceId: string
  name: string
  ips: string[]
  port: number
}
export interface PairingQrMatrix {
  size: number
  modules: string
}
export interface PairingInfo {
  code: string
  expiresAt: number
  payload: string
  qr: PairingQrMatrix
  lan: SyncLanInfo
}
export interface PortableLocalEntry {
  source: 'portable'
  hash: string
  title: string
  artist: string
  album: string | null
  durationMs: number | null
}
export type ListeningSessionWire = ListeningSession<
  Extract<PlaybackEntry, { source: 'youtube' }> | PortableLocalEntry
>
export interface SyncTelemetryExchange {
  accepted: { id: string; sequence: number }[]
  sessions: ListeningSessionWire[]
  cursor: number
  hasMore: boolean
}
/** Only answered to phones that send `savedAlbumsCursor`; older apps and servers ignore the fields. */
export interface SyncSavedAlbumsExchange {
  accepted: { id: string; updatedAt: number }[]
  changes: SavedAlbumRecord[]
  cursor: number
  hasMore: boolean
}
export interface SyncExchange {
  acknowledgements: SyncAcknowledgement[]
  changes: SyncChange[]
  cursor: number
  hasMore: boolean
  preferences: SyncPreferences
  telemetry: SyncTelemetryExchange
  savedAlbums?: SyncSavedAlbumsExchange
}
export interface PairingPayload {
  v: 1
  id: string
  name: string
  ips: string[]
  port: number
  pin: string
  code: string
}
export interface ManualSyncAddress {
  host: string
  port: number
}
