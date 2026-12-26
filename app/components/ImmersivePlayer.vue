<script setup lang="ts">
import type { LibraryItem } from '../../shared/types/music'
import { formatTime } from '../../shared/utils/media'
import { AMBIENT } from '../../shared/utils/ambient'
import { BIG_PICTURE, bigPictureLyrics, immersiveLayout } from '../../shared/utils/immersive'
import { nextQueueDrawerState, type QueueDrawerState } from '../../shared/utils/queue-drawer'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'
import { wasQueueDragEscape } from '../composables/useQueueDrawerGestures'
import { MOTION_EASE_SPRING, morphCoverClone } from '../lib/motion'
import {
  SCENES_ATMOSPHERES,
  SCENES_BLEND_MODES,
  SCENES_COLOR_INTENSITIES,
  SCENES_COLOR_MODES,
  SCENES_COLOR_PRESETS,
  SCENES_COLOR_PRESET_SWATCHES,
  SCENES_HARMONIES,
  SCENES_HUD_STYLES,
  SCENES_LAYOUTS,
  SCENES_MOTION_SPEEDS,
  SCENES_MOTION_STYLES,
  SCENES_STUDIO_PRESETS,
  SCENES_TYPOGRAPHIES,
  SCENE_SWATCHES,
  WEB_SCENES,
  type BigPictureSceneMode,
  type WebSceneName,
} from '../lib/scenes-palette'
import type { MixCrossVisibility } from './MixCrossScene.vue'
const emit = defineEmits<{ retry: [] }>()
const { t } = useI18n()
const player = usePlayerStore()
const library = useLibraryStore()
const downloads = useDownloadsStore()
const appearance = useAppearanceStore()
const lyrics = useLyricsStore()
const phone = usePhone()
const { showToast } = useMotionToast()
const isHeartPopping = ref(false)
const isRepeatPulsing = ref(false)
const shuffleIcon = computed(() => player.shuffleMode === 'smart' ? 'shuffleSmart' : 'shuffle')
const shuffleLabel = computed(() => t('player.shuffleState', {
  mode: player.shuffleMode === 'smart'
    ? t('player.shuffleSmart')
    : player.shuffleMode === 'shuffle'
      ? t('player.shuffleOn')
      : t('player.shuffleOff'),
}))
let heartTimer: ReturnType<typeof setTimeout> | undefined
let repeatTimer: ReturnType<typeof setTimeout> | undefined
let scenePulseTimer: ReturnType<typeof setTimeout> | undefined
let cleanupCoverMorph: (() => void) | undefined
watch(() => player.repeat, () => {
  if (!appearance.effectiveMotionUi) return
  isRepeatPulsing.value = true
  clearTimeout(repeatTimer)
  repeatTimer = setTimeout(() => { isRepeatPulsing.value = false }, 380)
})
const current = computed(() => player.current!)
const entry = computed(() => player.queue[player.index])
const dialog = ref<HTMLDialogElement>()
const stage = ref<HTMLElement>()
const artworkSlotRef = ref<HTMLElement>()
const infoSlotRef = ref<HTMLElement>()
const isSeeking = ref(false)
let seekPointerId: number | null = null
let flipAnimations: Animation[] = []
const { available: mobileAvailable, active: mobile, turned, enter, leave } = useMobileBigPicture(computed(() => player.playing && !player.buffering))
provide(turnedPlayerKey, turned)
const fullscreenError = ref('')
const fullscreenAvailable = ref(false)
const viewport = ref({ width: 0, height: 0 })
const measure = () => { viewport.value = { width: window.innerWidth, height: window.innerHeight } }
/**
 * Wide screens show the lyrics beside the song (split). Narrow screens (the iPhone) open on the artwork
 * (cover) and switch to the lyrics under a compact header (stacked) with the lyrics button; the choice is remembered.
 * Big Picture keeps the lyrics column only for synced lyrics (bigPictureLyrics); otherwise the song stays alone in
 * the centre over the same dock (`is-docked`).
 */
const lyricsPane = ref(true)
// Music videos: offered for YouTube songs with a clip. In video mode a clip (or its final failure notice) takes the
// whole player as a video player (MusicVideoStage) instead of the song layout, Escenas included.
const musicVideo = useMusicVideo(computed(() => player.expanded))
const videoStage = computed(() => player.videoMode && player.queue[player.index]?.source === 'youtube'
  && (!!musicVideo.src.value || musicVideo.pending.value || !!musicVideo.restricted.value || (musicVideo.failed.value && musicVideo.reachable.value)))
// The first answer after opening is applied directly; later changes slide the song (BIG_PICTURE.layoutMs).
const layoutSlides = ref(false)
let lyricsAnswered = false
const wide = computed(() => mobile.value || immersiveLayout(viewport.value.width, viewport.value.height, true) === 'split')
/**
 * «Escenas» Big Picture: a generative scene replaces the ambient background. With synced lyrics the song is sung
 * word by word over it, so the cover, title and lyrics column give way to the kinetic stack over the docked controls.
 */
