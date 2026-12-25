import { albumIdSchema, albumInputSchema, saveAlbum } from '../../../utils/saved-albums'

export default defineEventHandler(async event => {
  const id = albumIdSchema.safeParse(getRouterParam(event, 'id'))
  if (!id.success) throw createError({ statusCode: 400, message: 'Álbum no válido.' })
  return saveAlbum(id.data, await readValidatedBody(event, albumInputSchema.parse))
})
