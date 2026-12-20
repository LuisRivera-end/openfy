import type { RecapKind, RecapPeriod, RecapPeriodId, RecapSummary } from '../../../shared/types/recap'
import { artworkUrl } from '../../../shared/utils/artwork'
import { listeningDay } from '../../../shared/utils/telemetry'

export type StoryTone = 'emerald' | 'violet' | 'indigo' | 'crimson' | 'forest' | 'amber' | 'ocean' | 'signature'

export type RecapSlideKind =
  | 'intro'
  | 'minutes'
  | 'topTrack'
  | 'topTracks'
  | 'topArtist'
  | 'topArtists'
  | 'topAlbum'
  | 'topAlbums'
  | 'topGenres'
  | 'hour'
  | 'weekday'
  | 'streak'
  | 'discoveries'
  | 'summary'

export interface RecapSlideSpec {
  id: RecapSlideKind
  tone: StoryTone
  dwellMs: number | null
  /** Key of the song the slide is about, so the client can play it; null when the slide has no song. */
  trackKey: string | null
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

/** Seen state is keyed by the period id alone. Older `~partial` entries are harmless and never match. */
export function seenStorageKey(periodId: RecapPeriodId): string {
  return periodId
}

/** The home card offers only the annual recap, and only during its December (listening days, Mexico City). */
export function isHomePeriodEligible(period: RecapPeriod, now = Date.now()): boolean {
  if (period.kind !== 'year') return false
  const { year } = parsePeriodParts(period.id)
  const today = listeningDay(now)
  return today >= `${year}-12-01` && today <= `${year}-12-31`
}

export function isFirstHistoryPeriod(summary: RecapSummary): boolean {
  return summary.dataFrom !== null && summary.dataFrom >= summary.from
}

export function hasDiscoveries(summary: RecapSummary): boolean {
  if (summary.highlight) return true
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

export function collectCoverUrls(
  summary: RecapSummary | null | undefined,
  size: 128 | 512 | 1024 = 512,
  max = 4,
  artworkResolver?: (raw: string, size: 128 | 512 | 1024) => string,
): string[] {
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
    const resolved = artworkResolver ? artworkResolver(raw, size) : artworkUrl(raw, size)
    if (!resolved || seen.has(resolved)) continue
    seen.add(resolved)
    urls.push(resolved)
    if (urls.length >= max) break
  }
  return urls
}

export function buildStorySlides(summary: RecapSummary): RecapSlideSpec[] {
  const leadKey = summary.top.tracks[0]?.key ?? null
  const slide = (id: RecapSlideKind, tone: StoryTone, dwellMs: number | null, trackKey: string | null = null): RecapSlideSpec =>
    ({ id, tone, dwellMs, trackKey })
  const [artist] = summary.top.artists
  const [album] = summary.top.albums
  const slides: RecapSlideSpec[] = [
    slide('intro', 'emerald', 5200, leadKey),
    slide('minutes', 'violet', 6000, leadKey),
  ]
  if (summary.top.tracks.length > 0) {
    slides.push(slide('topTrack', 'emerald', 6000, leadKey))
  }
  if (summary.top.tracks.length > 1) {
    slides.push(slide('topTracks', 'ocean', 6000, leadKey))
  }
  if (artist) {
    slides.push(slide('topArtist', 'indigo', 9000, artist.trackKey))
  }
  if (summary.top.artists.length > 0) {
    slides.push(slide('topArtists', 'indigo', 6000, artist?.trackKey ?? null))
  }
  if (album) {
    slides.push(slide('topAlbum', 'crimson', 9000, album.trackKey))
  }
  if (summary.top.albums.length > 0) {
    slides.push(slide('topAlbums', 'crimson', 6000, album?.trackKey ?? null))
  }
  if (summary.top.genres.length > 0) {
    slides.push(slide('topGenres', 'forest', 6000))
  }
  if (summary.habits.favoriteHour !== null) {
    slides.push(slide('hour', 'violet', 6000))
  }
  if (summary.habits.favoriteWeekday !== null) {
    slides.push(slide('weekday', 'indigo', 6000))
  }
  if (summary.habits.longestStreak || summary.habits.biggestDay) {
    slides.push(slide('streak', 'forest', 6000))
  }
  if (hasDiscoveries(summary)) {
    slides.push(slide('discoveries', 'amber', summary.highlight ? 8500 : 6000, summary.highlight?.track.key))
  }
  slides.push(slide('summary', 'signature', null, leadKey))
  return slides
}

export function daysInMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month, 0)).getUTCDate()
}

/**
 * Picks the calendar year and month for the streak slide from the reference date
 * (streak start, biggest day, or period start) rather than the season year,
 * so a December 2025 streak in season 2026 renders December 2025.
 */
export function streakCalendarMonth(summary: RecapSummary): { year: number; month: number; count: number } {
  const parts = parsePeriodParts(summary.periodId)
  const refIso = summary.habits.longestStreak?.from ?? summary.habits.biggestDay?.day ?? summary.from
  const refParts = /^\d{4}-\d{2}/.test(refIso) ? parsePeriodParts(refIso.slice(0, 7)) : parts
  const year = parts.month ? parts.year : refParts.year
  const month = parts.month ?? refParts.month ?? 1
  return { year, month, count: daysInMonth(year, month) }
}

