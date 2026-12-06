import type { RecapKind, RecapPeriod, RecapPeriodId, RecapSummary } from '../../shared/types/recap'
import { artworkUrl } from '../../shared/utils/artwork'
import { isPeriodClosed, periodBounds } from '../../shared/utils/recap'
import { listeningDay } from '../../shared/utils/telemetry'

export type StoryTone = 'emerald' | 'violet' | 'indigo' | 'crimson' | 'forest' | 'amber' | 'ocean' | 'signature'

export type RecapSlideKind =
  | 'intro'
  | 'minutes'
  | 'topTrack'
  | 'topTracks'
  | 'topArtists'
  | 'topAlbums'
  | 'topGenres'
  | 'hour'
  | 'weekday'
  | 'streak'
  | 'discoveries'
  | 'sources'
  | 'summary'

export interface RecapSlideSpec {
  id: RecapSlideKind
  tone: StoryTone
  dwellMs: number | null
}

/** Converts milliseconds to rounded whole minutes as required by the recap spec. */
export function minutesFromMs(ms: number): number {
  if (!Number.isFinite(ms) || ms <= 0) return 0
  return Math.round(ms / 60000)
}

export function formatMinutes(ms: number, locale: string): string {
  return minutesFromMs(ms).toLocaleString(locale)
}

export function formatHoursMinutes(ms: number): { hours: number; minutes: number } {
  const total = minutesFromMs(ms)
  return { hours: Math.floor(total / 60), minutes: total % 60 }
}

export function formatMinutesText(
  minutes: number,
  locale: string,
  tp: (baseKey: string, count: number, params?: Record<string, string | number>) => string,
): string {
  return tp('recap.meta.minuteFull', minutes, { count: minutes.toLocaleString(locale) })
}

export function formatHoursMinutesParts(
  ms: number,
  locale: string,
  tp: (baseKey: string, count: number, params?: Record<string, string | number>) => string,
): { hasHours: boolean; hoursText: string; minutesText: string } {
  const { hours, minutes } = formatHoursMinutes(ms)
  return {
    hasHours: hours > 0,
    hoursText: tp('recap.meta.hourFull', hours, { count: hours.toLocaleString(locale) }),
    minutesText: formatMinutesText(minutes, locale, tp),
  }
}

export function seenStorageKey(periodId: RecapPeriodId, now = Date.now()): string {
  const { kind } = parsePeriodParts(periodId)
  if (kind === 'year' && !isPeriodClosed(periodId, now)) {
    return `${periodId}~partial`
  }
  return periodId
}

function isoDayToUtcMs(isoDay: string): number {
  const [y, m, d] = isoDay.split('-').map(Number)
  return Date.UTC(y || 0, (m || 1) - 1, d || 1)
}

export function isHomePeriodEligible(
  period: RecapPeriod,
  periods: readonly RecapPeriod[],
  now = Date.now(),
): boolean {
  const today = listeningDay(now)
  const { kind, year } = parsePeriodParts(period.id)
  if (kind === 'year') {
    return today >= `${year}-12-01` && today <= `${year + 1}-01-31`
  }
  const closedMonths = periods
    .filter(p => p.kind === 'month' && today > periodBounds(p.id).to)
    .sort((a, b) => b.id.localeCompare(a.id))
  const latestClosedMonth = closedMonths[0]
  if (!latestClosedMonth || latestClosedMonth.id !== period.id) return false
  const { to } = periodBounds(period.id)
  const daysSinceClosed = Math.round((isoDayToUtcMs(today) - isoDayToUtcMs(to)) / 86_400_000)
  return daysSinceClosed >= 1 && daysSinceClosed <= 35
}

export function isFirstHistoryPeriod(summary: RecapSummary): boolean {
  return summary.dataFrom !== null && summary.dataFrom >= summary.from
}

export function hasDiscoveries(summary: RecapSummary): boolean {
  if (isFirstHistoryPeriod(summary)) return false
  const d = summary.discoveries
  return d.newTracks > 0 || d.newArtists > 0 || d.topNew.length > 0
}

export function formatHourLabel(hour: number): string {
  const normalized = ((Math.trunc(hour) % 24) + 24) % 24
  return `${String(normalized).padStart(2, '0')}:00`
}