const scenes = computed(() => bigPicture.value && appearance.bigPictureStyle === 'scenes' && !videoStage.value)
const scenesLines = computed(() => scenes.value && lyricsPane.value && lyrics.result?.status === 'synced' ? lyrics.result.lines : null)
const showLyrics = computed(() => (wide.value || appearance.immersiveLyrics) && (!bigPicture.value || lyricsPane.value) && !scenesLines.value)
const layout = computed(() => mobile.value ? (showLyrics.value ? 'split' : 'cover') : immersiveLayout(viewport.value.width, viewport.value.height, showLyrics.value))
const docked = computed(() => bigPicture.value && wide.value && layout.value === 'cover')
const menu = ref<LibraryItem | null>(null)
const sceneMenuOpen = ref(false)
type ScenesStudioTab = 'scenes' | 'blend' | 'color' | 'style'
const sceneStudioTab = ref<ScenesStudioTab>('scenes')
const activeSceneName = ref<WebSceneName>('aurora')
const sceneSwatchPulsing = ref(false)
const scenePickerRef = ref<HTMLElement>()
const scenePickerButtonRef = ref<HTMLButtonElement>()
const scenePickerLabel = computed(() => {
  if (appearance.scenesBlendMode !== 'none') {
    const primary = appearance.bigPictureSceneMode === 'single'
      ? t(`player.scenes.${appearance.bigPictureSingleScene}`)
      : t(`player.scenes.${activeSceneName.value}`)
    return `${primary} + ${t(`player.scenes.${appearance.scenesBlendScene}`)}`
  }
  if (appearance.bigPictureSceneMode === 'auto') return t('player.sceneAuto')
  if (appearance.bigPictureSceneMode === 'custom') return t('player.sceneCustomShort', { count: appearance.bigPictureScenePool.length })
  return t(`player.scenes.${appearance.bigPictureSingleScene}`)
})
watch(activeSceneName, (_, previous) => {
  if (!previous || !appearance.effectiveMotionUi || prefersReducedMotion()) return
  sceneSwatchPulsing.value = true
  clearTimeout(scenePulseTimer)
  scenePulseTimer = setTimeout(() => { sceneSwatchPulsing.value = false }, 650)
})
const queueDrawer = ref<QueueDrawerState>('closed')
const queueDrawerOpen = computed(() => !videoStage.value && queueDrawer.value !== 'closed')
const videoQueueRevealed = ref(false)
const videoStageRef = ref<{ queueRevealed: boolean; toggleQueueScroll: () => void; scrollToTop: () => void }>()
const drawerComp = ref<{ drawerRef?: HTMLElement; chevronRef?: HTMLButtonElement }>()
const drawerEl = computed(() => drawerComp.value?.drawerRef)
const columnBounds = ref<{ right: number, bottom: number } | null>(null)
const { enabled: bigPicture, desktop, idle, scene, sceneEntry, sceneKey, card, cardDismissing, countdown, announcement, ambient, cardStyle, flyingStyle, morphing, switching, handlers, locateCard } = useBigPicture(dialog, computed(() => !!menu.value || queueDrawerOpen.value || videoQueueRevealed.value || sceneMenuOpen.value), { root: stage, active: mobile, turned }, columnBounds)
const { dragOffset: drawerDragOffset, dragging: drawerDragging, stageHandlers: drawerStageHandlers } = useQueueDrawerGestures({
  state: queueDrawer,
  disabled: computed(() => !!menu.value || videoStage.value),
  allowPeek: computed(() => wide.value && !mobile.value),
  turned,
  drawerEl,
  onActivity: () => handlers.onPointermove?.(),
})
watch([layout, docked], locateCard, { flush: 'post' })
const displayed = computed(() => scene.value || current.value)
const mixVis = ref<MixCrossVisibility>({
  active: false,
  hideCover: false,
  hideInfo: false,
  hideLyrics: false,
  landed: false,
})
// A held expansion keeps the outgoing scene, so its layout waits until the new song is on screen.
watch(() => [lyrics.result?.status ?? null, lyrics.loading, morphing.value || mixVis.value.active] as const, ([status, loading, holding]) => {
  if (holding) return
  layoutSlides.value = lyricsAnswered
  lyricsPane.value = bigPictureLyrics(status, loading, lyricsPane.value)
  if (!loading) lyricsAnswered = true
}, { immediate: true })
const lyricsPaneMotion = () => bigPicture.value && layoutSlides.value && !prefersReducedMotion()
// Every large cover animates, phones included; the 56 px cover of the stacked layout stays static.
const motion = useMotionArt(computed(() => layout.value !== 'stacked' && !videoStage.value), sceneEntry)
const modeSwitch = computed(() => musicVideo.available.value)
const preparation = useVideoPreparation()
function chooseMode(video: boolean) {
  if (video) preparation.prepare(player.currentVideoMatch?.videoId)
  player.setVideoMode(video)
}
// Switching between the song layout and the video player replaces the control that had focus: hand it to the new
// «Canción | Vídeo» switch so keyboard and VoiceOver users stay in the player.
watch(videoStage, (isVideo) => {
  if (isVideo) queueDrawer.value = 'closed'
  else videoQueueRevealed.value = false
  void nextTick(() => {
    const root = dialog.value, focused = document.activeElement
    if (!root || (focused && focused !== root && root.contains(focused))) return
    const choice = root.querySelector<HTMLElement>('.playback-mode [aria-checked="true"]')
    if (choice) choice.focus({ preventScroll: true })
    else root.focus({ preventScroll: true })
  })
})
function onModeKey(event: KeyboardEvent) {
  if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(event.key)) return
  event.preventDefault()
  // currentTarget is cleared once dispatch ends; keep the group for the focus move.
  const group = event.currentTarget as HTMLElement
  chooseMode(!player.videoMode)
  void nextTick(() => group.querySelector<HTMLElement>('[aria-checked="true"]')?.focus())
}
const lyricsAnchorOffset = useBigPicturePresentation(dialog, desktop, idle, computed(() => !!card.value), computed(() => morphing.value || mixVis.value.active), layout, layoutSlides, columnBounds)
const progress = computed(() => Number.isFinite(player.duration) && player.duration > 0 ? Math.max(0, Math.min(100, player.position / player.duration * 100)) : 0)
const portraitPhone = computed(() => phone.value && !bigPicture.value && viewport.value.height >= viewport.value.width)
function onMixVisibility(state: MixCrossVisibility) {
  mixVis.value = state
}

