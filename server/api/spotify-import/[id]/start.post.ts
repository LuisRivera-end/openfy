import { startSpotifyImport } from '../../../utils/spotify-import'
import { spotifyImportId, spotifyImportResponse } from '../../../utils/spotify-import-http'
import { conversionPaused, wakeWorkers } from '../../../utils/workers'

export default defineEventHandler(event => spotifyImportResponse(() => {
  const job = startSpotifyImport(spotifyImportId(event), conversionPaused())
  wakeWorkers()
  return job
}))
