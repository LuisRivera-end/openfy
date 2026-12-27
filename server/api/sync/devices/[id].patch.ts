import { z } from 'zod'
import { SyncError, updateSyncDevice } from '../../../utils/device-sync'
import { getRequestLocale } from '../../../utils/locale'
import { requireLoopback } from '../../../utils/loopback'

const idSchema = z.string().uuid()
const bodySchema = z.object({
  syncLibrary: z.boolean().optional(),
  syncTelemetry: z.boolean().optional(),
}).strict()

export default defineEventHandler(async event => {
  requireLoopback(event)
  const idResult = idSchema.safeParse(getRouterParam(event, 'id'))
  if (!idResult.success) throw createError({ statusCode: 400, message: 'Identificador de dispositivo no válido.' })
  const body = await readValidatedBody(event, bodySchema.parse)
  try {
    return updateSyncDevice(idResult.data, body, Date.now(), getRequestLocale(event))
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }
})
