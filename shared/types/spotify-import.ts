import type { YouTubeSong } from './music'

/** Contract for importing a Spotify "Download your data" export on the server (web and Windows). */

/** Rejection reasons of the export reader, same as Android's `SpotifyExportError`. */
export type SpotifyExportError = 'UNSUPPORTED' | 'TOO_LARGE'

export interface SpotifyExportTrack {
  title: string
  artists: string[]
  album?: string
  uri?: string
  durationMs?: number
  isrc?: string
  /** Present in YourLibrary.json (becomes a favorite). */
  saved: boolean
}

export interface SpotifyExportPlaylist {
  name: string
  /** Indexes into `SpotifyExportLibrary.tracks`, distinct, in playlist order. */
  tracks: number[]
}

export interface SpotifyExportLibrary {
  tracks: SpotifyExportTrack[]
  playlists: SpotifyExportPlaylist[]
}

/** `accepted` is transient (decided, song not yet persisted), as on Android. */
export type SpotifyTrackStatus = 'accepted' | 'matched' | 'review' | 'missing' | 'omitted'

export interface SpotifyTrackResult {
  status: SpotifyTrackStatus
  /** 1 for accepted, 1–3 for review, empty otherwise. */
  candidates: YouTubeSong[]
  /** `youtube:<videoId>`, only when matched. */
  songId?: string
}

export type SpotifyImportPhase = 'preview' | 'running' | 'paused' | 'failed' | 'complete' | 'cancelled'

/** Summary returned by every endpoint; never includes the export's personal data. */
export interface SpotifyImportJob {
  id: string
  phase: SpotifyImportPhase
  createdAt: string
  totals: { tracks: number; saved: number; playlists: number }
  progress: { processed: number; matched: number; review: number; missing: number; omitted: number }
  /** Spanish user-facing message for `failed`. */
  error?: string
}

export interface SpotifyReviewItem {
  index: number
  track: Pick<SpotifyExportTrack, 'title' | 'artists' | 'album' | 'durationMs'>
  status: 'review' | 'missing'
  candidates: YouTubeSong[]
}

/**
 * HTTP API (all under /api/spotify-import, one job at a time):
 *  POST   /api/spotify-import            body: raw zip or JSON (application/octet-stream) → SpotifyImportJob (phase 'preview'); 413 TOO_LARGE, 415 UNSUPPORTED, 409 if a job is running
 *  GET    /api/spotify-import            → SpotifyImportJob | null (current job)
 *  POST   /api/spotify-import/:id/start  → SpotifyImportJob ('running')
 *  GET    /api/spotify-import/:id/review → SpotifyReviewItem[] (only when complete)
 *  POST   /api/spotify-import/:id/review body: { index: number, videoId: string | null } → SpotifyTrackResult (null = omit)
 *  DELETE /api/spotify-import/:id        → cancels and discards the job (already saved songs and playlists stay)
 */
export const SPOTIFY_IMPORT_LIMITS = {
  entryBytes: 50 * 1024 * 1024,
  archiveBytes: 200 * 1024 * 1024,
  entries: 1024,
  searchSpacingMs: 700,
  maxAttempts: 5,
  backoffBaseMs: 10_000,
} as const
