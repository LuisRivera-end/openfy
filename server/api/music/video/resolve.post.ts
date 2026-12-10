import { z } from 'zod'
import { youtubeSongSchema } from '../../../utils/youtube-schemas'
import { resolveMusicVideo } from '../../../utils/youtube-video'
import { musicResponse } from '../../../utils/music-api'
import type { MusicVideoResult } from '../../../../shared/types/music'

const schema = z.object({ song: youtubeSongSchema })

/** The music video for a YouTube song: itself when it already is one, else a matched official clip, else none. */
export default defineEventHandler(async (event): Promise<MusicVideoResult> => {
  const parsed = schema.safeParse(await readBody(event))
  if (!parsed.success) throw createError({ statusCode: 400, message: 'Los datos de la solicitud no son válidos.' })
  return musicResponse(() => resolveMusicVideo(parsed.data.song))
})
