<script setup lang="ts">
import { turnedPlayerKey } from '../composables/useMobileBigPicture'
import {
  BIG_PICTURE_SCENE_MODES, SCENES_ATMOSPHERES, SCENES_BLEND_MODES, SCENES_COLOR_INTENSITIES,
  SCENES_COLOR_MODES, SCENES_COLOR_PRESETS, SCENES_COLOR_PRESET_SWATCHES, SCENES_HARMONIES,
  SCENES_HUD_STYLES, SCENES_LAYOUTS, SCENES_MOTION_SPEEDS, SCENES_MOTION_STYLES,
  SCENES_TYPOGRAPHIES, type BigPictureSceneMode,
} from '../lib/scenes-palette'

const props = defineProps<{ live?: boolean }>()
const emit = defineEmits<{ close: [] }>()
const { t } = useI18n()
const appearance = useAppearanceStore()
const prefix = props.live ? 'popover' : 'scene'
const tabs = ['scenes', 'blend', 'color', 'style'] as const
const tab = ref<typeof tabs[number]>('scenes')
const id = useId()
const panel = ref<HTMLElement>()
const turned = inject(turnedPlayerKey, null)
// On the clockwise portrait stage the slider's logical X axis follows the finger's Y.
function moveTurnedSlider(event: PointerEvent) {
  const input = event.target
  if (!turned?.value || !event.isPrimary || !(input instanceof HTMLInputElement) || input.type !== 'range') return
  if (event.type === 'pointerdown') input.setPointerCapture(event.pointerId)
  else if (!input.hasPointerCapture(event.pointerId)) return
  event.preventDefault()
  const { top, height } = input.getBoundingClientRect()
  if (!height) return
  const ratio = Math.max(0, Math.min(1, (event.clientY - top) / height))
  input.valueAsNumber = Number(input.min) + ratio * (Number(input.max) - Number(input.min))
  input.dispatchEvent(new Event('input', { bubbles: true }))
}
const tabList = ref<HTMLElement>()
const studio = (key: string) => t('player.scenesStudio.' + key)
const playback = (key: string) => t('settings.playbackAndAppearance.' + key)
const modeLabels = { auto: 'sceneModeAuto', single: 'sceneModeSingle', custom: 'sceneModeCustom' }
const balance = computed({
  get: () => Math.round(appearance.scenesBlendBalance * 100),
  set: (value: number) => { appearance.scenesBlendBalance = value / 100 },
})
const colors = ['primary', 'secondary', 'deep'] as const
function selectMode(mode: BigPictureSceneMode) {
  appearance.setBigPictureSceneMode(mode)
  if (props.live && mode === 'auto') emit('close')
}
function moveTab(event: KeyboardEvent, index: number) {
  const next = ({
    ArrowRight: (index + 1) % tabs.length, ArrowLeft: (index + tabs.length - 1) % tabs.length,
    Home: 0, End: tabs.length - 1,
  } as Record<string, number>)[event.key]
  if (next == null) return
  event.preventDefault()
  event.stopPropagation()
  tab.value = tabs[next]!
  tabList.value?.querySelectorAll('button')[next]?.focus({ preventScroll: true })
}
watch(tab, () => { if (panel.value) panel.value.scrollTop = 0 }, { flush: 'post' })
onMounted(() => {
  if (props.live) tabList.value?.querySelector('button')?.focus({ preventScroll: true })
})
</script>

