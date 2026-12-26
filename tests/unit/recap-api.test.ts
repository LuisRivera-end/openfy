import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { getDatabase, closeDatabase } from '../../server/database'
import { listeningDays, listeningSessions } from '../../server/database/schema'
import { ingestListening } from '../../server/utils/telemetry'
import { clearRecapCache, recapPeriods, recapSummary } from '../../server/utils/recap'
import * as library from '../../server/utils/library'
import type { Library, Track } from '../../shared/types/music'
import type { ListeningSession } from '../../shared/types/telemetry'
import fixture from '../fixtures/recap-contract.json'

const now = Date.parse(fixture.now)
const tracks = fixture.tracks as Record<string, { title: string; artists: string[]; album: string | null; albumId: string | null; genres: string[] }>
let directory: string
beforeAll(async () => { directory = await mkdtemp(join(tmpdir(), 'openfy-recap-')); process.env.OPENFY_DATA_DIR = directory })
beforeEach(() => { const db = getDatabase(); db.delete(listeningDays).run(); db.delete(listeningSessions).run(); clearRecapCache() })
afterAll(async () => { vi.restoreAllMocks(); closeDatabase(); delete process.env.OPENFY_DATA_DIR; await rm(directory, { recursive: true, force: true }) })

function sessions(): ListeningSession[] {
  return fixture.sessions.map((value, index) => {
    const track = tracks[value.track]!
    const startedAt = Date.parse(value.startedAt)
    const listenedMs = Object.values(value.days).reduce((sum, ms) => sum + ms, 0)
    const entry = value.track.startsWith('youtube:')
      ? { source: 'youtube' as const, song: { videoId: value.track.slice(8), title: track.title, artists: track.artists, album: track.album, albumId: track.albumId, artwork: null, duration: 200, genres: track.genres } }
      : { source: 'local' as const, trackId: value.track }
    return { id: `00000000-0000-4000-8000-${String(index).padStart(12, '0')}`, deviceId: '11111111-1111-4111-8111-111111111111', sequence: 1, entry, startedAt,
      updatedAt: startedAt + listenedMs, durationMs: 200000, listenedMs, days: value.days, qualifiedAt: value.qualifiedAt ? Date.parse(value.qualifiedAt) : null }
  })
}
function localLibrary(): Library {
  const local = Object.entries(tracks).filter(([key]) => !key.startsWith('youtube:')).map(([id, track]) => ({
    id, title: track.title, artist: track.artists[0]!, albumArtist: track.artists[0]!, album: track.album!, albumId: track.albumId!, duration: 200, trackNumber: 1, disc: 1, year: 2026,
    format: 'FLAC', artwork: `/api/assets/${id}/artwork`, palette: [], favorite: false, addedAt: 0, genres: track.genres, conversion: 'ready', conversionError: null, conversionProgress: 1,
  }) as unknown as Track)
  return { tracks: local, youtubeSongs: [], playlists: [] } as unknown as Library
}

describe('recap API helpers', () => {
  it('lists qualifying periods and builds the month from stored listening', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    ingestListening(sessions())
    expect(recapPeriods(now).periods.map(period => period.id)).toEqual(['2026', '2026-11'])
    const summary = recapSummary('2026-11', now)!
    expect(summary.top.tracks.map(track => track.title)).toEqual(['Cometa', 'Brisa', 'Alba', 'Duna', 'Eco'])
    expect(summary.top.tracks[1]!.item?.entry).toEqual({ source: 'local', trackId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' })
    expect(summary.top.albums.map(album => album.name)).toEqual(['Órbita', 'Mareas'])
    expect(summary.discoveries.newArtists).toBe(2)
  })
  it('updates the live recap after a December ingest', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    ingestListening(sessions())
    const before = recapSummary('2026', now)!
    const startedAt = Date.parse('2026-12-02T18:00:00Z')
    const song = { videoId: 'abcdefghijk', title: 'Diciembre', artists: ['Invierno'], album: null, artwork: null, duration: 200 }
    ingestListening([{ ...sessions()[0]!, id: '00000000-0000-4000-8000-999999999999',
      entry: { source: 'youtube', song }, startedAt, updatedAt: startedAt + 200000, qualifiedAt: startedAt + 200000,
      listenedMs: 200000, days: { '2026-12-02': 200000 } }])
    const after = recapSummary('2026', now)!
    expect(after.totals.listenedMs).toBe(before.totals.listenedMs + 200000)
    expect(after.totals.plays).toBe(before.totals.plays + 1)
    expect(after.highlight?.track.key).toBeTruthy()
    expect(after.to).toBe('2026-12-23')
  })

  it('returns null for open or thin periods and refreshes after an ingest', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    expect(recapSummary('2026-11', now)).toBeNull()
    expect(recapPeriods(now).periods).toEqual([])
    ingestListening(sessions())
    expect(recapSummary('2026-12', now)).toBeNull()
    expect(recapSummary('2026-11', now)?.totals.listenedMs).toBe(3260000)
    expect(recapPeriods(now).periods).toHaveLength(2)
  })
  it('answers an empty history without a recap instead of failing', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    expect(recapPeriods(now)).toEqual({ periods: [] })
    expect(recapSummary('2026', now)).toBeNull()
  })
  it('counts a session once when a phone sends it again or an older copy arrives late', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    const latest = sessions().map(session => ({ ...session, sequence: 3 }))
    ingestListening(latest)
    const before = recapSummary('2026-11', now)!
    ingestListening(latest)
    ingestListening(latest.map(session => ({ ...session, sequence: 2, listenedMs: 1000, days: { [Object.keys(session.days)[0]!]: 1000 }, qualifiedAt: null })))
    expect(recapSummary('2026-11', now)!).toEqual(before)
    expect(before.totals.listenedMs).toBe(fixture.expected.totals.listenedMs)
  })
  it('keeps songs that left the library in the totals but not in the ranking', () => {
    vi.spyOn(library, 'readLibrary').mockReturnValue(localLibrary())
    ingestListening(sessions())
    const full = recapSummary('2026-11', now)!
    clearRecapCache()
    vi.spyOn(library, 'readLibrary').mockReturnValue({ ...localLibrary(), tracks: [] })
    const without = recapSummary('2026-11', now)!
    expect({ ...without.totals, distinctArtists: 0 }).toEqual({ ...full.totals, distinctArtists: 0 })
    expect(without.top.tracks.every(track => track.source === 'youtube')).toBe(true)
  })
})
