import { spotifyImportSummary } from '../../utils/spotify-import'
import { conversionPaused } from '../../utils/workers'

export default defineEventHandler(() => spotifyImportSummary(conversionPaused()))
