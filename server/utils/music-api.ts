import type { H3Event } from 'h3'
import { tServer } from './locale'
import { MusicProviderError } from './music-errors'

export function musicCursor(event: H3Event) {
  const { cursor } = getQuery(event)
  if (cursor !== undefined && (typeof cursor !== 'string' || !cursor || cursor.length > 64)) {
    throw createError({ statusCode: 400, message: tServer(event, 'errors.invalidCursor') })
  }
  return cursor as string | undefined
}
export async function musicResponse<T>(load: () => Promise<T>, event?: H3Event): Promise<T> {
  try { return await load() }
  catch (error) {
    const fallbackMessage = event ? tServer(event, 'errors.youtubeUnavailable') : 'No se pudo consultar YouTube Music. Vuelve a intentarlo.'
    const failure = error instanceof MusicProviderError ? error : new MusicProviderError('PROVIDER_UNAVAILABLE', fallbackMessage)
    throw createError({ statusCode: failure.statusCode, message: failure.message, data: { code: failure.code } })
  }
}
