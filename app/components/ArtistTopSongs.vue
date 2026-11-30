<script setup lang="ts">
import type { ListeningContext } from '../../shared/types/telemetry'
import type { LibraryItem, YouTubeSong } from '../../shared/types/music'
import { describePlayback } from '../../shared/utils/playback'
import { formatTime } from '../../shared/utils/media'

const props = withDefaults(defineProps<{
  songs: YouTubeSong[]
  artistName: string
  context?: ListeningContext
  expanded?: boolean
  expandable?: boolean
  busy?: boolean
  error?: string | null
  hasMore?: boolean
  expired?: boolean
}>(), {
  context: () => ({ kind: 'song' }),
  expanded: false,
  expandable: false,
  busy: false,
  error: null,
  hasMore: false,
  expired: false,
})

const emit = defineEmits<{ expand: []; collapse: []; more: [] }>()

const player = usePlayerStore()
const library = useLibraryStore()
const press = useLongPress()
const menuSong = ref<YouTubeSong | null>(null)

const menuItem = computed<LibraryItem | null>(() => {
  if (!menuSong.value) return null
  const entry = { source: 'youtube' as const, song: menuSong.value }
  return { ...describePlayback(entry, library.trackMap)!, entry }
})

const containerRef = ref<HTMLElement>()
const containerWidth = ref(900)
let observer: ResizeObserver | undefined

onMounted(() => {
  if (!containerRef.value) return
  containerWidth.value = containerRef.value.clientWidth || 900
  observer = new ResizeObserver(([entry]) => {
    if (entry) containerWidth.value = entry.contentRect.width
  })
  observer.observe(containerRef.value)
})
onBeforeUnmount(() => observer?.disconnect())

const overviewColumns = computed(() => {
  if (props.expanded) return 1
  if (containerWidth.value >= 780 && props.songs.length >= 7) return 3
  if (containerWidth.value >= 440 && props.songs.length >= 2) return 2
  return 1
})

const overviewLimit = computed(() => {
  if (props.expanded) return props.songs.length
  if (overviewColumns.value === 3) return 9
  if (overviewColumns.value === 2) return 6
  return 5
})

const overviewRows = computed(() => {
  const count = Math.min(props.songs.length, overviewLimit.value)
  if (overviewColumns.value <= 1) return count
  return Math.max(1, Math.min(3, Math.ceil(count / overviewColumns.value)))
})

const shown = computed(() => props.songs.slice(0, overviewLimit.value).map((song, index) => ({ song, index })))

function normalizeArtist(name: string) {
  return name.trim().toLocaleLowerCase('es')
}

function collaboratorsLabel(song: YouTubeSong) {
  const self = normalizeArtist(props.artistName)
  const others = song.artists.filter(name => normalizeArtist(name) !== self)
  return others.length ? song.artists.join(', ') : ''
}

function songDurationText(song: YouTubeSong) {
  const seconds = player.songDuration(song)
  return seconds === null ? '' : formatTime(seconds)
}

function toggleExpanded() {
  if (props.expanded) emit('collapse')
  else if (props.expandable || props.songs.length > overviewLimit.value) emit('expand')
}

const canToggle = computed(() => props.expanded || props.expandable || props.songs.length > overviewLimit.value)
</script>

