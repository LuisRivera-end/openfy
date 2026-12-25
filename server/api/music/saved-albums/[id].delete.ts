import { albumIdSchema, removeAlbum } from '../../../utils/saved-albums'

export default defineEventHandler(event => {
  const id = albumIdSchema.safeParse(getRouterParam(event, 'id'))
  if (!id.success) throw createError({ statusCode: 400, message: 'Álbum no válido.' })
  removeAlbum(id.data)
  return { ok: true }
})
