import type { MusicVideoResult } from '../../shared/types/music'
import { videoQuality } from '../../shared/utils/music-video'

/**
 * Music video for the current YouTube song. Matching costs provider requests, so it
 * is resolved only while `enabled` (the expanded player is open) or video mode is on.
 * A cellular link asks first and gets 360p, data saver keeps the song; everything else gets up to 1080p.
 */
export function useMusicVideo(enabled: Ref<boolean>) {
  const player = usePlayerStore()
  const library = useLibraryStore()
  const { online } = useMusicConnection()
  const entry = computed(() => player.queue[player.index])

  watch([() => entry.value?.source === 'youtube' ? entry.value.song.videoId : null, enabled, () => player.videoMode, () => library.connected, online],
    ([videoId, on, mode, connected, isOnline]) => {
      if (!videoId || (!on && !mode) || !connected || !isOnline || entry.value?.source !== 'youtube') return
      void player.resolveVideo(entry.value.song)
    }, { immediate: true })

  const reachable = computed(() => library.connected && online.value)
  /** The «Canción | Vídeo» switch: offered when the song has a music video, and always while video mode is on so it can be left. */
  const available = computed(() => entry.value?.source === 'youtube' && (player.videoMode || (reachable.value && player.videoAccess !== 'blocked' && !!player.currentVideoMatch)))
  /** The clip shown now; null shows the cover (song mode, no match, offline or a failed video: the store drops failed clips). */
  const shown = computed<MusicVideoResult | null>(() => {
    const video = player.loadedVideo
    return player.videoMode && reachable.value && video?.videoId ? video : null
  })
  const src = computed(() => shown.value?.videoId ? `/api/music/youtube/${encodeURIComponent(shown.value.videoId)}/video?q=${videoQuality(player.videoNetwork)}` : null)
  const failed = ref(false)
  // Reset the notice for the next song, not when the failed clip itself stops being shown.
  watch(() => entry.value?.queueId ?? (entry.value?.source === 'youtube' ? entry.value.song.videoId : null), () => { failed.value = false })
  function markFailed() {
    const id = shown.value?.videoId
    if (!id) return
    // Stays true until the queue entry changes, even though `shown` is null once the store drops the clip.
    failed.value = true
    player.markVideoFailed(id)
  }
  /** Video mode is waiting for this song's match: the video player shows its poster instead of the song layout. */
  const pending = computed(() => player.videoMode && reachable.value && player.videoAccess === 'stream' && entry.value?.source === 'youtube' && player.videoResolving.has(entry.value.song.videoId))
  /** Video mode waits for the user's consent, or the data saver keeps the clip off. */
  const restricted = computed(() => player.videoMode && reachable.value && entry.value?.source === 'youtube' && player.videoAccess !== 'stream' ? player.videoAccess : null)
  return { available, restricted, shown, src, failed, markFailed, pending, reachable }
}
