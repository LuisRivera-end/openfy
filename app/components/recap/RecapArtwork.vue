<script setup lang="ts">
import { artworkSize, artworkUrl } from '../../../shared/utils/artwork'

const props = withDefaults(defineProps<{
  src?: string | null
  alt?: string
  size?: number
  circle?: boolean
  fallbackInitial?: string
}>(), {
  src: null,
  alt: '',
  size: 256,
  circle: false,
  fallbackInitial: '',
})

const broken = ref(false)
const localSource = useLocalArtwork(() => props.src)
const resolvedUrl = computed(() => artworkUrl(localSource.value, artworkSize(props.size)))
const initialChar = computed(() => props.fallbackInitial.trim().charAt(0).toLocaleUpperCase() || '')

watch(resolvedUrl, () => {
  broken.value = false
})
</script>

<template>
  <div class="recap-art-box" :class="{ 'is-circle': circle }">
    <img
      v-if="resolvedUrl && !broken"
      :src="resolvedUrl"
      :alt="alt"
      decoding="async"
      @error="broken = true"
    >
    <div v-else class="recap-art-fallback" :class="{ 'is-initial': Boolean(initialChar) }" aria-hidden="true">
      <span v-if="initialChar" class="recap-art-initial">{{ initialChar }}</span>
      <OIcon v-else name="disc" :size="Math.max(18, Math.round(size * 0.14))" />
    </div>
  </div>
</template>

<style scoped>
.recap-art-box {
  width: 100%;
  height: 100%;
  overflow: hidden;
  display: grid;
  place-items: center;
  background: linear-gradient(145deg, var(--story-surface-raised, #1f4c46), var(--story-bg-bot, #101622));
}

.recap-art-box.is-circle {
  border-radius: 50%;
}

.recap-art-box img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.recap-art-fallback {
  width: 100%;
  height: 100%;
  container-type: size;
  display: grid;
  place-items: center;
  color: rgba(255, 255, 255, 0.72);
  background: linear-gradient(145deg, #167a69, #472882);
}

.recap-art-fallback.is-initial {
  color: #ffffff;
  background: linear-gradient(145deg, var(--story-bg-top, #2841b8), var(--story-bg-orb, #4d228f));
}

.recap-art-initial {
  font-family: var(--font-display, var(--font-sans));
  font-size: clamp(18px, 44cqmin, 220px);
  font-weight: 850;
  line-height: 1;
  letter-spacing: -0.02em;
}
</style>
