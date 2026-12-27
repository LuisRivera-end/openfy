import type { RecapSummary } from '../../../shared/types/recap'
import type { LocaleId } from '../../../shared/types/locale'

export const RECAP_BRIDGE_PROTOCOL = 1 as const

export type RecapPlatform = 'web' | 'windows' | 'android' | 'ios'

export type RecapArtworkSize = 128 | 512 | 1024

export interface RecapSafeAreaInsets {
  top: number
  bottom: number
  left: number
  right: number
}

export interface RecapCapabilities {
  share?: boolean
  motionArt?: boolean
  audio?: boolean
  keyboardHints?: boolean
}

export interface RecapInitPayload {
  summary: RecapSummary
  locale: LocaleId
  platform: RecapPlatform
  reducedMotion?: boolean
  safeArea?: RecapSafeAreaInsets
  initialSlideIndex?: number
  initialPaused?: boolean
  audioStarted?: boolean
  audioMuted?: boolean
  capabilities?: RecapCapabilities
}

export type RecapPauseReason = 'manual' | 'background' | 'host' | 'share'

export type RecapCloseReason = 'user' | 'escape' | 'done' | 'error'

export type RecapCommand =
  | { type: 'next' }
  | { type: 'prev' }
  | { type: 'togglePause' }
  | { type: 'toggleMute' }
  | { type: 'share' }
  | { type: 'close' }
  | { type: 'seekSlide'; index: number; settled: boolean; animateEntrance?: boolean }

export type RecapHostToPlayerMessage =
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'init'; payload: RecapInitPayload }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'updateSummary'; summary: RecapSummary }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'audioState'; started: boolean; muted: boolean; playing?: boolean }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'setPaused'; paused: boolean; reason?: RecapPauseReason }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'motionResolved'; slideId: string; trackKey: string | null; url: string | null; width?: number; height?: number }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'shareResult'; requestId: string; ok: boolean; error?: string }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'command'; command: RecapCommand }

export type RecapPlayerToHostMessage =
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'ready' }
  | {
      protocol: typeof RECAP_BRIDGE_PROTOCOL
      type: 'slideChanged'
      index: number
      total: number
      slideId: string
      trackKey: string | null
      contiguousDwellMs: number
      announcement: string
      cue?: number
      positionMs?: number
    }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'shareChunk'; requestId: string; filename: string; offset: number; last: boolean; base64: string }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'seen'; periodId: string }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'playbackPaused'; paused: boolean }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'toggleMute' }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'requestMotionArt'; slideId: string; trackKey: string | null }
  | {
      protocol: typeof RECAP_BRIDGE_PROTOCOL
      type: 'sharePng'
      requestId: string
      slideId: string
      filename: string
      title: string
      mime: 'image/png'
      base64: string
    }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'close'; reason: RecapCloseReason }
  | { protocol: typeof RECAP_BRIDGE_PROTOCOL; type: 'error'; code: string; message: string }

export interface RecapHostAdapter {
  audioUrl?(key: string): string | null
  send(msg: RecapPlayerToHostMessage): void
  resolveArtworkUrl(raw: string, size: RecapArtworkSize): string
  loadArtworkImage?(raw: string, size: RecapArtworkSize): Promise<HTMLImageElement>
  onHostMessage?(cb: (msg: RecapHostToPlayerMessage) => void): () => void
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function isString(value: unknown): value is string {
  return typeof value === 'string'
}

function isNullableString(value: unknown): value is string | null {
  return value === null || typeof value === 'string'
}

function isOptionalString(value: unknown): boolean {
  return value === undefined || typeof value === 'string'
}

function isFiniteNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value)
}

function isOptionalFiniteNumber(value: unknown): boolean {
  return value === undefined || isFiniteNumber(value)
}

function isBoolean(value: unknown): value is boolean {
  return typeof value === 'boolean'
}

function isOptionalBoolean(value: unknown): boolean {
  return value === undefined || typeof value === 'boolean'
}

function isPlatform(value: unknown): value is RecapPlatform {
  return value === 'web' || value === 'windows' || value === 'android' || value === 'ios'
}

function isLocale(value: unknown): value is LocaleId {
  return value === 'es-MX' || value === 'en-US'
}

function isSafeAreaInsets(value: unknown): value is RecapSafeAreaInsets {
  return isRecord(value)
    && isFiniteNumber(value.top)
    && isFiniteNumber(value.bottom)
    && isFiniteNumber(value.left)
    && isFiniteNumber(value.right)
}

