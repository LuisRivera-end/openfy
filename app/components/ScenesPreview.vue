<script setup lang="ts">
import BigPictureScenes from './BigPictureScenes.vue'
import { WEB_SCENES } from '../lib/scenes-palette'

const { t } = useI18n()
const appearance = useAppearanceStore()
const player = usePlayerStore()
const monitor = ref<HTMLElement>()
const sceneView = ref<InstanceType<typeof BigPictureScenes>>()
const palette = computed(() => player.current?.palette ?? [])
const visible = ref(false)
const playing = ref(false)
const reduced = useMediaQuery('(prefers-reduced-motion: reduce)')
const frame = ref(1)
const sceneIndex = ref(0)
const pool = computed(() => {
  if (appearance.bigPictureSceneMode === 'single') return [appearance.bigPictureSingleScene]
  if (appearance.bigPictureSceneMode === 'custom') return appearance.bigPictureScenePool
  return WEB_SCENES
})
const scene = computed(() => pool.value[sceneIndex.value] ?? 'aurora')
const sample = (key: string) => t('settings.playbackAndAppearance.studioPreview.' + key)
const lyrics = computed(() => [{
  time: 0, end: 3, text: sample('context'),
  words: ['prev', 'current', 'next'].map((key, time) => ({ time, text: sample(key) })),
}])
const active = computed(() => playing.value && visible.value && !player.expanded && appearance.effects && !reduced.value)
const title = computed(() => player.current?.title || sample('trackTitle'))
const artist = computed(() => player.current?.artist || sample('trackArtist'))
const artwork = computed(() => player.current?.artwork || null)
const layer = computed(() => appearance.scenesBlendMode === 'none' ? '' : ' + ' + t('player.scenes.' + appearance.scenesBlendScene))
let observer: IntersectionObserver | undefined

function step(by: number) {
  sceneIndex.value = (sceneIndex.value + by + pool.value.length) % pool.value.length
}
watch(pool, () => { sceneIndex.value = 0 }, { deep: true })
watch([active, () => appearance.scenesMotionSpeed], ([running, speed], _, onCleanup) => {
  if (!running) return
  const timer = setInterval(() => {
    frame.value = (frame.value + 1) % 3
    if (frame.value === 0) step(1)
  }, { calm: 1900, normal: 1350, energetic: 950 }[speed])
  onCleanup(() => clearInterval(timer))
})
onMounted(() => {
  observer = new IntersectionObserver(entries => { visible.value = !!entries[0]?.isIntersecting })
  if (monitor.value) observer.observe(monitor.value)
})
onBeforeUnmount(() => observer?.disconnect())
</script>

<template>
  <div ref="monitor" class="scenes-studio-preview">
    <BigPictureScenes
      ref="sceneView" track-id="studio" data-testid="scenes-studio-preview" :preview-time="frame + .4"
      :lines="lyrics" :artwork="artwork" :palette="palette" :playing="active"
      :scene-override="scene" :blend-mode="appearance.scenesBlendMode" :blend-scene="appearance.scenesBlendScene"
      :blend-balance="appearance.scenesBlendBalance" :color-grade="appearance.scenesColorGrade"
      :layout="appearance.scenesLayout" :typography="appearance.scenesTypography"
      :motion-style="appearance.scenesMotionStyle" :motion-speed="appearance.scenesMotionSpeed"
      :show-context-line="appearance.scenesContextLine"
    />
    <div class="scenes-studio-preview-hud" :style="sceneView?.paletteStyle" :data-hud-style="appearance.scenesHudStyle" aria-hidden="true">
      <img :src="artwork || '/scenes/' + scene + '.webp'" alt="">
      <div><strong>{{ title }}</strong><span>{{ artist }}</span></div>
      <OIcon name="heart" :size="13" />
    </div>
    <div class="scene-preview-controls">
      <button v-if="appearance.effects && !reduced" type="button" :aria-label="sample(playing ? 'pause' : 'play')" @click="playing = !playing">
        <OIcon :name="playing ? 'pause' : 'play'" :size="17" />
      </button>
      <span v-if="sceneView?.eclipseState === '3d'">{{ t('player.scenesStudio.eclipse3D') }}</span>
      <span v-else>{{ t('player.scenes.' + scene) }}{{ layer }}</span>
      <template v-if="pool.length > 1">
        <button type="button" :aria-label="sample('previous')" @click="step(-1)"><OIcon name="back" :size="16" /></button>
        <button type="button" :aria-label="sample('nextScene')" @click="step(1)"><OIcon name="forward" :size="16" /></button>
      </template>
    </div>
  </div>
</template>
