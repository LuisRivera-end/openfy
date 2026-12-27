import type { LibraryItem } from './music'

/** `YYYY-MM` for a month; `YYYY` for the annual season, December 1 of YYYY-1 to November 30 of YYYY (December 23 for 2026). Days are America/Mexico_City listening days. */
export type RecapPeriodId = string
export type RecapKind = 'month' | 'year'

export interface RecapTotals { listenedMs: number; plays: number; distinctTracks: number; distinctArtists: number; activeDays: number }
export interface RecapTrack {
  key: string; title: string; artist: string; album: string | null; artwork: string | null
  source: 'local' | 'youtube'; listenedMs: number; plays: number; item: LibraryItem | null
}
/** `trackKey` is the key of the group's best-ranked track, so the client can play it. */
export interface RecapGroup { name: string; subtitle: string; id: string | null; artwork: string | null; listenedMs: number; plays: number; trackKey: string | null }
export interface RecapGenre { name: string; listenedMs: number }
export interface RecapHabits {
  /** Minutes credited to the local hour each session started, 0–23. */
  hours: number[]
  /** Milliseconds per weekday, 0 = Sunday … 6 = Saturday. */
  weekdays: number[]
  favoriteHour: number | null
  favoriteWeekday: number | null
  longestStreak: { days: number; from: string; to: string } | null
  biggestDay: { day: string; listenedMs: number } | null
}
export interface RecapDiscoveries { newTracks: number; newArtists: number; topNew: RecapTrack[] }

export interface RecapHighlight {
  kind: 'loop' | 'obsession'
  track: RecapTrack
  plays: number
  previousPlays: number
  from: string
  to: string
  firstListenMs?: number
}

export interface RecapSong {
  key: string
  title: string
  artist: string
  album: string
  genres: string[]
  plays: number
}

export interface RecapSummary {
  soundtrack?: RecapSong[]
  artistTracks?: number
  highlight?: RecapHighlight
  version: 1
  periodId: RecapPeriodId
  kind: RecapKind
  from: string
  to: string
  timezone: string
  /** Year still open, or listening data begins after the period starts. */
  partial: boolean
  /** First listening day ever recorded; when it falls inside the period, every track is "new". */
  dataFrom: string | null
  generatedAt: number
  totals: RecapTotals
  top: { tracks: RecapTrack[]; artists: RecapGroup[]; albums: RecapGroup[]; genres: RecapGenre[] }
  habits: RecapHabits
  discoveries: RecapDiscoveries
}

export interface RecapPeriod { id: RecapPeriodId; kind: RecapKind; partial: boolean; listenedMs: number; activeDays: number }
export interface RecapPeriods { periods: RecapPeriod[] }