export function capitalizeFirst(value: string, locale: string): string {
  if (!value) return value
  return value.charAt(0).toLocaleUpperCase(locale) + value.slice(1)
}

export function parsePeriodParts(periodId: RecapPeriodId): { kind: RecapKind; year: number; month: number | null } {
  const match = /^(\d{4})(?:-(\d{2}))?$/.exec(periodId)
  if (!match) return { kind: 'year', year: new Date().getFullYear(), month: null }
  return {
    kind: match[2] ? 'month' : 'year',
    year: Number(match[1]),
    month: match[2] ? Number(match[2]) : null,
  }
}

export function monthName(year: number, month: number, locale: string): string {
  const date = new Date(Date.UTC(year, month - 1, 15))
  return new Intl.DateTimeFormat(locale, { month: 'long', timeZone: 'UTC' }).format(date)
}

export function formatPeriodLabel(
  periodId: RecapPeriodId,
  partial: boolean,
  locale: string,
  t: (key: string, params?: Record<string, string | number>) => string,
): string {
  const { kind, year, month } = parsePeriodParts(periodId)
  if (kind === 'year' || !month) {
    return partial ? t('recap.partialTitle', { year }) : String(year)
  }
  const name = capitalizeFirst(monthName(year, month, locale), locale)
  return `${name} ${year}`
}

export function formatPeriodReadySubject(periodId: RecapPeriodId, locale: string): string {
  const { kind, year, month } = parsePeriodParts(periodId)
  if (kind === 'year' || !month) return String(year)
  const raw = monthName(year, month, locale)
  return locale.startsWith('en') ? capitalizeFirst(raw, locale) : raw.toLocaleLowerCase(locale)
}

export function formatPeriodLower(periodId: RecapPeriodId, locale: string): string {
  return formatPeriodReadySubject(periodId, locale)
}

function parseIsoDay(isoDay: string): { year: number; month: number; day: number; utcDate: Date } {
  const [y, m, d] = isoDay.split('-').map(Number)
  const year = y || 2026
  const month = m || 1
  const day = d || 1
  return { year, month, day, utcDate: new Date(Date.UTC(year, month - 1, day, 12, 0, 0)) }
}

export function formatDayMonth(isoDay: string, locale: string, compact = false): string {
  const { utcDate, day } = parseIsoDay(isoDay)
  if (locale.startsWith('es')) {
    const m = new Intl.DateTimeFormat(locale, { month: compact ? 'short' : 'long', timeZone: 'UTC' })
      .format(utcDate)
      .replace(/\.$/, '')
    return compact ? `${day} ${m}` : `${day} de ${m}`
  }
  return new Intl.DateTimeFormat(locale, {
    month: compact ? 'short' : 'long',
    day: 'numeric',
    timeZone: 'UTC',
  }).format(utcDate)
}

export function formatDateRange(from: string, to: string, locale: string, compact = false): string {
  const start = parseIsoDay(from)
  const end = parseIsoDay(to)
  const sameYear = start.year === end.year
  const sameMonth = sameYear && start.month === end.month

  if (locale.startsWith('es')) {
    if (sameMonth) {
      const m = monthName(start.year, start.month, locale)
      if (compact) return `${start.day} al ${end.day} de ${m}`
      return `Del ${start.day} al ${end.day} de ${m} de ${start.year}`
    }
    const startLabel = formatDayMonth(from, locale, compact)
    const endLabel = formatDayMonth(to, locale, compact)
    if (compact) return `${startLabel} – ${endLabel}`
    return `Del ${startLabel} al ${endLabel} de ${end.year}`
  }

  if (sameMonth) {
    const m = new Intl.DateTimeFormat(locale, { month: compact ? 'short' : 'long', timeZone: 'UTC' }).format(start.utcDate)
    return compact ? `${m} ${start.day}–${end.day}` : `${m} ${start.day}–${end.day}, ${start.year}`
  }
  const startLabel = formatDayMonth(from, locale, true)
  const endLabel = formatDayMonth(to, locale, true)
  return compact ? `${startLabel} – ${endLabel}` : `${startLabel} – ${endLabel}, ${end.year}`
}

