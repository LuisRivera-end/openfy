<script setup lang="ts">
import { sceneStill, WEB_SCENES, type WebSceneName } from '../lib/scenes-palette'

const props = defineProps<{ layer?: boolean; live: boolean }>()
const emit = defineEmits<{ picked: [] }>()
const { t } = useI18n()
const appearance = useAppearanceStore()
const multiple = computed(() => !props.layer && appearance.bigPictureSceneMode === 'custom')
const label = computed(() => props.layer
  ? t('player.scenesStudio.blendScene')
  : t(multiple.value ? 'settings.playbackAndAppearance.bigPictureSceneCustomLabel' : 'settings.playbackAndAppearance.bigPictureSceneSingleLabel'))
function selected(name: WebSceneName) {
  if (props.layer) return appearance.scenesBlendScene === name
  if (multiple.value) return appearance.bigPictureScenePool.includes(name)
  return appearance.bigPictureSceneMode === 'single' && appearance.bigPictureSingleScene === name
}
function choose(name: WebSceneName) {
  if (props.layer) appearance.scenesBlendScene = name
  else if (multiple.value) appearance.toggleBigPictureSceneInPool(name)
  else {
    appearance.selectSingleBigPictureScene(name)
    emit('picked')
  }
}
function move(event: KeyboardEvent, index: number) {
  const step = ({ ArrowLeft: -1, ArrowRight: 1, ArrowUp: -3, ArrowDown: 3 } as Record<string, number>)[event.key]
  if (!step) return
  event.preventDefault()
  event.stopPropagation()
  const next = (index + step + WEB_SCENES.length) % WEB_SCENES.length
  const group = (event.currentTarget as HTMLElement).parentElement
  group?.querySelectorAll('button')[next]?.focus()
  if (!multiple.value) {
    if (props.layer) appearance.scenesBlendScene = WEB_SCENES[next]!
    else appearance.selectSingleBigPictureScene(WEB_SCENES[next]!)
  }
}
</script>

<template>
  <div v-if="multiple" class="scene-pool">
    <span aria-live="polite">{{ t('settings.playbackAndAppearance.bigPictureSceneCount', { count: appearance.bigPictureScenePool.length, total: WEB_SCENES.length }) }}</span>
    <button type="button" data-testid="scene-pool-all" :disabled="appearance.bigPictureScenePool.length === WEB_SCENES.length" @click="appearance.selectAllBigPictureScenes()">
      {{ t('settings.playbackAndAppearance.bigPictureSceneSelectAll') }}
    </button>
  </div>
  <div class="scenes-gallery" :role="multiple ? 'group' : 'radiogroup'" :aria-label="label">
    <button
      v-for="(id, index) in WEB_SCENES" :key="id" type="button" class="scene-tile"
      :role="multiple ? 'checkbox' : 'radio'" :aria-checked="selected(id)"
      :aria-disabled="multiple && selected(id) && appearance.bigPictureScenePool.length === 1 || undefined"
      :aria-label="t('player.scenes.' + id)" :title="t('settings.playbackAndAppearance.sceneDesc.' + id)"
      :data-testid="(layer ? (live ? 'popover' : 'scene') + '-blend-target-' : 'scene-tile-') + id"
      :tabindex="multiple || selected(id) || (!layer && appearance.bigPictureSceneMode === 'auto' && index === 0) ? 0 : -1"
      @click="choose(id)" @keydown="move($event, index)"
    >
      <img :src="sceneStill(id, appearance.scenes3D)" alt="" draggable="false">
      <span>{{ t('player.scenes.' + id) }}</span>
      <i v-if="selected(id) || multiple" class="scene-mark"><OIcon v-if="selected(id)" name="check" :size="12" /></i>
    </button>
  </div>
</template>
