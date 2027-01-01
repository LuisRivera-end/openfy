<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { catalogArt, isVideo } from '../shared/catalog'
import PlaylistArt from './PlaylistArt.vue'
const props = defineProps<{ id: string, video?: string, artwork?: string | null }>()
const urls = computed(() => [...new Set([catalogArt(props.artwork),
  isVideo(props.video) ? 'https://i.ytimg.com/vi/' + props.video + '/hqdefault.jpg' : null].filter(Boolean))])
const attempt = ref(0)
watch(urls, () => { attempt.value = 0 })
</script>
<template>
  <img v-if="urls[attempt]" :key="urls[attempt]!" class="of-sleeve" :src="urls[attempt]!" alt="" width="52" height="52"
    loading="lazy" decoding="async" referrerpolicy="no-referrer" draggable="false" @error="attempt++">
  <PlaylistArt v-else :id="id"/>
</template>