<template>
  <div class="scenes-studio" :class="{ 'is-live': live }">
    <div v-if="!live" class="scenes-monitor">
      <ScenesPreview />
    </div>

    <div class="studio-controls">
      <div ref="tabList" class="scenes-studio-tabs" role="tablist" :aria-label="t('player.chooseScene')">
        <button
          v-for="(item, index) in tabs" :id="id + '-' + item" :key="item"
          type="button" role="tab" :aria-selected="tab === item" :aria-controls="id + '-panel'"
          :tabindex="tab === item ? 0 : -1" :data-testid="'studio-tab-' + item"
          @click="tab = item" @keydown="moveTab($event, index)"
        >{{ studio('tabs.' + item) }}</button>
      </div>
      <div :id="id + '-panel'" ref="panel" class="scenes-studio-panel" role="tabpanel" :aria-labelledby="id + '-' + tab"
        @pointerdown="moveTurnedSlider" @pointermove="moveTurnedSlider"
      >
        <template v-if="tab === 'scenes'">
          <div class="scene-options" role="group" :aria-label="playback('bigPictureSceneMode')" data-testid="big-picture-scene-mode">
            <button
              v-for="mode in BIG_PICTURE_SCENE_MODES" :key="mode" type="button"
              :data-testid="'scene-mode-' + mode" :aria-pressed="appearance.bigPictureSceneMode === mode"
              @click="selectMode(mode)"
            >{{ playback(modeLabels[mode]) }}</button>
          </div>
          <ScenesGallery :live="!!live" @picked="live && emit('close')" />
          <p v-if="!live && appearance.bigPictureSceneMode === 'auto'" class="scene-hint">{{ playback('bigPictureSceneAutoHint') }}</p>
        </template>

        <template v-else-if="tab === 'blend'">
          <ScenesChoice v-model="appearance.scenesBlendMode" :items="SCENES_BLEND_MODES" :label="studio('blendMode')" :prefix="prefix + '-blend'" labels="blendModes" />
          <p v-if="appearance.scenesBlendMode === 'none'" class="scene-hint">{{ studio('blendModeDesc') }}</p>
          <template v-else>
            <div class="scene-field">
              <span>{{ studio('blendScene') }}</span>
              <ScenesGallery :live="!!live" layer />
            </div>
            <label class="scene-field">
              <span>{{ studio('blendBalance') }} <output>{{ balance }}%</output></span>
              <input v-model.number="balance" type="range" :data-testid="prefix + '-blend-balance'" :aria-label="studio('blendBalance')" min="15" max="85">
            </label>
          </template>
        </template>

        <template v-else-if="tab === 'color'">
          <ScenesChoice v-model="appearance.scenesColorMode" :items="SCENES_COLOR_MODES" :label="studio('colorMode')" :prefix="prefix + '-color-mode'" labels="colorModes" />
          <div v-if="appearance.scenesColorMode === 'preset'" class="scene-palettes" role="group" :aria-label="studio('colorModes.preset')">
            <button
              v-for="key in SCENES_COLOR_PRESETS" :key="key" type="button"
              :aria-pressed="appearance.scenesColorPreset === key" :data-testid="prefix + '-color-preset-' + key"
              @click="appearance.scenesColorPreset = key"
            >
              <span class="scene-swatches" aria-hidden="true"><i v-for="color in colors" :key="color" :style="{ background: SCENES_COLOR_PRESET_SWATCHES[key][color] }" /></span>
              {{ studio('colorPresets.' + key) }}
            </button>
          </div>
          <template v-else-if="appearance.scenesColorMode === 'custom'">
            <div class="scene-inks">
              <label>
                <input v-model="appearance.scenesCustomPrimary" type="color" :data-testid="prefix + '-custom-primary'" :aria-label="studio('customPrimary')">
                <span>{{ studio('customPrimary') }}<code>{{ appearance.scenesCustomPrimary }}</code></span>
              </label>
              <label>
                <input v-model="appearance.scenesCustomSecondary" type="color" :data-testid="prefix + '-custom-secondary'" :aria-label="studio('customSecondary')">
                <span>{{ studio('customSecondary') }}<code>{{ appearance.scenesCustomSecondary }}</code></span>
              </label>
            </div>
            <div class="scene-harmonies">
              <button v-for="harmony in SCENES_HARMONIES" :key="harmony" type="button" :data-testid="prefix + '-harmony-' + harmony" @click="appearance.applyScenesHarmony(harmony)">
                {{ studio('harmonies.' + harmony) }}
              </button>
            </div>
          </template>
          <label class="scene-field">
            <span>{{ studio('hueShift') }} <output>{{ appearance.scenesHueShift > 0 ? '+' : '' }}{{ appearance.scenesHueShift }}°</output></span>
            <input v-model.number="appearance.scenesHueShift" type="range" class="scene-hue" :data-testid="prefix + '-hue-shift'" :aria-label="studio('hueShift')" min="-60" max="60">
          </label>
          <ScenesChoice v-model="appearance.scenesColorIntensity" :items="SCENES_COLOR_INTENSITIES" :label="studio('intensity')" :prefix="prefix + '-intensity'" labels="intensities" />
          <ScenesChoice v-model="appearance.scenesAtmosphere" :items="SCENES_ATMOSPHERES" :label="studio('atmosphere')" :prefix="prefix + '-atmosphere'" labels="atmospheres" />
        </template>

        <template v-else>
          <ScenesChoice v-model="appearance.scenesLayout" :items="SCENES_LAYOUTS" :label="studio('layout')" :prefix="prefix + '-layout'" labels="layouts" class="scene-layouts">
            <template #default><i aria-hidden="true" /></template>
          </ScenesChoice>
          <ScenesChoice v-model="appearance.scenesTypography" :items="SCENES_TYPOGRAPHIES" :label="studio('typography')" :prefix="prefix + '-typography'" labels="typographies" class="scene-type">
            <template #default><i aria-hidden="true">Aa</i></template>
          </ScenesChoice>
          <ScenesChoice v-model="appearance.scenesMotionStyle" :items="SCENES_MOTION_STYLES" :label="studio('motionStyle')" :prefix="prefix + '-motion-style'" labels="motionStyles" />
          <ScenesChoice v-model="appearance.scenesMotionSpeed" :items="SCENES_MOTION_SPEEDS" :label="studio('motionSpeed')" :prefix="prefix + '-motion-speed'" labels="motionSpeeds" />
          <ScenesChoice v-model="appearance.scenesHudStyle" :items="SCENES_HUD_STYLES" :label="studio('hudStyle')" :prefix="prefix + '-hud-style'" labels="hudStyles" />
        </template>
        <label v-if="tab === 'scenes' && appearance.eclipseAvailable" class="scene-toggle" :title="studio('eclipse3DDesc')">
          {{ studio('eclipse3D') }}
          <span class="switch"><input v-model="appearance.scenesEclipse3D" type="checkbox" switch :data-testid="prefix + '-eclipse-3d'" :aria-label="studio('eclipse3D')"><span /></span>
        </label>
        <label v-if="tab === 'scenes' || tab === 'style'" class="scene-toggle">
          {{ t('player.scenesContextLine') }}
          <span class="switch"><input v-model="appearance.scenesContextLine" type="checkbox" switch data-testid="scenes-context-line" :aria-label="t('player.scenesContextLine')"><span /></span>
        </label>
        <label v-if="tab === 'style'" class="scene-toggle" :title="studio('hudInIdleDesc')">
          {{ studio('hudInIdle') }}
          <span class="switch"><input v-model="appearance.scenesHudInIdle" type="checkbox" switch :data-testid="live ? 'popover-hud-idle' : 'scenes-hud-in-idle'" :aria-label="studio('hudInIdle')"><span /></span>
        </label>
        <ScenesPresets v-if="live && tab === 'scenes'" live />
        <button v-if="live && tab === 'style'" type="button" class="scene-reset" data-testid="popover-studio-reset" @click="appearance.resetScenesStudio()">{{ studio('reset') }}</button>
      </div>
    </div>
    <ScenesPresets v-if="!live" />
  </div>
</template>

<style src="../assets/scenes-studio.css"></style>
