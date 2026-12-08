import { z } from 'zod'
import { revokeSyncDevice } from '../../../utils/device-sync'
import { requireLoopback } from '../../../utils/loopback'

const idSchema = z.string().uuid()

export default defineEventHandler(event => {
  requireLoopback(event)
  const idResult = idSchema.safeParse(getRouterParam(event, 'id'))
  if (!idResult.success) throw createError({ statusCode: 400, message: 'Identificador de dispositivo no válido.' })
  revokeSyncDevice(idResult.data)
  setResponseStatus(event, 204)
  return null
})
