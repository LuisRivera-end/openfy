<script setup lang="ts">
import { sceneStill, sceneVariants, type WebSceneName } from '../lib/scenes-palette'

const props = defineProps<{ scene: WebSceneName; live: boolean }>()
defineEmits<{ back: [] }>()
const { t } = useI18n()
const appearance = useAppearanceStore()
const group = ref<HTMLElement>()
const choices = computed(() => [null, ...sceneVariants(props.scene)])
const selected = computed(() => appearance.activeSceneVariant?.id ?? null)
function move(event: KeyboardEvent, index: number) {
  const count = choices.value.length
  const grid = group.value && getComputedStyle(group.value).gridTemplateColumns.split(' ').length === 2
  // The original spans the first row when a scene has just two variants.
  const vertical = grid && count === 4 ? 2 : 1
  const next = ({
    ArrowLeft: (index + count - 1) % count, ArrowUp: (index + count - vertical) % count,
    ArrowRight: (index + 1) % count, ArrowDown: (index + vertical) % count,
    Home: 0, End: count - 1,
  } as Record<string, number>)[event.key]
  if (next == null) return
  event.preventDefault()
  event.stopPropagation()
  appearance.selectSceneVariant(choices.value[next]?.id ?? null)
  group.value?.querySelectorAll('button')[next]?.focus()
}
onMounted(() => {
  const panel = group.value?.closest('.scenes-studio-panel')
  if (panel) panel.scrollTop = 0
  group.value?.querySelector<HTMLButtonElement>('[aria-checked=true]')?.focus({ preventScroll: true })
})
</script>

<template>
  <div class="scene-variants" data-testid="scene-variants">
    <div class="scene-variants-heading">
      <button type="button" class="scene-back" data-testid="scene-variants-back" :aria-label="t('player.scenesStudio.back')" @click="$emit('back')">
        <OIcon name="back" :size="17" />{{ t('common.back') }}
      </button>
      <strong>{{ t('player.scenes.' + scene) }}</strong>
    </div>
    <div ref="group" class="scene-variants-list" role="radiogroup" :aria-label="t('player.scenes.' + scene)">
      <button
        v-for="(item, index) in choices" :key="item?.id ?? 'original'" type="button" role="radio"
        class="scene-tile scene-variant" :aria-checked="selected === (item?.id ?? null)"
        :tabindex="selected === (item?.id ?? null) ? 0 : -1"
        :data-testid="(live ? 'popover' : 'studio') + '-preset-' + (item?.id ?? 'original')"
        :aria-label="item ? t('player.scenesStudio.presets.' + item.id + '.name') : t('player.scenesStudio.original')"
        @click="appearance.selectSceneVariant(item?.id ?? null)" @keydown="move($event, index)"
      >
        <img :src="sceneStill(item?.id ?? scene, appearance.scenes3D)" alt="" draggable="false">
        <span>
          {{ item ? t('player.scenesStudio.presets.' + item.id + '.name') : t('player.scenesStudio.original') }}
          <small>{{ item ? t('player.scenesStudio.presets.' + item.id + '.desc') : t('settings.playbackAndAppearance.sceneDesc.' + scene) }}</small>
        </span>
        <i v-if="selected === (item?.id ?? null)" class="scene-mark"><OIcon name="check" :size="12" /></i>
      </button>
    </div>
  </div>
</template>
