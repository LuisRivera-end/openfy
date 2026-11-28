<script setup lang="ts">
const sessionFile = ref<HTMLInputElement>()
async function selectSession(event: Event) {
  const input = event.target as HTMLInputElement
  if (input.files?.[0]) await player.importSession(input.files[0])
  input.value = ''
}
const updates = useUpdatesStore()
const releaseNotes = useReleaseNotesStore()
const release = useRuntimeConfig().public.release
/** A precise pointer stands for a keyboard; phones and tablets do not get the shortcut list. */
const finePointer = useMediaQuery('(hover: hover) and (pointer: fine)')
import { formatBytes, formatTime } from '../../shared/utils/media'
import type { Track, LibraryItem } from '../../shared/types/music'
import type { LibrarySort, ListeningContext } from '../../shared/types/telemetry'
import { filterLibrary } from '../../shared/utils/library-filters'
import { playbackKey } from '../../shared/utils/playback'
import { countLabel, songCount } from '../../shared/utils/text'
import { useAlbumPresentation, type AlbumPresentationIdentity } from '../composables/useAlbumPresentation'
const library = useLibraryStore()
const player = usePlayerStore()
const downloads = useDownloadsStore()
const route = useRoute()
const segments = computed(() => Array.isArray(route.params.view) ? route.params.view : [route.params.view || ''])
const section = computed(() => segments.value[0] || 'home')
const itemId = computed(() => segments.value[1] || '')
const filters = useLibraryFilters(() => route.path)
const telemetry = useTelemetryStore()
const query = computed({ get: () => filters.value.query, set: value => { filters.value.query = value } })
const tab = ref('songs')
const downloadedOnly = computed({ get: () => filters.value.downloaded, set: value => { filters.value.downloaded = value } })
const playlistEditor = ref(false)
const playlistTitle = ref('')
const removePlaylist = ref(false)
const playlistMenu = ref(false)
const playlistCover = (ids: string[]) => ids.map(id => library.collectionMap.get(id)?.artwork).find(Boolean)
const favoriteCount = computed(() => [...library.collectionMap.values()].filter(item => item.favorite).length)
const importOpen = useState('importOpen', () => false)
const playlistOpen = useState('playlistOpen', () => false)
const { t, tp, preference: localePreference, options: localeOptions, setLocale } = useI18n()
const appearance = useAppearanceStore()
const motion = computed({ get: () => appearance.effects, set: value => appearance.effects = value })
const copying = ref(false)
let copyTimer: ReturnType<typeof setTimeout> | undefined
onBeforeUnmount(() => clearTimeout(copyTimer))
const selectedAlbum = computed(() => library.albums.find(album => album.id === itemId.value))
const selectedArtist = computed(() => library.artists.find(artist => artist.name === itemId.value))
const libraryArtist = computed(() => section.value === 'artist' ? selectedArtist.value : undefined)
const libraryArtistTheme = useArtistTheme(() => libraryArtist.value?.artwork, () => libraryArtist.value ? 'local:artist:' + libraryArtist.value.name : undefined)
useArtistShellTheme(() => libraryArtist.value ? libraryArtistTheme.value : undefined)
const selectedPlaylist = computed(() => library.playlists.find(playlist => playlist.id === itemId.value))
const normalize = (text: string) => text.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLocaleLowerCase()
const filteredTracks = computed(() => {
  return collectionItems.value.map(item => library.trackMap.get(item.id)).filter((track): track is Track => !!track)
})
const title = computed(() => ({
  home: t('home.pageTitle'),
  library: t('library.title'),
  search: t('search.emptyTitle'),
  favorites: t('nav.favorites'),
  downloads: t('downloads.pageTitle'),
  settings: t('settings.title'),
  album: selectedAlbum.value?.title || t('collection.albumUnavailable'),
  artist: selectedArtist.value?.name || t('collection.artistUnavailable'),
  playlist: selectedPlaylist.value?.name || t('collection.playlistUnavailable'),
})[section.value] || t('notFound.title'))
const unfilteredItems = computed(() => {
  const albumSnapshot = downloads.collections[`album:${itemId.value.replace(/^youtube:/, '')}`]
  const ids = section.value === 'playlist' ? selectedPlaylist.value?.trackIds : section.value === 'album' ? albumSnapshot?.entries.map(playbackKey) || selectedAlbum.value?.trackIds : section.value === 'artist' ? selectedArtist.value?.trackIds : undefined
  if (['playlist', 'album', 'artist'].includes(section.value)) return (ids || []).map(id => library.collectionMap.get(id)).filter((item): item is LibraryItem => !!item)
  return [...library.collectionMap.values()].filter(item => section.value !== 'favorites' || item.favorite).sort((a, b) => (b.addedAt || 0) - (a.addedAt || 0))
})
const collectionItems = computed(() => filterLibrary(unfilteredItems.value, filters.value, telemetry.stats.byTrack, downloads.readyIds))
const visibleIds = computed(() => new Set(collectionItems.value.map(item => item.id)))
const visibleAlbums = computed(() => library.albums.map(album => ({ ...album, trackIds: album.trackIds.filter(id => visibleIds.value.has(id)) })).filter(album => album.trackIds.length > 0))
const visibleArtists = computed(() => library.artists.map(artist => ({ ...artist, trackIds: artist.trackIds.filter(id => visibleIds.value.has(id)) })).filter(artist => artist.trackIds.length > 0))
function sortCollection(key: LibrarySort) { if (filters.value.sort === key) filters.value.direction = filters.value.direction === 'asc' ? 'desc' : 'asc'; else { filters.value.sort = key; filters.value.direction = ['plays', 'minutes', 'addedAt'].includes(key) ? 'desc' : 'asc' } }
const collectionArtwork = computed(() => section.value === 'album' ? selectedAlbum.value?.artwork : section.value === 'artist' ? selectedArtist.value?.artwork : unfilteredItems.value[0]?.artwork)
const listeningContext = computed<ListeningContext | undefined>(() => {
  if (section.value === 'favorites') return { kind: 'favorites' }
  if (section.value === 'playlist' && selectedPlaylist.value) return { kind: 'playlist', id: selectedPlaylist.value.id }
  if (section.value === 'album' && selectedAlbum.value) return { kind: 'album', id: selectedAlbum.value.id, title: selectedAlbum.value.title, subtitle: selectedAlbum.value.artist, artwork: selectedAlbum.value.artwork }
  if (section.value === 'artist' && selectedArtist.value) return { kind: 'artist', id: selectedArtist.value.name, title: selectedArtist.value.name, subtitle: t('common.artist'), artwork: selectedArtist.value.artwork }
  if (section.value === 'search') return { kind: 'song' }
})
const detail = computed(() => ['album', 'artist', 'playlist', 'favorites'].includes(section.value))
const isAlbumSection = computed(() => section.value === 'album')
const albumYear = computed(() => {
  if (!isAlbumSection.value || !unfilteredItems.value.length) return null
  const localTracks = unfilteredItems.value
    .map(item => library.trackMap.get(item.id))
    .filter((t): t is Track => !!t)
  if (!localTracks.length) return null
  const years = new Set(localTracks.map(t => t.year).filter((y): y is number => y != null && y > 0))
  return years.size === 1 ? [...years][0]! : null
})
const albumIdentity = computed<AlbumPresentationIdentity | undefined>(() => {
  if (!isAlbumSection.value || !unfilteredItems.value.length) return undefined
  const first = unfilteredItems.value[0]!
  if (first.entry.source === 'local') {
    return {
      source: 'local',
      trackId: first.entry.trackId,
      artwork: collectionArtwork.value,
      key: `local:${selectedAlbum.value?.id || itemId.value}`,
    }
  }
  return {
    source: 'youtube',
    albumId: first.entry.song.albumId || undefined,
    artists: first.entry.song.artists,
    album: first.entry.song.album || selectedAlbum.value?.title || '',
    artwork: collectionArtwork.value,
    key: `youtube:${selectedAlbum.value?.id || itemId.value}`,
  }
})
const { tint: albumTintState, description: albumDescription, motionUrl: albumMotionUrl, motionFailed: onAlbumMotionFailed } = useAlbumPresentation(
  () => albumIdentity.value,
  () => collectionArtwork.value
)
useProvidePageChrome(() => isAlbumSection.value && unfilteredItems.value.length ? albumTintState.value : null)
const downloadEntries = computed(() => Object.values(downloads.records).sort((a, b) => b.updatedAt - a.updatedAt))
const preparing = computed(() => library.tracks.filter(track => track.conversion !== 'ready'))
watch(() => route.path, () => { tab.value = 'songs' })
async function renamePlaylist() {
  if (selectedPlaylist.value) await library.updatePlaylist(selectedPlaylist.value, { name: playlistTitle.value.trim() })
  playlistEditor.value = false
}
async function deletePlaylist() {
  if (selectedPlaylist.value) await library.deletePlaylist(selectedPlaylist.value.id)
  removePlaylist.value = false
  await navigateTo('/library')
}
async function resumeConversions() {
  if (player.playing) return
  try { await $fetch('/api/conversions', { method: 'POST' }); await library.refresh() }
  catch { library.error = 'No se pudo conectar con el PC.' }
}
async function copyAddress() {
  try {
    await navigator.clipboard.writeText(location.origin)
    copying.value = true
    clearTimeout(copyTimer)
    copyTimer = setTimeout(() => { copying.value = false }, 1800)
  }
  catch { library.error = 'Copia la dirección desde la barra del navegador.' }
}
</script>

