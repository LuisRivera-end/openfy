<script setup lang="ts">
import type { YouTubeAlbum, YouTubeArtist } from '../../shared/types/music'

const props = withDefaults(defineProps<{
  title: string
  headingId?: string
  kind: 'release' | 'artist'
  albums?: YouTubeAlbum[]
  artists?: YouTubeArtist[]
  expandable?: boolean
  expanded?: boolean
  hasMore?: boolean
  busy?: boolean
  error?: string | null
  expired?: boolean
}>(), {
  headingId: undefined,
  albums: () => [],
  artists: () => [],
  expandable: false,
  expanded: false,
  hasMore: false,
  busy: false,
  error: null,
  expired: false,
})

const emit = defineEmits<{ expand: []; collapse: []; more: [] }>()

const rail = ref<HTMLElement>()
const canPrev = ref(false)
const canNext = ref(false)
let observer: ResizeObserver | undefined

function measure() {
  const el = rail.value
  if (!el) {
    canPrev.value = false
    canNext.value = false
    return
  }
  canPrev.value = el.scrollLeft > 2
  canNext.value = el.scrollLeft + el.clientWidth < el.scrollWidth - 2
}

function move(direction: number) {
  const el = rail.value
  el?.scrollBy({
    left: direction * Math.max(220, el.clientWidth * 0.82),
    behavior: prefersReducedMotion() ? 'instant' : 'smooth',
  })
}

function navigate(event: KeyboardEvent) {
  if (!['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key) || event.ctrlKey || event.altKey || event.shiftKey || event.metaKey) return
  const cards = [...(rail.value?.querySelectorAll<HTMLElement>('[data-artist-card]') || [])]
  const current = cards.indexOf(document.activeElement as HTMLElement)
  if (current < 0) return
  event.preventDefault()
  const index = event.key === 'Home' ? 0 : event.key === 'End' ? cards.length - 1 : Math.max(0, Math.min(cards.length - 1, current + (event.key === 'ArrowRight' ? 1 : -1)))
  cards[index]?.focus({ preventScroll: true })
  cards[index]?.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: prefersReducedMotion() ? 'instant' : 'smooth' })
}

function toggleExpanded() {
  if (props.expanded) emit('collapse')
  else if (props.expandable) emit('expand')
}

watch([() => props.expanded, () => props.albums.length, () => props.artists.length], () => {
  void nextTick(() => {
    observer?.disconnect()
    if (rail.value) {
      observer = new ResizeObserver(measure)
      observer.observe(rail.value)
    }
    measure()
  })
}, { immediate: true, flush: 'post' })

onBeforeUnmount(() => observer?.disconnect())

const lowerTitle = computed(() => props.title.toLocaleLowerCase('es'))
</script>

<template>
  <section class="artist-shelf" :class="{ 'artist-shelf-similar': kind === 'artist', 'is-expanded': expanded }" :aria-labelledby="headingId">
    <header class="artist-shelf-header">
      <button
        v-if="expandable || expanded"
        type="button"
        class="artist-shelf-title-button"
        :aria-expanded="expanded"
        @click="toggleExpanded"
      >
        <h2 :id="headingId">{{ title }}</h2>
        <OIcon class="artist-shelf-chevron" :class="{ rotated: expanded }" name="forward" :size="18" />
      </button>
      <h2 v-else :id="headingId" class="artist-shelf-title">{{ title }}</h2>

      <div class="artist-shelf-tools">
        <button
          v-if="expanded"
          type="button"
          class="catalog-text-button artist-shelf-collapse"
          @click="$emit('collapse')"
        >
          Mostrar menos
        </button>
        <template v-else-if="canPrev || canNext">
          <button
            type="button"
            class="artist-shelf-arrow"
            :disabled="!canPrev"
            :aria-label="`Anterior en ${title}`"
            @click="move(-1)"
          >
            <OIcon name="back" :size="18" />
          </button>
          <button
            type="button"
            class="artist-shelf-arrow"
            :disabled="!canNext"
            :aria-label="`Siguiente en ${title}`"
            @click="move(1)"
          >
            <OIcon name="forward" :size="18" />
          </button>
        </template>
      </div>
    </header>

    <div
      v-if="!expanded"
      ref="rail"
      class="artist-shelf-rail"
      @scroll.passive="measure"
      @keydown="navigate"
    >
      <template v-if="kind === 'release'">
        <NuxtLink
          v-for="album in albums"
          :key="album.id"
          :to="`/music/album/${album.id}`"
          class="album-card artist-release-card"
          data-artist-card
        >
          <AlbumCover :src="album.artwork" :title="album.title" :size="512" />
          <strong :title="album.title">{{ album.title }}</strong>
          <span>{{ album.year || 'Lanzamiento' }}</span>
        </NuxtLink>
      </template>
      <template v-else>
        <NuxtLink
          v-for="item in artists"
          :key="item.id"
          :to="`/music/artist/${item.id}`"
          class="album-card artist-card artist-similar-card"
          data-artist-card
        >
          <AlbumCover :src="item.artwork" :title="item.name" :size="512" />
          <strong :title="item.name">{{ item.name }}</strong>
        </NuxtLink>
      </template>
    </div>

    <div v-else class="artist-shelf-grid">
      <NuxtLink
        v-for="album in albums"
        :key="album.id"
        :to="`/music/album/${album.id}`"
        class="album-card artist-release-card"
      >
        <AlbumCover :src="album.artwork" :title="album.title" :size="512" />
        <strong :title="album.title">{{ album.title }}</strong>
        <span>{{ album.year || 'Lanzamiento' }}</span>
      </NuxtLink>
    </div>

    <div v-if="expanded && (busy || error || hasMore)" class="catalog-more">
      <p v-if="error" role="status">{{ error }}</p>
      <p v-if="busy" role="status">Cargando {{ lowerTitle }}…</p>
      <button v-else type="button" class="button subtle" @click="$emit('more')">
        {{ error ? (expired ? `Actualizar ${lowerTitle}` : `Reintentar ${lowerTitle}`) : `Ver más ${lowerTitle}` }}
      </button>
    </div>
  </section>
