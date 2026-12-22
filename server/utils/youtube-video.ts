import type { MusicVideoResult, MusicVideoType, YouTubeSong, YouTubeVideo } from '../../shared/types/music'
import { matchMusicVideo } from '../../shared/utils/music-video'
import { allYouTubeArtistVideos, searchYouTubeArtists } from './youtube-catalog'
import { MusicProviderError, logMusicFailure } from './music-errors'
import { validArtistId } from './music-normalize'
import { playbackInfo, validateAudioUrl, validVideoId, youtubeSession, type AudioFormat, type ResolvedAudio } from './youtube-music'

export type VideoQuality = 1080 | 360
export const musicVideosEnabled = () => process.env.OPENFY_MUSIC_VIDEO !== 'off'

export interface VideoFormat {
  mime_type: string; has_audio: boolean; has_video: boolean; bitrate: number; height?: number; content_length?: number
  decipher: (player?: Awaited<ReturnType<typeof youtubeSession>>['session']['player']) => Promise<string>
}
/** H.264 only (Safari/iPhone decode it everywhere); the tallest rendition within the limit. */
export function chooseVideoFormat(formats: VideoFormat[], quality: VideoQuality): VideoFormat {
  const format = formats.filter(f => f.has_video && !f.has_audio && /^video\/mp4\s*;\s*codecs="avc1\./i.test(f.mime_type) && (f.height || 0) > 0 && f.height! <= quality)
    .sort((a, b) => b.height! - a.height! || b.bitrate - a.bitrate)[0]
  if (!format) throw new MusicProviderError('UNSUPPORTED_FORMAT', 'Este vídeo no tiene un formato compatible.', 422)
  return format
}

const videoStreams = new Map<string, ResolvedAudio & { height: number }>()
const videoResolving = new Map<string, Promise<ResolvedAudio & { height: number }>>()
/** Muted video-only rendition of a music video. Like audio, never written to disk. */
export async function resolveYouTubeVideo(videoId: string, quality: VideoQuality, renew = false, direct = false): Promise<ResolvedAudio & { height: number }> {
  if (!validVideoId(videoId)) throw new MusicProviderError('INVALID_ID', 'El identificador del vídeo no es válido.', 400)
  const key = `${videoId}:${quality}`
  if (renew) videoStreams.delete(key)
  const cached = videoStreams.get(key)
  if (cached && cached.expires > Date.now()) return cached
  if (videoResolving.has(key)) return videoResolving.get(key)!
  const pending = (async () => {
    try {
      const client = await youtubeSession(!direct)
      const info = await playbackInfo(client, videoId, renew)
      if (info.playability_status?.status !== 'OK') throw new MusicProviderError('UNAVAILABLE', 'Este vídeo no está disponible.', 422,
        { providerStatus: info.playability_status?.status || 'UNKNOWN', reason: info.playability_status?.reason || '' })
      const format = chooseVideoFormat((info.streaming_data?.adaptive_formats || []) as unknown as VideoFormat[], quality)
      // Android can avoid loading the player script when the SDK supplies both complete URLs.
      const raw = format as VideoFormat & AudioFormat
      if (direct && (!raw.url || raw.signature_cipher || raw.cipher || raw.drm_track_type || raw.drm_families?.length)) {
        throw new MusicProviderError('UNSUPPORTED_FORMAT', 'El vídeo requiere el reproductor de YouTube.', 422)
      }
      const url = validateAudioUrl(direct ? raw.url! : await format.decipher(client.session.player))
      const bytes = format.content_length || Number(url.searchParams.get('clen')) || null
      if (direct && (!bytes || !Number.isSafeInteger(bytes) || bytes < 0)) {
        throw new MusicProviderError('UNSUPPORTED_FORMAT', 'El vídeo no incluye su tamaño.', 422)
      }
      const expiry = Number(url.searchParams.get('expire')) * 1000
      const resolved = { url: url.href, mime: format.mime_type, height: format.height!,
        bytes,
        expires: Math.min(Number.isFinite(expiry) && expiry > Date.now() ? expiry - 60000 : Date.now() + 60000, Date.now() + 5 * 60000) }
      if (videoStreams.size >= 100) videoStreams.delete(videoStreams.keys().next().value!)
      videoStreams.set(key, resolved)
      return resolved
    } catch (error) {
      logMusicFailure('video-resolve', videoId, error)
      if (error instanceof MusicProviderError) throw error
      throw new MusicProviderError('VIDEO_UNAVAILABLE', 'No se pudo cargar el vídeo. La canción sigue sonando.')
    }
  })()
  videoResolving.set(key, pending)
  try { return await pending } finally { videoResolving.delete(key) }
}

/** /player's videoDetails.musicVideoType; youtubei.js does not parse it, so read the raw answer. */
async function playerVideoType(videoId: string): Promise<{ type?: MusicVideoType; duration: number | null }> {
  const response = await (await youtubeSession()).actions.execute('/player', { videoId, client: 'YTMUSIC', parse: false }) as
    { data?: { videoDetails?: { musicVideoType?: string; lengthSeconds?: string } } }
  const details = response.data?.videoDetails
  const type = details?.musicVideoType?.replace(/^MUSIC_VIDEO_TYPE_/, '')
  const length = Number(details?.lengthSeconds)
  return { type: type === 'ATV' || type === 'OMV' || type === 'UGC' ? type : undefined, duration: Number.isFinite(length) && length > 0 ? length : null }
}

const fold = (value: string) => value.normalize('NFD').replace(/\p{Diacritic}/gu, '').toLocaleLowerCase('es').trim()
async function artistIds(song: YouTubeSong): Promise<string[]> {
  const linked: string[] = []
  for (const ref of song.artistRefs || []) {
    if (ref.id && validArtistId(ref.id) && !linked.includes(ref.id)) {
      linked.push(ref.id)
      if (linked.length >= 3) break
    }
  }
  if (linked.length > 0) return linked
  const names = song.artists.filter(Boolean).slice(0, 3)
  if (names.length === 0) return []
  const settled = await Promise.allSettled(names.map(async name =>
    (await searchYouTubeArtists(name)).artists.find(artist => fold(artist.name) === fold(name))?.id || null))
  for (const item of settled) {
    if (item.status === 'fulfilled' && item.value && !linked.includes(item.value)) linked.push(item.value)
  }
  return linked
}

/**
 * Without an account YouTube Music never sends the official song↔video counterpart,
 * so look for the clip only in the credited artists' official «Vídeos» lists.
 * Gather candidates across all credited artists before matching so a strict official
 * video on a collaborator beats a live fallback on the first artist.
 * General video search is intentionally not used: YouTube Music marks Content-ID-claimed
 * fan uploads (e.g. lyric/subtitled videos) as OMV with rewritten title and artist.
 * Showing nothing beats a wrong video.
 */
async function findCounterpart(song: YouTubeSong): Promise<YouTubeVideo | null> {
  let ids: string[]
  try { ids = await artistIds(song) }
  catch (error) { logMusicFailure('video-artist', song.videoId, error); return null }
  if (ids.length === 0) return null
  const settled = await Promise.allSettled(ids.map(artistId => allYouTubeArtistVideos(artistId)))
  const seen = new Set<string>()
  const candidates: YouTubeVideo[] = []
  for (const result of settled) {
    if (result.status === 'rejected') { logMusicFailure('video-artist', song.videoId, result.reason); continue }
    for (const video of result.value) {
      if (seen.has(video.videoId)) continue
      seen.add(video.videoId)
      candidates.push(video)
    }
  }
  return matchMusicVideo(song, candidates, { allowArtistLive: true })
}

const results = new Map<string, { expires: number; value: MusicVideoResult }>()
const pendingResults = new Map<string, Promise<MusicVideoResult>>()
const HIT_TTL = 24 * 3600_000
const MISS_TTL = 6 * 3600_000
const NONE: MusicVideoResult = { videoId: null, duration: null, kind: null }

export async function resolveMusicVideo(song: YouTubeSong): Promise<MusicVideoResult> {
  if (!validVideoId(song.videoId)) throw new MusicProviderError('INVALID_ID', 'El identificador de canción no es válido.', 400)
  if (song.videoType === 'OMV') return { videoId: song.videoId, duration: song.duration, kind: 'self' }
  if (song.videoType === 'UGC') return NONE
  if (!musicVideosEnabled()) return NONE
  const cached = results.get(song.videoId)
  if (cached && cached.expires > Date.now()) return cached.value
  if (pendingResults.has(song.videoId)) return pendingResults.get(song.videoId)!
  const pending = (async () => {
    let value: MusicVideoResult
    const player = song.videoType ? { type: song.videoType, duration: song.duration } : await playerVideoType(song.videoId)
    if (player.type === 'OMV') value = { videoId: song.videoId, duration: song.duration ?? player.duration, kind: 'self' }
    else if (player.type === 'UGC') value = NONE
    else {
      const match = await findCounterpart({ ...song, duration: song.duration ?? player.duration })
      value = match ? { videoId: match.videoId, duration: match.duration, kind: 'counterpart' } : NONE
    }
    for (const [key, item] of results) if (item.expires <= Date.now()) results.delete(key)
    if (results.size >= 500) results.delete(results.keys().next().value!)
    results.set(song.videoId, { expires: Date.now() + (value.videoId ? HIT_TTL : MISS_TTL), value })
    return value
  })().catch(error => {
    logMusicFailure('video-match', song.videoId, error)
    throw error instanceof MusicProviderError ? error : new MusicProviderError('PROVIDER_UNAVAILABLE', 'No se pudo buscar el vídeo. Vuelve a intentarlo.')
  })
  pendingResults.set(song.videoId, pending)
  try { return await pending } finally { pendingResults.delete(song.videoId) }
}
