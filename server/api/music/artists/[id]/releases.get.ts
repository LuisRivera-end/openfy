import { getYouTubeArtistReleases, getYouTubeArtistVideos } from '../../../../utils/youtube-catalog'
import { musicCursor, musicResponse } from '../../../../utils/music-api'

export default defineEventHandler(event => {
  const { kind } = getQuery(event)
  if (kind !== 'albums' && kind !== 'singles' && kind !== 'videos') throw createError({ statusCode: 400, message: 'El tipo de lanzamiento no es válido.' })
  const cursor = musicCursor(event)
  const id = getRouterParam(event, 'id') || ''
  // `videos` answers { videos, nextCursor }; release kinds answer { albums, nextCursor }.
  return kind === 'videos' ? musicResponse(() => getYouTubeArtistVideos(id, cursor)) : musicResponse(() => getYouTubeArtistReleases(id, kind, cursor))
})
