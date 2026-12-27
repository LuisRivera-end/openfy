import { cancelSpotifyImport } from '../../utils/spotify-import'
import { spotifyImportId, spotifyImportResponse } from '../../utils/spotify-import-http'

export default defineEventHandler(event => spotifyImportResponse(() => cancelSpotifyImport(spotifyImportId(event))))