function isCapabilities(value: unknown): value is RecapCapabilities {
  return isRecord(value)
    && isOptionalBoolean(value.share)
    && isOptionalBoolean(value.motionArt)
    && isOptionalBoolean(value.audio)
    && isOptionalBoolean(value.keyboardHints)
}

function isRecapTrack(value: unknown): boolean {
  return isRecord(value)
    && isString(value.key)
    && isString(value.title)
    && isString(value.artist)
    && isNullableString(value.album)
    && isNullableString(value.artwork)
    && (value.source === 'local' || value.source === 'youtube')
    && isFiniteNumber(value.listenedMs)
    && isFiniteNumber(value.plays)
    && (value.item === null || isRecord(value.item))
}

function isRecapGroup(value: unknown): boolean {
  return isRecord(value)
    && isString(value.name)
    && isString(value.subtitle)
    && isNullableString(value.id)
    && isNullableString(value.artwork)
    && isFiniteNumber(value.listenedMs)
    && isFiniteNumber(value.plays)
    && isNullableString(value.trackKey)
}

function isRecapGenre(value: unknown): boolean {
  return isRecord(value) && isString(value.name) && isFiniteNumber(value.listenedMs)
}

function isRecapSummary(value: unknown): value is RecapSummary {
  if (!isRecord(value)) return false
  if (value.version !== 1) return false
  if (!isString(value.periodId)) return false
  if (value.kind !== 'month' && value.kind !== 'year') return false
  if (!isString(value.from) || !isString(value.to) || !isString(value.timezone)) return false
  if (!isBoolean(value.partial) || !isNullableString(value.dataFrom) || !isFiniteNumber(value.generatedAt)) return false

  const totals = value.totals
  if (!isRecord(totals)) return false
  if (
    !isFiniteNumber(totals.listenedMs)
    || !isFiniteNumber(totals.plays)
    || !isFiniteNumber(totals.distinctTracks)
    || !isFiniteNumber(totals.distinctArtists)
    || !isFiniteNumber(totals.activeDays)
  ) {
    return false
  }

  const top = value.top
  if (!isRecord(top)) return false
  if (
    !Array.isArray(top.tracks) || !top.tracks.every(isRecapTrack)
    || !Array.isArray(top.artists) || !top.artists.every(isRecapGroup)
    || !Array.isArray(top.albums) || !top.albums.every(isRecapGroup)
    || !Array.isArray(top.genres) || !top.genres.every(isRecapGenre)
  ) {
    return false
  }

  const habits = value.habits
  if (!isRecord(habits)) return false
  if (
    !Array.isArray(habits.hours) || !habits.hours.every(isFiniteNumber)
    || !Array.isArray(habits.weekdays) || !habits.weekdays.every(isFiniteNumber)
    || !(habits.favoriteHour === null || isFiniteNumber(habits.favoriteHour))
    || !(habits.favoriteWeekday === null || isFiniteNumber(habits.favoriteWeekday))
  ) {
    return false
  }
  if (
    habits.longestStreak !== null
    && !(
      isRecord(habits.longestStreak)
      && isFiniteNumber(habits.longestStreak.days)
      && isString(habits.longestStreak.from)
      && isString(habits.longestStreak.to)
    )
  ) {
    return false
  }
  if (
    habits.biggestDay !== null
    && !(
      isRecord(habits.biggestDay)
      && isString(habits.biggestDay.day)
      && isFiniteNumber(habits.biggestDay.listenedMs)
    )
  ) {
    return false
  }

  const h = value.highlight
  if (h !== undefined) {
    if (!isRecord(h) || !isRecapTrack(h.track) || !isString(h.from) || !isString(h.to)
      || h.from < value.from || h.to > value.to || h.from > h.to
      || !isFiniteNumber(h.plays) || !Number.isInteger(h.plays)
      || !isFiniteNumber(h.previousPlays) || !Number.isInteger(h.previousPlays) || h.previousPlays < 0
      || (h.kind === 'loop' ? h.plays < 3 : h.kind !== 'obsession' || h.plays <= h.previousPlays)
      || (h.firstListenMs !== undefined && (!isFiniteNumber(h.firstListenMs) || h.firstListenMs < 1000 || h.firstListenMs >= 30000))
    ) return false
  }
  const discoveries = value.discoveries
  if (!isRecord(discoveries)) return false
  return (
    isFiniteNumber(discoveries.newTracks)
    && isFiniteNumber(discoveries.newArtists)
    && Array.isArray(discoveries.topNew)
    && discoveries.topNew.every(isRecapTrack)
  )
}

