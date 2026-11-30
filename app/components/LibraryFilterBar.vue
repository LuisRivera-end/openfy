<script setup lang="ts">
import type { LibraryItem } from '../../shared/types/music'
import type { LibraryFilters, LibrarySort } from '../../shared/types/telemetry'
import { defaultLibraryFilters } from '../../shared/utils/library-filters'
const { t, tp, locale } = useI18n()
const props = defineProps<{ items: LibraryItem[]; count: number; downloads?: boolean; ranking?: boolean; summary?: string; sortable?: boolean; defaultSortLabel?: string }>()
defineOptions({ inheritAttrs: false })
const filters = defineModel<LibraryFilters>({ required: true })
const expanded = ref(false)
/** Phones have no column headers, so ordering lives in a sheet. Choosing the current order flips its direction. */
const sorting = ref(false)
const sorts = computed<[LibrarySort, string][]>(() => [
  ['default', props.defaultSortLabel || t('library.sort.default')],
  ['title', t('library.sort.title')],
  ['artist', t('library.sort.artist')],
  ['album', t('library.sort.album')],
  ['duration', t('library.sort.duration')],
  ['plays', t('library.sort.plays')],
  ['minutes', t('library.sort.minutes')],
])
function sortBy(key: LibrarySort) {
  if (filters.value.sort === key && key !== 'default') filters.value.direction = filters.value.direction === 'asc' ? 'desc' : 'asc'
  else { filters.value.sort = key; filters.value.direction = ['plays', 'minutes', 'addedAt'].includes(key) ? 'desc' : 'asc' }
  sorting.value = false
}
const artists = computed(() => [...new Set(props.items.map(item => item.artist))].sort((a, b) => a.localeCompare(b, locale.value)))
const albums = computed(() => [...new Set(props.items.map(item => item.album))].sort((a, b) => a.localeCompare(b, locale.value)))
const genres = computed(() => [...new Set(props.items.flatMap(item => item.genres?.length ? item.genres : [t('library.filters.noGenre')]))].sort((a, b) => a.localeCompare(b, locale.value)))
</script>
<template>
  <div v-bind="$attrs" class="collection-filters" :class="{ 'is-expanded': expanded, 'collection-toolbar': !ranking }" role="search" :aria-label="t('library.filters.label')">
    <div class="search-field"><OIcon name="search" :size="18" /><input v-model="filters.query" :aria-label="t('library.filters.filterSongs')" :placeholder="t('library.filters.searchPlaceholder')"><button v-if="filters.query" type="button" class="icon-button" :aria-label="t('library.filters.clearSearch')" @click="filters.query = ''"><OIcon name="close" :size="16" /></button></div>
    <button v-if="ranking" class="button subtle library-filter-toggle" :aria-expanded="expanded" @click="expanded = !expanded">{{ expanded ? t('library.filters.hideFilters') : t('library.filters.showFilters') }}</button>
    <div v-if="ranking" class="collection-filter-controls">
      <label>{{ t('library.filters.artistLabel') }}<select v-model="filters.artist" :aria-label="t('library.filters.filterByArtist')"><option value="">{{ t('library.filters.allArtists') }}</option><option v-for="artist in artists" :key="artist">{{ artist }}</option></select></label>
      <label>{{ t('library.filters.albumLabel') }}<select v-model="filters.album" :aria-label="t('library.filters.filterByAlbum')"><option value="">{{ t('library.filters.allAlbums') }}</option><option v-for="album in albums" :key="album">{{ album }}</option></select></label>
      <label>{{ t('library.filters.genreLabel') }}<select v-model="filters.genre" :aria-label="t('library.filters.filterByGenre')"><option value="">{{ t('library.filters.allGenres') }}</option><option v-for="genre in genres" :key="genre">{{ genre }}</option></select></label>
      <label>{{ t('library.filters.sourceLabel') }}<select v-model="filters.source" :aria-label="t('library.filters.filterBySource')"><option value="all">{{ t('library.filters.allSources') }}</option><option value="local">{{ t('library.filters.localFiles') }}</option><option value="youtube">{{ t('library.filters.youtubeMusic') }}</option></select></label>
    </div>
    <template v-if="!ranking"><button v-if="sortable" type="button" class="button subtle collection-sort phone-inline" :aria-label="t('library.filters.sortLabel', { label: sorts.find(([key]) => key === filters.sort)?.[1] || t('library.sort.default') })" @click="sorting = true"><OIcon name="sort" :size="18" /><span class="collection-sort-label">{{ sorts.find(([key]) => key === filters.sort)?.[1] || t('library.sort.default') }}</span></button><button v-if="downloads" type="button" class="button subtle collection-download-filter" :class="{ chosen: filters.downloaded }" :aria-label="t('library.filters.downloadedOnly')" :aria-pressed="filters.downloaded" @click="filters.downloaded = !filters.downloaded"><OIcon name="download" :size="18" /><span class="button-label">{{ t('library.filters.downloadedOnly') }}</span></button><span class="collection-result-count" role="status">{{ summary || (filters.query.trim() || filters.downloaded ? t('counts.ofSongs', { count, total: tp('counts.song', items.length) }) : tp('counts.song', count)) }}</span></template>
    <div v-else class="collection-filter-summary"><label><input v-model="filters.favorite" type="checkbox">{{ t('library.filters.favoritesOnly') }}</label><span role="status">{{ tp('counts.song', count) }}</span><button class="catalog-text-button" @click="filters = defaultLibraryFilters()">{{ t('library.filters.clearFilters') }}</button></div>
  </div>
  <AppDialog v-if="sortable" :open="sorting" :title="t('library.filters.sortSongs')" @close="sorting = false"><div class="menu-actions" role="group" :aria-label="t('library.filters.orderGroup')"><button v-for="[key, label] in sorts" :key="key" class="menu-action sort-option" :aria-pressed="filters.sort === key" @click="sortBy(key)"><OIcon :name="filters.sort === key ? 'check' : 'sort'" />{{ label }}<span v-if="filters.sort === key && key !== 'default'" class="sort-direction">{{ filters.direction === 'desc' ? t('library.filters.descending') : t('library.filters.ascending') }}</span></button></div></AppDialog>
</template>
