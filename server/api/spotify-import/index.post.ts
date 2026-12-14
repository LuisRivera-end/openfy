import { SPOTIFY_IMPORT_LIMITS } from '../../../shared/types/spotify-import'
import { readSpotifyExport, SpotifyExportException } from '../../utils/spotify-export'
import { createSpotifyImport } from '../../utils/spotify-import'
import { spotifyImportResponse } from '../../utils/spotify-import-http'

const TOO_LARGE = 'El archivo de Spotify es demasiado grande: el límite es 50 MB por archivo y 200 MB en total.'
const UNSUPPORTED = 'No se reconoce el archivo. Sube el .zip de «Descarga tus datos» de Spotify, o su YourLibrary.json o Playlist.json.'

/** Uploads the export (raw body) and returns a preview. The export is parsed in memory and never logged. */
export default defineEventHandler(async (event) => {
  const tooLarge = () => createError({ statusCode: 413, message: TOO_LARGE, data: { code: 'TOO_LARGE' } })
  const declared = Number(getHeader(event, 'content-length'))
  if (declared > SPOTIFY_IMPORT_LIMITS.archiveBytes) throw tooLarge()
  // With a declared length the body goes straight into one buffer, without a second full copy.
  const sized = Number.isSafeInteger(declared) && declared > 0
  let body = sized ? Buffer.allocUnsafe(declared) : undefined
  const chunks: Buffer[] = []
  let bytes = 0
  for await (const value of event.node.req) {
    const chunk = value as Buffer
    if (bytes + chunk.length > SPOTIFY_IMPORT_LIMITS.archiveBytes) throw tooLarge()
    if (body) {
      if (bytes + chunk.length > body.length) throw createError({ statusCode: 400, message: 'El archivo no coincide con el tamaño indicado.' })
      chunk.copy(body, bytes)
    } else chunks.push(chunk)
    bytes += chunk.length
  }
  if (!bytes) throw createError({ statusCode: 400, message: 'El archivo está vacío.' })
  body = body ? body.subarray(0, bytes) : Buffer.concat(chunks, bytes)
  let library
  try { library = await readSpotifyExport(body) }
  catch (error) {
    if (error instanceof SpotifyExportException) {
      if (error.reason === 'TOO_LARGE') throw tooLarge()
      throw createError({ statusCode: 415, message: UNSUPPORTED, data: { code: 'UNSUPPORTED' } })
    }
    throw createError({ statusCode: 400, message: 'No se pudo leer el archivo. Comprueba que el .zip no esté dañado.' })
  }
  return spotifyImportResponse(() => createSpotifyImport(library))
})
