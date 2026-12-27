import { writeFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { isHomePeriodEligible } from '../../app/lib/recap-format'
import { buildStorySlides } from '../../recap-player/src/core/format'
import type { RecapSummary } from '../../shared/types/recap'
import type { ListeningSession } from '../../shared/types/telemetry'
import { availablePeriods, buildRecap, isPeriodAvailable, isRecapPeriodId, periodBounds, type RecapTrackMeta } from '../../shared/utils/recap'
import fixture from '../fixtures/recap-scenarios-contract.json'

type Meta = Omit<RecapTrackMeta, 'item'>
const tracks = fixture.tracks as Record<string, Meta>
const resolve = (key: string): RecapTrackMeta | null => tracks[key] ? { ...tracks[key]!, item: null } : null

function sessions(scenario: typeof fixture.scenarios[number]): ListeningSession[] {
  return scenario.sessions.map((value, index) => {
    const startedAt = Date.parse(value.startedAt)
    const days = value.days as unknown as Record<string, number>
    const listenedMs = Object.values(days).reduce((sum, ms) => sum + ms, 0)
    const meta = tracks[value.track]
    return {
      id: `00000000-0000-4000-8000-${String(index).padStart(12, '0')}`, deviceId: '11111111-1111-4111-8111-111111111111', sequence: 1,
      entry: value.track.startsWith('youtube:')
        ? { source: 'youtube', song: { videoId: value.track.slice(8), title: meta?.title ?? '', artists: meta?.artists ?? [], album: null, artwork: null, duration: 200 } }
        : { source: 'local', trackId: value.track },
      startedAt, updatedAt: startedAt + 1, durationMs: 200000, listenedMs, days,
      qualifiedAt: value.qualifiedAt ? Date.parse(value.qualifiedAt) : null,
    }
  })
}

/** The part of a summary that every engine must agree on, in a shape each language can build. */
function outline(summary: RecapSummary, available: boolean) {
  const { highlight, habits, discoveries, top } = summary
  return {
    available, from: summary.from, to: summary.to, dataFrom: summary.dataFrom, partial: summary.partial, totals: summary.totals,
    tracks: top.tracks.map(track => track.key), artistLabels: top.tracks.map(track => track.artist),
    artists: top.artists.map(group => group.name), genres: top.genres.map(genre => genre.name),
    albums: top.albums.map(group => ({ name: group.name, artwork: group.artwork, trackKey: group.trackKey })),
    hours: Object.fromEntries(habits.hours.map((minutes, hour) => [hour, minutes] as const).filter(([, minutes]) => minutes)),
    weekdays: habits.weekdays, favoriteHour: habits.favoriteHour, favoriteWeekday: habits.favoriteWeekday,
    longestStreak: habits.longestStreak, biggestDay: habits.biggestDay,
    discoveries: { newTracks: discoveries.newTracks, newArtists: discoveries.newArtists, topNew: discoveries.topNew.map(track => track.key) },
    highlight: highlight
      ? { kind: highlight.kind, track: highlight.track.key, plays: highlight.plays, previousPlays: highlight.previousPlays, from: highlight.from, to: highlight.to, firstListenMs: highlight.firstListenMs ?? null }
      : null,
    slides: buildStorySlides(summary).map(slide => slide.id),
  }
}

describe('recap edge cases shared by every platform', () => {
  it.each(fixture.periods)('bounds $id', ({ id, ...bounds }) => {
    expect(isRecapPeriodId(id)).toBe(true)
    expect(periodBounds(id)).toEqual(bounds)
  })
  it.each(fixture.invalidPeriods.map(id => [JSON.stringify(id), id]))('rejects the period %s', (_, id) => {
    expect(isRecapPeriodId(id!)).toBe(false)
    expect(() => periodBounds(id!)).toThrow()
  })
  it.each(fixture.calendar)('$id at $at', ({ at, id, available, home }) => {
    expect(isPeriodAvailable(id, Date.parse(at))).toBe(available)
    expect(isHomePeriodEligible({ id, kind: id.length === 4 ? 'year' : 'month', partial: false, listenedMs: 0, activeDays: 0 }, Date.parse(at))).toBe(home)
  })
  const computed = fixture.scenarios.map(scenario => {
    const rows = sessions(scenario)
    const now = Date.parse(scenario.now)
    // Sessions arrive in any order: from this device, from the phones and from old backups.
    return outline(buildRecap([...rows].reverse(), scenario.periodId, resolve, now), availablePeriods(rows, now).some(period => period.id === scenario.periodId))
  })
  if (process.env.RECAP_FIXTURE_WRITE) {
    writeFileSync('tests/fixtures/recap-scenarios-contract.json', JSON.stringify({ ...fixture, scenarios: fixture.scenarios.map((scenario, index) => ({ ...scenario, expected: computed[index] })) }, null, 2) + '\n')
  }
  it.each(fixture.scenarios.map((scenario, index) => [scenario.name, scenario.expected, computed[index]] as const))('%s', (_, expected, actual) => {
    expect(actual).toEqual(expected)
  })
})
