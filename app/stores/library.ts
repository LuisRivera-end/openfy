import { defineStore } from 'pinia'
import { readLocal, writeLocal } from '../lib/local'
import type { Album, Artist, ImportJob, Library, Playlist, SavedAlbum, SavedYouTubeSong, YouTubeAlbumDetail, YouTubeSong } from '../../shared/types/music'
import { collectionMap as buildCollectionMap } from '../../shared/utils/collections'
import { newestAlbumsFirst } from '../../shared/utils/saved-albums'
import { deadlineSignal, REACHABILITY_TIMEOUT, REQUEST_TIMEOUT } from '../../shared/utils/startup'

export const useLibraryStore = defineStore('library', () => {
  const { t, tp } = useI18n()
  const tracks = ref<Library['tracks']>([])
  const playlists = ref<Playlist[]>([])
  const youtubeSongs = ref<SavedYouTubeSong[]>([])
  const savedAlbums = ref<SavedAlbum[]>([])
  const savedAlbumMap = computed(() => new Map(savedAlbums.value.map(album => [album.id, album])))
  const youtubeSongMap = computed(() => new Map(youtubeSongs.value.map(saved => [saved.song.videoId, saved])))
  const collectionMap = computed(() => buildCollectionMap(tracks.value, youtubeSongs.value))
  function cache() { return writeLocal('library', { tracks: tracks.value, playlists: playlists.value, youtubeSongs: youtubeSongs.value, savedAlbums: savedAlbums.value }) }
  const jobs = ref<ImportJob[]>([])
  const connected = ref(false)
  const loading = ref(true)
  const importing = ref(false)
  const importLabel = ref('')
  /** Files sent from here whose processing on the PC has not finished. */
  const sentImports = new Set<string>()
  let lastImport = ''
  const conversionPaused = ref(false)
  function pinArtwork() {
    const ids = new Set(playlists.value.flatMap(list => list.trackIds))
    const sources = [...tracks.value.map(track => track.artwork), ...youtubeSongs.value.filter(saved => saved.favorite || saved.localAudio || ids.has('youtube:' + saved.song.videoId)).map(saved => saved.localAudio ? saved.localAudio.artwork : saved.song.artwork), ...savedAlbums.value.map(album => album.artwork)].filter(Boolean)
    navigator.serviceWorker?.controller?.postMessage({ type: 'ARTWORK_PINS', sources })
  }
  watch([tracks, playlists, youtubeSongs, savedAlbums], pinArtwork, { deep: true })
  if (import.meta.client) navigator.serviceWorker?.addEventListener('controllerchange', pinArtwork)
  const trackMap = computed(() => new Map(tracks.value.map(track => [track.id, track])))
  const albums = computed<Album[]>(() => {
    const groups = new Map<string, Album>()
    for (const item of collectionMap.value.values()) {
      const track = trackMap.value.get(item.id)
      const key = track?.albumId || `youtube:${item.albumId || item.artist + '\u001f' + item.album}`
      if (!groups.has(key)) groups.set(key, {
        id: key, title: item.album, artist: track?.albumArtist || item.artist,
        artwork: item.artwork, palette: item.palette, trackIds: [],
      })
      groups.get(key)!.trackIds.push(item.id)
    }
    for (const album of groups.values()) album.trackIds.sort((a, b) => {
      const left = trackMap.value.get(a), right = trackMap.value.get(b)
      return (left?.disc || 0) - (right?.disc || 0) || (left?.trackNumber || 0) - (right?.trackNumber || 0) || 0
    })
    return [...groups.values()]
  })
  const artists = computed<Artist[]>(() => {
    const groups = new Map<string, Artist>()
    for (const item of collectionMap.value.values()) {
      if (!groups.has(item.artist)) groups.set(item.artist, { name: item.artist, trackIds: [], artwork: item.artwork })
      groups.get(item.artist)!.trackIds.push(item.id)
    }
    return [...groups.values()].sort((a, b) => a.name.localeCompare(b.name))
  })

  let refreshing: Promise<void> | undefined
  /** One request set at a time: polling, foregrounding and the retry button share it. */
  function refreshWithSignal(signal?: AbortSignal, timeout = REQUEST_TIMEOUT) {
    if (refreshing && !signal) return refreshing
    const task = request(signal, timeout)
    if (!signal) refreshing = task.finally(() => { refreshing = undefined })
    return task
  }
  async function request(signal: AbortSignal | undefined, timeout: number) {
    // ofetch ignores `timeout` when a signal is passed; the deadline travels in the signal instead.
    const deadline = deadlineSignal(timeout, signal)
    const options = { retry: 0 as const, signal: deadline.signal, cache: 'no-store' as const }
    try {
      const [snapshot, importJobs, status] = await Promise.all([
        $fetch<Library>('/api/library', options),
        $fetch<ImportJob[]>('/api/imports', options),
        $fetch<{ conversionPaused: boolean }>('/api/status', options),
      ])
      signal?.throwIfAborted()
      tracks.value = snapshot.tracks
      youtubeSongs.value = snapshot.youtubeSongs ?? []
      playlists.value = snapshot.playlists
      savedAlbums.value = snapshot.savedAlbums ?? []
      jobs.value = importJobs
      announceImports()
      connected.value = true
      conversionPaused.value = status.conversionPaused
      await writeLocal('library', snapshot).catch(failure => useAlertsStore().fail(failure, 'storage'))
      void useDownloadsStore().reconcile()
    } catch (failure) { if (signal?.aborted) throw failure; connected.value = false }
    finally { deadline.dispose(); loading.value = false }
  }

  async function refresh() { await refreshWithSignal() }
  async function reachable(signal?: AbortSignal) {
    const deadline = deadlineSignal(REACHABILITY_TIMEOUT, signal)
    try { await $fetch('/api/status', { retry: 0, signal: deadline.signal, cache: 'no-store' }); return true }
    catch (failure) { if (signal?.aborted) throw failure; return false }
    finally { deadline.dispose() }
  }
  async function initialize(signal?: AbortSignal) {
    const saved = await readLocal<Library>('library').catch(() => undefined)
    signal?.throwIfAborted()
    if (saved) { tracks.value = saved.tracks; playlists.value = saved.playlists; youtubeSongs.value = saved.youtubeSongs ?? []; savedAlbums.value = saved.savedAlbums ?? [] }
    // With music saved on this device, an unreachable PC must not hold the opening: a short probe
    // decides, and the full synchronization only runs once the PC has answered.
    if (saved && !await reachable(signal)) { connected.value = false; loading.value = false; return }
    await refreshWithSignal(signal)
  }

  /** One alert per batch, once the PC has processed every file. */
  function announceImports() {
    if (importing.value || !sentImports.size) return
    const sent = jobs.value.filter(job => sentImports.has(job.id))
    // The PC lists the latest 100 and processes them in order.
    if (!sent.some(job => job.id === lastImport) || sent.some(job => job.state === 'processing')) return
    const failed = sent.filter(job => job.state === 'failed')
    const imported = sentImports.size - failed.length
    sentImports.clear()
    if (failed.length) useAlertsStore().fail({ statusCode: 415 }, 'import', undefined, tp('alerts.importFailed', failed.length, { name: failed[0]!.filename }))
    else if (imported) useAlertsStore().notify('success', tp('alerts.success.imported', imported))
  }

  async function importFiles(files: FileList | File[]) {
    if (!connected.value || importing.value) return
    importing.value = true
    const alerts = useAlertsStore(), failed: File[] = []
    let failure: unknown
    alerts.dismiss()
    const supported = [...files].filter(file => /\.(mp3|aac|m4a|flac)$/i.test(file.name))
    if (!supported.length) alerts.notify('warning', t('alerts.importUnsupported'))
    for (let i = 0; i < supported.length; i++) {
      const file = supported[i]!
      importLabel.value = `${i + 1} de ${supported.length} · ${file.name}`
      try {
        if (file.size > 1024 ** 3) throw { statusCode: 413 }
        const job = await $fetch<ImportJob>('/api/imports', { method: 'POST', query: { filename: file.name }, body: file,
          headers: { 'Content-Type': 'application/octet-stream' }, retry: 0, timeout: 0 })
        sentImports.add(job.id); lastImport = job.id
      } catch (reason) { failed.push(file); failure = reason }
    }
    importing.value = false
    importLabel.value = ''
    if (failed.length) alerts.fail(failure, 'import', () => importFiles(failed), tp('alerts.importFailed', failed.length, { name: failed[0]!.name }))
    await refresh()
  }

  async function favorite(id: string) {
    const track = collectionMap.value.get(id)
    if (!track || !connected.value) return
    try {
      const favorite = !track.favorite
      await $fetch(`/api/tracks/${encodeURIComponent(id)}/favorite`, { method: 'PUT', body: { favorite }, retry: 0 })
      if (track.entry.source === 'local') trackMap.value.get(id)!.favorite = favorite
      else youtubeSongMap.value.get(track.entry.song.videoId)!.favorite = favorite
      await cache()
    } catch (failure) { useAlertsStore().fail(failure, 'favorite', () => favorite(id)) }
  }

  async function saveYouTube(song: YouTubeSong, favorite?: boolean) {
    const saved = await $fetch<SavedYouTubeSong>('/api/music/saved', { method: 'PUT', body: { song, favorite }, retry: 0 })
    saved.localAudio ??= youtubeSongMap.value.get(song.videoId)?.localAudio
    const index = youtubeSongs.value.findIndex(item => item.song.videoId === song.videoId)
    if (index < 0) youtubeSongs.value.unshift(saved)
    else youtubeSongs.value[index] = saved
    await cache()
    return saved
  }

  /** Keeps the whole album in the library; it neither downloads audio nor adds loose songs. */
  async function toggleSavedAlbum(album: YouTubeAlbumDetail) {
    if (!connected.value) return
    const path = `/api/music/saved-albums/${encodeURIComponent(album.id)}`
    try {
      if (savedAlbumMap.value.has(album.id)) {
        await $fetch(path, { method: 'DELETE', retry: 0 })
        savedAlbums.value = savedAlbums.value.filter(item => item.id !== album.id)
      } else {
        const { title, artists, artwork, year, songs } = album
        const saved = await $fetch<SavedAlbum>(path, { method: 'PUT', body: { title, artists, artwork, year, songs }, retry: 0 })
        savedAlbums.value = [saved, ...savedAlbums.value.filter(item => item.id !== saved.id)].sort(newestAlbumsFirst)
      }
      await cache()
    } catch (failure) { useAlertsStore().fail(failure, 'saveAlbum', () => toggleSavedAlbum(album)) }
  }

  async function favoriteYouTube(song: YouTubeSong) {
    if (!connected.value) return
    try { await saveYouTube(song, !youtubeSongMap.value.get(song.videoId)?.favorite) }
    catch (failure) { useAlertsStore().fail(failure, 'favorite', () => favoriteYouTube(song)) }
  }

  async function addYouTubeToPlaylist(playlist: Playlist, song: YouTubeSong) {
    if (!connected.value) return
    try {
      await saveYouTube(song)
      const id = `youtube:${song.videoId}`
      const current = playlists.value.find(item => item.id === playlist.id) ?? playlist
      if (!current.trackIds.includes(id)) await addToPlaylist(current, id)
    } catch (failure) { useAlertsStore().fail(failure, 'addToPlaylist', () => addYouTubeToPlaylist(playlist, song)) }
  }

  async function addToPlaylist(playlist: Playlist, id: string) {
    if (await updatePlaylist(playlist, { trackIds: [...playlist.trackIds, id] }, 'addToPlaylist')) useAlertsStore().notify('success', t('player.addedToPlaylist', { name: playlist.name }))
  }

  async function createPlaylist(name: string) {
    if (!connected.value) return
    try {
      const playlist = await $fetch<Playlist>('/api/playlists', { method: 'POST', body: { name } })
      playlists.value.unshift(playlist)
      await cache()
      return playlist
    } catch (failure) { useAlertsStore().fail(failure, 'createPlaylist', () => createPlaylist(name)) }
  }

  async function updatePlaylist(playlist: Playlist, changes: Partial<Pick<Playlist, 'name' | 'trackIds'>>, operation: 'updatePlaylist' | 'addToPlaylist' = 'updatePlaylist') {
    if (!connected.value) return
    try {
      const updated = await $fetch<Playlist>(`/api/playlists/${playlist.id}`, { method: 'PUT', body: { ...playlist, ...changes } })
      Object.assign(playlist, updated)
      if (import.meta.client) window.dispatchEvent(new CustomEvent('openfy-playlist-edited', { detail: playlist.id }))
      await cache()
      void useDownloadsStore().reconcile()
      return true
    } catch (failure) { useAlertsStore().fail(failure, operation); await refresh() }
  }

  async function deletePlaylist(id: string) {
    if (!connected.value) return
    try {
      await $fetch(`/api/playlists/${id}`, { method: 'DELETE' })
      await refresh()
      if (import.meta.client) window.dispatchEvent(new CustomEvent('openfy-playlist-edited', { detail: id }))
    }
    catch (failure) { useAlertsStore().fail(failure, 'deletePlaylist', () => deletePlaylist(id)) }
  }

  async function deleteTrack(id: string) {
    if (!connected.value || !trackMap.value.has(id)) return false
    try {
      await $fetch(`/api/tracks/${encodeURIComponent(id)}`, { method: 'DELETE', retry: 0 })
      usePlayerStore().removeTrackById(id)
      await useDownloadsStore().remove(id).catch(() => {})
      tracks.value = tracks.value.filter(track => track.id !== id)
      playlists.value = playlists.value.map(list => list.trackIds.includes(id)
        ? { ...list, trackIds: list.trackIds.filter(trackId => trackId !== id) }
        : list)
      await cache()
      await refresh()
      return true
    } catch (failure) {
      useAlertsStore().fail(failure, 'deleteSong', () => deleteTrack(id))
      return false
    }
  }

  return { tracks, trackMap, youtubeSongs, youtubeSongMap, savedAlbums, savedAlbumMap, toggleSavedAlbum, collectionMap, playlists, albums, artists, jobs, connected, loading, importing, importLabel,
    conversionPaused, initialize, refresh, importFiles, favorite, favoriteYouTube, addToPlaylist, addYouTubeToPlaylist, createPlaylist, updatePlaylist, deletePlaylist, deleteTrack }
})
