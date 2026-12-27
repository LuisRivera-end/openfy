<script setup lang="ts">
import { sceneStill, sceneVariants, WEB_SCENES, type WebSceneName } from '../lib/scenes-palette'

defineProps<{ live: boolean }>()
const emit = defineEmits<{ picked: [] }>()
const { t } = useI18n()
const appearance = useAppearanceStore()
const gallery = ref<HTMLElement>()
const detail = ref<WebSceneName | null>(null)
const multiple = computed(() => appearance.bigPictureSceneMode === 'custom')
const label = computed(() => t(multiple.value
  ? 'settings.playbackAndAppearance.bigPictureSceneCustomLabel'
  : 'settings.playbackAndAppearance.bigPictureSceneSingleLabel'))
const variants = new Map(WEB_SCENES.map(id => [id, sceneVariants(id)]))
function hasVariants(id: WebSceneName) {
  return !multiple.value && !!variants.get(id)?.length
}
function selected(name: WebSceneName) {
  if (multiple.value) return appearance.bigPictureScenePool.includes(name)
  return appearance.bigPictureSceneMode === 'single' && appearance.bigPictureSingleScene === name
}
function variantFor(name: WebSceneName) {
  const variant = appearance.activeSceneVariant
  return variant?.singleScene === name ? variant : null
}
function choose(name: WebSceneName) {
  if (multiple.value) {
    appearance.toggleBigPictureSceneInPool(name)
    return
  }
  appearance.selectSingleBigPictureScene(name)
  if (hasVariants(name)) detail.value = name
  else emit('picked')
}
function back() {
  if (!detail.value) return false
  const index = WEB_SCENES.indexOf(detail.value)
  detail.value = null
  nextTick(() => gallery.value?.querySelectorAll('button')[index]?.focus({ preventScroll: true }))
  return true
}
defineExpose({ back })
watch(() => appearance.bigPictureSceneMode, mode => {
  if (mode !== 'single') detail.value = null
})
function move(event: KeyboardEvent, index: number) {
  const step = ({ ArrowLeft: -1, ArrowRight: 1, ArrowUp: -3, ArrowDown: 3 } as Record<string, number>)[event.key]
  if (!step) return
  event.preventDefault()
  event.stopPropagation()
  const next = (index + step + WEB_SCENES.length) % WEB_SCENES.length
  gallery.value?.querySelectorAll('button')[next]?.focus()
  // Arrow keys browse the grid. Only an explicit click, Enter or Space opens a submenu.
  if (!multiple.value) appearance.selectSingleBigPictureScene(WEB_SCENES[next]!)
}
</script>

<template>
  <ScenesPresets v-if="detail" :scene="detail" :live="live" @back="back" />
  <template v-else>
    <div v-if="multiple" class="scene-pool">
      <span aria-live="polite">{{ t('settings.playbackAndAppearance.bigPictureSceneCount', { count: appearance.bigPictureScenePool.length, total: WEB_SCENES.length }) }}</span>
      <button type="button" data-testid="scene-pool-all" :disabled="appearance.bigPictureScenePool.length === WEB_SCENES.length" @click="appearance.selectAllBigPictureScenes()">
        {{ t('settings.playbackAndAppearance.bigPictureSceneSelectAll') }}
      </button>
    </div>
    <div ref="gallery" class="scenes-gallery" :role="multiple ? 'group' : 'radiogroup'" :aria-label="label">
      <button
        v-for="(id, index) in WEB_SCENES" :key="id" type="button" class="scene-tile"
        :role="multiple ? 'checkbox' : 'radio'" :aria-checked="selected(id)"
        :aria-disabled="multiple && selected(id) && appearance.bigPictureScenePool.length === 1 || undefined"
        :aria-label="t('player.scenes.' + id)" :title="t('settings.playbackAndAppearance.sceneDesc.' + id)"
        :aria-description="hasVariants(id) ? t('player.scenesStudio.openVariants') : undefined"
        :data-testid="'scene-tile-' + id"
        :tabindex="multiple || selected(id) || (appearance.bigPictureSceneMode === 'auto' && index === 0) ? 0 : -1"
        @click="choose(id)" @keydown="move($event, index)"
      >
        <img :src="sceneStill(variantFor(id)?.id ?? id, appearance.scenes3D)" alt="" draggable="false">
        <span>{{ t('player.scenes.' + id) }}<small v-if="variantFor(id)">{{ t('player.scenesStudio.presets.' + variantFor(id)?.id + '.name') }}</small></span>
        <OIcon v-if="hasVariants(id)" class="scene-chevron" name="forward" :size="15" />
        <i v-if="selected(id) || multiple" class="scene-mark"><OIcon v-if="selected(id)" name="check" :size="12" /></i>
      </button>
    </div>
  </template>
</template>