function favoriteCurrent() {
  if (!current.value.favorite && appearance.effectiveMotionUi) {
    isHeartPopping.value = true
    clearTimeout(heartTimer)
    heartTimer = setTimeout(() => { isHeartPopping.value = false }, 460)
    showToast(t('player.favorite'), 'heart')
  }
  if (entry.value?.source === 'youtube') void library.favoriteYouTube(entry.value.song)
  else void library.favorite(current.value.id)
}
async function fullscreen() {
  // The Fullscreen API excludes <dialog>; keep the modal over the fullscreen document on desktop.
  try { await (bigPicture.value ? document.documentElement : dialog.value)?.requestFullscreen(); fullscreenError.value = '' }
  catch { fullscreenError.value = t('player.fullscreenUnavailable') }
}
/** Queue opens as a slide-up drawer over the expanded player instead of leaving Big Picture. */
function openQueue() {
  queueDrawer.value = nextQueueDrawerState(queueDrawer.value, 'toggle')
}
function onQueueChevron() {
  queueDrawer.value = nextQueueDrawerState(queueDrawer.value, 'chevron')
}
function closeQueueDrawer() {
  queueDrawer.value = nextQueueDrawerState(queueDrawer.value, 'close')
}
function toggleBigPictureStyle() { appearance.bigPictureStyle = appearance.bigPictureStyle === 'scenes' ? 'classic' : 'scenes' }
function chooseSceneMode(mode: BigPictureSceneMode) {
  appearance.setBigPictureSceneMode(mode)
  sceneMenuOpen.value = false
  void nextTick(() => scenePickerButtonRef.value?.focus({ preventScroll: true }))
}
function chooseSingleScene(name: WebSceneName) {
  appearance.selectSingleBigPictureScene(name)
  sceneMenuOpen.value = false
  void nextTick(() => scenePickerButtonRef.value?.focus({ preventScroll: true }))
}
function onOutsideScenePointer(event: PointerEvent) {
  const target = event.target
  if (target instanceof Node && scenePickerRef.value?.contains(target)) return
  sceneMenuOpen.value = false
}
watch(sceneMenuOpen, (open) => {
  if (open) sceneStudioTab.value = 'scenes'
  if (!import.meta.client) return
  if (open) document.addEventListener('pointerdown', onOutsideScenePointer, true)
  else document.removeEventListener('pointerdown', onOutsideScenePointer, true)
})
watch(scenes, (value) => { if (!value) sceneMenuOpen.value = false })
watch(() => player.expanded, (open) => { if (!open) sceneMenuOpen.value = false })
function openMenu() { if (entry.value) menu.value = { ...current.value, entry: entry.value } }
function close() {
  sceneMenuOpen.value = false
  player.expanded = false
}
function onNativeClose() { if (!dialog.value?.open) close() }
function cancel(event: Event) {
  if (event.target !== dialog.value) return
  event.preventDefault()
  if (wasQueueDragEscape()) return
  if (sceneMenuOpen.value) {
    sceneMenuOpen.value = false
    void nextTick(() => scenePickerButtonRef.value?.focus({ preventScroll: true }))
    return
  }
  if (videoStage.value && (videoQueueRevealed.value || videoStageRef.value?.queueRevealed)) {
    videoStageRef.value?.scrollToTop()
    return
  }
  if (queueDrawerOpen.value) { queueDrawer.value = nextQueueDrawerState(queueDrawer.value, 'escape'); return }
  if (mobile.value) leave()
  else close()
}
function escape(event: KeyboardEvent) {
  if (menu.value || wasQueueDragEscape()) return
  if (sceneMenuOpen.value) {
    event.preventDefault()
    sceneMenuOpen.value = false
    void nextTick(() => scenePickerButtonRef.value?.focus({ preventScroll: true }))
    return
  }
  if (videoStage.value && (videoQueueRevealed.value || videoStageRef.value?.queueRevealed)) {
    event.preventDefault()
    videoStageRef.value?.scrollToTop()
    return
  }
  if (queueDrawerOpen.value) {
    event.preventDefault()
    queueDrawer.value = nextQueueDrawerState(queueDrawer.value, 'escape')
    return
  }
  event.preventDefault()
  if (mobile.value) leave()
  else close()
}
function turnedSeek(event: PointerEvent) {
  if (!turned.value) return
  const input = event.currentTarget as HTMLInputElement
  if (event.type === 'pointerdown') input.setPointerCapture(event.pointerId)
  else if (!input.hasPointerCapture(event.pointerId)) return
  event.preventDefault()
  const rect = input.getBoundingClientRect()
  if (rect.height) player.seek(Math.max(0, Math.min(1, (event.clientY - rect.top) / rect.height)) * Number(input.max))
}
function onSeekPointerDown(event: PointerEvent) {
  turnedSeek(event)
  if (!turned.value && event.isPrimary && event.button === 0) {
    seekPointerId = event.pointerId
    isSeeking.value = true
  }
}
function onSeekPointerEnd(event: PointerEvent) {
  if (seekPointerId === event.pointerId) {
    seekPointerId = null
    isSeeking.value = false
  }
}
function clearFlipAnimations() {
  for (const anim of flipAnimations) anim.cancel()
  flipAnimations = []
}
watch(layout, (next, prev) => {
  if (!phone.value || mobile.value || !appearance.effectiveMotionUi || prefersReducedMotion()) return
  if (!((prev === 'cover' && next === 'stacked') || (prev === 'stacked' && next === 'cover'))) return
  const artEl = artworkSlotRef.value
  const infoEl = infoSlotRef.value
  const prevArt = artEl?.getBoundingClientRect()
  const prevInfo = infoEl?.getBoundingClientRect()
  void nextTick(() => {
    clearFlipAnimations()
    if (artEl && prevArt && prevArt.width > 0 && prevArt.height > 0 && typeof artEl.animate === 'function') {
      const nextArt = artEl.getBoundingClientRect()
      if (nextArt.width > 0 && nextArt.height > 0) {
        const dx = prevArt.left - nextArt.left
        const dy = prevArt.top - nextArt.top
        const sx = prevArt.width / nextArt.width
        const sy = prevArt.height / nextArt.height
        artEl.style.transformOrigin = 'top left'
        const anim = artEl.animate(
          [{ transform: `translate3d(${dx}px, ${dy}px, 0) scale(${sx}, ${sy})` }, { transform: 'none' }],
          { duration: 360, easing: MOTION_EASE_SPRING },
        )
        anim.onfinish = () => { artEl.style.transformOrigin = '' }
        anim.oncancel = () => { artEl.style.transformOrigin = '' }
        flipAnimations.push(anim)
      }
    }
    if (infoEl && prevInfo && prevInfo.width > 0 && typeof infoEl.animate === 'function') {
      const nextInfo = infoEl.getBoundingClientRect()
      if (nextInfo.width > 0) {
        const dx = prevInfo.left - nextInfo.left
        const dy = prevInfo.top - nextInfo.top
        const anim = infoEl.animate(
          [{ transform: `translate3d(${dx}px, ${dy}px, 0)` }, { transform: 'none' }],
          { duration: 360, easing: MOTION_EASE_SPRING },
        )
        flipAnimations.push(anim)
      }
    }
  })
}, { flush: 'pre' })
function dismissFromDrag(release?: { offset: number; velocity: number }) {
  if (dialog.value && release) dialog.value.dataset.dismissVelocity = String(release.velocity)
  close()
}
const drag = useSheetDrag(dialog, dismissFromDrag)
onMounted(() => {
  measure(); window.addEventListener('resize', measure)
  fullscreenAvailable.value = !!document.fullscreenEnabled
  lyrics.panelOpen = false
  dialog.value?.showModal()
  const origin = consumeCoverOrigin()
  if (origin && !mobile.value && !phone.value && appearance.effectiveMotionUi) {
    void nextTick(() => {
      const art = dialog.value?.querySelector<HTMLElement>('.immersive-artwork')
      if (art) cleanupCoverMorph = morphCoverClone(origin.rect, art, origin.src, origin.palette)
    })
  }
})
onBeforeUnmount(() => {
  clearTimeout(heartTimer)
  clearTimeout(repeatTimer)
  clearTimeout(scenePulseTimer)
  clearFlipAnimations()
  isSeeking.value = false
  seekPointerId = null
  cleanupCoverMorph?.()
  document.removeEventListener('pointerdown', onOutsideScenePointer, true)
  window.removeEventListener('resize', measure)
  if (!mobileAvailable.value && document.fullscreenElement) void document.exitFullscreen().catch(() => {})
})
</script>

