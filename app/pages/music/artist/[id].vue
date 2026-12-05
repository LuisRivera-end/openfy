<script setup lang="ts">
import type { ListeningContext } from '../../../../shared/types/telemetry'
import { Info } from '@lucide/vue'
import type { YouTubeAlbum, YouTubeArtistProfile, YouTubeSong, YouTubeVideo } from '../../../../shared/types/music'
import { useArtistHeaderState, useArtistTheme } from '../../../composables/useArtistTheme'
import { useArtistMotion } from '../../../composables/useArtistMotion'

const { t } = useI18n()
const route = useRoute()
const id = computed(() => String(route.params.id))
const { disconnected } = useMusicConnection()
const library = useLibraryStore()
const player = usePlayerStore()
const biographyOpen = ref(false)
const songsExpanded = ref(false)
const expandedShelves = reactive<Record<'albums' | 'singles' | 'videos', boolean>>({ albums: false, singles: false, videos: false })
watch(id, () => {
  biographyOpen.value = false
  songsExpanded.value = false
  expandedShelves.albums = false
  expandedShelves.singles = false
  expandedShelves.videos = false
})

const { data: artist, status, error, refresh } = await useFetch<YouTubeArtistProfile>(() => `/api/music/artists/${encodeURIComponent(id.value)}`, { lazy: true, timeout: 20000, retry: 0 })
const loadError = computed(() => (error.value?.data as { message?: string } | undefined)?.message || t('catalog.artistLoadError'))
useStartupContent(() => disconnected.value || status.value === 'success' || status.value === 'error')
const songs = useMusicCollection<YouTubeSong>(() => `/api/music/artists/${encodeURIComponent(id.value)}/songs`, 'songs')
const albums = useMusicCollection<YouTubeAlbum>(() => `/api/music/artists/${encodeURIComponent(id.value)}/releases`, 'albums', { kind: 'albums' })
const singles = useMusicCollection<YouTubeAlbum>(() => `/api/music/artists/${encodeURIComponent(id.value)}/releases`, 'albums', { kind: 'singles' })
const videos = useMusicCollection<YouTubeVideo>(() => `/api/music/artists/${encodeURIComponent(id.value)}/releases`, 'videos', { kind: 'videos' })

const visibleSongs = computed(() => songs.started ? songs.items : artist.value?.topSongs || [])
const visibleVideos = computed(() => videos.started ? videos.items : artist.value?.videos || [])
const videosExpandable = computed(() => !!artist.value?.expandable.videos)
const hasVideosSection = computed(() => visibleVideos.value.length > 0 || videosExpandable.value)
const videosHasMore = computed(() => videos.started ? !!videos.cursor : videosExpandable.value)
const lowerVideosTitle = computed(() => t('catalog.musicVideos').toLocaleLowerCase('es'))
const releases = computed(() => [
  { kind: 'albums' as const, title: t('search.albums'), collection: albums, preview: artist.value?.albums || [] },
  { kind: 'singles' as const, title: t('catalog.singlesAndEps'), collection: singles, preview: artist.value?.singles || [] },
])
const visibleReleases = computed(() => releases.value.filter(release => {
  const items = release.collection.started ? release.collection.items : release.preview
  return items.length > 0 || artist.value?.expandable[release.kind]
}))

/** Newest release across both shelves; provider order breaks ties. */
const latest = computed(() => {
  const all = [...(artist.value?.albums || []).map(album => ({ album, kind: t('common.album') })), ...(artist.value?.singles || []).map(album => ({ album, kind: t('catalog.singleEp') }))]
  return all.reduce<typeof all[number] | null>((best, item) => !best || (item.album.year || 0) > (best.album.year || 0) ? item : best, null)
})
const similar = computed(() => artist.value?.similar || [])
const listeningContext = computed<ListeningContext | undefined>(() => artist.value ? { kind: 'artist', id: 'youtube:' + id.value, title: artist.value.name, subtitle: t('common.artist'), artwork: artist.value.artwork } : undefined)

function playTopSongs() {
  const list = visibleSongs.value
  if (!list.length) return
  player.playYouTube(list, 0, listeningContext.value)
}