<template>
  <section ref="containerRef" class="catalog-section artist-popular" aria-labelledby="artist-songs-title">
    <div class="artist-popular-header">
      <button
        v-if="canToggle"
        type="button"
        class="artist-popular-title-button"
        :aria-expanded="expanded"
        @click="toggleExpanded"
      >
        <h2 id="artist-songs-title">{{ expanded ? 'Canciones' : 'Canciones populares' }}</h2>
        <OIcon class="artist-popular-chevron" :class="{ rotated: expanded }" name="forward" :size="18" />
      </button>
      <h2 v-else id="artist-songs-title" class="artist-popular-title">Canciones populares</h2>

      <button
        v-if="expanded"
        type="button"
        class="catalog-text-button artist-popular-collapse"
        @click="$emit('collapse')"
      >
        Mostrar menos
      </button>
      <button
        v-else-if="canToggle"
        type="button"
        class="catalog-text-button artist-popular-more"
        :disabled="busy"
        @click="$emit('expand')"
      >
        Ver todas las canciones
      </button>
    </div>

    <div
      v-if="shown.length && !expanded"
      class="artist-top-grid"
      :class="`cols-${overviewColumns}`"
      :style="{ '--artist-top-rows': overviewRows }"
      role="list"
      :aria-label="`Canciones de ${artistName}`"
    >
      <div
        v-for="{ song, index } in shown"
        :key="song.videoId"
        class="artist-song-cell track-row"
        :class="{ selected: player.current?.id === `youtube:${song.videoId}` }"
        role="listitem"
        v-bind="press(() => menuSong = song)"
      >
        <button
          type="button"
          class="cover-play"
          :aria-label="`Reproducir ${song.title}`"
          @click="player.playYouTube(songs, index, context)"
        >
          <AlbumCover :src="song.artwork" :title="song.album || song.title" :size="128" />
          <span class="cover-play-icon"><OIcon name="play" :size="17" /></span>
        </button>

        <div class="artist-song-meta">
          <div class="artist-song-title-line">
            <button type="button" class="track-title" @click="player.playYouTube(songs, index, context)">
              {{ song.title }}
            </button>
            <DownloadIndicator :track-id="`youtube:${song.videoId}`" />
          </div>
          <div class="artist-song-sub">
            <NuxtLink v-if="song.albumId && song.album" class="artist-song-album" :to="`/music/album/${song.albumId}`">
              {{ song.album }}
            </NuxtLink>
            <span v-else-if="song.album" class="artist-song-album">{{ song.album }}</span>
            <span v-else-if="collaboratorsLabel(song)" class="artist-song-album">{{ collaboratorsLabel(song) }}</span>
            <span v-else class="artist-song-album">{{ artistName }}</span>
            <span v-if="songDurationText(song)" class="artist-song-dot" aria-hidden="true">·</span>
            <span v-if="songDurationText(song)" class="track-duration">{{ songDurationText(song) }}</span>
          </div>
        </div>

        <div class="artist-song-actions">
          <button
            type="button"
            class="icon-button favorite-action"
            :class="{ active: library.youtubeSongMap.get(song.videoId)?.favorite }"
            :disabled="!library.connected"
            :aria-label="`${library.youtubeSongMap.get(song.videoId)?.favorite ? 'Quitar de' : 'Añadir a'} favoritos: ${song.title}`"
            :aria-pressed="library.youtubeSongMap.get(song.videoId)?.favorite || false"
            @click="library.favoriteYouTube(song)"
          >
            <OIcon name="heart" :size="16" />
          </button>
          <button
            type="button"
            class="icon-button artist-song-more"
            :aria-label="`Opciones de ${song.title}`"
            @click="menuSong = song"
          >
            <OIcon name="more" :size="18" />
          </button>
        </div>
      </div>
    </div>

    <div
      v-else-if="shown.length && expanded"
      class="artist-expanded-list"
      role="list"
      :aria-label="`Canciones de ${artistName}`"
    >
      <div
        v-for="{ song, index } in shown"
        :key="song.videoId"
        class="artist-expanded-row track-row"
        :class="{ selected: player.current?.id === `youtube:${song.videoId}` }"
        role="listitem"
        v-bind="press(() => menuSong = song)"
      >
        <span class="track-number">{{ index + 1 }}</span>
        <div class="track-title-cell">
          <button
            type="button"
            class="cover-play"
            :aria-label="`Reproducir ${song.title}`"
            @click="player.playYouTube(songs, index, context)"
          >
            <AlbumCover :src="song.artwork" :title="song.album || song.title" :size="128" />
            <span class="cover-play-icon"><OIcon name="play" :size="17" /></span>
          </button>
          <div class="track-copy">
            <button type="button" class="track-title" @click="player.playYouTube(songs, index, context)">
              {{ song.title }}
            </button>
            <span v-if="collaboratorsLabel(song)" class="artist-expanded-collab">{{ collaboratorsLabel(song) }}</span>
            <span v-else-if="song.album" class="artist-expanded-mobile-album">{{ song.album }}</span>
          </div>
          <DownloadIndicator :track-id="`youtube:${song.videoId}`" />
        </div>
        <NuxtLink v-if="song.albumId && song.album" class="track-album album-link" :to="`/music/album/${song.albumId}`">
          {{ song.album }}
        </NuxtLink>
        <span v-else class="track-album">{{ song.album || '—' }}</span>
        <span class="track-duration">{{ songDurationText(song) || '—' }}</span>
        <div class="song-actions">
          <button
            type="button"
            class="icon-button favorite-action"
            :class="{ active: library.youtubeSongMap.get(song.videoId)?.favorite }"
            :disabled="!library.connected"
            :aria-label="`${library.youtubeSongMap.get(song.videoId)?.favorite ? 'Quitar de' : 'Añadir a'} favoritos: ${song.title}`"
            :aria-pressed="library.youtubeSongMap.get(song.videoId)?.favorite || false"
            @click="library.favoriteYouTube(song)"
          >
            <OIcon name="heart" :size="17" />
          </button>
          <button
            type="button"
            class="icon-button queue-action"
            :aria-label="`Añadir a la cola: ${song.title}`"
            @click="player.enqueueYouTube(song, context)"
          >
            <OIcon name="plus" :size="18" />
          </button>
          <button
            type="button"
            class="icon-button"
            :aria-label="`Opciones de ${song.title}`"
            @click="menuSong = song"
          >
            <OIcon name="more" :size="18" />
          </button>
        </div>
      </div>
    </div>

    <p v-else class="muted catalog-empty">Este artista todavía no tiene canciones disponibles.</p>

    <div v-if="busy || error || (expanded && hasMore)" class="catalog-more">
      <p v-if="error" role="status">{{ error }}</p>
      <p v-if="busy" role="status">Cargando canciones…</p>
      <button v-else type="button" class="button subtle" @click="$emit('more')">
        {{ error ? (expired ? 'Actualizar canciones' : 'Reintentar canciones') : 'Cargar más canciones' }}
      </button>
    </div>

    <SongActionsSheet :item="menuItem" :context="context" @close="menuSong = null" />
  </section>
