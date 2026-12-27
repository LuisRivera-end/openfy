import { getYouTubeMusicSuggestions } from '../../utils/youtube-music'

export default defineEventHandler(async (event) => {
  const { q: value } = getQuery(event)
  const query = typeof value === 'string' ? value.trim() : ''
  if (query.length < 2 || query.length > 200) {
    throw createError({ statusCode: 400, message: 'Escribe entre 2 y 200 caracteres para buscar.' })
  }
  try {
    return { suggestions: await getYouTubeMusicSuggestions(query) }
  } catch {
    return { suggestions: [] as string[] }
  }
})
