import { spotifyReviewItems } from '../../../utils/spotify-import'
import { spotifyImportId, spotifyImportResponse } from '../../../utils/spotify-import-http'

export default defineEventHandler(event => spotifyImportResponse(() => spotifyReviewItems(spotifyImportId(event))))
