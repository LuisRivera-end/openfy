<script setup lang="ts">
const props = withDefaults(defineProps<{
  covers: string[]
  variant?: 'row' | 'home'
}>(), {
  variant: 'row',
})

const slots = computed(() => {
  const list = props.covers.filter(Boolean)
  if (!list.length) return [null, null, null, null]
  return [0, 1, 2, 3].map(index => list[index % list.length]!)
})
</script>

<template>
  <div :class="variant === 'home' ? 'recap-featured-mosaic' : 'recap-mosaic-2x2'" aria-hidden="true">
    <div
      v-for="(src, index) in slots"
      :key="index"
      :class="variant === 'home' ? 'recap-featured-mosaic-tile' : undefined"
    >
      <RecapArtwork :src="src" :size="variant === 'home' ? 256 : 128" />
    </div>
  </div>
</template>
