import { setHeader } from 'h3'
import { buildWebManifest } from '../../shared/utils/branding'

export default defineEventHandler((event) => {
  setHeader(event, 'Content-Type', 'application/manifest+json; charset=utf-8')
  setHeader(event, 'Cache-Control', 'no-cache')
  return buildWebManifest()
})