function shuffle() {
  const list = visibleSongs.value
  if (!list.length) return
  player.playYouTube(list, Math.floor(Math.random() * list.length), listeningContext.value)
  player.toggleShuffle()
}

function expandSongs() {
  songsExpanded.value = true
  if (!songs.started && artist.value?.expandable.songs) void songs.load()
}

function expandShelf(kind: 'albums' | 'singles' | 'videos') {
  expandedShelves[kind] = true
  const collection = kind === 'albums' ? albums : kind === 'singles' ? singles : videos
  if (!collection.started && artist.value?.expandable[kind]) void collection.load()
}

watch(disconnected, value => { if (!value && (!artist.value || error.value)) void refresh() })
useHead({ title: () => artist.value ? `${artist.value.name} · Openfy` : `${t('common.artist')} · Openfy` })

/* Artist identity: theme and header motion video */
const loadedBanner = ref<string | null>()
const hasBanner = computed(() => !!artist.value?.banner && loadedBanner.value === artist.value.banner)
const themeSource = computed(() => hasBanner.value ? artist.value?.banner : artist.value?.artwork)
const theme = useArtistTheme(() => themeSource.value, () => 'youtube:' + id.value)
useArtistShellTheme(() => route.path.startsWith('/music/artist/') ? theme.value : undefined)

const motionAlbumTitles = computed(() => {
  const list = [...(artist.value?.albums || []), ...(artist.value?.singles || [])]
  return list.map(item => item.title).filter(Boolean)
})

const { url: motionUrl, failed: motionFailed } = useArtistMotion(
  () => artist.value?.id ? id.value : undefined,
  () => artist.value?.name,
  () => motionAlbumTitles.value
)

const videoRef = ref<HTMLVideoElement>()
const videoPlaying = ref(false)
watch(motionUrl, () => { videoPlaying.value = false })

function onVideoError() {
  motionFailed()
  videoPlaying.value = false
}

/** One condition for the header video: page visible and header on screen. */
const heroVisible = ref(true)
const titleScrolled = ref(false)
function syncVideo() {
  const video = videoRef.value
  if (!video) return
  if (!document.hidden && heroVisible.value && motionUrl.value && !biographyOpen.value) void video.play().catch(() => {})
  else video.pause()
}
function onVisibilityChange() { syncVideo() }
watch(videoRef, () => syncVideo(), { flush: 'post' })
watch(biographyOpen, syncVideo)

/* Compact sticky topbar header when hero title scrolls out of view */
const headerState = useArtistHeaderState()
function syncHeaderState() {
  if (!import.meta.client) return
  if (!artist.value || !route.path.startsWith('/music/artist/')) {
    if (headerState.value?.path === route.path) headerState.value = null
    return
  }
  headerState.value = {
    path: route.path,
    name: artist.value.name,
    scrolled: titleScrolled.value,
    canPlay: visibleSongs.value.length > 0,
    play: playTopSongs,
  }
}
watch([() => artist.value?.name, titleScrolled, () => visibleSongs.value.length, () => route.path], syncHeaderState, { immediate: true })

/* Dynamic gradient stop anchoring */
const heroRef = ref<HTMLElement>()
const stageRef = ref<HTMLElement>()
const titleRef = ref<HTMLElement>()
const overviewRef = ref<HTMLElement>()
const releasesWrapRef = ref<HTMLElement>()
const videosRef = ref<HTMLElement>()
const similarRef = ref<HTMLElement>()
const videoGridRef = ref<{ canPrev: boolean; canNext: boolean; move: (direction: number) => void } | null>(null)

const stopPopular = ref('520px')
const stopReleases = ref('980px')
const stopAbout = ref('1480px')
const stopEnd = ref('1860px')

const heroBackdropOffset = ref('0px')

/** The wash is painted on the whole content panel (.main-column), so the top bar takes the section colour as well. */
let column: HTMLElement | null = null
function paintColumn() {
  if (!import.meta.client) return
  column ??= document.querySelector<HTMLElement>('.main-column')
  if (!column) return
  column.classList.add('artist-tinted')
  const values: Record<string, string> = {
    '--artist-base': theme.value.base, '--artist-secondary': theme.value.secondary, '--artist-deep': theme.value.deep,
    '--artist-stop-popular': stopPopular.value, '--artist-stop-releases': stopReleases.value, '--artist-stop-about': stopAbout.value, '--artist-stop-end': stopEnd.value,
  }
  for (const [name, value] of Object.entries(values)) column.style.setProperty(name, value)
}
function releaseColumn() {
  if (!column) return
  column.classList.remove('artist-tinted')
  for (const name of ['--artist-base', '--artist-secondary', '--artist-deep', '--artist-stop-popular', '--artist-stop-releases', '--artist-stop-about', '--artist-stop-end']) column.style.removeProperty(name)
  column = null
}

