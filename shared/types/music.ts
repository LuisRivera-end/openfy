import type { ListeningContext } from './telemetry'

export interface Asset {
  id: string
  mime: string
  bytes: number
  hash: string
  variant: 'original' | 'mobile'
}

export type ShuffleMode = 'off' | 'shuffle' | 'smart'

export type TransitionMode = 'off' | 'crossfade' | 'automix'

export interface TrackMixAnalysis {
  bpm: number
  beatOffsetMs: number
  camelot: string
  /** 0..1 reliability of `bpm`/`beatOffsetMs`; absent on older analyses (treated as reliable). */
  bpmConfidence?: number
  /** 0..1 reliability of `camelot`; absent on older analyses (treated as reliable). */
  keyConfidence?: number
  introEndMs?: number
  introPeakMs?: number
  outroFadeStartMs?: number
  outroStartMs?: number
  /** Last moment the song is clearly heard: its 1 s level is within 15 dB of its normal level. */
  audibleEndMs?: number
  /** Beat grid of the first and the last ~45 s: tempo, the first beat of one bar, and its 0..1 reliability. */
  introBpm?: number
  introDownbeatMs?: number
  introGridConfidence?: number
  outroBpm?: number
  outroDownbeatMs?: number
  outroGridConfidence?: number
  analyzedAt: number
}

export interface Track {
  genres?: string[]
  id: string
  title: string
  artist: string
  albumArtist: string
  album: string
  albumId: string
  duration: number
  trackNumber: number
  disc: number
  year: number | null
  format: string
  artwork: string | null
  palette: string[]
  original: Asset
  mobile: Asset | null
  conversion: 'ready' | 'pending' | 'running' | 'failed'
  conversionError: string | null
  conversionProgress: number
  favorite: boolean
  addedAt: number
  /** EBU R128 measurement of the original file; absent until measured. */
  loudness?: TrackLoudness
  /** Tempo, beat grid, key and mix cue points; absent until analyzed. */
  mixAnalysis?: TrackMixAnalysis
}

export interface TrackLoudness {
  /** Integrated loudness in LUFS. */
  integrated: number
  /** True peak in dBTP, when the measurement provided it. */
  truePeak: number | null
}

export interface Playlist {
  id: string
  name: string
  trackIds: string[]
  revision: number
  updatedAt: number
}

export interface Library {
  tracks: Track[]
  playlists: Playlist[]
  youtubeSongs?: SavedYouTubeSong[]
  savedAlbums?: SavedAlbum[]
}

/** A YouTube Music album kept in the library with its full track list, without downloading audio. */
export interface SavedAlbum {
  id: string
  title: string
  artists: YouTubeArtistRef[]
  artwork: string | null
  year: number | null
  songs: YouTubeSong[]
  savedAt: number
}

/** Synchronized form. A removed album stays as a mark without songs. */
export interface SavedAlbumRecord extends SavedAlbum { updatedAt: number; deleted: boolean }

export interface SavedYouTubeSong {
  song: YouTubeSong
  favorite: boolean
  addedAt: number
  localAudio?: StoredYouTubeAudio | null
}

export interface StoredYouTubeAudio {
  asset: Asset
  duration: number
  artwork: string | null
  palette: string[]
  downloadedAt: number
}

export interface AudioDownloadJob {
  id: string
  videoId: string
  song: YouTubeSong
  state: 'queued' | 'downloading' | 'processing' | 'ready' | 'failed' | 'cancelled' | 'removed'
  bytes: number
  total: number
  attempts: number
  error: string | null
  errorCode: string | null
  suppressed: boolean
  createdAt: number
  updatedAt: number
}

export interface OfflineAlbumPresentation {
  description?: { text: string; source: 'apple' | 'youtube' }
  colors?: AlbumPresentationColors
  dominant?: string | null
}

export interface OfflineCollection {
  key: string
  kind: 'album' | 'playlist'
  id: string
  title: string
  artwork: string | null
  entries: PlaybackEntry[]
  revision: number | null
  enabled: boolean
  updatedAt: number
  presentation?: OfflineAlbumPresentation
}

export interface LibraryItem extends NowPlaying { entry: PlaybackEntry; addedAt?: number; albumId?: string }

export interface Album {
  id: string
  title: string
  artist: string
  artwork: string | null
  palette: string[]
  trackIds: string[]
}

export interface Artist { name: string; trackIds: string[]; artwork: string | null }

export interface ImportJob {
  id: string
  filename: string
  state: 'processing' | 'complete' | 'duplicate' | 'failed'
  trackId: string | null
  error: string | null
  createdAt: number
}

export interface DownloadRecord {
  trackId: string
  assetId: string
  state: 'preparing' | 'queued' | 'downloading' | 'ready' | 'error'
  bytes: number
  total: number
  error: string | null
  updatedAt: number
  entry?: PlaybackEntry
  artwork?: string | null
  attempts?: number
  manual?: boolean
}

