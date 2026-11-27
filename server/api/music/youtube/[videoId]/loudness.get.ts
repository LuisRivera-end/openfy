import { youtubeLoudness } from '../../../../utils/youtube-loudness'
import { MusicProviderError, logMusicFailure } from '../../../../utils/music-errors'

export default defineEventHandler(async (event) => {
  const videoId = getRouterParam(event, 'videoId') || ''
  try {
    setHeader(event, 'Cache-Control', 'no-store')
    return { loudnessDb: await youtubeLoudness(videoId) }
  } catch (error) {
    // A malformed id is the caller's mistake, not a provider failure worth a log line.
    if (!(error instanceof MusicProviderError && error.code === 'INVALID_ID')) logMusicFailure('loudness', videoId.slice(0, 20), error)
    const failure = error instanceof MusicProviderError ? error : new MusicProviderError('STREAM_UNAVAILABLE', 'No se pudo obtener el volumen de la canción de YouTube.')
    throw createError({ statusCode: failure.statusCode, message: failure.message, data: { code: failure.code } })
  }
})
