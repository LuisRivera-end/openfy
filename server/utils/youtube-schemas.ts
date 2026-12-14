import { z } from 'zod'

const shortText = z.string().trim().min(1).max(1000)

export const youtubeSongSchema = z.object({
  genres: z.array(z.string().trim().min(1).max(200)).max(30).optional(),
  videoId: z.string().regex(/^[\w-]{11}$/),
  title: shortText,
  artists: z.array(shortText).max(50),
  album: z.string().max(1000).nullable(),
  artwork: z.string().url().max(4000).refine(value => {
    const url = new URL(value)
    return url.protocol === 'https:' && /(^|\.)(ytimg\.com|googleusercontent\.com|ggpht\.com)$/.test(url.hostname)
  }, 'Portada de YouTube no válida.').nullable(),
  duration: z.number().finite().nonnegative().max(86400).nullable(),
  artistRefs: z.array(z.object({ id: z.string().max(300).nullable(), name: shortText })).max(50).optional(),
  albumId: z.string().max(300).nullable().optional(),
  videoType: z.enum(['ATV', 'OMV', 'UGC']).optional(),
})