<template>
  <div
    class="page-content"
    :class="{ 'library-artist-page': libraryArtist, 'album-page': isAlbumSection }"
    :style="isAlbumSection ? {
      '--album-bg': albumTintState.background,
      '--album-surface': albumTintState.surface,
      '--album-muted': albumTintState.muted,
      '--album-edge': albumTintState.edge,
      backgroundColor: albumTintState.background,
    } : libraryArtist ? {
      '--artist-base': libraryArtistTheme.base,
      '--artist-deep': libraryArtistTheme.deep,
      '--artist-surface': libraryArtistTheme.surface,
    } : undefined"
  >
    <HomePage v-if="section === 'home'" />

    <template v-else-if="section === 'downloads'">
      <DeviceDownloads />
    </template>

    <template v-else-if="section === 'settings'">
      <div class="page-heading"><div><p class="greeting">{{ t('settings.greeting') }}</p><h1>{{ t('settings.title') }}</h1></div></div>
      <section class="settings-panel"><h2>{{ t('settings.updates.title') }}</h2><div class="setting-row"><div><h3>Openfy {{ release.version }} · {{ release.build }}</h3><p role="status">{{ updates.status }}</p></div><div class="setting-actions"><button class="button subtle" @click="releaseNotes.history">{{ t('settings.updates.releaseNotes') }}</button><button class="button subtle" :disabled="updates.checking" @click="updates.check">{{ t('settings.updates.check') }}</button></div></div></section>
      <section class="settings-panel"><h2>{{ t('settings.library.title') }}</h2><div class="setting-row"><div><h3>{{ t('settings.library.pcConnection') }}</h3><p>{{ library.connected ? t('settings.library.pcConnectedDesc') : t('settings.library.pcDisconnectedDesc') }}</p></div><button class="button subtle" @click="library.refresh"><OIcon name="refresh" :size="17" />{{ t('common.refresh') }}</button></div><div class="setting-row"><div><h3>{{ t('settings.library.addMusic') }}</h3><p>{{ t('settings.library.addMusicDesc') }}</p></div><button class="button subtle" :disabled="!library.connected" @click="importOpen = true">{{ t('common.import') }}</button></div><div class="setting-row"><div><h3>{{ t('settings.library.libraryAddress') }}</h3><p>{{ t('settings.library.libraryAddressDesc') }}</p></div><button class="button subtle" @click="copyAddress">{{ copying ? t('common.copied') : t('settings.library.copyAddress') }}</button></div></section>
      <section class="settings-panel"><h2>{{ t('settings.personalization.title') }}</h2><p class="muted">{{ t('settings.personalization.subtitle') }}</p><ThemePicker /><LogoPicker /><FontPicker /><div class="setting-row"><div><h3>{{ t('locale.title') }}</h3><p>{{ t('locale.description') }}</p></div><select :value="localePreference" class="period-select setting-select" :aria-label="t('locale.title')" @change="setLocale(($event.target as HTMLSelectElement).value as any)"><option v-for="option in localeOptions" :key="option.id" :value="option.id">{{ t(option.labelKey) }}</option></select></div></section>
      <section class="settings-panel"><h2>{{ t('settings.playbackAndAppearance.title') }}</h2><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.ambientMotion') }}</h3><p>{{ t('settings.playbackAndAppearance.ambientMotionDesc') }}</p></div><label class="switch"><input v-model="motion" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.ambientMotionAria')"><span></span></label></div><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.motionArt') }}</h3><p>{{ t('settings.playbackAndAppearance.motionArtDesc') }}</p></div><label class="switch"><input v-model="appearance.motionArt" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.motionArtAria')"><span></span></label></div><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.bigPictureStyle') }}</h3><p>{{ t('settings.playbackAndAppearance.bigPictureStyleDesc') }}</p></div><select v-model="appearance.bigPictureStyle" class="period-select setting-select" data-testid="big-picture-style" :aria-label="t('settings.playbackAndAppearance.bigPictureStyle')"><option value="classic">{{ t('settings.playbackAndAppearance.bigPictureStyleClassic') }}</option><option value="scenes">{{ t('settings.playbackAndAppearance.bigPictureStyleScenes') }}</option></select></div><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.uiMotion') }}</h3><p>{{ t('settings.playbackAndAppearance.uiMotionDesc') }}</p></div><label class="switch"><input v-model="appearance.motionUi" type="checkbox" switch :aria-label="t('settings.playbackAndAppearance.uiMotionAria')"><span></span></label></div><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.transparency') }}</h3><p>{{ t('settings.playbackAndAppearance.transparencyDesc') }}</p></div><select v-model="appearance.transparency" class="period-select setting-select" :aria-label="t('settings.playbackAndAppearance.transparency')"><option value="default">{{ t('settings.playbackAndAppearance.transparencyDefault') }}</option><option value="on">{{ t('settings.playbackAndAppearance.transparencyOn') }}</option><option value="off">{{ t('settings.playbackAndAppearance.transparencyOff') }}</option></select></div><div class="setting-row"><div><h3>{{ t('settings.playbackAndAppearance.deviceDownloads') }}</h3><p>{{ downloads.persistent ? t('downloads.storagePersistent') : t('downloads.storageManaged') }}</p></div><NuxtLink class="button subtle" to="/downloads">{{ t('common.manage') }}</NuxtLink></div></section>
      <EqualizerSettings />
      <ShortcutGuide v-if="finePointer" />
      <section v-if="preparing.length" class="settings-panel"><div class="section-heading"><h2>{{ t('settings.conversions.title') }}</h2><button class="button subtle" :disabled="!library.connected || player.playing" @click="resumeConversions">{{ t('settings.conversions.resumeRetry') }}</button></div><p v-if="library.conversionPaused" class="muted">{{ t('settings.conversions.pausedNote') }}</p><div v-for="track in preparing" :key="track.id" class="conversion-row"><strong>{{ track.title }}</strong><span>{{ track.conversion === 'failed' ? track.conversionError : track.conversion === 'running' ? t('settings.conversions.converting', { progress: track.conversionProgress }) : t('settings.conversions.waiting') }}</span></div></section>
      <section v-if="library.jobs.length" class="settings-panel"><h2>{{ t('settings.recentImports.title') }}</h2><div v-for="job in library.jobs.slice(0, 20)" :key="job.id" class="conversion-row"><strong>{{ job.filename }}</strong><span>{{ job.state === 'complete' ? t('import.status.complete') : job.state === 'duplicate' ? t('import.status.duplicate') : job.state === 'processing' ? t('import.status.processing') : job.error }}</span></div></section>
      <section class="settings-panel"><h2>{{ t('settings.windowsApp.title') }}</h2><div class="setting-row"><div><h3>{{ t('settings.windowsApp.desktopSession') }}</h3><p>{{ t('settings.windowsApp.desktopSessionDesc') }}</p></div><div class="setting-actions"><button class="button subtle" @click="player.exportDesktopSession">{{ t('settings.windowsApp.exportSession') }}</button><button class="button subtle" @click="sessionFile?.click()">{{ t('settings.windowsApp.importSession') }}</button></div></div><input ref="sessionFile" type="file" hidden accept=".json,application/json" @change="selectSession"></section>
      <details class="settings-panel validation-panel"><summary><h2>{{ t('settings.diagnostics.title') }}</h2></summary><p>{{ t('settings.diagnostics.p1') }}</p><p>{{ t('settings.diagnostics.p2') }}</p><button class="button subtle" @click="player.exportDiagnostics"><OIcon name="download" :size="18" />{{ t('settings.diagnostics.export') }}</button><p class="small muted">{{ t('settings.diagnostics.footer', { version: useRuntimeConfig().public.release.version, offlineState: downloads.available ? t('settings.diagnostics.offlineReady') : t('settings.diagnostics.offlineProdOnly') }) }}</p></details>
    </template>

    <template v-else-if="['library', 'search', 'album', 'artist', 'playlist', 'favorites'].includes(section)">
      <DetailBar v-if="detail" phone-only :title="title" fallback="/library" :tint="isAlbumSection ? albumTintState.background : undefined" />
      <CollectionHeader v-if="detail" :context="listeningContext" :title="title" :kind="section === 'playlist' ? t('collection.personalPlaylist') : section === 'favorites' ? t('collection.madeByYou') : section === 'artist' ? t('collection.libraryArtist') : t('collection.albumKind')" :items="unfilteredItems" :results="collectionItems" :artwork="collectionArtwork" :favorite="section === 'favorites'" :artist="section === 'artist'" :artist-theme="libraryArtist ? libraryArtistTheme : undefined" :subtitle="section === 'album' ? selectedAlbum?.artist : undefined" :album="isAlbumSection" :year="albumYear" :artist-name="selectedAlbum?.artist" :description="albumDescription" :motion-url="albumMotionUrl" @motion-failed="onAlbumMotionFailed">
        <DownloadCollectionButton v-if="section === 'playlist' && selectedPlaylist" kind="playlist" :id="selectedPlaylist.id" :title="selectedPlaylist.name" :entries="unfilteredItems.map(item => item.entry)" :artwork="collectionArtwork" />
        <DownloadCollectionButton v-else-if="section === 'album'" kind="album" :id="itemId" :title="title" :entries="unfilteredItems.map(item => item.entry)" :artwork="collectionArtwork" />
        <button v-else-if="section === 'favorites'" class="button subtle" :aria-label="t('collection.downloadFavorites')" :disabled="!unfilteredItems.length" @click="downloads.downloadEntries(unfilteredItems.map(item => item.entry))"><OIcon name="download" :size="18" /><span class="button-label">{{ t('collection.downloadFavorites') }}</span></button>
        <button v-else class="icon-button" :aria-label="t('collection.downloadCollection')" :disabled="!unfilteredItems.length" @click="downloads.downloadEntries(unfilteredItems.map(item => item.entry))"><OIcon name="download" :size="20" /></button>
        <template v-if="section === 'playlist' && selectedPlaylist"><button class="button subtle desktop-only" :disabled="!library.connected" @click="playlistTitle = selectedPlaylist.name; playlistEditor = true">{{ t('common.rename') }}</button><button class="icon-button desktop-only" :aria-label="t('collection.deletePlaylist')" :disabled="!library.connected" @click="removePlaylist = true"><OIcon name="trash" :size="19" /></button><button class="icon-button phone-inline" :aria-label="t('collection.playlistOptions')" @click="playlistMenu = true"><OIcon name="more" :size="22" /></button></template>
      </CollectionHeader>
      <div v-else class="page-heading library-heading"><div><p class="greeting">{{ section === 'search' ? t('search.inYourCollection') : t('library.greeting') }}</p><h1>{{ title }}</h1></div><div v-if="section === 'library'" class="library-heading-actions"><button class="icon-button phone-inline" :aria-label="t('home.importMusic')" :disabled="!library.connected || library.importing" @click="importOpen = true"><OIcon name="upload" :size="21" /></button><button class="button subtle library-create" :aria-label="t('collection.createPlaylist')" :disabled="!library.connected" @click="playlistOpen = true"><OIcon name="plus" :size="18" /><span class="button-label">{{ t('collection.createPlaylist') }}</span></button></div></div>
      <CollectionPlaybackActions v-if="section === 'library' && tab === 'songs'" :items="collectionItems" class="library-playback-actions" />
      <nav v-if="section === 'library'" class="library-shortcuts phone-block" :aria-label="t('library.shortcutsLabel')"><NuxtLink to="/favorites" class="settings-entry"><AlbumCover favorite /><span class="track-copy"><strong>{{ t('nav.favorites') }}</strong><span>{{ tp('counts.song', favoriteCount) }}</span></span><OIcon class="entry-chevron" name="forward" :size="18" /></NuxtLink><NuxtLink to="/most-played" class="settings-entry"><span class="download-cover"><OIcon name="headphones" :size="22" /></span><span class="track-copy"><strong>{{ t('nav.mostPlayed') }}</strong><span>{{ t('nav.historySubtitle') }}</span></span><OIcon class="entry-chevron" name="forward" :size="18" /></NuxtLink></nav>
      <div v-if="section === 'library'" class="library-toolbar"><div class="filter-chips" :aria-label="t('library.viewBy')"><button :class="{ chosen: tab === 'songs' }" @click="tab = 'songs'">{{ t('library.tabs.songs') }}</button><button :class="{ chosen: tab === 'albums' }" @click="tab = 'albums'">{{ t('library.tabs.albums') }}</button><button :class="{ chosen: tab === 'artists' }" @click="tab = 'artists'">{{ t('library.tabs.artists') }}</button><button :class="{ chosen: tab === 'playlists' }" @click="tab = 'playlists'">{{ t('library.tabs.playlists') }}</button></div></div>
      <LibraryFilterBar v-if="!(section === 'library' && tab === 'playlists')" v-model="filters" :sortable="!(section === 'library' && tab !== 'songs')" :default-sort-label="section === 'playlist' ? t('library.sort.playlistOrder') : section === 'album' ? t('library.sort.albumOrder') : t('library.sort.recentlyAdded')" :items="unfilteredItems" :count="collectionItems.length" :summary="section === 'library' && tab === 'albums' ? tp('counts.album', visibleAlbums.length) : section === 'library' && tab === 'artists' ? tp('counts.artist', visibleArtists.length) : undefined" downloads />
      <div v-if="section === 'library' && tab === 'albums'" class="album-grid"><NuxtLink v-for="album in visibleAlbums" :key="album.id" :to="`/album/${encodeURIComponent(album.id)}`" class="album-card"><AlbumCover :src="album.artwork" :title="album.title" :palette="album.palette" /><strong>{{ album.title }}</strong><span>{{ album.artist }}</span></NuxtLink></div>
      <div v-else-if="section === 'library' && tab === 'playlists'" class="album-grid"><NuxtLink v-if="favoriteCount" to="/favorites" class="album-card"><AlbumCover favorite /><strong>{{ t('nav.favorites') }}</strong><span>{{ tp('counts.song', favoriteCount) }}</span></NuxtLink><NuxtLink v-for="list in library.playlists" :key="list.id" :to="`/playlist/${encodeURIComponent(list.id)}`" class="album-card"><AlbumCover :src="playlistCover(list.trackIds)" :title="list.name" /><strong>{{ list.name }}</strong><span>{{ tp('counts.song', list.trackIds.length) }}</span></NuxtLink><div v-if="!library.playlists.length" class="empty-state library-playlists-empty"><OIcon name="queue" :size="42" /><h2>{{ t('library.empty.playlistsTitle') }}</h2><p>{{ t('library.empty.playlistsSubtitle') }}</p><button class="button primary" :disabled="!library.connected" @click="playlistOpen = true">{{ t('collection.createPlaylist') }}</button></div></div>
      <div v-else-if="section === 'library' && tab === 'artists'" class="album-grid"><NuxtLink v-for="artist in visibleArtists" :key="artist.name" :to="`/artist/${encodeURIComponent(artist.name)}`" class="album-card artist-card"><AlbumCover :src="artist.artwork" :title="artist.name" /><strong>{{ artist.name }}</strong><span>{{ tp('counts.song', artist.trackIds.length) }}</span></NuxtLink></div>
      <template v-else><CollectionTrackList :items="collectionItems" :context="listeningContext" :playlist-id="section === 'playlist' ? selectedPlaylist?.id : undefined" :sort="filters.sort" :direction="filters.direction" @sort="sortCollection" /><div v-if="!collectionItems.length && !library.loading" class="empty-state"><OIcon :name="downloadedOnly ? 'download' : section === 'favorites' ? 'heart' : section === 'search' ? 'search' : 'music'" :size="42" /><h2>{{ downloadedOnly ? t('library.empty.downloadedTitle') : query ? t('library.empty.searchTitle') : section === 'favorites' ? t('library.empty.favoritesTitle') : section === 'playlist' ? t('library.empty.playlistTitle') : t('library.empty.collectionTitle') }}</h2><p>{{ downloadedOnly ? t('library.empty.downloadedSubtitle') : query ? t('library.empty.searchSubtitle') : section === 'playlist' ? t('library.empty.playlistSubtitle') : section === 'favorites' ? t('library.empty.favoritesSubtitle') : t('library.empty.collectionSubtitle') }}</p><button v-if="downloadedOnly" class="button subtle" @click="downloadedOnly = false">{{ t('library.empty.showAllSongs') }}</button><button v-else-if="!library.tracks.length && !query" class="button primary" :disabled="!library.connected" @click="importOpen = true">{{ t('home.importMusic') }}</button></div></template>
    </template>
    <div v-else class="empty-state"><h1>{{ t('notFound.title') }}</h1><NuxtLink class="button primary" to="/">{{ t('notFound.backHome') }}</NuxtLink></div>
  </div>
  <AppDialog :open="playlistEditor" :title="t('collection.editPlaylist')" @close="playlistEditor = false"><form @submit.prevent="renamePlaylist"><label for="rename">{{ t('collection.playlistNameLabel') }}</label><input id="rename" v-model="playlistTitle" maxlength="100" required><button class="button primary" :disabled="!playlistTitle.trim()" type="submit">{{ t('collection.saveName') }}</button></form></AppDialog>
  <AppDialog :open="playlistMenu" :title="selectedPlaylist?.name || t('common.playlist')" :subtitle="t('collection.personalPlaylist')" @close="playlistMenu = false"><div class="menu-actions"><button class="menu-action" :disabled="!library.connected" @click="playlistMenu = false; playlistTitle = selectedPlaylist?.name || ''; playlistEditor = true"><OIcon name="edit" />{{ t('common.rename') }}</button><button class="menu-action" :disabled="!library.connected" @click="playlistMenu = false; removePlaylist = true"><OIcon name="trash" />{{ t('collection.deletePlaylistAction') }}</button></div></AppDialog>
  <AppDialog :open="removePlaylist" :title="t('collection.deletePlaylistTitle')" @close="removePlaylist = false"><p>{{ t('collection.deletePlaylistConfirm', { name: selectedPlaylist?.name || '' }) }}</p><button class="button danger" @click="deletePlaylist">{{ t('collection.deletePlaylistAction') }}</button></AppDialog>
</template>
