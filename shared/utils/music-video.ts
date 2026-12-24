import type { MusicVideoType, YouTubeSong, YouTubeVideo } from '../types/music'

/** Lowercase text with diacritics removed ("Canción" → "cancion"). */
function fold(text: string) {
  return text.toLowerCase().normalize('NFD').replace(/\p{Diacritic}/gu, '')
}

/** Replaces every non letter/number run with one space and trims. */
function clean(text: string) {
  return text.replace(/[^\p{L}\p{N}]+/gu, ' ').trim()
}

/** Bracketed segments that only decorate a title, matched against the cleaned content. */
const DECORATION = /^(official( music)? video|video oficial|videoclip oficial|official hd video|hd|4k( remaster(ed)?)?|remastered( \d{4})?|remasterizad[oa]( \d{4})?|\d{4} remaster(ed)?|clip officiel)$/

/** Bracketed live/performance decoration, stripped only when matching an artist's own «Vídeos» shelf. */
const LIVE_DECORATION = /^(?:live|en vivo|en directo|ao vivo)$/

/** Bracketed segments that carry a featuring credit, e.g. "(feat. X)" or "(con X)". */
const FEATURING_START = /^(?:ft|feat|featuring|con|with)(?:\s|$)/

/** Trailing credit from the token to the end of the text or to the next bracket. */
const TRAILING_FEATURING = /\s+(?:featuring|feat|ft|con)\.?\s+[^()[\]]*/g

const SEPARATOR = /\s[-–]\s/

function isDecorativeSegment(inner: string, artistKeys: Set<string>) {
  const content = clean(fold(inner))
  // "(Peso Pluma)": a credited artist in parentheses is a credit, not part of the title.
  return DECORATION.test(content) || FEATURING_START.test(content) || artistKeys.has(content)
}

/**
 * Reduces a video title to its comparable core: decorations, featuring credits
 * and a leading artist prefix are removed, then punctuation is dropped.
 */
export function normalizeVideoTitle(title: string, artists: string[] = [], options: { stripLive?: boolean } = {}): string {
  const artistKeys = new Set(artists.map(artist => clean(fold(artist))).filter(Boolean))
  if (artists.length > 0) artistKeys.add(clean(fold(artists.join(', '))))
  let text = fold(title).replace(/\(([^()]*)\)|\[([^[\]]*)\]/g, (match: string, paren?: string, square?: string) => {
    const inner = paren ?? square ?? ''
    if (isDecorativeSegment(inner, artistKeys)) return ' '
    if (options.stripLive && LIVE_DECORATION.test(clean(fold(inner)))) return ' '
    return match
  })
  text = text.replace(TRAILING_FEATURING, ' ')

  const separator = SEPARATOR.exec(text)
  if (separator) {
    const prefix = text.slice(0, separator.index)
    const parts = prefix.split(/\s*(?:,|&|\bx\b|\by\b|\band\b|\bft\.?\b|\bfeat\.?\b|\bfeaturing\b|\bcon\b)\s*/i).map(clean).filter(Boolean)
    if (artistKeys.has(clean(prefix)) || (parts.length > 0 && parts.every(part => artistKeys.has(part)))) {
      text = text.slice(separator.index + separator[0].length)
    }
  }

  return clean(text)
}

const FLAG_PATTERNS: Array<[string, RegExp]> = [
  ['live', /(?:live|en vivo|en directo|ao vivo|concierto|concert|tour|gira|festival|unplugged|tiny desk|session|sesi[oó]n)/],
  ['lyric', /(?:lyrics?|letra|sub\.?\s*espanol|subtitulad[oa]s?|traducid[oa]s?|traducao|legendado)/],
  ['audio', /audio/],
  ['visualizer', /visualizer/],
  ['remix', /remix/],
  ['drumless', /drumless/],
  ['instrumental', /instrumental/],
  ['acoustic', /(?:acoustic|acustico)/],
  ['cover', /cover/],
  ['sped', /(?:sped up|slowed)/],
  ['fan', /(?:fan\s*made|fanmade|fancam|fan\s*video)/],
]

