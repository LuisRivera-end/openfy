import { recapSummary, withArtistPhotos } from '../../utils/recap'
import { isRecapPeriodId } from '../../../shared/utils/recap'
export default defineEventHandler(async event => {
  const period = getRouterParam(event, 'period') || ''
  if (!isRecapPeriodId(period)) throw createError({ statusCode: 400, message: 'Período de resumen no válido.' })
  const summary = recapSummary(period)
  if (!summary) throw createError({ statusCode: 404, message: 'Aún no hay resumen para este período.' })
  return await withArtistPhotos(summary)
})
