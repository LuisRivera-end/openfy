import { describe, expect, it } from 'vitest'
import { writeFileSync } from 'node:fs'
import { availablePeriods, buildRecap, isPeriodAvailable, isRecapPeriodId, listeningHour, meetsThreshold, periodBounds, periodTotals, RECAP_THRESHOLD, type RecapTrackMeta } from '../../shared/utils/recap'
import type { PlaybackEntry } from '../../shared/types/music'
import type { ListeningSession } from '../../shared/types/telemetry'
import fixture from '../fixtures/recap-contract.json'

type FixtureTrack = Omit<RecapTrackMeta, 'artwork' | 'item'>
const tracks = fixture.tracks as Record<string, FixtureTrack>
const now = Date.parse(fixture.now)
const device = '11111111-1111-4111-8111-111111111111'

export function fixtureEntry(key: string): PlaybackEntry {
  const track = tracks[key]!
  if (!key.startsWith('youtube:')) return { source: 'local', trackId: key }
  return { source: 'youtube', song: { videoId: key.slice(8), title: track.title, artists: track.artists, album: track.album, albumId: track.albumId, artwork: null, duration: 200, genres: track.genres } }
}
function fixtureSessions(): ListeningSession[] {
  return fixture.sessions.map((value, index) => {
    const startedAt = Date.parse(value.startedAt)
    const listenedMs = Object.values(value.days).reduce((sum, ms) => sum + ms, 0)
    return { id: `00000000-0000-4000-8000-${String(index).padStart(12, '0')}`, deviceId: device, sequence: 1, entry: fixtureEntry(value.track), startedAt,
      updatedAt: startedAt + listenedMs, durationMs: 200000, listenedMs, days: value.days, qualifiedAt: value.qualifiedAt ? Date.parse(value.qualifiedAt) : null }
  })
}
const resolve = (key: string): RecapTrackMeta | null => tracks[key] ? { ...tracks[key]!, artwork: `/art/${tracks[key]!.title}.jpg`, item: null } : null
const strip = <T>(value: T) => JSON.parse(JSON.stringify(value, (key, field) => key === 'item' || key === 'generatedAt' ? undefined : field))

describe('recap contract', () => {
  const sessions = fixtureSessions()
  const recap = buildRecap(sessions, fixture.periodId, resolve, now)

  it('pins the threshold', () => expect(RECAP_THRESHOLD).toEqual(fixture.threshold))
  it('matches the shared expected summary', () => {
    if (process.env.RECAP_FIXTURE_WRITE) writeFileSync('tests/fixtures/recap-contract.json', JSON.stringify({ ...fixture, expected: strip(recap) }, null, 2) + '\n')
    expect(strip(recap)).toEqual(fixture.expected)
  })
  it('splits periods on Mexico City days', () => {
    expect(recap.totals).toEqual({ listenedMs: 3260000, plays: 6, distinctTracks: 6, distinctArtists: 3, activeDays: 7 })
    expect(recap.habits.biggestDay).toEqual({ day: '2026-11-11', listenedMs: 1100000 })
    expect(listeningHour(Date.parse('2026-12-01T03:00:00Z'))).toBe(21)
    expect(recap.habits.hours[23]).toBe(Math.round(800000 / 60000))
    expect(recap.habits.favoriteHour).toBe(20)
  })
  it('ranks by minutes, then plays, then title', () => {
    expect(recap.top.tracks.map(track => track.title)).toEqual(['Cometa', 'Brisa', 'Alba', 'Duna', 'Eco'])
    expect(recap.top.artists.map(group => [group.name, group.listenedMs])).toEqual([['Luz Norte', 2600000], ['Rayo', 1500000], ['Sal', 360000]])
    expect(recap.top.albums.map(group => group.name)).toEqual(['Órbita', 'Mareas'])
    expect(recap.top.albums[0]!.artwork).toBe('/art/Cometa.jpg')
    expect(recap.top.genres.map(genre => genre.name)).toEqual(['Electrónica', 'Pop', 'Indie'])
  })
  it('cuts streaks at the period edge and keeps the first of equal streaks', () => {
    expect(recap.habits.longestStreak).toEqual({ days: 3, from: '2026-11-10', to: '2026-11-12' })
  })
  it('counts only first-ever listens as discoveries', () => {
    expect(recap.discoveries.newTracks).toBe(5)
    expect(recap.discoveries.newArtists).toBe(2)
    expect(recap.discoveries.topNew.map(track => track.title)).toEqual(['Cometa', 'Brisa', 'Duna'])
    expect(recap.discoveries.sources).toEqual({ localMs: 1400000, youtubeMs: 1860000 })
    expect(recap.partial).toBe(false)
    expect(recap.dataFrom).toBe('2026-10-20')
  })
  it('opens months after they close and years from December, partial until closed', () => {
    expect(isPeriodAvailable('2026-11', now)).toBe(true)
    expect(isPeriodAvailable('2026-12', now)).toBe(false)
    expect(isPeriodAvailable('2026', now)).toBe(true)
    expect(isPeriodAvailable('2026', Date.parse('2026-11-30T12:00:00Z'))).toBe(false)
    expect(availablePeriods(sessions, now)).toEqual([
      { id: '2026', kind: 'year', partial: true, listenedMs: 3760000, activeDays: 9 },
      { id: '2026-11', kind: 'month', partial: false, listenedMs: 3260000, activeDays: 7 },
    ])
    expect(buildRecap(sessions, '2026', resolve, now).partial).toBe(true)
  })
  it('rejects malformed ids and thin periods', () => {
    for (const id of ['2026-13', '2026-1', '26', '2026-11-01', '']) expect(isRecapPeriodId(id)).toBe(false)
    expect(periodBounds('2028-02')).toEqual({ kind: 'month', from: '2028-02-01', to: '2028-02-29' })
    expect(meetsThreshold(periodTotals(sessions, '2026-10'))).toBe(false)
    expect(meetsThreshold(periodTotals(sessions.slice(0, 5), '2026-11'))).toBe(false)
  })
})