/** Version markers (live, remix, lyric...) present as whole words in a title. */
export function videoTitleFlags(title: string): Set<string> {
  const text = clean(fold(title))
  const flags = new Set<string>()
  for (const [flag, pattern] of FLAG_PATTERNS) {
    const whole = new RegExp(`(?<![\\p{L}\\p{N}])(?:${pattern.source})(?![\\p{L}\\p{N}])`, 'u')
    if (whole.test(text)) flags.add(flag)
  }
  return flags
}

const OFFICIAL = /official|oficial/i

function pickPreferred(candidates: YouTubeVideo[]): YouTubeVideo | null {
  return candidates.find(candidate => OFFICIAL.test(candidate.title)) ?? candidates[0] ?? null
}

function durationFits(songDuration: number | null | undefined, candidateDuration: number | null | undefined): boolean {
  if (typeof candidateDuration !== 'number' || typeof songDuration !== 'number') return true
  return candidateDuration >= songDuration - 10 && candidateDuration <= songDuration + 180
}

/** Picks the official music video (OMV) that corresponds to a song, or null when none qualifies. */
export function matchMusicVideo(
  song: Pick<YouTubeSong, 'title' | 'artists' | 'duration'>,
  candidates: YouTubeVideo[],
  options: { allowArtistLive?: boolean } = {},
): YouTubeVideo | null {
  const songTitle = normalizeVideoTitle(song.title, song.artists)
  const songFlags = videoTitleFlags(song.title)

  const omvCandidates = candidates.filter(candidate =>
    candidate.videoType === 'OMV' && durationFits(song.duration, candidate.duration),
  )

  const strict = omvCandidates.filter(candidate => {
    if (normalizeVideoTitle(candidate.title, song.artists) !== songTitle) return false
    for (const flag of videoTitleFlags(candidate.title)) if (!songFlags.has(flag)) return false
    return true
  })
  const preferred = pickPreferred(strict)
  if (preferred || !options.allowArtistLive) return preferred

  // Fallback for an artist's own «Vídeos» shelf: some official clips are titled "Song (En Vivo)"
  // even when the studio/canonical track title omits "(En Vivo)".
  const liveFallback = omvCandidates.filter(candidate => {
    if (normalizeVideoTitle(candidate.title, song.artists, { stripLive: true }) !== songTitle) return false
    for (const flag of videoTitleFlags(candidate.title)) {
      if (flag !== 'live' && !songFlags.has(flag)) return false
    }
    return true
  })
  return pickPreferred(liveFallback)
}

/** Stable ordering that moves official music videos (OMV) before every other result. */
export function rankVideoResults<T extends { videoType?: MusicVideoType }>(items: T[]): T[] {
  return [
    ...items.filter(item => item.videoType === 'OMV'),
    ...items.filter(item => item.videoType !== 'OMV'),
  ]
}

function clamp(value: number, min: number, max: number) {
  return Math.min(Math.max(value, min), max)
}

/** Maps a playback position between audio and video durations, keeping it inside the video. */
export function mapPosition(position: number, fromDuration: number | null, toDuration: number | null): number {
  const safePosition = Number.isFinite(position) ? position : 0
  if (!fromDuration || fromDuration <= 0 || !toDuration || toDuration <= 0) {
    const upper = toDuration ? toDuration - 1 : safePosition
    return clamp(safePosition, 0, Math.max(0, upper))
  }
  return clamp(safePosition / fromDuration * toDuration, 0, Math.max(0, toDuration - 1))
}

export type VideoDrift =
  | { action: 'none' }
  | { action: 'nudge'; rate: number }
  | { action: 'seek'; to: number }

/** Decides how to keep the video aligned with the audio clock (times in seconds). */
export function videoDrift(audioTime: number, videoTime: number): VideoDrift {
  const delta = audioTime - videoTime
  const size = Math.abs(delta)
  if (size < 0.08) return { action: 'none' }
  if (size <= 0.4) return { action: 'nudge', rate: delta > 0 ? 1.03 : 0.97 }
  return { action: 'seek', to: audioTime }
}

/**
 * Transient failures (a 503 from YouTube, a dropped connection) usually clear on their own, so a music video
 * is retried this many more times before the "couldn't load" notice stays. The delays grow between tries.
 */
