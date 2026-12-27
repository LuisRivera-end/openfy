import { setTimeout as delay } from 'node:timers/promises'
import { resolveYouTubeAudio, validateAudioUrl, validVideoId } from './youtube-music'
import type { ResolvedAudio } from './youtube-music'
import { parseByteRange } from './range'
import { MusicProviderError, logMusicFailure } from './music-errors'

interface StreamOptions { method: 'GET' | 'HEAD'; range?: string; signal: AbortSignal }
interface StreamDependencies {
  resolve: (id: string, renew?: boolean) => Promise<ResolvedAudio>; fetch: typeof fetch
  /** Accepted upstream content type; audio by default. The muted music-video stream passes VIDEO_MIME. */
  mime?: RegExp
}
export const AUDIO_MIME = /^audio\/(mp4|x-m4a)/i
export const VIDEO_MIME = /^video\/mp4/i
const CHUNK_BYTES = 1024 * 1024
const VIDEO_RETRY_MS = [50, 100, 200, 400] as const
const VIDEO_IDLE_MS = 2500
const RETRYABLE_STATUS = [401, 403, 410, 500, 502, 503, 504]

/** Stream bounded upstream ranges: Google can reject full-file and open-ended requests. */
export async function openYouTubeStream(id: string, options: StreamOptions,
  dependencies: StreamDependencies = { resolve: resolveYouTubeAudio, fetch }): Promise<Response> {
  if (!validVideoId(id)) throw new MusicProviderError('INVALID_ID', 'El identificador de canción no es válido.', 400)
  for (let attempt = 0; attempt < 2; attempt++) {
    options.signal.throwIfAborted()
    const audio = await dependencies.resolve(id, attempt === 1)
    options.signal.throwIfAborted()
    let url = validateAudioUrl(audio.url)
    const total = audio.bytes
    if (!total || !Number.isSafeInteger(total) || total < 1) {
      throw new MusicProviderError('UNSUPPORTED_FORMAT', 'YouTube no proporcionó un archivo de audio compatible.', 422)
    }
    const requested = parseByteRange(options.range, total)
    if (requested === 'invalid') return new Response(null, { status: 416,
      headers: { 'Content-Range': `bytes */${total}`, 'Cache-Control': 'no-store' } })
    const { start, end } = requested || { start: 0, end: total - 1 }
    const controller = new AbortController()
    const signal = AbortSignal.any([options.signal, controller.signal])
    let requestController = new AbortController()
    const video = VIDEO_MIME.test(audio.mime)
    async function fetchPart(first: number, last: number, timeoutMs = 15000) {
      requestController = new AbortController()
      const timeout = setTimeout(() => requestController.abort(new Error('Media headers timed out')), timeoutMs)
      try {
        return await dependencies.fetch(url, { method: 'GET', redirect: 'error',
          headers: { Accept: '*/*', Origin: 'https://www.youtube.com', Referer: 'https://www.youtube.com/', Range: `bytes=${first}-${last}` }, signal: AbortSignal.any([signal, requestController.signal]) })
      } finally { clearTimeout(timeout) }
    }
    const firstEnd = options.method === 'HEAD' ? start : Math.min(end, start + CHUNK_BYTES - 1)
    let upstream: Response
    try { upstream = await fetchPart(start, firstEnd) }
    catch (error) {
      if (options.signal.aborted) throw error
      if (attempt === 0) { logMusicFailure('connection-retry', id, error, { start, end: firstEnd }); continue }
      throw error
    }
    if (RETRYABLE_STATUS.includes(upstream.status) && attempt === 0) {
      logMusicFailure('initial-retry', id, new MusicProviderError('UPSTREAM_REJECTED', 'Reintentando el inicio de audio.'), { upstreamStatus: upstream.status, start, end: firstEnd })
      await upstream.body?.cancel(); continue
    }
    async function validatePart(response: Response, first: number, last: number) {
      const validStatus = response.status === 206 || (response.status === 200 && first === 0 && last === total! - 1)
      const contentRange = response.headers.get('content-range')
      const validRange = response.status !== 206 || contentRange === `bytes ${first}-${last}/${total}`
      if (!validStatus || !validRange || !response.body || !(dependencies.mime ?? AUDIO_MIME).test(response.headers.get('content-type') || '')) {
        await response.body?.cancel()
        throw new MusicProviderError('STREAM_REJECTED', 'YouTube no permitió reproducir esta canción. Puedes reintentar o elegir otra.', 503,
          { upstreamStatus: response.status, start: first, end: last, contentType: response.headers.get('content-type') || 'missing' })
      }
    }
    await validatePart(upstream, start, firstEnd)
    const headers = new Headers({ 'Content-Type': audio.mime, 'Cache-Control': 'no-store', 'Accept-Ranges': 'bytes', 'Content-Length': String(end - start + 1) })
    if (requested) headers.set('Content-Range', `bytes ${start}-${end}/${total}`)
    const status = requested ? 206 : 200
    // HEAD probes a single byte because Google video hosts can reject native HEAD.
    if (options.method === 'HEAD') { await upstream.body?.cancel(); return new Response(null, { status, headers }) }
    let reader = upstream.body!.getReader()
    let partStart = start
    let partEnd = firstEnd
    let partBytes = 0
    let retries = 0
    let renewed = false
    // One budget per original range, even when several responses end early.
    // Keep the browser's stream open and never replay bytes already forwarded.
    async function retryPart(error: unknown, upstreamStatus = 0) {
      signal.throwIfAborted()
      const expired = [401, 403, 410].includes(upstreamStatus)
      if (retries >= (video ? VIDEO_RETRY_MS.length : 1) || (expired && renewed)) throw error
      const wait = video ? VIDEO_RETRY_MS[retries] : 0
      retries++
      logMusicFailure('chunk-retry', id, error, { upstreamStatus, start: partStart + partBytes, end: partEnd, retry: retries })
      // A brief connection loss does not invalidate a signed URL. Refresh it
      // once for repeated failures, or immediately if it was rejected.
      if (!renewed && (!video || expired || retries >= 2)) {
        const fresh = await dependencies.resolve(id, true)
        if (fresh.bytes !== total || fresh.mime !== audio.mime) {
          throw new MusicProviderError('STREAM_CHANGED', 'El formato cambió. Toca reproducir para reintentar.')
        }
        url = validateAudioUrl(fresh.url)
        renewed = true
      }
      if (wait && !expired) await delay(wait, undefined, { signal })
    }
    async function openRemaining() {
      const first = partStart + partBytes
      for (;;) {
        signal.throwIfAborted()
        let next: Response
        try { next = await fetchPart(first, partEnd, video ? VIDEO_IDLE_MS : 15000) }
        catch (error) { await retryPart(error); continue }
        if (RETRYABLE_STATUS.includes(next.status) && (video || !retries)) {
          await next.body?.cancel()
          await retryPart(new MusicProviderError('UPSTREAM_REJECTED', 'No se pudo cargar el fragmento.',
            503, { upstreamStatus: next.status }), next.status)
          continue
        }
        await validatePart(next, first, partEnd)
        reader = next.body!.getReader()
        return
      }
    }
    // Only time active reads. Downstream backpressure can pause consumption indefinitely.
    async function readPart() {
      const request = requestController
      const readSignal = AbortSignal.any([signal, request.signal])
      const timeout = setTimeout(() => request.abort(new Error(video ? 'Video read timed out' : 'Audio read timed out')), video ? VIDEO_IDLE_MS : 15000)
      let onAbort: (() => void) | undefined
      try {
        const result = await Promise.race([reader.read(), new Promise<never>((_, reject) => {
          if (readSignal.aborted) { reject(readSignal.reason); return }
          onAbort = () => reject(readSignal.reason)
          readSignal.addEventListener('abort', onAbort, { once: true })
        })])
        if (result.done && partBytes !== partEnd - partStart + 1) throw new Error(video ? 'Incomplete video range' : 'Incomplete audio range')
        return result
      } finally { clearTimeout(timeout); if (onAbort) readSignal.removeEventListener('abort', onAbort) }
    }
    const body = new ReadableStream<Uint8Array>({
      async pull(output) {
        try {
          for (;;) {
            signal.throwIfAborted()
            let result: ReadableStreamReadResult<Uint8Array>
            try { result = await readPart() }
            catch (error) {
              if (!video || signal.aborted || partStart + partBytes > partEnd) throw error
              await reader.cancel().catch(() => {})
              await retryPart(error)
              await openRemaining()
              continue
            }
            if (!result.done) {
              partBytes += result.value.byteLength
              if (partBytes > partEnd - partStart + 1) throw new Error('Unexpected media range size')
              output.enqueue(result.value)
              return
            }
            reader.releaseLock()
            if (partEnd === end) { output.close(); return }
            partStart = partEnd + 1
            partEnd = Math.min(end, partStart + CHUNK_BYTES - 1)
            partBytes = 0
            retries = 0
            renewed = false
            await openRemaining()
          }
        } catch (error) {
          if (!options.signal.aborted) logMusicFailure('read', id, error, { start: partStart, end: partEnd, received: partBytes })
          controller.abort(); await reader.cancel().catch(() => {}); output.error(error)
        }
      },
      async cancel() { controller.abort(); await reader.cancel().catch(() => {}) },
    })
    return new Response(body, { status, headers })
  }
  throw new MusicProviderError('STREAM_REJECTED', 'No se pudo reproducir el audio de YouTube.')
}