export function formatStreakSpan(from: string, to: string, locale: string, compact = false): { from: string; to: string } {
  const start = parseIsoDay(from)
  const end = parseIsoDay(to)
  if (locale.startsWith('es') && start.year === end.year && start.month === end.month) {
    return { from: String(start.day), to: formatDayMonth(to, locale, compact) }
  }
  return { from: formatDayMonth(from, locale, compact), to: formatDayMonth(to, locale, compact) }
}

export function sourcePercentages(localMs: number, youtubeMs: number): { localPct: number; youtubePct: number } {
  const total = Math.max(0, localMs) + Math.max(0, youtubeMs)
  if (total <= 0) return { localPct: 0, youtubePct: 0 }
  const localPct = Math.round((Math.max(0, localMs) / total) * 100)
  return { localPct, youtubePct: 100 - localPct }
}

export function peakHourWindow(hours: number[], favoriteHour: number): { start: string; end: string; minutes: number } {
  // Choose the 3-hour window around favoriteHour with the largest total minutes.
  let bestStart = Math.max(0, Math.min(21, favoriteHour - 1))
  let bestSum = -1
  for (let candidate = Math.max(0, favoriteHour - 2); candidate <= Math.min(21, favoriteHour); candidate++) {
    const sum = (hours[candidate] || 0) + (hours[candidate + 1] || 0) + (hours[candidate + 2] || 0)
    if (sum > bestSum) {
      bestSum = sum
      bestStart = candidate
    }
  }
  return {
    start: formatHourLabel(bestStart),
    end: formatHourLabel((bestStart + 3) % 24),
    minutes: Math.max(0, bestSum),
  }
}

export function collectCoverUrls(summary: RecapSummary | null | undefined, size: 128 | 512 | 1024 = 512, max = 4): string[] {
  if (!summary) return []
  const seen = new Set<string>()
  const urls: string[] = []
  const candidates = [
    ...summary.top.tracks.map(t => t.artwork),
    ...summary.top.albums.map(a => a.artwork),
    ...summary.top.artists.map(a => a.artwork),
    ...summary.discoveries.topNew.map(t => t.artwork),
  ]
  for (const raw of candidates) {
    if (!raw) continue
    const resolved = artworkUrl(raw, size)
    if (!resolved || seen.has(resolved)) continue
    seen.add(resolved)
    urls.push(resolved)
    if (urls.length >= max) break
  }
  return urls
}

export function buildStorySlides(summary: RecapSummary): RecapSlideSpec[] {
  const slides: RecapSlideSpec[] = [
    { id: 'intro', tone: 'emerald', dwellMs: 5200 },
    { id: 'minutes', tone: 'violet', dwellMs: 6000 },
  ]
  if (summary.top.tracks.length > 0) {
    slides.push({ id: 'topTrack', tone: 'emerald', dwellMs: 6000 })
  }
  if (summary.top.tracks.length > 1) {
    slides.push({ id: 'topTracks', tone: 'ocean', dwellMs: 6000 })
  }
  if (summary.top.artists.length > 0) {
    slides.push({ id: 'topArtists', tone: 'indigo', dwellMs: 6000 })
  }
  if (summary.top.albums.length > 0) {
    slides.push({ id: 'topAlbums', tone: 'crimson', dwellMs: 6000 })
  }
  if (summary.top.genres.length > 0) {
    slides.push({ id: 'topGenres', tone: 'forest', dwellMs: 6000 })
  }
  if (summary.habits.favoriteHour !== null) {
    slides.push({ id: 'hour', tone: 'violet', dwellMs: 6000 })
  }
  if (summary.habits.favoriteWeekday !== null) {
    slides.push({ id: 'weekday', tone: 'indigo', dwellMs: 6000 })
  }
  if (summary.habits.longestStreak || summary.habits.biggestDay) {
    slides.push({ id: 'streak', tone: 'forest', dwellMs: 6000 })
  }
  if (hasDiscoveries(summary)) {
    slides.push({ id: 'discoveries', tone: 'amber', dwellMs: 6000 })
  }
  if (summary.discoveries.sources.localMs + summary.discoveries.sources.youtubeMs > 0 || summary.totals.listenedMs > 0) {
    slides.push({ id: 'sources', tone: 'ocean', dwellMs: 6000 })
  }
  slides.push({ id: 'summary', tone: 'signature', dwellMs: null })
  return slides
}

export function daysInMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month, 0)).getUTCDate()
}
