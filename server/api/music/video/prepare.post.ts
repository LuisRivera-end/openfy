import { resolveYouTubeAudio, validVideoId, youtubeSession } from '../../../utils/youtube-music'
import { musicVideosEnabled, resolveYouTubeVideo } from '../../../utils/youtube-video'

// Web intent hints on unmetered links. No CDN requests, signed URLs in the
// response or playback events. Playback handles its own errors independently.
export default defineEventHandler(async (event) => {
  const { videoId } = getQuery(event)
  if (videoId !== undefined && (typeof videoId !== 'string' || !validVideoId(videoId))) {
    throw createError({ statusCode: 400, message: 'El identificador del vídeo no es válido.' })
  }
  if (musicVideosEnabled()) {
    if (videoId) await Promise.allSettled([resolveYouTubeAudio(videoId), resolveYouTubeVideo(videoId, 1080)])
    else await youtubeSession(true).catch(() => {})
  }
  return sendNoContent(event)
})
