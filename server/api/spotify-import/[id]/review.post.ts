import { z } from 'zod'
import { resolveSpotifyReview } from '../../../utils/spotify-import'
import { spotifyImportId, spotifyImportResponse } from '../../../utils/spotify-import-http'
import { wakeWorkers } from '../../../utils/workers'

const schema = z.object({ index: z.number().int().nonnegative(), videoId: z.string().regex(/^[A-Za-z0-9_-]{11}$/).nullable() })

export default defineEventHandler(async (event) => {
  const parsed = schema.safeParse(await readBody(event).catch(() => undefined))
  if (!parsed.success) throw createError({ statusCode: 400, message: 'Indica la canción y la coincidencia elegida, o null para omitirla.' })
  const result = await spotifyImportResponse(() => resolveSpotifyReview(spotifyImportId(event), parsed.data.index, parsed.data.videoId))
  // A newly saved song may still need its album or genre, as in music/saved.put.ts.
  wakeWorkers()
  return result
})
