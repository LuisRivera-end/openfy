import { SPOTIFY_IMPORT_LIMITS } from '../../../shared/types/spotify-import'
import { readSpotifyExport, SpotifyExportException } from '../../utils/spotify-export'
import { createSpotifyImport } from '../../utils/spotify-import'
import { spotifyImportResponse } from '../../utils/spotify-import-http'

const TOO_LARGE = 'El archivo de Spotify es demasiado grande: el límite es 50 MB por archivo y 200 MB en total.'
const UNSUPPORTED = 'No se reconoce el archivo. Sube el .zip de «Descarga tus datos» de Spotify, o su YourLibrary.json o Playlist.json.'

/** Uploads the export (raw body) and returns a preview. The export is parsed in memory and never logged. */
export default defineEventHandler(async (event) => {
  const tooLarge = () => createError({ statusCode: 413, message: TOO_LARGE, data: { code: 'TOO_LARGE' } })
  if (Number(getHeader(event, 'content-length')) > SPOTIFY_IMPORT_LIMITS.archiveBytes) throw tooLarge()
  const chunks: Buffer[] = []
  let bytes = 0
  try {
    for await (const chunk of event.node.req) {
      bytes += (chunk as Buffer).length
      if (bytes > SPOTIFY_IMPORT_LIMITS.archiveBytes) throw tooLarge()
      chunks.push(chunk as Buffer)
    }
  } catch (error) {
    if (bytes > SPOTIFY_IMPORT_LIMITS.archiveBytes) throw tooLarge()
    throw error
  }
  if (!bytes) throw createError({ statusCode: 400, message: 'El archivo está vacío.' })
  let library
  try { library = readSpotifyExport(Buffer.concat(chunks)) }
  catch (error) {
    if (error instanceof SpotifyExportException) {
      if (error.reason === 'TOO_LARGE') throw tooLarge()
      throw createError({ statusCode: 415, message: UNSUPPORTED, data: { code: 'UNSUPPORTED' } })
    }
    throw createError({ statusCode: 400, message: 'No se pudo leer el archivo. Comprueba que el .zip no esté dañado.' })
  }
  return spotifyImportResponse(() => createSpotifyImport(library))
})