export const VIDEO_RETRIES = 5
export const VIDEO_RETRY_DELAYS_MS = [1000, 2000, 4000, 6000, 8000] as const

export const VIDEO_HIDE_CONTROLS_MS = 3000
export const VIDEO_SEEK_LEAD_S = 0.15
export const VIDEO_FIRST_FRAME_TIMEOUT_MS = 8000
export const VIDEO_RETRY_FRAME_TIMEOUT_MS = 4000
export const VIDEO_LATE_SWITCH_S = 5

/** Only official music videos are their own video; UGC/ATV/unknown never are. */
export function isSelfVideoType(type: string | null | undefined): boolean { return type === 'OMV' }

/** A late resolve may still switch the audio to the clip only near the start. */
export function shouldLateSwitch(position: number): boolean { return position < VIDEO_LATE_SWITCH_S }

/** Floating controls hide only while playing in overlay, idle and with the queue closed. */
export function videoControlsHidden(s: { overlay: boolean; idle: boolean; playing: boolean; queueOpen: boolean }): boolean {
  return s.overlay && s.idle && s.playing && !s.queueOpen
}

/** After a definitive video failure: where the deck goes. `null` = audio unchanged (own video, or clip already not audible). */
export function videoFailureRecovery(s: { songVideoId: string; songDuration: number | null; audibleVideoId: string; audibleDuration: number | null; position: number }): { videoId: string; position: number } | null {
  if (s.audibleVideoId === s.songVideoId) return null
  return { videoId: s.songVideoId, position: mapPosition(s.position, s.audibleDuration, s.songDuration) }
}

/** A match whose clip failed this session counts as no match. */
export function usableVideoMatch<T extends { videoId: string | null }>(match: T | null | undefined, failedVideoIds: ReadonlySet<string> | readonly string[]): T | null {
  if (!match) return null
  if (match.videoId === null) return match
  const failed = failedVideoIds instanceof Set ? failedVideoIds.has(match.videoId) : (failedVideoIds as readonly string[]).includes(match.videoId)
  return failed ? null : match
}

export type QueueCardKind = 'video' | 'pending' | 'audio'

export interface QueueCardInput {
  source: string
  videoType: string | null | undefined
  songVideoId: string | null | undefined
  artworkIsVideoThumbnail: boolean
  resolved: boolean
  matchVideoId: string | null | undefined
  failed: ReadonlySet<string> | readonly string[]
}

export interface QueueCardState {
  kind: QueueCardKind
  videoId: string | null
}

/**
 * Decides how an upcoming queue card renders in Big Picture video mode:
 * - 'video' when a non-failed resolved clip or OMV self-video is known
 * - 'pending' when a YouTube track has not been resolved yet
 * - 'audio' for local tracks or YouTube tracks resolved without a usable video
 *
 * `artworkIsVideoThumbnail` is kept in the input for compatibility and presentation
 * hints, but does not promote a card to 'video' on its own.
 */
export function queueCardState(input: QueueCardInput): QueueCardState {
  const hasFailed = (id: string) => input.failed instanceof Set
    ? input.failed.has(id)
    : (input.failed as readonly string[]).includes(id)

  if (input.source !== 'youtube') return { kind: 'audio', videoId: null }
  if (input.matchVideoId && !hasFailed(input.matchVideoId)) {
    return { kind: 'video', videoId: input.matchVideoId }
  }
  if (isSelfVideoType(input.videoType) && input.songVideoId && !hasFailed(input.songVideoId)) {
    return { kind: 'video', videoId: input.songVideoId }
  }
  if (!input.resolved) return { kind: 'pending', videoId: null }
  return { kind: 'audio', videoId: null }
}

export type VideoNetwork = 'unmetered' | 'metered' | 'saver'
export type VideoAccess = 'stream' | 'consent' | 'blocked'

/** Metered networks need the user's remembered consent; a data saver mode always blocks the clip. */
export function videoAccess(network: VideoNetwork, consent: boolean): VideoAccess {
  if (network === 'saver') return 'blocked'
  return network === 'metered' && !consent ? 'consent' : 'stream'
}

export const videoQuality = (network: VideoNetwork) => network === 'unmetered' ? 1080 : 360
