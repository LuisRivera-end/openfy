import { Innertube, Log, Platform, YTMusic, YTNodes } from 'youtubei.js'
import { evaluateYouTubeScript } from './youtube-evaluator'
import { MusicProviderError, logMusicFailure } from './music-errors'
import { MusicSearchCache, type SearchBatch } from './music-search'
import { normalizeCatalogSongs as normalizeSongs, isMusicVideoId as validVideoId } from './music-normalize'
export { normalizeCatalogSongs as normalizeSongs, isMusicVideoId as validVideoId } from './music-normalize'

type SearchSong = {
  id?: string; item_type?: string; title?: string; artists?: { name: string }[]
  album?: { name: string }; thumbnails?: { url: string; width?: number }[]; duration?: { seconds: number }
}

export interface AudioFormat {
  mime_type: string; has_audio: boolean; has_video: boolean; bitrate: number; content_length?: number; loudness_db?: number
  url?: string; signature_cipher?: string; cipher?: string; drm_families?: string[]; drm_track_type?: string
  decipher: (player?: Innertube['session']['player']) => Promise<string>
}
function bestAudioFormat(formats: AudioFormat[]) {
  return formats.filter(f => f.has_audio && !f.has_video && /^audio\/mp4\s*;\s*codecs="mp4a\.40\.2"/i.test(f.mime_type))
    .sort((a, b) => b.bitrate - a.bitrate)[0]
}
export function chooseAudioFormat(formats: AudioFormat[]): AudioFormat {
  const format = bestAudioFormat(formats)
  if (!format) throw new MusicProviderError('UNSUPPORTED_FORMAT', 'Esta canción no tiene un formato de audio compatible.', 422)
  return format
}

export function validateAudioUrl(value: string): URL {
  const url = new URL(value)
  if (url.protocol !== 'https:' || !url.hostname.endsWith('.googlevideo.com') || url.port || url.username || url.password) {
    throw new MusicProviderError('INVALID_STREAM', 'YouTube devolvió una dirección de audio no válida.')
  }
  return url
}

Platform.shim.eval = evaluateYouTubeScript
Log.setLevel(Log.Level.ERROR)
let searchSession: Promise<Innertube> | undefined
let audioSession: Promise<Innertube> | undefined
type SdkCache = NonNullable<Parameters<typeof Innertube.create>[0]>['cache']
let audioCache: SdkCache
let directAudio = false
/** Native bundles can opt into the lightweight SDK path independently of disk caching. */
export function preferDirectAudio() { directAudio = true }
/** Only the Android audio VM supplies private, bounded SDK storage. */
export function configureAudioCache(cache: NonNullable<SdkCache>) { audioCache = cache }
const providerFetch: typeof fetch = (input, init) => fetch(input, { ...init,
  signal: init?.signal ? AbortSignal.any([init.signal, AbortSignal.timeout(15000)]) : AbortSignal.timeout(15000) })
export function youtubeSession(audio = false) {
  const existing = audio ? audioSession : searchSession
  if (existing) return existing
  const pending = Innertube.create({ lang: 'es', location: 'MX', retrieve_player: audio, fetch: providerFetch,
    ...(audio && audioCache ? { cache: audioCache, enable_session_cache: false } : {}) }).catch(error => {
    if (audio) audioSession = undefined; else searchSession = undefined
    throw error
  })
  if (audio) audioSession = pending; else searchSession = pending
  return pending
}

// Both renditions come from the same player response. Only share concurrent
// lookups on the same SDK session, never a settled response or a retry.
const playbackRequests = new Map<string, { client: Innertube; request: ReturnType<Innertube['getBasicInfo']> }>()
export function playbackInfo(client: Innertube, videoId: string, renew: boolean) {
  const pending = playbackRequests.get(videoId)
  if (!renew && pending?.client === client) return pending.request
  const request = client.getBasicInfo(videoId, { client: 'VISIONOS' }).finally(() => {
    if (playbackRequests.get(videoId)?.request === request) playbackRequests.delete(videoId)
  })
  playbackRequests.set(videoId, { client, request })
  return request
}

type ProviderSearch = YTMusic.Search | Awaited<ReturnType<YTMusic.Search['getContinuation']>>
function searchBatch(page: ProviderSearch): SearchBatch {
  // Avoid the SDK's English-only «Songs» heading getter for Spanish responses.
  const items = page instanceof YTMusic.Search
    ? page.contents?.filterType(YTNodes.MusicShelf).flatMap(shelf => [...shelf.contents]) || []
    : [...(page.contents?.contents || [])]
  return { songs: normalizeSongs(items as SearchSong[]), next: page.has_continuation ? async () => searchBatch(await page.getContinuation()) : null }
}
const searches = new MusicSearchCache(async query => searchBatch(await (await youtubeSession()).music.search(query, { type: 'song' })))
export async function searchYouTubeMusic(query: string, cursor?: string) {
  try {
    return await searches.search(query, cursor)
  } catch (error) {
    if (error instanceof MusicProviderError) throw error
    throw new MusicProviderError('PROVIDER_UNAVAILABLE', 'No se pudo consultar YouTube Music. Vuelve a intentarlo.')
  }
}

