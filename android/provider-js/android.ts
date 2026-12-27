import './index'
import { canUseDirectAudio, resolveYouTubeAudio, youtubeSession } from '../../server/utils/youtube-music'
import { resolveYouTubeVideo } from '../../server/utils/youtube-video'
import { MusicProviderError } from '../../server/utils/music-errors'

// One explicit selection only. Propagate an access denial to both consumers
// instead of requesting the same restricted recording again.
let denied: { id: string, error: MusicProviderError, until: number } | undefined
const provider = globalThis.openfy
for (const method of ['resolve', 'resolveVideo'] as const) {
  const resolve = provider[method]
  provider[method] = (params: { id: string }) => {
    if (denied?.id === params.id && denied.until > Date.now()) throw denied.error
    return resolve(params)
  }
}

Object.assign(provider, {
  async prepareVideo({ id, quality, fallback }: { id?: string, quality?: number, fallback?: boolean }) {
    if (!id) {
      await youtubeSession()
    } else {
      if (denied?.id === id && denied.until > Date.now()) throw denied.error
      // QuickJS serializes native calls. Both lookups must use the same SDK client
      // in this evaluation to share one player response, even on a cold session.
      const direct = canUseDirectAudio()
      // Only opt-in Wi-Fi clients need a second descriptor. No media is fetched here.
      const [audio, video, low] = await Promise.allSettled([
        resolveYouTubeAudio(id),
        resolveYouTubeVideo(id, quality === 360 ? 360 : 1080, false, direct),
        fallback && quality === 1080 && direct ? resolveYouTubeVideo(id, 360, false, true) : undefined,
      ])
      if (audio.status === 'rejected' && audio.reason instanceof MusicProviderError &&
          audio.reason.code === 'UNAVAILABLE') {
        denied = { id, error: audio.reason, until: Date.now() + 30_000 }
        throw audio.reason
      }
      if (video.status === 'fulfilled' && low.status === 'fulfilled' && low.value && low.value.height < video.value.height) {
        return { ok: true, fallback: true }
      }
    }
    return { ok: true }
  },
})