</template>

<style scoped>
.artist-shelf { min-width: 0; margin-top: 34px; }
.artist-shelf-header { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 40px; margin-bottom: 14px; }
.artist-shelf-title,
.artist-shelf-title-button h2 { font-size: 21px; font-weight: 700; letter-spacing: -.45px; color: #fff; line-height: 1.2; }
.artist-shelf-title-button {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 40px;
  padding: 2px 6px 2px 0;
  color: #fff;
  border-radius: 8px;
}
.artist-shelf-chevron { color: #ffffff8c; transition: transform .18s ease, color .18s ease; }
.artist-shelf-chevron.rotated { transform: rotate(90deg); }
@media (hover: hover) {
  .artist-shelf-title-button:hover .artist-shelf-chevron { color: #fff; transform: translateX(2px); }
  .artist-shelf-title-button:hover .artist-shelf-chevron.rotated { transform: rotate(90deg); }
}

.artist-shelf-tools { display: flex; align-items: center; gap: 6px; flex-shrink: 0; }
.artist-shelf-arrow {
  display: inline-grid;
  place-items: center;
  width: 34px;
  height: 34px;
  border-radius: 50%;
  color: #fff;
  background: #ffffff12;
  border: 1px solid #ffffff1c;
}
@media (hover: hover) {
  .artist-shelf-arrow:hover:not(:disabled) { background: #ffffff22; }
}
.artist-shelf-arrow:disabled { opacity: .28; }
.artist-shelf-collapse { min-height: 36px; padding-inline: 4px; color: #d4d4dc; font-weight: 500; }

.artist-shelf-rail {
  display: flex;
  align-items: flex-start;
  gap: 16px;
  overflow-x: auto;
  overscroll-behavior-x: contain;
  scroll-snap-type: x proximity;
  scrollbar-width: none;
  padding: 8px 8px 12px;
  margin: -8px -8px -12px;
}
.artist-shelf-rail::-webkit-scrollbar { display: none; }
.artist-shelf-rail > .artist-release-card { flex: 0 0 176px; scroll-snap-align: start; }
.artist-shelf-rail > .artist-similar-card { flex: 0 0 140px; scroll-snap-align: start; }

.artist-shelf-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(168px, 1fr));
  gap: 20px 16px;
}

.artist-release-card {
  min-width: 0;
  padding: 8px;
  border-radius: 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.artist-release-card :deep(.album-cover) {
  width: 100%;
  border-radius: 10px;
  margin-bottom: 4px;
  box-shadow: 0 10px 26px #0000004d, inset 0 0 0 1px #ffffff14;
}
.artist-release-card strong {
  font-size: 14px;
  font-weight: 600;
  line-height: 1.3;
  color: #fff;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
  white-space: normal;
}
.artist-release-card span {
  font-size: 12.5px;
  color: #d4d4dc;
}
@media (hover: hover) {
  .artist-release-card:hover,
  .artist-similar-card:hover { background: #ffffff0e; }
}

.artist-similar-card {
  min-width: 0;
  padding: 8px;
  border-radius: 12px;
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  gap: 10px;
}
.artist-similar-card :deep(.album-cover) {
  width: 100%;
  border-radius: 50%;
  margin-bottom: 0;
  box-shadow: 0 10px 26px #0000004d, inset 0 0 0 1px #ffffff14;
}
.artist-similar-card strong {
  font-size: 13.5px;
  font-weight: 600;
  line-height: 1.3;
  color: #fff;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
  white-space: normal;
  text-align: center;
}

@media (max-width: 760px), (pointer: coarse) and (max-height: 500px) {
  .artist-shelf { margin-top: 28px; }
  .artist-shelf-title,
  .artist-shelf-title-button h2 { font-size: 20px; }
  .artist-shelf-rail {
    gap: 12px;
    margin-inline: calc(-1 * var(--gutter, 20px));
    padding-inline: var(--gutter, 20px);
    scroll-padding-inline: var(--gutter, 20px);
  }
  .artist-shelf-rail > .artist-release-card { flex-basis: 152px; padding: 4px; }
  .artist-shelf-rail > .artist-similar-card { flex-basis: 118px; padding: 4px; }
  .artist-shelf-grid { grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 14px 12px; }
}
@media (hover: none) {
  .artist-shelf-arrow { display: none; }
}
</style>