const MAX_SUGGESTIONS = 6
export async function getYouTubeMusicSuggestions(query: string): Promise<string[]> {
  const trimmed = query.trim()
  if (!trimmed) return []
  try {
    const sections = await (await youtubeSession()).music.getSearchSuggestions(trimmed)
    const seen = new Set<string>()
    const out: string[] = []
    for (const section of sections || []) {
      const contents = (section as { contents?: Iterable<unknown> } | null)?.contents
      if (!contents) continue
      for (const item of contents) {
        const suggestion = (item as { suggestion?: { toString?: () => string } } | null)?.suggestion
        const text = typeof suggestion?.toString === 'function' ? suggestion.toString().trim() : ''
        if (!text) continue
        const key = text.toLowerCase()
        if (seen.has(key)) continue
        seen.add(key)
        out.push(text)
        if (out.length >= MAX_SUGGESTIONS) return out
      }
    }
    return out
  } catch {
    return []
  }
}

export interface ResolvedAudio { url: string; mime: string; bytes: number | null; expires: number; loudnessDb?: number }
/** YouTube's own normalisation value: the chosen format's `loudness_db`, else `player_config.audio_config.loudness_db`. Optional so older consumers keep working. */
export function loudnessField(...candidates: unknown[]): { loudnessDb?: number } {
  for (const value of candidates) if (typeof value === 'number' && Number.isFinite(value)) return { loudnessDb: value }
  return {}
}
const streams = new Map<string, ResolvedAudio>()
const resolving = new Map<string, Promise<ResolvedAudio>>()
/** Only return allowlisted labels to native clients. Never expose the provider's free-form response. */
function audioAccessReason(reason?: string) {
  if (typeof reason !== 'string' || !reason) return 'UNSPECIFIED'
  if (/\b(?:bot|robot|bots|robots)\b|unusual traffic|tráfico inusual/i.test(reason)) return 'HUMAN_CHECK'
  if (/\bage\b|\bedad\b/i.test(reason)) return 'AGE_CHECK'
  if (/private|privad[oa]/i.test(reason)) return 'PRIVATE'
  if (/member|miembro|suscriptor/i.test(reason)) return 'MEMBERS_ONLY'
  if (/sign in|inici[ae]\s+sesión|accede a tu cuenta/i.test(reason)) return 'SIGN_IN'
  return 'OTHER'
}

function requirePlayable(status?: { status: string; reason?: string }) {
  if (status?.status === 'OK') return
  throw new MusicProviderError('UNAVAILABLE', 'Esta canción no está disponible para reproducir.', 422,
    { providerStatus: status?.status || 'UNKNOWN', accessReason: audioAccessReason(status?.reason) })
}

function cacheAudio(videoId: string, format: AudioFormat, url: URL, loudness?: number): ResolvedAudio {
  const expiry = Number(url.searchParams.get('expire')) * 1000
  const resolved = { url: url.href, mime: format.mime_type, bytes: format.content_length || Number(url.searchParams.get('clen')) || null,
    expires: Math.min(Number.isFinite(expiry) && expiry > Date.now() ? expiry - 60000 : Date.now() + 60000, Date.now() + 5 * 60000),
    ...loudnessField(format.loudness_db, loudness) }
  if (streams.size >= 100) streams.delete(streams.keys().next().value!)
  streams.set(videoId, resolved)
  return resolved
}
/** The Android video preparer must choose the same client as the audio request. */
export function canUseDirectAudio() { return Boolean((directAudio || audioCache) && !audioSession) }

export async function resolveYouTubeAudio(videoId: string, renew = false): Promise<ResolvedAudio> {
  if (!validVideoId(videoId)) throw new MusicProviderError('INVALID_ID', 'El identificador de canción no es válido.', 400)
  if (renew) { streams.delete(videoId); audioSession = undefined }
  const cached = streams.get(videoId)
  if (cached && cached.expires > Date.now()) return cached
  if (resolving.has(videoId)) return resolving.get(videoId)!
  const pending = (async () => {
    try {
      // The SDK can already provide a complete, playable AAC resource.
      // Use that URL as supplied. Never retry a denied request via another session.
      if (!renew && canUseDirectAudio()) {
        const info = await playbackInfo(await youtubeSession(), videoId, false)
        requirePlayable(info.playability_status)
        const format = bestAudioFormat(info.streaming_data?.adaptive_formats || [])
        if (format?.url && !format.signature_cipher && !format.cipher && !format.drm_track_type && !format.drm_families?.length) {
          const url = validateAudioUrl(format.url)
          const bytes = format.content_length || Number(url.searchParams.get('clen'))
          if (Number.isSafeInteger(bytes) && bytes > 0) {
            return cacheAudio(videoId, format, url, info.player_config?.audio_config?.loudness_db)
          }
        }
      }
      const client = await youtubeSession(true)
      // Keep catalog lookup and playback independent. WEB_REMIX can expose only
      // a short initial allowance; the SDK's visionOS client supplies complete AAC audio.
      const info = await playbackInfo(client, videoId, renew)
      requirePlayable(info.playability_status)
      const format = chooseAudioFormat(info.streaming_data?.adaptive_formats || [])
      const url = validateAudioUrl(await format.decipher(client.session.player))
      return cacheAudio(videoId, format, url, info.player_config?.audio_config?.loudness_db)
    } catch (error) {
      logMusicFailure('resolve', videoId, error)
      if (error instanceof MusicProviderError) throw error
      throw new MusicProviderError('AUDIO_UNAVAILABLE', 'No se pudo obtener el audio de YouTube. Reintenta o elige otra canción.')
    }
  })()
  resolving.set(videoId, pending)
  try { return await pending } finally { resolving.delete(videoId) }
}
