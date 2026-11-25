import { wakeLyricsBackfill } from '../../utils/downloaded-lyrics'

export default defineEventHandler(() => {
  wakeLyricsBackfill()
  return { ok: true }
})
