<script setup lang="ts">
import type { LibraryItem, PlaybackEntry } from '../../shared/types/music'
import { formatTime } from '../../shared/utils/media'
import type { LibrarySort, ListeningContext, TrackStatistics } from '../../shared/types/telemetry'
import { defaultLibraryFilters, filterLibrary } from '../../shared/utils/library-filters'
const props = defineProps<{ items: LibraryItem[]; context?: ListeningContext; playlistId?: string; statistics?: Record<string, TrackStatistics>; sort?: LibrarySort; direction?: 'asc' | 'desc'; ranking?: boolean }>()
const emit = defineEmits<{ sort: [key: LibrarySort] }>()
const library = useLibraryStore()
const player = usePlayerStore()
const appearance = useAppearanceStore()
const { t } = useI18n()
const { showToast } = useMotionToast()
const poppedId = ref<string | null>(null)
let popTimer: ReturnType<typeof setTimeout> | undefined
onBeforeUnmount(() => clearTimeout(popTimer))
const downloads = useDownloadsStore()
const telemetry = useTelemetryStore()
const statistics = computed(() => props.statistics || telemetry.stats.byTrack)
const localSort = ref<LibrarySort>('default'), localDirection = ref<'asc' | 'desc'>('asc')
const itemKeys = computed(() => {
  const counts = new Map<string, number>()
  const keys = new WeakMap<PlaybackEntry, string>()
  for (const item of props.items) {
    const seen = (counts.get(item.id) ?? 0) + 1
    counts.set(item.id, seen)
    keys.set(item.entry, item.entry.queueId || (seen === 1 ? item.id : `${item.id}#${seen}`))
  }
  return keys
})
const visibleItems = computed(() => filterLibrary(props.items.map(item => ({ ...item, favorite: library.collectionMap.get(item.id)?.favorite ?? item.favorite })), { ...defaultLibraryFilters(), sort: props.sort === undefined ? localSort.value : 'default', direction: localDirection.value }, statistics.value))
function order(key: LibrarySort) { if (props.sort === undefined) { localDirection.value = localSort.value === key ? localDirection.value === 'asc' ? 'desc' : 'asc' : ['plays', 'minutes'].includes(key) ? 'desc' : 'asc'; localSort.value = key }; emit('sort', key) }
const columns: [LibrarySort, string, string][] = [['title', 'Título', 'song-title-heading'], ['duration', 'Duración', 'song-duration-cell'], ['artist', 'Artista', 'song-artist-cell'], ['album', 'Álbum', 'song-album-cell'], ['genre', 'Género', 'song-genre-cell'], ['favorite', 'Favorito', 'song-favorite-cell'], ['plays', 'Reproducciones', 'song-plays-cell'], ['minutes', 'Minutos', 'song-minutes-cell']]
function favorite(item: LibraryItem) {
  if (!item.favorite) {
    poppedId.value = item.id
    clearTimeout(popTimer)
    popTimer = setTimeout(() => { poppedId.value = null }, 460)
    showToast(t('player.favorite'), 'heart')
  }
  if (item.entry.source === 'youtube') void library.favoriteYouTube(item.entry.song)
  else void library.favorite(item.id)
}
const menu = ref<LibraryItem | null>(null)
/** Phones show one statistic beside the title, and only when the list is ordered by it. */
const phoneStat = computed(() => { const key = props.sort ?? localSort.value; return key === 'minutes' ? 'minutes' : key === 'plays' || props.ranking ? 'plays' : null })
const count = ref(100)
watch(() => props.items, () => { count.value = 100 })
function play(index: number) { player.playEntries(visibleItems.value.map(item => item.entry), index, props.context) }
const press = useLongPress()
</script>

<template>
  <div class="track-list collection-table" :class="phoneStat && `phone-stat-${phoneStat}`" role="list" aria-label="Canciones">
    <div v-if="items.length" class="track-list-heading"><span>#</span><button v-for="[key, label, className] in columns" :key="key" :class="className" :disabled="ranking && !['plays', 'minutes'].includes(key)" :aria-label="`Ordenar por ${label.toLocaleLowerCase('es')}`" :aria-pressed="(sort || localSort) === key" @click="order(key)">{{ key === 'favorite' ? '☆' : label }}<span v-if="(sort || localSort) === key">{{ (direction || localDirection) === 'desc' ? ' ↓' : ' ↑' }}</span></button><span></span></div>
    <div v-for="(item, i) in visibleItems.slice(0, count)" :key="itemKeys.get(item.entry) || item.id" class="track-row" :class="{ selected: player.current?.id === item.id }" role="listitem" v-bind="press(() => menu = item)">
      <span class="track-number">{{ i + 1 }}</span>
      <div class="track-title-cell"><button class="cover-play" :aria-label="`Reproducir ${item.title}`" @click="play(i)"><AlbumCover :src="item.artwork" :title="item.album" :palette="item.palette" /><span v-if="appearance.effectiveMotionUi && player.current?.id === item.id" class="now-eq" :class="{ paused: !player.playing }" aria-hidden="true"><i /><i /><i /></span><span class="cover-play-icon"><OIcon name="play" :size="18" /></span></button><div class="track-copy"><button class="track-title" @click="play(i)">{{ item.title }}</button><TrackArtistLink :entry="item.entry" :artist="item.artist" /></div><DownloadIndicator :track-id="item.id" /></div>
      <span class="song-duration-cell">{{ formatTime(item.duration) }}</span>
      <span class="song-artist-cell" :title="item.artist"><TrackArtistLink :entry="item.entry" :artist="item.artist" /></span>
      <span class="song-album-cell" :title="item.album"><TrackAlbumLink :entry="item.entry" :album="item.album" :album-id="item.albumId" /></span>
      <span class="song-genre-cell" :title="item.genres?.join(', ') || 'Sin género'">{{ item.genres?.join(', ') || 'Sin género' }}</span>
      <button class="icon-button favorite-action song-favorite-cell" :class="{ active: item.favorite, 'is-heart-popping': poppedId === item.id }" :disabled="!library.connected" :aria-label="`${item.favorite ? 'Quitar de' : 'Añadir a'} favoritos: ${item.title}`" :aria-pressed="item.favorite" @click="favorite(item)"><OIcon name="heart" :size="18" /></button>
      <span class="song-plays-cell" :aria-label="`${statistics[item.id]?.plays || 0} reproducciones`">{{ (statistics[item.id]?.plays || 0).toLocaleString('es-MX') }}</span>
      <span class="song-minutes-cell">{{ ((statistics[item.id]?.listenedMs || 0) / 60000).toLocaleString('es-MX', { maximumFractionDigits: 1 }) }}</span>
      <button class="icon-button" :aria-label="`Opciones de ${item.title}`" @click="menu = item"><OIcon name="more" /></button>
    </div>
    <button v-if="items.length > count" class="button subtle load-more" @click="count += 100">Mostrar más canciones</button>
  </div>
  <SongActionsSheet :item="menu" :context="context" :playlist-id="playlistId" @close="menu = null" />
</template>

<style scoped>
.track-row {
  border-bottom: 1px solid var(--album-surface, transparent);
}
@media (hover: hover) {
  .track-row:hover {
    background: var(--album-surface, color-mix(in srgb, var(--overlay) 2.7%, transparent));
  }
}
.track-row.selected {
  background: var(--album-surface, color-mix(in srgb, var(--overlay) 1.6%, transparent));
}
.song-duration-cell,
.song-artist-cell,
.song-album-cell,
.song-genre-cell,
.song-plays-cell,
.song-minutes-cell,
.track-number {
  color: var(--album-muted, var(--muted));
}
</style>
