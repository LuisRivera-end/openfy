import { describe, expect, it } from 'vitest'
import { writeFileSync } from 'node:fs'
import { availablePeriods, buildRecap, isPeriodClosed, isPeriodAvailable, isRecapPeriodId, listeningHour, meetsThreshold, periodBounds, periodTotals, RECAP_THRESHOLD, type RecapTrackMeta } from '../../shared/utils/recap'
import type { PlaybackEntry } from '../../shared/types/music'
import type { ListeningSession } from '../../shared/types/telemetry'
import fixture from '../fixtures/recap-contract.json'
import { buildStorySlides, clampGradientColor, contiguousTrackDwellMs, hasDiscoveries, isHomePeriodEligible, normalizeTrackGradientColor, streakCalendarMonth } from '../../app/lib/recap-format'
import type { RecapPeriod, RecapSummary } from '../../shared/types/recap'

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
    expect(recap.discoveries).not.toHaveProperty('sources')
    expect(recap.partial).toBe(false)
    expect(recap.dataFrom).toBe('2026-10-20')
  })
  it('opens months after they close and seasons on their December 1, partial only when data starts later', () => {
    expect(isPeriodAvailable('2026-11', now)).toBe(true)
    expect(isPeriodAvailable('2026-12', now)).toBe(false)
    expect(isPeriodAvailable('2026', now)).toBe(true)
    expect(isPeriodAvailable('2026', Date.parse('2026-11-30T12:00:00Z'))).toBe(false)
    expect(isPeriodAvailable('2026', Date.parse('2026-12-01T12:00:00Z'))).toBe(true)
    expect(availablePeriods(sessions, now)).toEqual([
      { id: '2026', kind: 'year', partial: true, listenedMs: 3760000, activeDays: 9 },
      { id: '2026-11', kind: 'month', partial: false, listenedMs: 3260000, activeDays: 7 },
    ])
    expect(buildRecap(sessions, '2026', resolve, now).partial).toBe(true)
    expect(buildRecap(sessions, '2026', resolve, now).from).toBe('2025-12-01')
  })
  it('extends only 2026 and closes after December 23 in Mexico City', () => {
    expect(periodBounds('2026')).toEqual({ kind: 'year', from: '2025-12-01', to: '2026-12-23' })
    expect(periodBounds('2027')).toEqual({ kind: 'year', from: '2026-12-01', to: '2027-11-30' })
    expect(isPeriodClosed('2026', Date.parse('2026-12-24T05:59:59Z'))).toBe(false)
    expect(isPeriodClosed('2026', Date.parse('2026-12-24T06:00:00Z'))).toBe(true)
    expect(periodBounds('2026-12')).toEqual({ kind: 'month', from: '2026-12-01', to: '2026-12-31' })
  })
  it('selects a weekly surge or a verified loop, including a December-only first year', () => {
    const keys = Object.keys(tracks)
    const play = (i: number, day: number, qualified = true) => {
      const startedAt = Date.UTC(2026, 11, day, 15)
      const listenedMs = qualified ? 410000 : 2035
      return { ...sessions[0]!, entry: fixtureEntry(keys[i]!), startedAt, listenedMs,
        qualifiedAt: qualified ? startedAt + listenedMs : null,
        days: { [new Date(startedAt).toISOString().slice(0, 10)]: listenedMs } }
    }
    const rows = [play(1, 9), play(0, 10, false), play(0, 17), play(0, 18), play(1, 19, false), play(0, 23), play(0, 24)]
    const after = Date.parse('2026-12-25T18:00:00Z')
    const annual = () => buildRecap([...rows].reverse(), '2026', resolve, after)
    expect(annual().highlight).toMatchObject({ kind: 'obsession', track: { key: keys[0] }, plays: 3,
      previousPlays: 0, firstListenMs: 2035, from: '2026-12-17', to: '2026-12-23' })
    expect(periodTotals(rows, '2026').plays).toBe(4)
    expect(periodTotals(rows, '2027').plays).toBe(5)
    expect(availablePeriods([...rows, play(2, 13), play(3, 14), play(4, 15)], after).map(p => p.id)).toEqual(['2026'])
    rows.splice(4, 1)
    expect(annual().highlight).toMatchObject({ kind: 'loop', plays: 3, from: '2026-12-17', to: '2026-12-23' })
    expect(buildRecap(rows.slice(2, 4), '2026', resolve, after).highlight).toBeUndefined()
    expect(buildRecap(rows, '2026-12', resolve, after).highlight).toBeUndefined()
  })
  it('counts a December day in the season that the next year names', () => {
    const december: ListeningSession = {
      id: '00000000-0000-4000-8000-000000000099', deviceId: device, sequence: 1, entry: fixtureEntry('youtube:fffffffffff'),
      startedAt: Date.parse('2025-12-05T02:00:00Z'), updatedAt: Date.parse('2025-12-05T02:15:00Z'), durationMs: 200000,
      listenedMs: 900000, days: { '2025-12-05': 900000 }, qualifiedAt: null,
    }
    expect(periodTotals([december], '2026')).toMatchObject({ listenedMs: 900000, activeDays: 1 })
    expect(periodTotals([december], '2025')).toMatchObject({ listenedMs: 0, activeDays: 0 })
    expect(availablePeriods([...sessions, december], now).find(period => period.id === '2026')).toMatchObject({ listenedMs: 4660000, activeDays: 10, partial: true })
  })
  it('groups artists by YouTube id, taking the first known id in rank order, and points each group at its best track', () => {
    expect(recap.top.artists.map(group => [group.name, group.id, group.artwork, group.trackKey])).toEqual([
      ['Luz Norte', 'UCLuzNorteLuzNorteLuzNor', null, 'youtube:ccccccccccc'],
      ['Rayo', 'UCRayoRayoRayoRayoRayoRa', null, 'youtube:ccccccccccc'],
      ['Sal', 'UCSalSalSalSalSalSalSalS', null, 'youtube:eeeeeeeeeee'],
    ])
    expect(recap.top.albums.map(group => [group.name, group.trackKey])).toEqual([['Órbita', 'youtube:ccccccccccc'], ['Mareas', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb']])
  })
  it('rejects malformed ids and thin periods', () => {
    for (const id of ['2026-13', '2026-1', '26', '2026-11-01', '']) expect(isRecapPeriodId(id)).toBe(false)
    expect(periodBounds('2028-02')).toEqual({ kind: 'month', from: '2028-02-01', to: '2028-02-29' })
    expect(meetsThreshold(periodTotals(sessions, '2026-10'))).toBe(false)
    expect(meetsThreshold(periodTotals(sessions.slice(0, 5), '2026-11'))).toBe(false)
  })
})

describe('home eligibility and story slides', () => {
  const season = (id: string): RecapPeriod => ({ id, kind: 'year', partial: false, listenedMs: 0, activeDays: 0 })
  const month = (id: string): RecapPeriod => ({ id, kind: 'month', partial: false, listenedMs: 0, activeDays: 0 })
  // Noon in Mexico City (UTC-6, no daylight saving) keeps the listening day equal to the date.
  const day = (isoDay: string) => Date.parse(`${isoDay}T12:00:00-06:00`)
  const summary = buildRecap(fixtureSessions(), '2026', resolve, now)
  const kinds = (value: RecapSummary) => buildStorySlides(value).map(slide => slide.id)

  it('offers a season only from December 1 through December 31 of its year', () => {
    expect(isHomePeriodEligible(season('2026'), day('2026-11-30'))).toBe(false)
    expect(isHomePeriodEligible(season('2026'), day('2026-12-01'))).toBe(true)
    expect(isHomePeriodEligible(season('2026'), day('2026-12-31'))).toBe(true)
    expect(isHomePeriodEligible(season('2026'), day('2027-01-01'))).toBe(false)
  })
  it('never offers monthly periods on the home card', () => {
    expect(isHomePeriodEligible(month('2026-12'), day('2026-12-15'))).toBe(false)
    expect(isHomePeriodEligible(month('2026-11'), day('2026-12-01'))).toBe(false)
  })
  it('orders the story slides and omits the sources slide', () => {
    expect(kinds(summary)).toEqual([
      'intro', 'minutes', 'topTrack', 'topTracks', 'topArtist', 'topArtists', 'topAlbum', 'topAlbums',
      'topGenres', 'hour', 'weekday', 'streak', 'discoveries', 'summary',
    ])
  })
  it('keeps first-year highlights independent of the discovery section', () => {
    expect(hasDiscoveries(summary)).toBe(false)
    expect(kinds(summary)).toContain('discoveries')
    expect(kinds({ ...summary, highlight: undefined })).not.toContain('discoveries')
  })
  it('adds discoveries before the summary once the period is not the first history', () => {
    expect(kinds({ ...summary, highlight: undefined, dataFrom: '2025-01-01' })).toEqual([
      'intro', 'minutes', 'topTrack', 'topTracks', 'topArtist', 'topArtists', 'topAlbum', 'topAlbums',
      'topGenres', 'hour', 'weekday', 'streak', 'discoveries', 'summary',
    ])
  })
  it('drops the artist and album slides when there is no ranking for them', () => {
    const noGroups = { ...summary, top: { ...summary.top, artists: [], albums: [] } }
    expect(kinds(noGroups)).not.toEqual(expect.arrayContaining(['topArtist', 'topArtists', 'topAlbum', 'topAlbums']))
  })
  it('gives each slide the song it is about, or null', () => {
    const slides = buildStorySlides(summary)
    const byId = Object.fromEntries(slides.map(slide => [slide.id, slide]))
    const lead = summary.top.tracks[0]!.key
    expect(byId.intro!.trackKey).toBe(lead)
    expect(byId.minutes!.trackKey).toBe(lead)
    expect(byId.topTrack!.trackKey).toBe(lead)
    expect(byId.topTracks!.trackKey).toBe(lead)
    expect(byId.topArtist!.trackKey).toBe(summary.top.artists[0]!.trackKey)
    expect(byId.topArtists!.trackKey).toBe(summary.top.artists[0]!.trackKey)
    expect(byId.topAlbum!.trackKey).toBe(summary.top.albums[0]!.trackKey)
    expect(byId.topAlbums!.trackKey).toBe(summary.top.albums[0]!.trackKey)
    expect(byId.discoveries!.trackKey).toBe(summary.highlight!.track.key)
    expect(byId.summary!.trackKey).toBe(lead)
    for (const id of ['topGenres', 'hour', 'weekday', 'streak'] as const) expect(byId[id]!.trackKey).toBeNull()
  })
  it('gives the artist and album slides the nine-second dwell', () => {
    const byId = Object.fromEntries(buildStorySlides(summary).map(slide => [slide.id, slide]))
    expect(byId.topArtist!.dwellMs).toBe(9000)
    expect(byId.topAlbum!.dwellMs).toBe(9000)
    expect(byId.summary!.dwellMs).toBeNull()
  })
  it('resolves the streak calendar month from the reference date instead of the season year', () => {
    const decStreak: RecapSummary = {
      ...summary,
      periodId: '2026',
      from: '2025-12-01',
      to: '2026-12-23',
      habits: {
        ...summary.habits,
        longestStreak: { days: 5, from: '2025-12-10', to: '2025-12-14' },
        biggestDay: { day: '2026-02-29', listenedMs: 600000 },
      },
    }
    expect(streakCalendarMonth(decStreak)).toEqual({ year: 2025, month: 12, count: 31 })

    const febLeapFallback: RecapSummary = {
      ...decStreak,
      habits: {
        ...decStreak.habits,
        longestStreak: null,
        biggestDay: { day: '2024-02-15', listenedMs: 600000 },
      },
    }
    expect(streakCalendarMonth(febLeapFallback)).toEqual({ year: 2024, month: 2, count: 29 })
  })
  it('clamps gradient colors to HSL lightness <= 0.35 and sums contiguous track dwell', () => {
    const hslLightness = (hex: string) => {
      const v = Number.parseInt(hex.slice(1), 16)
      const channels = [(v >> 16) & 255, (v >> 8) & 255, v & 255].map(c => c / 255)
      return (Math.max(...channels) + Math.min(...channels)) / 2
    }
    for (const sample of ['#ffffff', '#ffff00', '#88ffaa', '#ff99cc', '#166b5b']) {
      expect(hslLightness(clampGradientColor(sample, 0.35))).toBeLessThanOrEqual(0.35)
    }
    expect(clampGradientColor('#166b5b', 0.35)).toBe('#166b5b')

    const slides = buildStorySlides(summary)
    // In the contract fixture, intro..topAlbums all share the top track key (23,200ms + 15,000ms + 15,000ms? wait: check).
    const firstKey = slides[0]!.trackKey
    const expectedDwell = slides
      .slice(0, slides.findIndex(s => s.trackKey !== firstKey || s.dwellMs === null))
      .reduce((sum, s) => sum + (s.dwellMs ?? 0), 0)
    expect(expectedDwell).toBeGreaterThan(20000)
    expect(contiguousTrackDwellMs(slides, 0)).toBe(expectedDwell)
    expect(contiguousTrackDwellMs(slides, slides.length - 1)).toBe(0)
  })
  it('boosts saturation and bounds lightness for cover gradients while falling back to Openfy accent on grays', () => {
    const toHsl = (hex: string) => {
      const v = Number.parseInt(hex.slice(1), 16)
      const [r, g, b] = [(v >> 16) & 255, (v >> 8) & 255, v & 255].map(c => c / 255) as [number, number, number]
      const max = Math.max(r, g, b)
      const min = Math.min(r, g, b)
      const d = max - min
      const l = (max + min) / 2
      let s = 0
      let h = 0
      if (d !== 0) {
        s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
        if (max === r) h = ((g - b) / d + (g < b ? 6 : 0)) / 6
        else if (max === g) h = ((b - r) / d + 2) / 6
        else h = ((r - g) / d + 4) / 6
      }
      return { h: h * 360, s, l }
    }

    for (const sample of ['#283823', '#4a5d73', '#ff99cc', '#ffff00', '#1a120b', '#4d228f', '#106482']) {
      const normalized = normalizeTrackGradientColor(sample)
      const out = toHsl(normalized)
      const src = toHsl(sample)
      const hueDiff = Math.min(Math.abs(out.h - src.h), 360 - Math.abs(out.h - src.h))
      expect(out.s).toBeGreaterThanOrEqual(0.55)
      expect(out.l).toBeGreaterThanOrEqual(0.28)
      expect(out.l).toBeLessThanOrEqual(0.4)
      expect(hueDiff).toBeLessThanOrEqual(6)
    }

    const expectedAccent = normalizeTrackGradientColor('#1ed760')
    expect(toHsl(expectedAccent).s).toBeGreaterThanOrEqual(0.55)
    expect(toHsl(expectedAccent).l).toBeGreaterThanOrEqual(0.28)
    expect(toHsl(expectedAccent).l).toBeLessThanOrEqual(0.4)
    for (const gray of ['#ffffff', '#808080', '#000000', '#121212', '#6e7275', '#e8e6e4']) {
      expect(normalizeTrackGradientColor(gray)).toBe(expectedAccent)
    }
  })
})