</template>

<style scoped>
.artist-popular { min-width: 0; margin-top: 0; }
.artist-popular-header { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 40px; margin-bottom: 12px; }
.artist-popular-title,
.artist-popular-title-button h2 { font-size: 21px; font-weight: 700; letter-spacing: -.45px; color: #fff; line-height: 1.2; }
.artist-popular-title-button {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 40px;
  padding: 2px 6px 2px 0;
  color: #fff;
  border-radius: 8px;
}
.artist-popular-chevron { color: #ffffff8c; transition: transform .18s ease, color .18s ease; }
.artist-popular-chevron.rotated { transform: rotate(90deg); }
@media (hover: hover) {
  .artist-popular-title-button:hover .artist-popular-chevron { color: #fff; transform: translateX(2px); }
  .artist-popular-title-button:hover .artist-popular-chevron.rotated { transform: rotate(90deg); }
}
.artist-popular-more,
.artist-popular-collapse { min-height: 36px; color: #d4d4dc; font-size: 13px; font-weight: 500; }

/* Apple Music editorial multi-column grid: column-major order puts #1..#3 in col 1, #4..#6 in col 2, #7..#9 in col 3. */
.artist-top-grid {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  column-gap: 24px;
  row-gap: 0;
}
.artist-top-grid.cols-2 {
  grid-template-columns: repeat(2, minmax(0, 1fr));
  grid-auto-flow: column;
  grid-template-rows: repeat(var(--artist-top-rows, 3), auto);
}
.artist-top-grid.cols-3 {
  grid-template-columns: repeat(3, minmax(0, 1fr));
  grid-auto-flow: column;
  grid-template-rows: repeat(var(--artist-top-rows, 3), auto);
}

.artist-song-cell {
  position: relative;
  display: grid;
  grid-template-columns: 44px minmax(0, 1fr) auto;
  align-items: center;
  gap: 12px;
  padding: 9px 8px;
  border-radius: 10px;
  border-top: 1px solid #ffffff14;
  min-width: 0;
}
.artist-top-grid.cols-1 .artist-song-cell:first-child { border-top-color: transparent; }
.artist-song-cell .cover-play { position: relative; z-index: 1; width: 44px; height: 44px; }
.artist-song-cell .cover-play :deep(.album-cover) { width: 44px; height: 44px; border-radius: 6px; box-shadow: 0 4px 12px #00000040; }

.artist-song-meta { min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.artist-song-title-line { display: flex; align-items: center; gap: 6px; min-width: 0; }
.artist-song-meta .track-title { font-size: 14px; font-weight: 600; color: #fff; min-width: 0; }
.artist-song-sub { display: flex; align-items: center; gap: 5px; min-width: 0; font-size: 12px; color: #d4d4dc; }
.artist-song-album { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; color: #d4d4dc; }
@media (hover: hover) {
  a.artist-song-album:hover { color: #fff; text-decoration: underline; }
}
.artist-song-dot { opacity: .55; flex-shrink: 0; }
.artist-song-sub .track-duration { flex-shrink: 0; font-size: 12px; color: #d4d4dc; font-variant-numeric: tabular-nums; }

.artist-song-actions { position: relative; z-index: 1; display: flex; align-items: center; gap: 0; flex-shrink: 0; }
.artist-song-actions .icon-button { width: 34px; height: 34px; flex: 0 0 34px; color: #d4d4dc; }
@media (hover: hover) {
  .artist-song-actions .favorite-action:not(.active) { opacity: 0; transition: opacity .15s ease; }
  .artist-song-cell:hover .artist-song-actions .favorite-action,
  .artist-song-cell:focus-within .artist-song-actions .favorite-action { opacity: 1; }
  .artist-song-actions .icon-button:hover { color: #fff; background: #ffffff14; }
}

/* Expanded songs list (no redundant Artist column) */
.artist-expanded-list { display: flex; flex-direction: column; }
.artist-expanded-row {
  display: grid;
  grid-template-columns: 28px minmax(0, 2fr) minmax(0, 1fr) 54px 116px;
  align-items: center;
  column-gap: 12px;
  padding: 8px 10px;
  border-radius: 10px;
  border-top: 1px solid #ffffff12;
}
.artist-expanded-row:first-child { border-top-color: transparent; }
.artist-expanded-row .track-number { color: #d4d4dc; font-size: 12px; font-variant-numeric: tabular-nums; }
.artist-expanded-row .track-title { font-size: 14px; font-weight: 600; color: #fff; }
.artist-expanded-row .track-album,
.artist-expanded-row .track-duration { color: #d4d4dc; font-size: 12.5px; }
.artist-expanded-collab { color: #d4d4dc; font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.artist-expanded-mobile-album { display: none; color: #d4d4dc; font-size: 12px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.artist-expanded-row .song-actions { display: flex; align-items: center; justify-content: flex-end; }
.artist-expanded-row .song-actions .icon-button { width: 36px; height: 36px; flex: 0 0 36px; color: #d4d4dc; }

@media (max-width: 760px), (pointer: coarse) and (max-height: 500px) {
  .artist-popular-title,
  .artist-popular-title-button h2 { font-size: 20px; }
  .artist-song-cell { padding-inline: 0; gap: 10px; }
  .artist-song-dot,
  .artist-song-sub .track-duration { display: none; }
  .artist-song-actions .favorite-action { display: none; }
  .artist-song-actions .artist-song-more { width: 40px; height: 40px; flex-basis: 40px; }
  .artist-expanded-row { grid-template-columns: minmax(0, 1fr) 44px; padding-inline: 0; }
  .artist-expanded-row .track-number,
  .artist-expanded-row .track-album,
  .artist-expanded-row .track-duration,
  .artist-expanded-row .favorite-action,
  .artist-expanded-row .queue-action { display: none; }
  .artist-expanded-mobile-album { display: block; }
}
</style>
