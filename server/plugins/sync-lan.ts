import { startStandaloneSyncLan, stopStandaloneSyncLan } from '../utils/sync-lan'

export default defineNitroPlugin(async (nitro) => {
  if (import.meta.prerender) return
  if (process.env.OPENFY_DESKTOP_PIPE) return
  const mode = process.env.OPENFY_SYNC_LAN
  if (mode === 'off' || mode === 'desktop') return
  if ((import.meta.dev || process.env.NODE_ENV !== 'production') && mode !== 'on') return

  try {
    await startStandaloneSyncLan()
  } catch (error) {
    console.error('[sync-lan] Standalone LAN listener failed to start:', error instanceof Error ? error.message : error)
  }

  nitro.hooks.hook('close', async () => {
    await stopStandaloneSyncLan()
  })
})