export interface PlaybackSnapshot {
  queue: string[]
  index: number
  position: number
  repeat: 'off' | 'all' | 'one'
  shuffle: boolean
  volume: number
}

export interface YouTubeSong {
  genres?: string[]
  videoId: string
  title: string
  artists: string[]
  album: string | null
  artwork: string | null
  duration: number | null
  artistRefs?: YouTubeArtistRef[]
  albumId?: string | null
  /** YouTube Music's musicVideoType: ATV is a song (static cover), OMV an official music video, UGC an uploaded video. */
  videoType?: MusicVideoType
}

export type MusicVideoType = 'ATV' | 'OMV' | 'UGC'
/** A video result: `artwork` is its 16:9 thumbnail and `videoType` is always OMV or UGC. */
export interface YouTubeVideo extends YouTubeSong { views: string | null }
export interface VideoSearchResults { videos: YouTubeVideo[]; nextCursor: string | null }
export interface ArtistVideoResults { videos: YouTubeVideo[]; nextCursor: string | null }
/** Body of POST /api/music/video/resolve's answer: the music video to show for a song, if any. */
export interface MusicVideoResult { videoId: string | null; duration: number | null; kind: 'self' | 'counterpart' | null }

export interface MusicSearchResults { songs: YouTubeSong[]; nextCursor: string | null }

export interface YouTubeArtistRef { id: string | null; name: string }
export interface YouTubeArtist { id: string; name: string; artwork: string | null }
export interface ArtistSearchResults { artists: YouTubeArtist[]; nextCursor: string | null }
export interface YouTubeAlbum {
  id: string
  title: string
  artists: YouTubeArtistRef[]
  artwork: string | null
  year: number | null
}
export interface AlbumSearchResults { albums: YouTubeAlbum[]; nextCursor: string | null }
export interface YouTubeArtistProfile extends YouTubeArtist {
  /** Wide header image, when the provider has one; `artwork` is the portrait. */
  banner: string | null
  description: string | null
  similar: YouTubeArtist[]
  topSongs: YouTubeSong[]
  albums: YouTubeAlbum[]
  singles: YouTubeAlbum[]
  /** Optional: older servers and cached profiles have none. */
  videos?: YouTubeVideo[]
  expandable: { songs: boolean; albums: boolean; singles: boolean; videos?: boolean }
}
export interface YouTubeAlbumDetail extends YouTubeAlbum { songs: YouTubeSong[]; description?: string | null }
export interface ArtistReleaseResults { albums: YouTubeAlbum[]; nextCursor: string | null }

export type PlaybackEntry = ({ source: 'local'; trackId: string } | { source: 'youtube'; song: YouTubeSong }) & { queueId?: string; context?: ListeningContext }

export interface PlaybackSnapshotV2 extends Omit<PlaybackSnapshot, 'queue'> {
  version: 2
  queue: PlaybackEntry[]
}
export interface PlaybackSnapshotV3 extends Omit<PlaybackSnapshotV2, 'version'> {
  version: 3
  originalOrder: string[]
  repeatShuffleMigrated?: boolean
  shuffleMode?: ShuffleMode
}

export type NowPlaying = Pick<Track, 'id' | 'title' | 'artist' | 'album' | 'artwork' | 'palette' | 'duration' | 'favorite' | 'format'> & {
  genres?: string[]
  source: 'local' | 'youtube'
  mixAnalysis?: TrackMixAnalysis
}

/** Body of POST /api/motion/resolve for an artist's editorial header video (16:9). Album titles disambiguate namesakes. */
export interface ArtistMotionEntry { source: 'artist'; artistId?: string; name: string; albums: string[] }

/** Page colours of an artist, from shared/utils/artist-theme.ts (pinned by tests/fixtures/artist-theme-contract.json). */
export interface ArtistTheme { base: string; secondary: string; deep: string; surface: string; neutral: boolean }

/** The looping video that replaces the cover in the desktop Big Picture, when the album has one. */
export type MotionArtResult = { status: 'ready'; url: string; width: number; height: number }
  | { status: 'none'; retryAfterMs?: number } | { status: 'unmatched'; retryAfterMs: number }

export interface AlbumPresentationColors {
  background: string
  text1: string | null
  text2: string | null
  text3: string | null
  text4: string | null
}

export interface AlbumPresentation {
  motion: MotionArtResult
  description?: { text: string; source: 'apple' | 'youtube' }
  colors?: AlbumPresentationColors
}

export type AlbumPresentationRequest =
  | { source: 'local'; trackId: string; motion?: boolean }
  | { source: 'youtube'; albumId?: string; artists: string[]; album: string; motion?: boolean }

export interface PlaybackEvent {
  at: number
  type: string
  trackId: string | null
  position: number
  visibility: string
  detail?: string
}
