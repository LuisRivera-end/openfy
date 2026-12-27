import { createPairing, SyncError } from '../../utils/device-sync'
import { getRequestLocale } from '../../utils/locale'
import { requireLoopback } from '../../utils/loopback'

export default defineEventHandler(event => {
  requireLoopback(event)
  try {
    return createPairing(Date.now(), getRequestLocale(event))
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }
})
