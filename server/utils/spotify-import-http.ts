import type { H3Event } from 'h3'
import { SpotifyImportError } from './spotify-import'

/** Maps job errors to HTTP errors with their Spanish message. */
export async function spotifyImportResponse<T>(run: () => T | Promise<T>): Promise<T> {
  try { return await run() }
  catch (error) {
    if (error instanceof SpotifyImportError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }
}

export const spotifyImportId = (event: H3Event) => getRouterParam(event, 'id') || ''
