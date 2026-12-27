import { listSyncDevices } from '../../utils/device-sync'
import { requireLoopback } from '../../utils/loopback'

export default defineEventHandler(event => {
  requireLoopback(event)
  return listSyncDevices()
})
