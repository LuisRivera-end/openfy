<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import BigPictureScenes from '../app/components/BigPictureScenes.vue'
import ScenesStudio from '../app/components/ScenesStudio.vue'
import { useAppearanceStore } from '../app/stores/appearance'
import { SCENE_SWATCHES, type WebSceneName } from '../app/lib/scenes-palette'
import { mac, maxFps, menu, mobile, options, send, settings, transport, useI18n, usePlayerStore, visible } from './bridge'

const appearance = useAppearanceStore()
const player = usePlayerStore()
const { t } = useI18n()
const stage = ref<InstanceType<typeof BigPictureScenes>>()
const editor = ref<HTMLElement>()
const picker = ref<HTMLButtonElement>()
const active = ref<WebSceneName>('aurora')
const track = computed(() => player.current)
const label = computed(() => {
  const variant = appearance.activeSceneVariant
  if (variant) return t('player.scenesStudio.presets.' + variant.id + '.name')
  if (appearance.bigPictureSceneMode === 'auto') return t('player.sceneAuto')
  if (appearance.bigPictureSceneMode === 'custom') return t('player.sceneCustomShort', { count: appearance.bigPictureScenePool.length })
  return t('player.scenes.' + appearance.bigPictureSingleScene)
})
const progress = computed(() => Math.min(1, player.position / (player.duration || 1)))
const idle = computed(() => options.idle && !menu.value)
// On the Mac the app draws the cover of a song without lyrics, some frames after this page draws the song. Until it
// says that the cover is there, the capsule names the new song: no moment without a song, and none with two copies.
// It has no cover of its own, which would still be loading. The timer is only for a cover that never comes.
const handover = ref(false)
let handoverTimer = 0
function endHandover() {
  window.clearTimeout(handoverTimer)
  handover.value = false
}
watch(track, (next, previous) => {
  if (next?.id === previous?.id && !next?.lines === !previous?.lines) return
  endHandover()
  if (!mac || !next || next.lines || !previous?.lines) return
  handover.value = true
  handoverTimer = window.setTimeout(endHandover, 1000)
})
watch(visible, endHandover)
watch(() => options.covered, covered => { if (covered) endHandover() })
let observer: ResizeObserver | undefined
let lastActivity = 0
function activity() {
  if (settings || performance.now() - lastActivity < 180) return
  lastActivity = performance.now()
  send({ type: 'activity' })
}
function close() {
  menu.value = false
  picker.value?.focus({ preventScroll: true })
}
function keydown(event: KeyboardEvent) {
  if (event.defaultPrevented || settings || !visible.value) return
  activity()
  if (event.key === 'Escape') {
    if (menu.value) close()
    else send({ type: 'escape' })
  } else if (event.code === 'Space' && !event.repeat && event.target === document.body) {
    event.preventDefault()
    send({ type: 'toggle' })
  }
}
watch(menu, open => send({ type: 'menu', open }))
onMounted(() => {
  if (editor.value && transport === 'webview2') {
    observer = new ResizeObserver(() => send({ type: 'size', height: editor.value!.offsetHeight }))
    observer.observe(editor.value)
  }
  window.addEventListener('keydown', keydown)
})
onBeforeUnmount(() => {
  endHandover()
  observer?.disconnect()
  window.removeEventListener('keydown', keydown)
})
</script>

<template>
  <div v-if="visible && settings" ref="editor" class="scenes-settings-block" :class="{ 'mobile-editor': mobile, 'mac-editor': mac }">
    <ScenesStudio />
  </div>
  <div v-else-if="visible" class="native-stage big-picture" :data-controls="idle ? 'compact' : 'full'" :class="{ 'is-idle': idle, 'editing-scenes': menu, 'mobile-picture': mobile }"
    @pointermove="activity" @pointerdown="menu = false"
    @click.self="mobile && send({ type: 'tap' })">
    <BigPictureScenes v-if="track" ref="stage" :key="Number(options.force24)" :max-fps="maxFps" :track-id="track.id" :lines="track.lines" :artwork="track.artwork"
      :palette="track.palette" :playing="player.playing" :scene-mode="appearance.bigPictureSceneMode"
      :single-scene="appearance.bigPictureSingleScene" :scene-pool="appearance.bigPictureScenePool"
      :color-grade="appearance.scenesColorGrade" :layout="appearance.scenesLayout" :typography="appearance.scenesTypography"
      :motion-style="appearance.scenesMotionStyle" :motion-speed="appearance.scenesMotionSpeed"
      :show-context-line="appearance.scenesContextLine" @scene-change="active = $event" />
    <div v-if="track && (track.lines || handover)" class="native-hud immersive-content is-scenes-lyrics" :style="stage?.paletteStyle">
      <header>
        <div class="scenes-header-track" :data-hud-style="appearance.scenesHudStyle"
          :class="['is-hud-' + appearance.scenesHudStyle, { 'is-hide-idle': !appearance.scenesHudInIdle }]"
          :inert="idle && !appearance.scenesHudInIdle">
          <div class="scenes-header-track-main">
            <img v-if="track.artwork && !handover" class="scenes-mini-cover" :src="track.artwork" alt="">
            <OIcon v-else class="scenes-mini-cover" name="disc" />
            <div class="scenes-header-track-copy">
              <h1>{{ track.title }}</h1>
              <p>{{ track.artist }}</p>
            </div>
            <button class="icon-button scenes-header-heart" :class="{ active: track.favorite }"
              :aria-label="t(track.favorite ? 'player.unfavorite' : 'player.favorite')" :aria-pressed="track.favorite"
              @click="send({ type: 'favorite', id: track.id })"><OIcon name="heart" :size="20" /></button>
          </div>
          <div class="scenes-header-progress" :style="{ '--progress': progress }">
            <div class="scenes-header-progress-track" aria-hidden="true"><span class="scenes-header-progress-fill" /></div>
            <input class="scenes-header-progress-input" type="range" min="0" :max="player.duration" step="0.1"
              :aria-label="t('player.songProgress')" :value="player.position"
              @input="send({ type: 'seek', id: track.id, seconds: ($event.target as HTMLInputElement).valueAsNumber })">
          </div>
        </div>
      </header>
    </div>
    <div class="native-picker scenes-picker" :inert="idle" @pointerdown.stop>
      <button v-if="!mobile" ref="picker" class="scenes-picker-button" :aria-label="t('player.chooseScene')" aria-haspopup="dialog"
        :aria-expanded="menu" @click="menu = !menu">
        <span class="scenes-swatch" aria-hidden="true" :style="{ background: SCENE_SWATCHES[active] }" />
        <span class="scene-picker-label">{{ label }}</span>
        <OIcon name="down" :size="14" />
      </button>
      <button v-if="mobile && menu" class="mobile-close" :aria-label="t('common.close')" @click="close"><OIcon name="close" :size="20" /></button>
      <div v-if="menu" class="scenes-menu" role="dialog" :aria-label="t('player.chooseScene')">
        <ScenesStudio live @close="close" />
      </div>
    </div>
  </div>
</template>
