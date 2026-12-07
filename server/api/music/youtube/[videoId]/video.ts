import { Readable } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { openYouTubeStream, VIDEO_MIME } from '../../../../utils/youtube-stream'
import { resolveYouTubeVideo, type VideoQuality } from '../../../../utils/youtube-video'
import { MusicProviderError, logMusicFailure } from '../../../../utils/music-errors'
import { withoutEditLists } from '../../../../utils/mp4-edits'

/**
 * Muted, video-only rendition of a music video, proxied with HTTP Range like
 * `stream.ts`. Never cached, never written to disk and never redirected to a download.
 */
export default defineEventHandler(async (event) => {
  if (!['GET', 'HEAD'].includes(event.method)) throw createError({ statusCode: 405 })
  const { q, edits } = getQuery(event)
  if (q !== undefined && q !== '1080' && q !== '360') throw createError({ statusCode: 400, message: 'La calidad de vídeo no es válida.' })
  if (edits !== undefined && edits !== '0') throw createError({ statusCode: 400, message: 'El parámetro de edición no es válido.' })
  const quality: VideoQuality = q === '360' ? 360 : 1080
  const videoId = getRouterParam(event, 'videoId') || ''
  const controller = new AbortController()
  const close = () => controller.abort()
  event.node.res.on('close', close)
  try {
    const response = await openYouTubeStream(videoId, {
      method: event.method as 'GET' | 'HEAD', range: getHeader(event, 'range'), signal: controller.signal,
    }, { resolve: (id, renew) => resolveYouTubeVideo(id, quality, renew), fetch, mime: VIDEO_MIME })
    setResponseStatus(event, response.status)
    for (const [name, value] of response.headers) setHeader(event, name, value)
    if (!response.body) { event.node.res.end(); return }
    // Windows asks with edits=0: Media Foundation cannot play the edit list (see mp4-edits.ts).
    const start = Number(/^bytes (\d+)-/.exec(response.headers.get('content-range') || '')?.[1] ?? 0)
    const upstream = response.body as ReadableStream<Uint8Array>
    const body = edits === '0' ? withoutEditLists(upstream, start) : upstream
    await pipeline(Readable.fromWeb(body as import('node:stream/web').ReadableStream), event.node.res, { signal: controller.signal })
  } catch (error) {
    if (controller.signal.aborted) return
    logMusicFailure('video-request', videoId, error, { method: event.method, range: (getHeader(event, 'range') || '').slice(0, 80) })
    const failure = error instanceof MusicProviderError ? error : new MusicProviderError('VIDEO_UNAVAILABLE', 'No se pudo cargar el vídeo. La canción sigue sonando.')
    throw createError({ statusCode: failure.statusCode, message: failure.message, data: { code: failure.code } })
  } finally { event.node.res.off('close', close) }
})
