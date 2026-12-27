import { deleteLocalTrack } from '../../utils/library'

export default defineEventHandler(async (event) => {
  const id = getRouterParam(event, 'id') || ''
  if (!await deleteLocalTrack(id)) throw createError({ statusCode: 404 })
  return { ok: true }
})
