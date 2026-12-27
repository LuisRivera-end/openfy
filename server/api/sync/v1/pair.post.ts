import { z } from 'zod'
import { pairDevice, SyncError } from '../../../utils/device-sync'
import { getRequestLocale } from '../../../utils/locale'

const bodySchema = z.object({
  code: z.string().max(40),
  deviceId: z.string().uuid(),
  name: z.string().trim().min(1).max(100),
})

export default defineEventHandler(async event => {
  const body = await readValidatedBody(event, bodySchema.parse)
  try {
    return pairDevice(body.code, body.deviceId, body.name, Date.now(), getRequestLocale(event))
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }
})