function isPauseReason(value: unknown): value is RecapPauseReason {
  return value === 'manual' || value === 'background' || value === 'host' || value === 'share'
}

function isCloseReason(value: unknown): value is RecapCloseReason {
  return value === 'user' || value === 'escape' || value === 'done' || value === 'error'
}

function isRecapCommand(value: unknown): value is RecapCommand {
  if (!isRecord(value) || !isString(value.type)) return false
  switch (value.type) {
    case 'next':
    case 'prev':
    case 'togglePause':
    case 'toggleMute':
    case 'share':
    case 'close':
      return true
    case 'seekSlide':
      return isFiniteNumber(value.index)
        && isBoolean(value.settled)
        && isOptionalBoolean(value.animateEntrance)
    default:
      return false
  }
}

function isInitPayload(value: unknown): value is RecapInitPayload {
  if (!isRecord(value)) return false
  return (
    isRecapSummary(value.summary)
    && isLocale(value.locale)
    && isPlatform(value.platform)
    && isOptionalBoolean(value.reducedMotion)
    && (value.safeArea === undefined || isSafeAreaInsets(value.safeArea))
    && isOptionalFiniteNumber(value.initialSlideIndex)
    && isOptionalBoolean(value.initialPaused)
    && isOptionalBoolean(value.audioStarted)
    && isOptionalBoolean(value.audioMuted)
    && (value.capabilities === undefined || isCapabilities(value.capabilities))
  )
}

export function isHostMessage(value: unknown): value is RecapHostToPlayerMessage {
  if (!isRecord(value) || value.protocol !== RECAP_BRIDGE_PROTOCOL || !isString(value.type)) {
    return false
  }
  switch (value.type) {
    case 'init':
      return isInitPayload(value.payload)
    case 'updateSummary':
      return isRecapSummary(value.summary)
    case 'audioState':
      return isBoolean(value.started) && isBoolean(value.muted) && isOptionalBoolean(value.playing)
    case 'setPaused':
      return isBoolean(value.paused) && (value.reason === undefined || isPauseReason(value.reason))
    case 'motionResolved':
      return (
        isString(value.slideId)
        && isNullableString(value.trackKey)
        && isNullableString(value.url)
        && isOptionalFiniteNumber(value.width)
        && isOptionalFiniteNumber(value.height)
      )
    case 'shareResult':
      return isString(value.requestId) && isBoolean(value.ok) && isOptionalString(value.error)
    case 'command':
      return isRecapCommand(value.command)
    default:
      return false
  }
}

export function isPlayerMessage(value: unknown): value is RecapPlayerToHostMessage {
  if (!isRecord(value) || value.protocol !== RECAP_BRIDGE_PROTOCOL || !isString(value.type)) {
    return false
  }
  switch (value.type) {
    case 'ready':
    case 'toggleMute':
      return true
    case 'slideChanged':
      return (
        isFiniteNumber(value.index)
        && isFiniteNumber(value.total)
        && isString(value.slideId)
        && isNullableString(value.trackKey)
        && isFiniteNumber(value.contiguousDwellMs)
        && isString(value.announcement) && isOptionalFiniteNumber(value.cue) && isOptionalFiniteNumber(value.positionMs)
      )
    case 'shareChunk':
      return isString(value.requestId) && isString(value.filename) && isBoolean(value.last)
        && isFiniteNumber(value.offset) && Number.isInteger(value.offset) && value.offset >= 0
        && isString(value.base64) && value.base64.length <= 524288
    case 'seen':
      return isString(value.periodId)
    case 'playbackPaused':
      return isBoolean(value.paused)
    case 'requestMotionArt':
      return isString(value.slideId) && isNullableString(value.trackKey)
    case 'sharePng':
      return (
        isString(value.requestId)
        && isString(value.slideId)
        && isString(value.filename)
        && isString(value.title)
        && value.mime === 'image/png'
        && isString(value.base64)
      )
    case 'close':
      return isCloseReason(value.reason)
    case 'error':
      return isString(value.code) && isString(value.message)
    default:
      return false
  }
}