function updateStops() {
  if (!import.meta.client) return
  column ??= document.querySelector<HTMLElement>('.main-column')
  const origin = (column || document.querySelector('.artist-page'))?.getBoundingClientRect().top
  if (origin === undefined) return
  if (stageRef.value) heroBackdropOffset.value = `${Math.max(0, Math.round(stageRef.value.getBoundingClientRect().top - origin))}px`
  const bottom = (element: HTMLElement) => `${Math.round(element.getBoundingClientRect().bottom - origin)}px`
  if (overviewRef.value) stopPopular.value = bottom(overviewRef.value)
  if (releasesWrapRef.value) stopReleases.value = bottom(releasesWrapRef.value)
  const finalSection = similarRef.value || videosRef.value || releasesWrapRef.value || overviewRef.value
  if (finalSection) {
    stopAbout.value = bottom(finalSection)
    stopEnd.value = `${Math.round(finalSection.getBoundingClientRect().bottom - origin + 180)}px`
  }
  paintColumn()
}

let heroObserver: IntersectionObserver | undefined
let titleObserver: IntersectionObserver | undefined
let resizeObserver: ResizeObserver | undefined

/** The sections render only once the profile has loaded, so observers follow the elements instead of the mount. */
watch(() => [heroRef.value, titleRef.value, overviewRef.value, releasesWrapRef.value, videosRef.value, similarRef.value] as const, elements => {
  if (!import.meta.client) return
  heroObserver?.disconnect(); titleObserver?.disconnect(); resizeObserver?.disconnect()
  const [hero, titleEl] = elements
  if (hero) {
    heroObserver = new IntersectionObserver(([entry]) => {
      heroVisible.value = !!entry?.isIntersecting
      syncVideo()
    })
    heroObserver.observe(hero)
  }
  if (titleEl) {
    titleObserver = new IntersectionObserver(([entry]) => {
      titleScrolled.value = window.scrollY > 80 && !entry?.isIntersecting && entry!.boundingClientRect.bottom < 84
    }, { rootMargin: '-72px 0px 0px 0px', threshold: 0 })
    titleObserver.observe(titleEl)
  } else {
    titleScrolled.value = false
  }
  resizeObserver = new ResizeObserver(() => { updateStops() })
  for (const element of elements) if (element) resizeObserver.observe(element)
  const topbar = column?.querySelector('.topbar')
  if (topbar) resizeObserver.observe(topbar)
  void nextTick(() => { updateStops() })
}, { flush: 'post' })
watch(theme, () => { paintColumn() })

onMounted(() => {
  document.addEventListener('visibilitychange', onVisibilityChange)
})

onBeforeUnmount(() => {
  if (headerState.value?.path === route.path) headerState.value = null
  releaseColumn()
  heroObserver?.disconnect()
  titleObserver?.disconnect()
  resizeObserver?.disconnect()
  document.removeEventListener('visibilitychange', onVisibilityChange)
})
</script>

