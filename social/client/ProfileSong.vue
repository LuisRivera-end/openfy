<script setup lang="ts">
import './song.css'
import { computed, nextTick, ref, watch } from 'vue'
import { ArrowLeft, Check, ChevronRight, Heart, Music2, Play, Plus, Search, Square, X } from '@lucide/vue'
import type { YouTubeSong } from '../../shared/types/music'
import type { SocialController } from './controller'
import { mergeCatalog, playlistTracks, portableSong } from '../shared/catalog'
import { clipLength, maxStart, startOf, type Anthem } from '../shared/anthem'
import { useProfilePreview } from './profile-preview'
import CatalogCover from './CatalogCover.vue'
import SocialDialog from './SocialDialog.vue'
const props = defineProps<{ client: SocialController, song?: Anthem }>()
const emit = defineEmits<{ select: [song?: Anthem] }>()
const open = ref(false), query = ref(''), group = ref(''), limit = ref(40)
const list = ref<HTMLElement>()
const selected = ref<Anthem>()
const offset = ref(0)
const { active, failure, toggle, stop, elapsed, dragging, scrub } = useProfilePreview(props.client)
const library = computed(() => {
  const { local, cloud, otherLibrary } = props.client.state
  return otherLibrary ? cloud : mergeCatalog(cloud, local)
})
const groups = computed(() => {
  const c = library.value
  return [
    { id: 'favorites', title: 'Tus favoritas', songs: playlistTracks(c, { id: '', name: '', trackIds: c.favorites }) },
    ...c.playlists.map(p => ({ id: p.id, title: p.name, songs: playlistTracks(c, p) })),
    ...c.savedAlbums.map(a => ({ id: 'album:' + a.id, title: a.title, songs: a.songs })),
  ].filter(x => x.songs.length)
})
const current = computed(() => groups.value.find(x => x.id === group.value))
const term = computed(() => query.value.trim())
const remote = ref<YouTubeSong[]>([]), cursor = ref(''), loading = ref(false), failed = ref(false)
let generation = 0
const matches = computed(() => {
  if (!term.value) return current.value?.songs ?? []
  const q = term.value.toLowerCase()
  const { otherLibrary } = props.client.state
  const found = new Map<string, YouTubeSong>()
  const local = [...(otherLibrary ? [] : [props.client.currentCatalogSong]), ...library.value.songs,
    ...library.value.savedAlbums.flatMap(a => a.songs)]
  for (const s of local.map(portableSong)) {
    if (s && [s.title, ...s.artists, s.album].join(' ').toLowerCase().includes(q)) found.set(s.videoId, s)
  }
  for (const s of remote.value) if (!found.has(s.videoId)) found.set(s.videoId, s)
  return [...found.values()]
})
async function search() {
  if (!props.client.host.searchSongs || !open.value || term.value.length < 2) return
  const own = generation
  failed.value = false
  loading.value = true
  try {
    const page = await props.client.host.searchSongs(term.value, cursor.value || undefined)
    if (own !== generation) return
    const songs = page.songs.map(portableSong).filter((song): song is YouTubeSong => !!song)
    remote.value.push(...songs)
    cursor.value = page.nextCursor && page.nextCursor !== cursor.value ? page.nextCursor : ''
  } catch { if (own === generation) failed.value = true }
  finally { if (own === generation) loading.value = false }
}
function resetList() {
  limit.value = 40
  void nextTick(() => { if (list.value) list.value.scrollTop = 0 })
}
watch([term, open], (_, __, cleanup) => {
  generation++
  remote.value = []
  cursor.value = ''
  loading.value = failed.value = false
  resetList()
  if (!open.value || term.value.length < 2 || !props.client.host.searchSongs) return
  loading.value = true
  const timer = setTimeout(search, 380)
  cleanup(() => clearTimeout(timer))
})
let pointer: number | undefined
let grab = 0
function move(e: PointerEvent) {
  if (pointer !== e.pointerId || !selected.value) return
  const rect = (e.currentTarget as HTMLInputElement).getBoundingClientRect()
  const span = rect.width * (1 - width.value / 100)
  if (span > 0) offset.value = Math.round(maxStart(selected.value) * Math.min(1, Math.max(0, (e.clientX - rect.left - grab) / span)))
}
const keyboard = ref(false)
function press(e: PointerEvent) {
  if (!e.isPrimary || e.button !== 0 || pointer !== undefined) return
  keyboard.value = false
  pointer = e.pointerId
  const range = e.currentTarget as HTMLInputElement
  e.preventDefault()
  range.focus({ preventScroll: true })
  range.setPointerCapture(pointer)
  const box = range.previousElementSibling!.getBoundingClientRect()
  grab = e.clientX >= box.left && e.clientX <= box.right ? e.clientX - box.left : box.width / 2
  if (active.value) scrub()
  move(e)
}
function release(e: PointerEvent) {
  if (e.pointerId !== pointer) return
  if (e.type === 'pointerup') move(e)
  pointer = undefined
  if (dragging.value) scrub(offset.value)
}
function adjust(e: Event) {
  offset.value = (e.target as HTMLInputElement).valueAsNumber
  if (active.value && pointer === undefined) scrub(offset.value)
}
function pick(song?: Anthem) {
  pointer = undefined
  stop()
  failure.value = ''
  selected.value = song
  offset.value = song ? startOf(song.videoId === props.song?.videoId ? props.song : song) : 0
}
function close() { pick(); open.value = false }
function time(seconds: number) { return Math.floor(seconds/60) + ':' + String(Math.floor(seconds%60)).padStart(2,'0') }
const end = computed(() => offset.value + (selected.value ? clipLength(selected.value) : 0))
const width = computed(() => selected.value ? 100 * clipLength(selected.value) / (selected.value.duration || clipLength(selected.value)) : 100)
</script>
<template>
  <section class="of-anthem-picker">
    <h3>Canción de perfil</h3>
    <div class="of-actions">
      <button class="of-row of-grow" type="button" @click="query = group = ''; open = true">
        <template v-if="song">
          <CatalogCover :id="song.videoId" :video="song.videoId" :artwork="song.artwork"/>
          <span class="of-grow"><strong>{{ song.title }}</strong><small>{{ song.artists.join(', ') }} · {{ time(startOf(song)) }} – {{ time(startOf(song) + clipLength(song)) }}</small></span>Cambiar
        </template>
        <template v-else><Music2 :size="20"/><span class="of-grow">Elegir canción</span><Plus :size="18"/></template>
      </button>
      <button v-if="song" class="of-icon" type="button" aria-label="Quitar canción de perfil" @click="emit('select')"><X :size="18"/></button>
    </div>
    <small>Quienes puedan ver tu perfil podrán escuchar el fragmento al pulsar reproducir.</small>
    <SocialDialog v-if="open" size="song" :title="selected ? 'Elegir fragmento' : 'Elegir canción'" @close="close">
      <div v-if="selected" class="of-clip">
        <button type="button" class="of-return" @click="pick()"><ArrowLeft :size="17"/>Volver a las canciones</button>
        <div class="of-row">
          <CatalogCover :id="selected.videoId" :video="selected.videoId" :artwork="selected.artwork"/>
          <span class="of-grow"><strong>{{ selected.title }}</strong><small>{{ selected.artists.join(', ') }}</small></span>
          <button class="of-icon" type="button" :aria-label="active ? 'Detener fragmento' : 'Escuchar fragmento'" @click="toggle({ ...selected, start: offset })">
            <component :is="active ? Square : Play" fill="currentColor" :size="16"/>
          </button>
        </div>
        <div class="of-times"><strong>{{ time(offset) }} – {{ time(end) }}</strong><small v-if="active" class="of-playing-time">{{ time(offset + Math.floor(Math.min(elapsed,clipLength(selected)))) }} / {{ time(end) }}</small><small v-else>{{ clipLength(selected) }} s</small></div>
        <div class="of-timeline" :class="{ 'of-pointer': !keyboard }">
          <span :style="{width: width + '%', left: (100-width)*offset/(maxStart(selected)||1) + '%'}">
            <i v-if="active" class="of-playhead" :style="{width: Math.min(100, elapsed / clipLength(selected) * 100) + '%'}" />
          </span>
          <input type="range" min="0" :max="maxStart(selected)" :disabled="!maxStart(selected)" step="1" :value="offset"
            @pointerdown="press" @pointermove="move" @pointerup="release" @pointercancel="release" @lostpointercapture="release"
            @keydown="keyboard = true" @focus="keyboard = pointer === undefined"
            :aria-valuetext="time(offset) + ' a ' + time(end)" aria-label="Inicio del fragmento" @input="adjust">
        </div>
        <div class="of-times"><small>0:00</small><small>{{ selected.duration ? time(selected.duration) : 'Duración desconocida' }}</small></div>
        <small v-if="maxStart(selected)">Desliza para elegir los 30 segundos que se escucharán en tu perfil.</small>
        <small v-else>{{ selected.duration ? 'Se usará la canción completa, de 30 segundos o menos.' : 'Se escucharán hasta 30 segundos desde el inicio.' }}</small>
        <p v-if="failure" role="alert">{{ failure }}</p>
        <button type="button" class="of-primary" @click="emit('select', { ...selected, start: offset }); close()"><Check :size="17"/>Usar fragmento</button>
      </div>
      <template v-else>
        <label class="of-filter"><Search :size="17"/><input v-model="query" maxlength="120" data-initial type="search" aria-label="Buscar en tu música"
          placeholder="Buscar en tu música y en el catálogo" @keydown.enter.prevent></label>
        <button v-if="current && !term" class="of-return" type="button" @click="group = ''; resetList()"><ArrowLeft :size="17"/>{{ current.title }}</button>
        <div ref="list" class="of-song-list">
          <template v-if="!term && !current">
            <button v-if="song" type="button" class="of-row" @click="pick(song)">
              <CatalogCover :id="song.videoId" :video="song.videoId" :artwork="song.artwork"/>
              <span class="of-grow"><strong>{{ song.title }}</strong><small>Editar fragmento actual</small></span><ChevronRight :size="16"/>
            </button>
            <h4>Tu biblioteca</h4>
            <button v-for="g in groups" :key="g.id" class="of-row" type="button" @click="group = g.id; resetList()">
              <span v-if="g.id === 'favorites'" class="of-loved"><Heart :size="19" fill="currentColor"/></span>
              <CatalogCover v-else :id="g.id" :video="g.songs[0]?.videoId" :artwork="g.songs[0]?.artwork"/>
              <span class="of-grow"><strong>{{ g.title }}</strong><small>{{ g.id.startsWith('album:') ? 'Álbum' : 'Playlist' }} · {{ g.songs.length }}</small></span>
              <ChevronRight :size="16"/>
            </button>
            <p v-if="!groups.length" class="of-hint">Busca una canción en el catálogo para empezar.</p>
          </template>
          <template v-else>
            <button v-for="t in matches.slice(0,limit)" :key="t.videoId" class="of-row" type="button" @click="pick(t)">
              <CatalogCover :id="t.videoId" :video="t.videoId" :artwork="t.artwork"/>
              <span class="of-grow"><strong>{{ t.title }}</strong><small>{{ t.artists.join(', ') }}</small></span>
              <Check v-if="t.videoId === song?.videoId" :size="18"/>
            </button>
            <small v-if="loading" role="status">Buscando en el catálogo…</small>
            <p v-else-if="failed" role="alert">No se pudo consultar el catálogo. <button type="button" @click="search">Reintentar</button></p>
            <small v-else-if="!matches.length">{{ term.length < 2 ? 'Escribe al menos dos caracteres para buscar en el catálogo.' : 'No encontramos canciones.' }}</small>
            <button v-if="matches.length > limit || cursor && !loading && !failed" type="button" class="of-chip" @click="matches.length > limit ? limit += 40 : search()">Ver más canciones</button>
          </template>
        </div>
      </template>
    </SocialDialog>
  </section>
</template>
