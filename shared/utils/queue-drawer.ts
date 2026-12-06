import type { MusicVideoResult, NowPlaying, PlaybackEntry } from '../types/music'
import { artworkUrl, isVideoThumbnail } from './artwork'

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
  /** 'video' uses a 16:9 thumbnail frame; 'audio' adapts square artwork inside a 16:9 backdrop. */
  kind: 'video' | 'audio'
  /** Primary image URL for the card frame (16:9 thumbnail for video, square cover for audio fallback). */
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

/**
 * Resolves how an upcoming queue item renders inside the 16:9 video queue grid.
 * Items with a 16:9 video thumbnail or resolved music video render as video cards;
 * local tracks, audio-only YouTube tracks and broken thumbnails fall back to the audio card layout.
 */
export function videoQueuePresentation(
  entry: PlaybackEntry,
  track: NowPlaying | undefined,
  match?: MusicVideoResult | null,
  broken = false,
): VideoQueueCardPresentation {
  const palette = track?.palette ?? []
  const rawArtwork = track?.artwork ?? (entry.source === 'youtube' ? entry.song.artwork : null)
  const cover = rawArtwork ? artworkUrl(rawArtwork, 512) : undefined

  if (!broken) {
    if (rawArtwork && isVideoThumbnail(rawArtwork)) {
      return {
        kind: 'video',
        src: rawArtwork,
        artwork: cover,
        palette,
        videoId: entry.source === 'youtube' ? entry.song.videoId : undefined,
      }
    }
    if (entry.source === 'youtube') {
      const resolvedId = match?.videoId
        ?? (entry.song.videoType === 'OMV' || entry.song.videoType === 'UGC' ? entry.song.videoId : null)
      if (resolvedId) {
        return {
          kind: 'video',
          src: `https://i.ytimg.com/vi/${encodeURIComponent(resolvedId)}/hqdefault.jpg`,
          artwork: cover,
          palette,
          videoId: resolvedId,
        }
      }
    }
  }

  return {
    kind: 'audio',
    src: cover,
    artwork: cover,
    palette,
  }
}