const OPENFY_GRADIENT_ACCENT = '#1ed760'

function parseHexRgb(hexColor: string): [number, number, number] | null {
  const match = /^#?([0-9a-f]{6})$/i.exec(hexColor.trim())
  if (!match) return null
  const value = Number.parseInt(match[1]!, 16)
  return [(value >> 16) & 255, (value >> 8) & 255, value & 255]
}

function rgbToHsl(r: number, g: number, b: number): { h: number; s: number; l: number; d: number } {
  const nr = r / 255
  const ng = g / 255
  const nb = b / 255
  const max = Math.max(nr, ng, nb)
  const min = Math.min(nr, ng, nb)
  const d = max - min
  const l = (max + min) / 2
  let h = 0
  let s = 0
  if (d !== 0) {
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
    if (max === nr) h = ((ng - nb) / d + (ng < nb ? 6 : 0)) / 6
    else if (max === ng) h = ((nb - nr) / d + 2) / 6
    else h = ((nr - ng) / d + 4) / 6
  }
  return { h, s, l, d }
}

function hslToHex(h: number, s: number, l: number, roundFn: (n: number) => number = Math.round): string {
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s
  const p = 2 * l - q
  const hue2rgb = (t: number) => {
    let n = t
    if (n < 0) n += 1
    if (n > 1) n -= 1
    if (n < 1 / 6) return p + (q - p) * 6 * n
    if (n < 1 / 2) return q
    if (n < 2 / 3) return p + (q - p) * (2 / 3 - n) * 6
    return p
  }
  const outR = s === 0 ? l : hue2rgb(h + 1 / 3)
  const outG = s === 0 ? l : hue2rgb(h)
  const outB = s === 0 ? l : hue2rgb(h - 1 / 3)
  const toHex = (c: number) => roundFn(Math.max(0, Math.min(1, c)) * 255).toString(16).padStart(2, '0')
  return `#${toHex(outR)}${toHex(outG)}${toHex(outB)}`
}

/**
 * Clamps a hex color's HSL lightness to at most `maxLightness` (default 0.35)
 * so white and pastel text keep >= 4.5:1 contrast over cover-derived gradients.
 */
export function clampGradientColor(hexColor: string, maxLightness = 0.35): string {
  const rgb = parseHexRgb(hexColor)
  if (!rgb) return hexColor
  const { h, s, l } = rgbToHsl(rgb[0], rgb[1], rgb[2])
  if (l <= maxLightness) return `#${hexColor.trim().replace(/^#/, '').toLowerCase()}`
  return hslToHex(h, s, Math.max(0, maxLightness), Math.floor)
}

export interface TrackGradientColorOptions {
  minSaturation?: number
  minLightness?: number
  maxLightness?: number
  grayAccent?: string
}

/**
 * Normalizes a cover-derived hex color for the top-tracks gradient:
 * preserves hue while raising saturation (`S >= 0.55`), keeps lightness in
 * [`minLightness`, `maxLightness`] (0.28..0.40), and swaps achromatic grays/whites
 * for Openfy's accent color so monochrome covers stay vibrant.
 */
export function normalizeTrackGradientColor(
  hexColor: string,
  options: TrackGradientColorOptions = {},
): string {
  const rgb = parseHexRgb(hexColor)
  if (!rgb) return hexColor
  const minS = options.minSaturation ?? 0.55
  const minL = options.minLightness ?? 0.28
  const maxL = options.maxLightness ?? 0.40
  const grayAccent = options.grayAccent ?? OPENFY_GRADIENT_ACCENT

  let hsl = rgbToHsl(rgb[0], rgb[1], rgb[2])
  if (hsl.s < 0.12 || hsl.d < 0.035) {
    const accentRgb = parseHexRgb(grayAccent) ?? parseHexRgb(OPENFY_GRADIENT_ACCENT)!
    hsl = rgbToHsl(accentRgb[0], accentRgb[1], accentRgb[2])
  }

  // Add a small quantization guard so 8-bit hex rounding stays strictly inside the bounds.
  const targetS = Math.min(1, Math.max(hsl.s, minS + 0.01))
  const guardL = maxL - minL >= 0.02 ? 0.005 : 0
  const targetL = Math.min(maxL - guardL, Math.max(minL + guardL, hsl.l))
  return hslToHex(hsl.h, targetS, targetL)
}

/**
 * Returns the combined dwell duration (ms) of consecutive timed slides starting
 * at `index` that share the same trackKey, so audio does not fade out mid-run.
 */
export function contiguousTrackDwellMs(slides: readonly RecapSlideSpec[], index: number): number {
  const current = slides[index]
  if (!current || !current.trackKey || current.dwellMs === null) return 0
  let total = current.dwellMs
  for (let i = index + 1; i < slides.length; i++) {
    const next = slides[i]!
    if (next.trackKey !== current.trackKey || next.dwellMs === null) break
    total += next.dwellMs
  }
  return total
}