<template>
  <dialog ref="dialog" v-bind="handlers" :class="{ 'motion-paused': !player.playing || !appearance.effects, 'big-picture': bigPicture, 'mobile-picture': mobile, 'picture-turned': turned, 'is-idle': idle, 'is-morphing': morphing, 'is-switching': switching, 'has-next-card': !!card, 'is-video-stage': videoStage, 'has-queue-drawer': queueDrawerOpen, 'is-mix-scene': mixVis.active, 'is-mix-cover-hidden': mixVis.hideCover, 'is-mix-info-hidden': mixVis.hideInfo, 'is-mix-lyrics-hidden': mixVis.hideLyrics, 'is-mix-landed': mixVis.landed }" :data-controls="idle ? 'compact' : 'full'" class="immersive" :aria-label="t('player.expandedDialog')" tabindex="-1" autofocus @close="onNativeClose" @cancel="cancel" @keydown.esc="escape">
  <div ref="stage" class="picture-stage" v-bind="drawerStageHandlers">
    <AmbientCanvas ref="ambient" :artwork="displayed.artwork" :palette="displayed.palette" :playing="player.playing && !scenes && !videoStage" :lyrics-scrim="layout === 'split' ? AMBIENT.lyricsScrim : 0" :scrim-eases="layoutSlides" />
    <BigPictureScenes v-if="scenes" :track-id="displayed.id" :lines="scenesLines" :artwork="displayed.artwork" :palette="displayed.palette" :playing="player.playing" :scene-mode="appearance.bigPictureSceneMode" :single-scene="appearance.bigPictureSingleScene" :scene-pool="appearance.bigPictureScenePool" :blend-mode="appearance.scenesBlendMode" :blend-scene="appearance.scenesBlendScene" :blend-balance="appearance.scenesBlendBalance" :color-grade="appearance.scenesColorGrade" :layout="appearance.scenesLayout" :typography="appearance.scenesTypography" :motion-style="appearance.scenesMotionStyle" :motion-speed="appearance.scenesMotionSpeed" :show-context-line="appearance.scenesContextLine" @scene-change="activeSceneName = $event" />
    <MusicVideoStage v-if="videoStage" ref="videoStageRef" :src="musicVideo.src.value" :pending="musicVideo.pending.value" :restricted="musicVideo.restricted.value" :failed="musicVideo.failed.value" :fullscreen-available="!mobileAvailable && fullscreenAvailable" :fullscreen-error="fullscreenError" :drag="mobile ? {} : drag" :menu-open="!!menu" @close="mobile ? leave() : close()" @menu="openMenu" @fullscreen="fullscreen" @favorite="favoriteCurrent" @failed="musicVideo.markFailed" @mode="chooseMode" @queue-revealed-change="videoQueueRevealed = $event" />
    <div v-else class="immersive-content" :class="[`layout-${layout}`, { 'is-docked': docked, 'is-cover-paused': appearance.effectiveMotionUi && !player.playing, 'is-scenes-lyrics': !!scenesLines, 'is-scenes-stage': scenes && !scenesLines }]" :data-layout="layout" :data-hud-style="scenes ? appearance.scenesHudStyle : undefined">
      <header v-bind="mobile ? {} : drag" :inert="bigPicture && idle && !scenesLines">
        <button v-if="!mobile" class="icon-button" :inert="bigPicture && idle" :aria-label="t('player.closeExpanded')" @click="close"><OIcon name="down" :size="26" /></button>
        <button v-else class="icon-button picture-toggle" :inert="bigPicture && idle" :aria-label="t('player.exitBigPicture')" @click="leave"><OIcon name="minimize" /></button>
        <span class="immersive-handle" aria-hidden="true" />
        <div v-if="modeSwitch" class="playback-mode" role="radiogroup" :inert="bigPicture && idle" :aria-label="t('player.playbackMode')" @keydown="onModeKey">
          <button type="button" role="radio" :aria-checked="!player.videoMode" :tabindex="player.videoMode ? -1 : 0" @click="chooseMode(false)">{{ t('player.modeSong') }}</button>
          <button type="button" role="radio" :aria-checked="player.videoMode" :tabindex="player.videoMode ? 0 : -1"
            @pointerenter="preparation.schedule(player.currentVideoMatch?.videoId, $event)" @pointerleave="preparation.cancel"
            @click="chooseMode(true)">{{ t('player.modeVideo') }}</button>
        </div>
        <div
          v-if="scenesLines"
          class="scenes-header-track"
          :class="[`is-hud-${appearance.scenesHudStyle}`, { 'is-hide-idle': !appearance.scenesHudInIdle, 'is-seeking': isSeeking && appearance.effectiveMotionUi }]"
          :data-hud-style="appearance.scenesHudStyle"
          :inert="bigPicture && idle && !appearance.scenesHudInIdle"
          data-testid="scenes-header-track"
          @pointerdown.stop
        >
          <div class="scenes-header-track-main">
            <AlbumCover class="scenes-mini-cover" :src="displayed.artwork" :title="displayed.album" :palette="displayed.palette" :size="128" aria-hidden="true" />
            <div class="scenes-header-track-copy">
              <h1>{{ displayed.title }}</h1>
              <p>{{ displayed.artist }}</p>
            </div>
            <button
              class="icon-button scenes-header-heart"
              :class="{ active: current.favorite, 'is-heart-popping': isHeartPopping }"
              :disabled="!library.connected"
              :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')"
              :aria-pressed="current.favorite"
              @click="favoriteCurrent"
            ><OIcon name="heart" :size="20" /></button>
          </div>
          <div class="scenes-header-progress" :style="{ '--progress': progress / 100 }">
            <div class="scenes-header-progress-track" aria-hidden="true">
              <span class="scenes-header-progress-fill" />
            </div>
            <input
              type="range"
              class="scenes-header-progress-input"
              :aria-label="t('player.songProgress')"
              :aria-valuetext="t('player.seekValue', { current: formatTime(player.position), total: formatTime(player.duration) })"
              min="0"
              :max="Number.isFinite(player.duration) ? player.duration : 0"
              :value="player.position"
              step="0.1"
              @pointerdown.stop="onSeekPointerDown"
              @pointermove="turnedSeek"
              @pointerup="onSeekPointerEnd"
              @pointercancel="onSeekPointerEnd"
              @lostpointercapture="onSeekPointerEnd"
              @input="player.seek(Number(($event.target as HTMLInputElement).value))"
            >
          </div>
        </div>
        <div class="immersive-header-tools" :inert="bigPicture && idle">
          <div v-if="scenes" ref="scenePickerRef" class="scenes-picker">
            <button
              ref="scenePickerButtonRef"
              type="button"
              class="scenes-picker-button"
              :aria-label="t('player.chooseScene')"
              aria-haspopup="menu"
              :aria-expanded="sceneMenuOpen"
              @click.stop="sceneMenuOpen = !sceneMenuOpen"
            >
              <span class="scenes-swatch-pair" aria-hidden="true">
                <span class="scenes-swatch" :class="{ 'is-pulsing': sceneSwatchPulsing }" :style="{ background: SCENE_SWATCHES[activeSceneName] }" />
                <span v-if="appearance.scenesBlendMode !== 'none'" class="scenes-swatch scenes-swatch-blend" :style="{ background: SCENE_SWATCHES[appearance.scenesBlendScene] }" />
              </span>
              <span>{{ scenePickerLabel }}</span>
            </button>
            <div v-if="sceneMenuOpen" class="scenes-menu is-studio" role="menu" :aria-label="t('player.chooseScene')" @pointerdown.stop>
              <div class="scenes-studio-tabs" role="tablist" :aria-label="t('player.chooseScene')">
                <button
                  type="button"
                  role="tab"
                  class="scenes-studio-tab"
                  :class="{ 'is-active': sceneStudioTab === 'scenes' }"
                  :aria-selected="sceneStudioTab === 'scenes'"
                  data-testid="studio-tab-scenes"
                  @click="sceneStudioTab = 'scenes'"
                >
                  {{ t('player.scenesStudio.tabs.scenes') }}
                </button>
                <button
                  type="button"
                  role="tab"
                  class="scenes-studio-tab"
                  :class="{ 'is-active': sceneStudioTab === 'blend' }"
                  :aria-selected="sceneStudioTab === 'blend'"
                  data-testid="studio-tab-blend"
                  @click="sceneStudioTab = 'blend'"
                >
                  {{ t('player.scenesStudio.tabs.blend') }}
                </button>
                <button
                  type="button"
                  role="tab"
                  class="scenes-studio-tab"
                  :class="{ 'is-active': sceneStudioTab === 'color' }"
                  :aria-selected="sceneStudioTab === 'color'"
                  data-testid="studio-tab-color"
                  @click="sceneStudioTab = 'color'"
                >
                  {{ t('player.scenesStudio.tabs.color') }}
                </button>
                <button
                  type="button"
                  role="tab"
                  class="scenes-studio-tab"
                  :class="{ 'is-active': sceneStudioTab === 'style' }"
                  :aria-selected="sceneStudioTab === 'style'"
                  data-testid="studio-tab-style"
                  @click="sceneStudioTab = 'style'"
                >
                  {{ t('player.scenesStudio.tabs.style') }}
                </button>
              </div>
              <div class="scenes-studio-panel">
                <template v-if="sceneStudioTab === 'scenes'">
                  <div class="scenes-quick-presets">
                    <button
                      v-for="preset in SCENES_STUDIO_PRESETS"
                      :key="preset.id"
                      type="button"
                      class="scenes-mini-chip"
                      :class="{ 'is-selected': appearance.activeScenesStudioPreset === preset.id }"
                      :data-testid="`popover-preset-${preset.id}`"
                      @click="appearance.applyScenesStudioPreset(preset.id)"
                    >
                      <span class="scenes-swatch" :style="{ background: preset.previewColors[0] }" aria-hidden="true" />
                      <span>{{ t(`player.scenesStudio.presets.${preset.id}.name`) }}</span>
                    </button>
                  </div>
                  <div class="scenes-menu-divider" role="separator" />
                  <button
                    type="button"
                    class="scenes-menu-item"
                    :class="{ 'is-active': appearance.bigPictureSceneMode === 'auto' }"
                    role="menuitemradio"
                    :aria-checked="appearance.bigPictureSceneMode === 'auto'"
                    @click="chooseSceneMode('auto')"
                  >
                    <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[activeSceneName] }" aria-hidden="true" />
                    <span>{{ t('settings.playbackAndAppearance.sceneModeAuto') }}</span>
                    <OIcon v-if="appearance.bigPictureSceneMode === 'auto'" name="check" :size="15" />
                  </button>
                  <button
                    type="button"
                    class="scenes-menu-item"
                    :class="{ 'is-active': appearance.bigPictureSceneMode === 'custom' }"
                    role="menuitemradio"
                    :aria-checked="appearance.bigPictureSceneMode === 'custom'"
                    @click="chooseSceneMode('custom')"
                  >
                    <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[activeSceneName] }" aria-hidden="true" />
                    <span>{{ t('player.sceneCustom') }}</span>
                    <span class="scenes-menu-badge">{{ appearance.bigPictureScenePool.length }}/{{ WEB_SCENES.length }}</span>
                    <OIcon v-if="appearance.bigPictureSceneMode === 'custom'" name="check" :size="15" />
                  </button>
                  <div class="scenes-menu-divider" role="separator" />
                  <button
                    v-for="name in WEB_SCENES"
                    :key="name"
                    type="button"
                    class="scenes-menu-item"
                    :class="{ 'is-active': appearance.bigPictureSceneMode === 'single' && appearance.bigPictureSingleScene === name }"
                    role="menuitemradio"
                    :aria-checked="appearance.bigPictureSceneMode === 'single' && appearance.bigPictureSingleScene === name"
                    @click="chooseSingleScene(name)"
                  >
                    <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[name] }" aria-hidden="true" />
                    <span>{{ t(`player.scenes.${name}`) }}</span>
                    <OIcon v-if="appearance.bigPictureSceneMode === 'single' && appearance.bigPictureSingleScene === name" name="check" :size="15" />
                  </button>
                  <div class="scenes-menu-divider" role="separator" />
                  <button
                    type="button"
                    class="scenes-menu-item scenes-menu-toggle"
                    :class="{ 'is-active': appearance.scenesContextLine }"
                    role="menuitemcheckbox"
                    :aria-checked="appearance.scenesContextLine"
                    @click="appearance.scenesContextLine = !appearance.scenesContextLine"
                  >
                    <span>{{ t('player.scenesContextLine') }}</span>
                    <OIcon v-if="appearance.scenesContextLine" name="check" :size="15" />
                  </button>
                </template>

                <template v-else-if="sceneStudioTab === 'blend'">
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.blendMode') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.blendMode')">
                      <button
                        v-for="mode in SCENES_BLEND_MODES"
                        :key="mode"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesBlendMode === mode }"
                        :aria-checked="appearance.scenesBlendMode === mode"
                        :data-testid="`popover-blend-${mode}`"
                        @click="appearance.scenesBlendMode = mode"
                      >
                        {{ t(`player.scenesStudio.blendModes.${mode}`) }}
                      </button>
                    </div>
                  </div>
                  <template v-if="appearance.scenesBlendMode !== 'none'">
                    <div class="scenes-control-group">
                      <span class="scenes-control-label">{{ t('player.scenesStudio.blendScene') }}</span>
                      <div class="scenes-mini-chips is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.blendScene')">
                        <button
                          v-for="name in WEB_SCENES"
                          :key="name"
                          type="button"
                          role="radio"
                          class="scenes-mini-chip"
                          :class="{ 'is-selected': appearance.scenesBlendScene === name }"
                          :aria-checked="appearance.scenesBlendScene === name"
                          :data-testid="`popover-blend-target-${name}`"
                          @click="appearance.scenesBlendScene = name"
                        >
                          <span class="scenes-swatch" :style="{ background: SCENE_SWATCHES[name] }" aria-hidden="true" />
                          <span>{{ t(`player.scenes.${name}`) }}</span>
                        </button>
                      </div>
                    </div>
                    <div class="scenes-control-group">
                      <div class="scenes-slider-row">
                        <span class="scenes-control-label">{{ t('player.scenesStudio.blendBalance') }}</span>
                        <span class="scenes-slider-value">{{ Math.round(appearance.scenesBlendBalance * 100) }}%</span>
                      </div>
                      <input
                        type="range"
                        class="scenes-range"
                        data-testid="popover-blend-balance"
                        :aria-label="t('player.scenesStudio.blendBalance')"
                        min="15"
                        max="85"
                        step="1"
                        :value="Math.round(appearance.scenesBlendBalance * 100)"
                        @input="appearance.scenesBlendBalance = Number(($event.target as HTMLInputElement).value) / 100"
                      >
                    </div>
                  </template>
                </template>

                <template v-else-if="sceneStudioTab === 'color'">
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.colorMode') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.colorMode')">
                      <button
                        v-for="mode in SCENES_COLOR_MODES"
                        :key="mode"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesColorMode === mode }"
                        :aria-checked="appearance.scenesColorMode === mode"
                        :data-testid="`popover-color-mode-${mode}`"
                        @click="appearance.scenesColorMode = mode"
                      >
                        {{ t(`player.scenesStudio.colorModes.${mode}`) }}
                      </button>
                    </div>
                  </div>
                  <div v-if="appearance.scenesColorMode === 'preset'" class="scenes-color-presets is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.colorModes.preset')">
                    <button
                      v-for="id in SCENES_COLOR_PRESETS"
                      :key="id"
                      type="button"
                      role="radio"
                      class="scenes-color-card"
                      :class="{ 'is-selected': appearance.scenesColorPreset === id }"
                      :aria-checked="appearance.scenesColorPreset === id"
                      :data-testid="`popover-color-preset-${id}`"
                      @click="appearance.scenesColorPreset = id"
                    >
                      <span class="scenes-color-swatches" aria-hidden="true">
                        <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].primary }" />
                        <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].secondary }" />
                        <span :style="{ background: SCENES_COLOR_PRESET_SWATCHES[id].deep }" />
                      </span>
                      <span>{{ t(`player.scenesStudio.colorPresets.${id}`) }}</span>
                    </button>
                  </div>
                  <div v-else-if="appearance.scenesColorMode === 'custom'" class="scenes-custom-colors is-compact">
                    <label class="scenes-color-field">
                      <span>{{ t('player.scenesStudio.customPrimary') }}</span>
                      <input
                        type="color"
                        data-testid="popover-custom-primary"
                        :aria-label="t('player.scenesStudio.customPrimary')"
                        :value="appearance.scenesCustomPrimary"
                        @input="appearance.scenesCustomPrimary = ($event.target as HTMLInputElement).value"
                      >
                      <code>{{ appearance.scenesCustomPrimary.toUpperCase() }}</code>
                    </label>
                    <label class="scenes-color-field">
                      <span>{{ t('player.scenesStudio.customSecondary') }}</span>
                      <input
                        type="color"
                        data-testid="popover-custom-secondary"
                        :aria-label="t('player.scenesStudio.customSecondary')"
                        :value="appearance.scenesCustomSecondary"
                        @input="appearance.scenesCustomSecondary = ($event.target as HTMLInputElement).value"
                      >
                      <code>{{ appearance.scenesCustomSecondary.toUpperCase() }}</code>
                    </label>
                    <div class="scenes-harmony-row">
                      <button
                        v-for="harmony in SCENES_HARMONIES"
                        :key="harmony"
                        type="button"
                        class="scenes-harmony-btn"
                        :data-testid="`popover-harmony-${harmony}`"
                        @click="appearance.applyScenesHarmony(harmony)"
                      >
                        {{ t(`player.scenesStudio.harmonies.${harmony}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <div class="scenes-slider-row">
                      <span class="scenes-control-label">{{ t('player.scenesStudio.hueShift') }}</span>
                      <span class="scenes-slider-value">{{ appearance.scenesHueShift > 0 ? `+${appearance.scenesHueShift}` : appearance.scenesHueShift }}°</span>
                    </div>
                    <input
                      type="range"
                      class="scenes-range"
                      data-testid="popover-hue-shift"
                      :aria-label="t('player.scenesStudio.hueShift')"
                      min="-60"
                      max="60"
                      step="1"
                      :value="appearance.scenesHueShift"
                      @input="appearance.scenesHueShift = Number(($event.target as HTMLInputElement).value)"
                    >
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.intensity') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.intensity')">
                      <button
                        v-for="level in SCENES_COLOR_INTENSITIES"
                        :key="level"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesColorIntensity === level }"
                        :aria-checked="appearance.scenesColorIntensity === level"
                        :data-testid="`popover-intensity-${level}`"
                        @click="appearance.scenesColorIntensity = level"
                      >
                        {{ t(`player.scenesStudio.intensities.${level}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.atmosphere') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.atmosphere')">
                      <button
                        v-for="atm in SCENES_ATMOSPHERES"
                        :key="atm"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesAtmosphere === atm }"
                        :aria-checked="appearance.scenesAtmosphere === atm"
                        :data-testid="`popover-atmosphere-${atm}`"
                        @click="appearance.scenesAtmosphere = atm"
                      >
                        {{ t(`player.scenesStudio.atmospheres.${atm}`) }}
                      </button>
                    </div>
                  </div>
                </template>

                <template v-else>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.layout') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.layout')">
                      <button
                        v-for="item in SCENES_LAYOUTS"
                        :key="item"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesLayout === item }"
                        :aria-checked="appearance.scenesLayout === item"
                        :data-testid="`popover-layout-${item}`"
                        @click="appearance.scenesLayout = item"
                      >
                        {{ t(`player.scenesStudio.layouts.${item}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.typography') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.typography')">
                      <button
                        v-for="item in SCENES_TYPOGRAPHIES"
                        :key="item"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesTypography === item }"
                        :aria-checked="appearance.scenesTypography === item"
                        :data-testid="`popover-typography-${item}`"
                        @click="appearance.scenesTypography = item"
                      >
                        {{ t(`player.scenesStudio.typographies.${item}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.motionStyle') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.motionStyle')">
                      <button
                        v-for="item in SCENES_MOTION_STYLES"
                        :key="item"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesMotionStyle === item }"
                        :aria-checked="appearance.scenesMotionStyle === item"
                        :data-testid="`popover-motion-style-${item}`"
                        @click="appearance.scenesMotionStyle = item"
                      >
                        {{ t(`player.scenesStudio.motionStyles.${item}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.motionSpeed') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.motionSpeed')">
                      <button
                        v-for="item in SCENES_MOTION_SPEEDS"
                        :key="item"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesMotionSpeed === item }"
                        :aria-checked="appearance.scenesMotionSpeed === item"
                        :data-testid="`popover-motion-speed-${item}`"
                        @click="appearance.scenesMotionSpeed = item"
                      >
                        {{ t(`player.scenesStudio.motionSpeeds.${item}`) }}
                      </button>
                    </div>
                  </div>
                  <div class="scenes-control-group">
                    <span class="scenes-control-label">{{ t('player.scenesStudio.hudStyle') }}</span>
                    <div class="scenes-segment is-compact" role="radiogroup" :aria-label="t('player.scenesStudio.hudStyle')">
                      <button
                        v-for="item in SCENES_HUD_STYLES"
                        :key="item"
                        type="button"
                        role="radio"
                        :class="{ 'is-active': appearance.scenesHudStyle === item }"
                        :aria-checked="appearance.scenesHudStyle === item"
                        :data-testid="`popover-hud-style-${item}`"
                        @click="appearance.scenesHudStyle = item"
                      >
                        {{ t(`player.scenesStudio.hudStyles.${item}`) }}
                      </button>
                    </div>
                  </div>
                  <button
                    type="button"
                    class="scenes-menu-item scenes-menu-toggle"
                    :class="{ 'is-active': appearance.scenesHudInIdle }"
                    role="menuitemcheckbox"
                    :aria-checked="appearance.scenesHudInIdle"
                    data-testid="popover-hud-idle"
                    @click="appearance.scenesHudInIdle = !appearance.scenesHudInIdle"
                  >
                    <span>{{ t('player.scenesStudio.hudInIdleShort') }}</span>
                    <OIcon v-if="appearance.scenesHudInIdle" name="check" :size="15" />
                  </button>
                  <button type="button" class="scenes-reset-btn" data-testid="popover-studio-reset" @click="appearance.resetScenesStudio()">
                    {{ t('player.scenesStudio.reset') }}
                  </button>
                </template>
              </div>
            </div>
          </div>
          <button v-if="bigPicture" class="icon-button toggle big-picture-style-toggle" :class="{ active: scenes }" :aria-label="t('player.toggleBigPictureStyle')" :aria-pressed="scenes" @click="toggleBigPictureStyle"><OIcon name="scenes" /></button>
          <button v-if="mobileAvailable && !mobile" class="icon-button picture-toggle" :aria-label="t('player.enterBigPicture')" @click="enter"><OIcon name="expand" /></button>
          <button v-else-if="!mobileAvailable && fullscreenAvailable" class="icon-button fullscreen-button" :aria-label="t('player.fullscreen')" @click="fullscreen"><OIcon name="expand" /></button>
          <button class="icon-button" :aria-label="t('player.expandedSongOptions')" @click="openMenu"><OIcon name="more" :size="24" /></button>
        </div>
      </header>
      <div v-show="!scenesLines" ref="artworkSlotRef" class="immersive-artwork-slot" :inert="mixVis.hideCover"><AlbumCover class="immersive-artwork" :src="displayed.artwork" :title="displayed.album" :palette="displayed.palette" v-bind="layout === 'cover' && !mobile ? drag : {}">
        <MotionArt v-if="motion.url.value" :key="motion.url.value" :src="motion.url.value" :playing="player.playing" @failed="motion.failed" />
      </AlbumCover>
      </div>
      <div v-if="!scenesLines" ref="infoSlotRef" class="immersive-info-slot" :inert="mixVis.hideInfo" v-bind="layout === 'stacked' && !mobile ? drag : {}"><div class="immersive-info"><div><h1>{{ displayed.title }}</h1><p>{{ displayed.artist }}</p></div><button class="icon-button" :class="{ active: current.favorite, 'is-heart-popping': isHeartPopping }" :disabled="!library.connected" :aria-label="current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="current.favorite" @click="favoriteCurrent"><OIcon name="heart" :size="25" /></button>
        <div v-if="bigPicture" class="immersive-mini" :aria-hidden="!idle"><div role="progressbar" :aria-label="t('player.songProgress')" :aria-valuenow="Math.round(progress)" aria-valuemin="0" aria-valuemax="100" :aria-valuetext="t('player.seekValue', { current: formatTime(player.position), total: formatTime(player.duration) })" class="mini-track"><span :style="{ transform: `scaleX(${progress / 100})` }" /></div><div class="mini-times"><span>{{ formatTime(player.position) }}</span><span>{{ formatTime(player.duration) }}</span></div></div>
      </div></div>
      <Transition name="lyrics-pane" :css="lyricsPaneMotion()" :duration="{ enter: BIG_PICTURE.layoutMs, leave: 250 }">
        <div v-if="layout !== 'cover'" class="immersive-lyrics-slot">
          <div class="immersive-lyrics" :inert="mixVis.hideLyrics" role="region" :aria-label="t('lyrics.title')">
            <LyricsPanel :key="bigPicture ? sceneKey : 'lyrics'" variant="immersive" :snap-on-load="bigPicture"
              :anchor="layout === 'split' ? .35 : .5" :depth="bigPicture" :big-picture="bigPicture"
              :changing-scene="morphing || switching" :anchor-offset="lyricsAnchorOffset" @retry="emit('retry')" />
          </div>
        </div>
      </Transition>
      <div class="immersive-seek" :class="{ 'is-seeking': isSeeking && appearance.effectiveMotionUi }" :inert="idle" :style="{ '--progress': `${progress}%` }"><input type="range" :aria-label="t('player.expandedSeek')" :aria-valuetext="formatTime(player.position)" min="0" :max="Number.isFinite(player.duration) ? player.duration : 0" :value="player.position" step="0.1" @pointerdown="onSeekPointerDown" @pointermove="turnedSeek" @pointerup="onSeekPointerEnd" @pointercancel="onSeekPointerEnd" @lostpointercapture="onSeekPointerEnd" @input="player.seek(Number(($event.target as HTMLInputElement).value))"><div><span>{{ formatTime(player.position) }}</span><span>{{ formatTime(player.duration) }}</span></div></div>
      <div class="immersive-transport transport" :inert="idle">
        <button class="icon-button toggle" :class="{ active: player.shuffle, smart: player.shuffleMode === 'smart' }" :data-shuffle-mode="player.shuffleMode" :title="shuffleLabel" :aria-label="shuffleLabel" :aria-pressed="player.shuffle" @click="player.toggleShuffle"><OIcon :name="shuffleIcon" :size="22" /></button>
        <button class="icon-button" :aria-label="t('player.expandedPrevious')" @click="player.advance(-1)"><OIcon name="previous" :size="30" /></button>
        <button class="play-button" :class="{ 'is-buffering': player.buffering }" :data-buffering="player.buffering ? 'true' : undefined" :aria-label="player.playing ? t('player.expandedPause') : t('player.expandedPlay')" @click="player.toggle"><PlayLoadingRing v-if="player.buffering" /><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="30" /></button>
        <button class="icon-button" :aria-label="t('player.expandedNext')" @click="player.advance(1)"><OIcon name="next" :size="30" /></button>
        <button class="icon-button toggle" :class="{ active: player.repeat !== 'off', 'is-repeat-pulsing': isRepeatPulsing }" :aria-label="t('player.expandedRepeat')" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="22" /></button>
      </div>
      <div class="immersive-footer" :inert="idle">
        <span><OIcon :name="downloads.readyIds.has(current.id) ? 'check' : 'headphones'" :size="16" />{{ downloads.readyIds.has(current.id) ? t('downloads.availableOffline') : current.format }}</span>
        <div class="immersive-tools">
          <button v-if="!wide && (!bigPicture || lyricsPane)" class="icon-button toggle" :class="{ active: showLyrics }" :aria-label="t('player.expandedLyrics')" :aria-pressed="showLyrics" @click="appearance.immersiveLyrics = !appearance.immersiveLyrics"><OIcon name="lyrics" /></button>
          <button class="icon-button toggle" :class="{ active: queueDrawerOpen }" :aria-label="t('player.expandedQueue')" :aria-pressed="queueDrawerOpen" @click="openQueue"><OIcon name="queue" /></button>
          <span class="immersive-volume"><OIcon name="volume" :size="18" /><input :aria-label="t('player.expandedVolume')" class="volume-slider" type="range" min="0" max="1" step="0.01" :value="player.volume" :aria-valuetext="`${Math.round(player.volume * 100)} %`" @input="player.setVolume(Number(($event.target as HTMLInputElement).value))"></span>
        </div>
      </div>
      <div class="immersive-queue-trigger" :inert="idle">
        <button
          type="button"
          class="queue-peek-chevron"
          :aria-label="t('player.showUpcoming')"
          :aria-expanded="queueDrawerOpen"
          @click="onQueueChevron"
        >
          <OIcon name="chevronUp" :size="20" />
        </button>
      </div>
      <p v-if="player.message || fullscreenError" class="notice" role="status">{{ player.message || fullscreenError }}</p>
    </div>
    <MixCrossScene
      :slot-el="artworkSlotRef"
      :stage-el="stage"
      :big-picture="bigPicture"
      :mobile="mobile"
      :turned="turned"
      :idle="idle"
      :scenes="scenes"
      :video-stage="videoStage"
      :portrait="portraitPhone"
      :layout="layout"
      @visibility="onMixVisibility"
    />
    <aside v-if="bigPicture && card?.track && cardStyle && !videoStage" class="next-card" :class="{ 'is-dismissing': cardDismissing }" :style="cardStyle" :aria-label="t('player.nextTrack')">
      <AlbumCover :src="card.track.artwork" :palette="card.track.palette" :size="1024" class="next-card-artwork" />
      <div class="next-card-copy"><span>{{ t('player.upNext') }}</span><strong>{{ card.track.title }}</strong><p>{{ card.track.artist }}</p><div><span>{{ countdown }}</span><span v-if="card.track.duration > 0">{{ formatTime(card.track.duration) }}</span></div></div>
    </aside>
    <AlbumCover v-if="morphing && card?.track" class="next-flying-artwork" :style="flyingStyle" :src="card.track.artwork" :palette="card.track.palette" :size="1024" aria-hidden="true" />
    <span v-if="bigPicture && !videoStage" class="sr-only" role="status" aria-live="polite">{{ announcement }}</span>
    <BigPictureQueueDrawer v-if="!videoStage" ref="drawerComp" :state="queueDrawer" :video-mode="false" :mobile="mobile" :drag-offset="drawerDragOffset" :dragging="drawerDragging" @close="closeQueueDrawer" @chevron="onQueueChevron" />
  </div>
    <!-- Sheets open over the player (nested modal dialogs stay in the top layer). -->
    <SongActionsSheet show-equalizer :item="menu" :context="entry?.context" @close="menu = null" />
    <MotionToast embedded />
  </dialog>
</template>
