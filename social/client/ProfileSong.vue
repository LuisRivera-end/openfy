<script setup lang="ts">
import { computed, ref } from 'vue'
import { Check, Music2, Plus, Search, X } from '@lucide/vue'
import type { YouTubeSong } from '../../shared/types/music'
import type { SocialController } from './controller'
import { portableSong } from '../shared/catalog'
import CatalogCover from './CatalogCover.vue'
import SocialDialog from './SocialDialog.vue'
const props = defineProps<{ client: SocialController, song?: YouTubeSong }>()
const emit = defineEmits<{ select: [song?: YouTubeSong] }>()
const open = ref(false), query = ref(''), limit = ref(40)
const choices = computed(() => {
  if (!open.value) return []
  const result = new Map<string, YouTubeSong>()
  const { local, cloud, otherLibrary } = props.client.state
  function add(input: unknown) {
    const t = portableSong(input)
    if (t && !result.has(t.videoId)) result.set(t.videoId, t)
  }
  if (!otherLibrary) add(props.client.currentCatalogSong)
  for (const data of otherLibrary ? [cloud] : [local, cloud]) {
    data.songs.forEach(add)
    for (const a of data.savedAlbums) a.songs.forEach(add)
  }
  return [...result.values()]
})
const matches = computed(() => {
  const q = query.value.trim().toLowerCase()
  return choices.value.filter(t => !q || [t.title, ...t.artists, t.album].join(' ').toLowerCase().includes(q))
})
function select(t?: YouTubeSong) { emit('select', t); open.value = false }
</script>
<template>
  <section class="of-anthem-picker">
    <h3>Canción de perfil</h3>
    <div class="of-actions">
      <button class="of-row of-grow" type="button" @click="query = ''; limit = 40; open = true">
        <template v-if="song">
          <CatalogCover :id="song.videoId" :video="song.videoId" :artwork="song.artwork"/>
          <span class="of-grow"><strong>{{ song.title }}</strong><small>{{ song.artists.join(', ') }}</small></span>Cambiar
        </template>
        <template v-else><Music2 :size="20"/><span class="of-grow">Elegir canción</span><Plus :size="18"/></template>
      </button>
      <button v-if="song" class="of-icon" type="button" aria-label="Quitar canción de perfil" @click="select()"><X :size="18"/></button>
    </div>
    <small>Quienes tengan acceso a tu perfil podrán escucharla al pulsar reproducir.</small>
    <SocialDialog v-if="open" title="Elegir canción" @close="open = false">
      <label class="of-filter"><Search :size="17"/><input v-model="query" data-initial type="search" aria-label="Buscar en tu música"
        placeholder="Buscar en tu música" @keydown.enter.prevent @input="limit = 40"></label>
      <p v-if="!choices.length" class="of-hint">Reproduce una canción del catálogo o guárdala en tu biblioteca para elegirla aquí.</p>
      <p v-else-if="!matches.length" class="of-hint">No encontramos esa canción en tu biblioteca.</p>
      <button v-for="t in matches.slice(0, limit)" :key="t.videoId" class="of-row" type="button" @click="select(t)">
        <CatalogCover :id="t.videoId" :video="t.videoId" :artwork="t.artwork"/>
        <span class="of-grow"><strong>{{ t.title }}</strong><small>{{ t.artists.join(', ') }}</small></span>
        <Check v-if="t.videoId === song?.videoId" :size="18"/>
      </button>
      <button v-if="matches.length > limit" type="button" class="of-chip" @click="limit += 40">Ver más canciones</button>
    </SocialDialog>
  </section>
</template>
