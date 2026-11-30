import { getCookie, setHeader } from 'h3'
import { buildWebManifest } from '../../shared/utils/branding'

export default defineEventHandler((event) => {
  const cookieLogo = getCookie(event, 'openfy-logo')
  setHeader(event, 'Content-Type', 'application/manifest+json; charset=utf-8')
  setHeader(event, 'Cache-Control', 'no-cache')
  setHeader(event, 'Vary', 'Cookie')
  return buildWebManifest(cookieLogo)
})
