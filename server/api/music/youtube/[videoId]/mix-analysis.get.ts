import { streamMixAnalysis } from '../../../../utils/stream-mix'
import { MusicProviderError, logMusicFailure } from '../../../../utils/music-errors'

/** Mixup cues of the next streaming song; closing the request cancels the work. */
export default defineEventHandler(async (event) => {
  const videoId = getRouterParam(event, 'videoId') || ''
  const controller = new AbortController()
  const close = () => controller.abort()
  event.node.res.on('close', close)
  try {
    return { analysis: await streamMixAnalysis(videoId, controller.signal) }
  } catch (error) {
    if (controller.signal.aborted) return
    if (!(error instanceof MusicProviderError && error.code === 'INVALID_ID')) logMusicFailure('mix-analysis', videoId.slice(0, 20), error)
    const failure = error instanceof MusicProviderError ? error : new MusicProviderError('STREAM_UNAVAILABLE', 'No se pudo analizar la canción de YouTube.')
    throw createError({ statusCode: failure.statusCode, message: failure.message, data: { code: failure.code } })
  } finally { event.node.res.off('close', close) }
})
