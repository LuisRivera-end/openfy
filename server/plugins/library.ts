import { startWorkers, stopWorkers } from '../utils/workers'
import { closeDatabase } from '../database'
import { repairDoubledLengths } from '../utils/device-sync'
import { startDesktopBridge } from '../utils/desktop-bridge'
import { notifyDesktop } from '../utils/desktop-events'
import { isMaintenance, acknowledgeClose } from '../utils/update-maintenance'
import { reconcileOfflineCollections } from '../utils/audio-downloads'
import { DownloadedLyricsBackfill, registerLyricsBackfill } from '../utils/downloaded-lyrics'

export default defineNitroPlugin((nitro) => {
  // Prerendering builds the shell only, without touching the user's library.
  if (import.meta.prerender) return
  if (!isMaintenance()) {
    // A failed repair only leaves a wrong number in a list: it must not stop the server.
    try { repairDoubledLengths() } catch { console.warn('[library] No se pudieron corregir duraciones guardadas.') }
    startWorkers()
  }
  const lyricsBackfill = new DownloadedLyricsBackfill()
  registerLyricsBackfill(lyricsBackfill)
  if (!isMaintenance() && process.env.OPENFY_LYRICS_BACKFILL !== 'off') lyricsBackfill.start()
  const closeBridge = startDesktopBridge()
  nitro.hooks.hook('afterResponse', event => {
    if (['PUT', 'DELETE'].includes(event.method) && /^\/api\/playlists\//.test(event.path)) reconcileOfflineCollections()
    if (['POST', 'PUT', 'DELETE'].includes(event.method) && /^\/api\/(?:imports|playlists|tracks|conversions|music\/saved(?:-albums)?)(?:\/|$)/.test(event.path)) notifyDesktop('libraryChanged')
  })
  nitro.hooks.hook('close', async () => { registerLyricsBackfill(null); await Promise.all([stopWorkers(), lyricsBackfill.stop()]); closeDatabase(); await acknowledgeClose(); closeBridge() })
})
