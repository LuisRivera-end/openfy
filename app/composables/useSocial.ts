import { assetUrl } from '../../shared/utils/media'
import { youtubeStreamUrl } from '../../shared/utils/playback'
import { playProfileClip } from '../lib/profile-clip'
import type { YouTubeSong } from '../../shared/types/music'
import type { SocialController } from '../../social/client/controller'
import { catalog } from '../../social/shared/catalog'
import { saveFile } from '../../social/client/host'

const social = shallowRef<SocialController>()
let creating: Promise<SocialController> | undefined
export function useSocial() {
  const config = useRuntimeConfig()
  const library = useLibraryStore()
  const player = usePlayerStore()
  const startup = useStartupStore()
  const origin = String(config.public.socialOrigin || '')
  async function create() {
    const { SocialController } = await import('../../social/client/controller')
    const instance = new SocialController({
      platform: 'Web',
      async export() {
        if (library.loading || !startup.coreReady) throw new Error('La biblioteca aún está cargando.')
        return catalog({ playlists: library.playlists, savedAlbums: library.savedAlbums,
          favorites: library.youtubeSongs.filter(x => x.favorite).map(x => 'youtube:' + x.song.videoId),
          songs: library.youtubeSongs.map(x => x.song) })
      },
      async save(value) {
        await $fetch('/api/library-backup', { method: 'POST', body: catalog(value), retry: 0 })
        await library.refresh()
      },
      searchSongs: (q, cursor) => $fetch<{ songs: YouTubeSong[], nextCursor?: string }>('/api/music/search', {
        query: { q, cursor }, timeout: 20000, retry: 0,
      }),
      preview(song, start, done, progress) {
        const saved = library.youtubeSongMap.get(song.videoId)?.localAudio?.asset.id
        const source = saved ? assetUrl(saved) : youtubeStreamUrl(song.videoId)
        return playProfileClip(player, source, start, done, progress)
      },
      play: (songs, index) => player.playYouTube(songs, index),
      external(url) { window.open(url, '_blank', 'noopener,noreferrer') },
      status() {},
      async exportFile(value) { saveFile(value) },
    }, origin)
    social.value = instance
    await instance.init()
    return instance
  }
  function ensure() { return creating ??= create() }
  function observe() {
    const enabled = () => !!(origin || localStorage.getItem('openfy-social-origin'))
    let manual = false
    function playback() {
      const item = player.queue[player.index]
      social.value?.updatePlayback({ song: item?.source === 'youtube' ? item.song : null, playing: player.playing,
        manual, position: player.position, event: item?.queueId })
      manual = false
    }
    function control() {
      if (!social.value?.state.me) return
      manual = true
      queueMicrotask(playback)
    }
    function playlistEdited(e: Event) {
      if (e instanceof CustomEvent && typeof e.detail === 'string') social.value?.libraryChanged(e.detail)
    }
    function foreground() {
      social.value?.visibility(!document.hidden)
    }
    watch(() => startup.coreReady && !library.loading, ready => {
      if (ready && enabled()) void ensure().then(playback)
    }, { immediate: true })
    watch(() => player.manualControl, control)
    watch([() => player.queue[player.index], () => player.playing, () => player.index], playback)
    watch(() => [library.playlists, library.savedAlbums, library.youtubeSongs], () => {
      if (startup.coreReady && library.connected && !library.loading) social.value?.libraryChanged()
    })
    onMounted(() => {
      window.addEventListener('openfy-playlist-edited', playlistEdited)
      document.addEventListener('visibilitychange', foreground)
      window.addEventListener('online', foreground)
    })
    onBeforeUnmount(() => {
      window.removeEventListener('openfy-playlist-edited', playlistEdited)
      document.removeEventListener('visibilitychange', foreground)
      window.removeEventListener('online', foreground)
      social.value?.destroy()
      social.value = undefined
      creating = undefined
    })
  }
  return { social, ensure, observe }
}