<template>
  <div
    class="page-content catalog-page artist-page"
    :style="{
      '--artist-base': theme.base,
      '--artist-secondary': theme.secondary,
      '--artist-deep': theme.deep,
      '--artist-surface': theme.surface,
      '--artist-stop-popular': stopPopular,
      '--artist-stop-releases': stopReleases,
      '--artist-stop-about': stopAbout,
      '--artist-stop-end': stopEnd,
      '--artist-cover-offset': heroBackdropOffset,
    }"
  >
    <div v-if="disconnected" class="empty-state" role="status"><OIcon name="offline" :size="44" /><h1>Conecta para explorar este artista.</h1><p>Necesitas conexión con tu PC e Internet.</p><button class="button subtle" @click="library.refresh">Reintentar conexión</button></div>
    <div v-else-if="status === 'pending' || status === 'idle'" class="empty-state" role="status"><OIcon name="loading" class="spin" :size="36" /><p>Cargando artista…</p></div>
    <div v-else-if="error || !artist" class="empty-state" role="status"><h1>Artista no disponible.</h1><p>{{ loadError }}</p><button class="button primary" @click="refresh()">Reintentar artista</button></div>
    <template v-else>
      <header
        ref="heroRef"
        class="catalog-artist-hero"
        :class="{ 'has-media': hasBanner || videoPlaying, 'has-portrait': !hasBanner && !videoPlaying }"
      >
        <div ref="stageRef" class="artist-stage">
          <div v-if="artist.banner || motionUrl" class="artist-sidebar-bleed" aria-hidden="true" :class="{ 'has-artwork': hasBanner }">
            <AlbumCover v-if="artist.banner" :key="`bleed:${artist.banner}`" :src="artist.banner" :size="2048" />
          </div>
          <div v-if="artist.banner || motionUrl" class="artist-backdrop" aria-hidden="true" :class="{ 'has-artwork': hasBanner }">
            <AlbumCover v-if="artist.banner" :key="artist.banner" :src="artist.banner" :size="2048" @load="loadedBanner = artist.banner" />
            <video
              v-if="motionUrl"
              ref="videoRef"
              :src="motionUrl"
              muted
              loop
              playsinline
              class="artist-header-video"
              :class="{ 'is-playing': videoPlaying }"
              @playing="videoPlaying = true"
              @loadeddata="syncVideo"
              @error="onVideoError"
            />
          </div>
          <AlbumCover v-if="!hasBanner" class="artist-portrait" :src="artist.artwork" :title="artist.name" :size="512" />
          <div class="artist-stage-content">
            <div ref="titleRef" class="catalog-artist-copy">
              <h1>{{ artist.name }}</h1>
            </div>
            <div class="artist-actions">
              <button
                v-if="artist.description"
                type="button"
                class="artist-glass-button artist-info-button"
                title="Acerca de"
                :aria-label="`Acerca de ${artist.name}`"
                aria-haspopup="dialog"
                @click="biographyOpen = true"
              >
                <Info :size="20" aria-hidden="true" />
              </button>
              <button
                type="button"
                class="artist-play"
                :disabled="!visibleSongs.length"
                @click="playTopSongs"
              >
                <OIcon name="play" :size="22" />
                <span>Reproducir</span>
              </button>
              <button
                type="button"
                class="artist-glass-button artist-shuffle-button"
                aria-label="Reproducir en aleatorio"
                title="Aleatorio"
                :disabled="visibleSongs.length < 2"
                @click="shuffle"
              >
                <OIcon name="shuffle" :size="20" />
              </button>
            </div>
          </div>
        </div>
      </header>

      <div ref="overviewRef" class="artist-overview" :class="{ 'with-latest': latest }">
        <aside v-if="latest" class="catalog-section artist-latest" aria-labelledby="artist-latest-title">
          <div class="artist-latest-heading"><h2 id="artist-latest-title">Último lanzamiento</h2></div>
          <NuxtLink :to="`/music/album/${latest.album.id}`" class="artist-latest-card">
            <AlbumCover :src="latest.album.artwork" :title="latest.album.title" :size="512" />
            <div class="artist-latest-copy">
              <span v-if="latest.album.year" class="artist-latest-year">{{ latest.album.year }}</span>
              <strong :title="latest.album.title">{{ latest.album.title }}</strong>
              <span class="artist-latest-kind">{{ latest.kind }}</span>
            </div>
            <OIcon class="artist-latest-chevron" name="forward" :size="18" />
          </NuxtLink>
        </aside>

        <ArtistTopSongs
          :songs="visibleSongs"
          :artist-name="artist.name"
          :context="listeningContext"
          :expanded="songsExpanded"
          :expandable="artist.expandable.songs"
          :busy="songs.busy"
          :error="songs.error"
          :has-more="!!songs.cursor"
          :expired="songs.expired"
          @expand="expandSongs"
          @collapse="songsExpanded = false"
          @more="songs.load(songs.expired)"
        />
      </div>

      <div ref="releasesWrapRef" class="artist-releases">
        <ArtistShelf
          v-for="release in visibleReleases"
          :key="release.kind"
          kind="release"
          :heading-id="`artist-${release.kind}-title`"
          :title="release.title"
          :albums="release.collection.started ? release.collection.items : release.preview"
          :expandable="artist.expandable[release.kind]"
          :expanded="expandedShelves[release.kind]"
          :has-more="release.collection.started ? !!release.collection.cursor : artist.expandable[release.kind]"
          :busy="release.collection.busy"
          :error="release.collection.error"
          :expired="release.collection.expired"
          @expand="expandShelf(release.kind)"
          @collapse="expandedShelves[release.kind] = false"
          @more="release.collection.load(release.collection.expired)"
        />
      </div>

      <section
        v-if="hasVideosSection"
        ref="videosRef"
        class="artist-shelf artist-videos-shelf"
        :class="{ 'is-expanded': expandedShelves.videos }"
        aria-labelledby="artist-videos-title"
      >
        <header class="artist-shelf-header">
          <button
            v-if="videosExpandable || expandedShelves.videos"
            type="button"
            class="artist-shelf-title-button"
            :aria-expanded="expandedShelves.videos"
            @click="expandedShelves.videos ? (expandedShelves.videos = false) : expandShelf('videos')"
          >
            <h2 id="artist-videos-title">{{ t('catalog.musicVideos') }}</h2>
            <OIcon class="artist-shelf-chevron" :class="{ rotated: expandedShelves.videos }" name="forward" :size="18" />
          </button>
          <h2 v-else id="artist-videos-title" class="artist-shelf-title">{{ t('catalog.musicVideos') }}</h2>

          <div class="artist-shelf-tools">
            <button
              v-if="expandedShelves.videos"
              type="button"
              class="catalog-text-button artist-shelf-collapse"
              @click="expandedShelves.videos = false"
            >
              Mostrar menos
            </button>
            <template v-else>
              <button
                v-if="videosExpandable"
                type="button"
                class="catalog-text-button artist-shelf-collapse"
                :disabled="videos.busy"
                @click="expandShelf('videos')"
              >
                {{ t('search.seeAll') }}
              </button>
              <template v-if="videoGridRef?.canPrev || videoGridRef?.canNext">
                <button
                  type="button"
                  class="artist-shelf-arrow"
                  :disabled="!videoGridRef?.canPrev"
                  :aria-label="`Anterior en ${t('catalog.musicVideos')}`"
                  @click="videoGridRef?.move(-1)"
                >
                  <OIcon name="back" :size="18" />
                </button>
                <button
                  type="button"
                  class="artist-shelf-arrow"
                  :disabled="!videoGridRef?.canNext"
                  :aria-label="`Siguiente en ${t('catalog.musicVideos')}`"
                  @click="videoGridRef?.move(1)"
                >
                  <OIcon name="forward" :size="18" />
                </button>
              </template>
            </template>
          </div>
        </header>

        <VideoGrid
          ref="videoGridRef"
          :videos="visibleVideos"
          :context="listeningContext"
          :rail="!expandedShelves.videos"
        />

        <div v-if="expandedShelves.videos && (videos.busy || videos.error || videosHasMore)" class="catalog-more">
          <p v-if="videos.error" role="status">{{ videos.error }}</p>
          <p v-if="videos.busy" role="status">Cargando {{ lowerVideosTitle }}…</p>
          <button v-else type="button" class="button subtle" @click="videos.load(videos.expired)">
            {{ videos.error ? (videos.expired ? `Actualizar ${lowerVideosTitle}` : `Reintentar ${lowerVideosTitle}`) : `Ver más ${lowerVideosTitle}` }}
          </button>
        </div>
      </section>

      <div v-if="similar.length" ref="similarRef">
        <ArtistShelf
          kind="artist"
          heading-id="artist-similar-title"
          title="Fans también escuchan"
          :artists="similar"
        />
      </div>

      <ArtistBiography v-if="artist.description" :open="biographyOpen" :name="artist.name" :description="artist.description" :artwork="artist.artwork || artist.banner" :theme="theme" @close="biographyOpen = false" />
    </template>
  </div>
</template>
