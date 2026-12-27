import type { MusicVideoResult, NowPlaying, PlaybackEntry } from '../types/music'
import { artworkUrl } from './artwork'
import { queueCardState, type QueueCardKind } from './music-video'

export type QueueDrawerState = 'closed' | 'peek' | 'open'

export type QueueDrawerAction = 'toggle' | 'chevron' | 'open' | 'peek' | 'close' | 'escape' | 'select'

export const QUEUE_DRAWER = {
  wheelThreshold: 18,
  wheelCooldownMs: 380,
} as const

export interface WheelStepOptions {
  now: number
  lastTransitionAt: number
  atScrollTop?: boolean
  allowPeek?: boolean
}

export interface WheelStepResult {
  state: QueueDrawerState
  changed: boolean
  lastTransitionAt: number
}

export interface VideoQueueCardPresentation {
  /** 'video' uses a 16:9 thumbnail frame; 'pending' and 'audio' adapt square artwork inside a 16:9 backdrop. */
  kind: QueueCardKind
  /** Primary image URL for the card frame (16:9 thumbnail for video, square cover for pending/audio fallback). */
  src?: string
  /** Square cover URL used as backdrop/fallback when available. */
  artwork?: string
  palette: string[]
  videoId?: string
}

/** Deterministic transitions for button, chevron, Escape and track selection triggers. */
export function nextQueueDrawerState(state: QueueDrawerState, action: QueueDrawerAction): QueueDrawerState {
  switch (action) {
    case 'toggle':
    case 'chevron':
      return state === 'open' ? 'closed' : 'open'
    case 'open':
      return 'open'
    case 'peek':
      return state === 'closed' ? 'peek' : state
    case 'close':
    case 'escape':
    case 'select':
      return 'closed'
  }
}

/**
 * Transitions driven by desktop mouse-wheel / trackpad impulses.
 * A short cooldown prevents inertial trackpad momentum from jumping two states or bouncing back.
 */
export function stepQueueDrawerFromWheel(
  state: QueueDrawerState,
  deltaY: number,
  options: WheelStepOptions,
): WheelStepResult {
  const { now, lastTransitionAt, atScrollTop = true, allowPeek = true } = options
  if (!Number.isFinite(deltaY) || Math.abs(deltaY) < QUEUE_DRAWER.wheelThreshold) {
    return { state, changed: false, lastTransitionAt }
  }
  if (now - lastTransitionAt < QUEUE_DRAWER.wheelCooldownMs) {
    return { state, changed: false, lastTransitionAt }
  }
  let next: QueueDrawerState = state
  if (deltaY > 0) {
    if (state === 'closed') next = allowPeek ? 'peek' : 'open'
    else if (state === 'peek') next = 'open'
  } else {
    if (state === 'peek') next = 'closed'
    else if (state === 'open' && atScrollTop) next = 'closed'
  }
  if (next === state) return { state, changed: false, lastTransitionAt }
  return { state: next, changed: true, lastTransitionAt: now }
}

/** Detects YouTube video-thumbnail URLs strictly by host `i.ytimg.com`. */
function isYtimgVideoThumbnail(value: string): boolean {
  try {
    return new URL(value).hostname.toLowerCase() === 'i.ytimg.com'
  } catch {
    return false
  }
}

/**
 * Resolves how an upcoming queue item renders inside the 16:9 video queue grid.
 * Delegates card state to `queueCardState`; broken thumbnails fall back to the audio card layout.
 */
export function videoQueuePresentation(
  entry: PlaybackEntry,
  track: NowPlaying | undefined,
  match?: MusicVideoResult | null,
  broken = false,
  resolved = match !== undefined && match !== null,
  failed: ReadonlySet<string> | readonly string[] = [],
): VideoQueueCardPresentation {
  const palette = track?.palette ?? []
  const rawArtwork = track?.artwork ?? (entry.source === 'youtube' ? entry.song.artwork : null)
  const cover = rawArtwork ? artworkUrl(rawArtwork, 512) : undefined

  if (broken) {
    return {
      kind: 'audio',
      src: cover,
      artwork: cover,
      palette,
    }
  }

  const artworkIsVideoThumbnail = !!(rawArtwork && isYtimgVideoThumbnail(rawArtwork))
  const state = queueCardState({
    source: entry.source,
    videoType: entry.source === 'youtube' ? (entry.song.videoType ?? null) : null,
    songVideoId: entry.source === 'youtube' ? entry.song.videoId : null,
    artworkIsVideoThumbnail,
    resolved,
    matchVideoId: match?.videoId ?? null,
    failed,
  })

  if (state.kind === 'video' && state.videoId) {
    const src = artworkIsVideoThumbnail && entry.source === 'youtube' && state.videoId === entry.song.videoId && rawArtwork
      ? rawArtwork
      : `https://i.ytimg.com/vi/${encodeURIComponent(state.videoId)}/hqdefault.jpg`
    return {
      kind: 'video',
      src,
      artwork: cover,
      palette,
      videoId: state.videoId,
    }
  }

  return {
    kind: state.kind,
    src: cover,
    artwork: cover,
    palette,
  }
}
