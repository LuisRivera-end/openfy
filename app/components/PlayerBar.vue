<script setup lang="ts">
import { formatTime } from '../../shared/utils/media'
const { t } = useI18n()
const player = usePlayerStore()
const library = useLibraryStore()
const lyrics = useLyricsStore()
const appearance = useAppearanceStore()
const entry = computed(() => player.queue[player.index])
const { showToast } = useMotionToast()
const isHeartPopping = ref(false)
let heartTimer: ReturnType<typeof setTimeout> | undefined
function favoriteCurrent() {
  const current = player.current
  if (!current) return
  if (!current.favorite && appearance.effectiveMotionUi) {
    isHeartPopping.value = true
    clearTimeout(heartTimer)
    heartTimer = setTimeout(() => { isHeartPopping.value = false }, 460)
    showToast(t('player.favorite'), 'heart')
  }
  if (entry.value?.source === 'youtube') void library.favoriteYouTube(entry.value.song)
  else void library.favorite(current.id)
}
onBeforeUnmount(() => clearTimeout(heartTimer))
// The expanded player always shows lyrics; the bar shows them only in the side panel.
const lyricsVisible = computed(() => player.expanded || lyrics.panelOpen)
const lyricsIdentity = computed(() => entry.value ? JSON.stringify([player.current?.id, lyrics.signature(entry.value, player.duration)]) : '')
watch([lyricsVisible, lyricsIdentity, () => library.connected], () => {
  if (lyricsVisible.value) void lyrics.show(entry.value, player.duration)
  else lyrics.clearActiveTarget()
}, { immediate: true })
watch(() => lyrics.panelOpen, (open) => { if (open) player.queueOpen = false })
watch(() => player.queueOpen, (open) => { if (open) lyrics.panelOpen = false })
function retryLyrics() { void lyrics.show(entry.value, player.duration, true) }
/** Phone mini player: a thin progress line, since the seek row is hidden there. */
/** Phones: Back or the edge swipe closes the expanded player; swiping the mini player up opens it. */
useOverlayHistory('player', () => player.expanded, () => { player.expanded = false })
const playerBarRef = ref<HTMLElement | null>(null)
const nowPlayingRef = ref<HTMLElement | null>(null)
const swipe = useMiniPlayerGesture({
  barRef: playerBarRef,
  nowPlayingRef,
  enabled: computed(() => !!player.current),
  onExpand: () => { if (player.current) player.expanded = true },
  onAdvance: (delta) => { void player.advance(delta) },
})
const progress = computed(() => Number.isFinite(player.duration) && player.duration > 0 ? Math.min(1, Math.max(0, player.position / player.duration)) : 0)

const phone = usePhone()
const isCompactVolume = useMediaQuery('(min-width: 761px) and (max-width: 960px)')
const volumeOpen = ref(false)
const volumeButtonRef = ref<HTMLButtonElement | null>(null)
const volumePopoverRef = ref<HTMLDivElement | null>(null)
const volumeSliderRef = ref<HTMLInputElement | null>(null)
const nowPlayingButtonRef = ref<HTMLButtonElement | null>(null)
const seekRowRef = ref<HTMLDivElement | null>(null)
const seekInputRef = ref<HTMLInputElement | null>(null)
const volumeIcon = computed(() => player.volume <= 0 ? 'volumeMute' : player.volume < 0.5 ? 'volumeLow' : 'volume')
const shuffleIcon = computed(() => player.shuffleMode === 'smart' ? 'shuffleSmart' : 'shuffle')
const shuffleLabel = computed(() => t('player.shuffleState', {
  mode: player.shuffleMode === 'smart'
    ? t('player.shuffleSmart')
    : player.shuffleMode === 'shuffle'
      ? t('player.shuffleOn')
      : t('player.shuffleOff'),
}))
const isRepeatPulsing = ref(false)
let repeatPulseTimer: ReturnType<typeof setTimeout> | undefined
watch(() => player.repeat, () => {
  if (!appearance.effectiveMotionUi) return
  isRepeatPulsing.value = true
  clearTimeout(repeatPulseTimer)
  repeatPulseTimer = setTimeout(() => { isRepeatPulsing.value = false }, 380)
})
watch(() => player.expanded, (expanded) => {
  if (!expanded || phone.value || !appearance.effectiveMotionUi || !player.current) return
  const cover = nowPlayingButtonRef.value?.querySelector<HTMLElement>('.album-cover')
  captureCoverOrigin(cover, player.current.artwork, player.current.palette)
}, { flush: 'sync' })
const seekHover = reactive({ active: false, leftPx: 0, seconds: 0 })
function onSeekPointerMove(event: PointerEvent) {
  if (!appearance.effectiveMotionUi || phone.value || !player.current || !Number.isFinite(player.duration) || player.duration <= 0) {
    seekHover.active = false
    return
  }
  if (event.pointerType !== 'mouse' && event.pointerType !== 'pen') return
  const row = seekRowRef.value
  const input = seekInputRef.value
  if (!row || !input) return
  const inputRect = input.getBoundingClientRect()
  const rowRect = row.getBoundingClientRect()
  if (inputRect.width <= 0) return
  const ratio = Math.min(1, Math.max(0, (event.clientX - inputRect.left) / inputRect.width))
  seekHover.leftPx = inputRect.left - rowRect.left + ratio * inputRect.width
  seekHover.seconds = ratio * player.duration
  seekHover.active = true
}
function onSeekPointerLeave() {
  seekHover.active = false
}

function toggleVolume() {
  if (volumeOpen.value) {
    closeVolume(true)
  } else {
    volumeOpen.value = true
  }
}

function closeVolume(focusButton = true) {
  if (!volumeOpen.value) return
  volumeOpen.value = false
  if (focusButton) {
    volumeButtonRef.value?.focus()
  }
}

function onDocumentClick(event: MouseEvent) {
  if (!volumeOpen.value) return
  const target = event.target as Node | null
  if (!target) return
  if (volumePopoverRef.value?.contains(target)) return
  if (volumeButtonRef.value?.contains(target)) return
  // A click elsewhere already moves focus where the person wants it.
  closeVolume(false)
}

function onDocumentKeydown(event: KeyboardEvent) {
  if (!volumeOpen.value) return
  if (event.key === 'Escape') {
    event.preventDefault()
    event.stopPropagation()
    closeVolume(true)
  }
}

function clearVolumePosition() {
  const popover = volumePopoverRef.value
  if (!popover) return
  popover.style.removeProperty('left')
  popover.style.removeProperty('bottom')
  popover.style.removeProperty('--popover-shift')
}

function positionVolumePopover() {
  const popover = volumePopoverRef.value
  const button = volumeButtonRef.value
  if (!popover || !button || !isCompactVolume.value) return
  const btnRect = button.getBoundingClientRect()
  const anchorX = btnRect.left + btnRect.width / 2
  const bottom = Math.round(window.innerHeight - btnRect.top + 14)
  popover.style.left = `${Math.round(anchorX)}px`
  popover.style.bottom = `${bottom}px`
  popover.style.removeProperty('--popover-shift')
  const half = popover.offsetWidth / 2
  const margin = 8
  const clampedCenter = Math.max(margin + half, Math.min(window.innerWidth - margin - half, anchorX))
  const shift = Math.round(clampedCenter - anchorX)
  if (shift !== 0) {
    popover.style.setProperty('--popover-shift', `${shift}px`)
  }
}

function onWindowResize() {
  if (!volumeOpen.value) return
  if (!isCompactVolume.value) {
    volumeOpen.value = false
  } else {
    positionVolumePopover()
  }
}

watch(isCompactVolume, (compact) => {
  if (!compact) {
    volumeOpen.value = false
    clearVolumePosition()
  }
})

watch(volumeOpen, (open) => {
  if (open) {
    window.addEventListener('click', onDocumentClick, true)
    window.addEventListener('keydown', onDocumentKeydown)
    window.addEventListener('resize', onWindowResize)
    nextTick(() => {
      positionVolumePopover()
      volumeSliderRef.value?.focus()
    })
  } else {
    window.removeEventListener('click', onDocumentClick, true)
    window.removeEventListener('keydown', onDocumentKeydown)
    window.removeEventListener('resize', onWindowResize)
  }
})

watch([() => lyrics.panelOpen, () => player.queueOpen, () => player.expanded], () => {
  if (volumeOpen.value) {
    volumeOpen.value = false
  }
})

const immersiveLeaveCleanups = new WeakMap<Element, () => void>()

function onImmersiveLeave(el: Element, done: () => void) {
  const dialog = el as HTMLDialogElement
  if (!phone.value || prefersReducedMotion() || !dialog.open) {
    delete dialog.dataset.dismissVelocity
    dialog.style.transform = ''
    dialog.style.transition = ''
    done()
    return
  }
  const offset = Math.max(0, new DOMMatrixReadOnly(getComputedStyle(dialog).transform).m42)
  const velocity = Number(dialog.dataset.dismissVelocity || 0)
  delete dialog.dataset.dismissVelocity
  const height = dialog.offsetHeight || window.innerHeight || 1
  const remaining = Math.max(0, height - offset)
  const duration = velocity > 0.2 ? Math.max(140, Math.min(320, Math.round(remaining / velocity))) : 320
  let finished = false
  let timer: ReturnType<typeof setTimeout> | undefined
  const finish = () => {
    if (finished) return
    finished = true
    immersiveLeaveCleanups.delete(dialog)
    if (timer !== undefined) clearTimeout(timer)
    dialog.removeEventListener('transitionend', onEnd)
    done()
  }
  const onEnd = (event: TransitionEvent) => {
    if (event.target === dialog && event.propertyName === 'transform') finish()
  }
  immersiveLeaveCleanups.set(dialog, () => {
    finished = true
    if (timer !== undefined) clearTimeout(timer)
    dialog.removeEventListener('transitionend', onEnd)
    dialog.style.pointerEvents = ''
    dialog.style.transition = ''
    dialog.style.transform = ''
    if (dialog.open && !dialog.matches(':modal')) {
      dialog.close()
      dialog.showModal()
    }
  })
  // Exit modal top-layer inertness immediately so controls behind the sliding player stay responsive.
  if (dialog.matches(':modal')) {
    dialog.close()
    dialog.show()
  }
  dialog.style.pointerEvents = 'none'
  dialog.style.transition = 'none'
  dialog.style.transform = `translateY(${offset}px)`
  void dialog.offsetHeight
  dialog.style.transition = `transform ${duration}ms cubic-bezier(.32, .72, 0, 1)`
  dialog.style.transform = 'translateY(100%)'
  dialog.addEventListener('transitionend', onEnd)
  timer = setTimeout(finish, duration + 50)
}

function onImmersiveLeaveCancelled(el: Element) {
  immersiveLeaveCleanups.get(el)?.()
  immersiveLeaveCleanups.delete(el)
}

onBeforeUnmount(() => {
  clearTimeout(repeatPulseTimer)
  window.removeEventListener('click', onDocumentClick, true)
  window.removeEventListener('keydown', onDocumentKeydown)
  window.removeEventListener('resize', onWindowResize)
})
</script>

<template>
  <footer ref="playerBarRef" class="player-bar glass" :aria-label="t('player.barLabel')" v-bind="swipe">
    <div ref="nowPlayingRef" class="now-playing">
      <!-- The button spans the whole block through a subgrid; the artist sits on top in row 2 so it can link elsewhere. -->
      <button ref="nowPlayingButtonRef" class="now-playing-open" :disabled="!player.current" :aria-label="t('player.openExpanded')" @click="player.expanded = true">
        <Transition name="track-swap" mode="out-in" :css="appearance.effectiveMotionUi">
          <AlbumCover :key="player.current?.id || 'empty-cover'" :src="player.current?.artwork" :title="player.current?.album" :palette="player.current?.palette" />
        </Transition>
        <Transition name="track-swap" mode="out-in" :css="appearance.effectiveMotionUi">
          <strong :key="player.current?.id || 'empty-title'">{{ player.current?.title || t('app.tagline') }}</strong>
        </Transition>
      </button>
      <Transition name="track-swap" mode="out-in" :css="appearance.effectiveMotionUi">
        <TrackArtistLink v-if="player.current" :key="player.current.id" class="now-playing-artist" :entry="entry" :artist="player.current.artist" />
        <span v-else key="empty-artist" class="now-playing-artist">{{ t('player.chooseSongToStart') }}</span>
      </Transition>
      <button v-if="player.current" class="now-playing-favorite" :class="{ active: player.current.favorite, 'is-heart-popping': isHeartPopping }" :disabled="!library.connected" :aria-label="player.current.favorite ? t('player.unfavorite') : t('player.favorite')" :aria-pressed="player.current.favorite" @click.stop="favoriteCurrent"><OIcon name="heart" :size="18" /></button>
    </div>
    <div class="player-center">
      <div class="transport">
        <button class="icon-button desktop-control toggle" :class="{ active: player.shuffle, smart: player.shuffleMode === 'smart' }" :data-shuffle-mode="player.shuffleMode" :title="shuffleLabel" :aria-label="shuffleLabel" :aria-pressed="player.shuffle" :disabled="!player.current" @click="player.toggleShuffle"><OIcon :name="shuffleIcon" :size="18" /></button>
        <button class="icon-button desktop-control" :aria-label="t('player.previousTrack')" :disabled="!player.current" @click="player.advance(-1)"><OIcon name="previous" /></button>
        <button class="play-button" :class="{ 'is-buffering': player.buffering }" :data-buffering="player.buffering ? 'true' : undefined" :aria-label="player.playing ? t('player.pause') : t('player.play')" :disabled="!player.current" @click="player.toggle"><PlayLoadingRing v-if="player.buffering" /><OIcon :name="player.playing ? 'pause' : 'play'" morph :size="21" /></button>
        <button class="icon-button" :aria-label="t('player.nextTrack')" :disabled="!player.current" @click="player.advance(1)"><OIcon name="next" /></button>
        <button class="icon-button desktop-control toggle" :class="{ active: player.repeat !== 'off', 'is-repeat-pulsing': isRepeatPulsing }" :aria-label="t('player.repeatStatus', { mode: player.repeat === 'off' ? t('player.repeatModeOff') : player.repeat === 'all' ? t('player.repeatModeAll') : t('player.repeatModeOne') })" :disabled="!player.current" @click="player.cycleRepeat"><OIcon :name="player.repeat === 'one' ? 'repeatOne' : 'repeat'" :size="18" /></button>
      </div>
      <!-- On the desktop pill the times and the thick track only appear while the pointer is near the line (page-chrome.css). -->
      <div ref="seekRowRef" class="seek-row" :style="{ '--progress': progress }" @pointermove="onSeekPointerMove" @pointerleave="onSeekPointerLeave"><div v-if="seekHover.active && appearance.effectiveMotionUi" class="seek-tooltip" :style="{ left: `${seekHover.leftPx}px` }" aria-hidden="true">{{ formatTime(seekHover.seconds) }}</div><span class="seek-elapsed" aria-hidden="true">{{ formatTime(player.position) }}</span><div class="seek-track" aria-hidden="true"><div class="seek-fill" /></div><input ref="seekInputRef" :aria-label="t('player.seekLabel')" :aria-valuetext="t('player.seekValue', { current: formatTime(player.position), total: formatTime(player.duration) })" type="range" min="0" :max="Number.isFinite(player.duration) ? player.duration : 0" :value="player.position" step="0.1" :disabled="!player.current" @input="player.seek(Number(($event.target as HTMLInputElement).value))"><span class="seek-total" aria-hidden="true">{{ formatTime(player.duration) }}</span><span class="seek-remaining" aria-hidden="true">−{{ formatTime(Math.max(0, (Number.isFinite(player.duration) ? player.duration : 0) - player.position)) }}</span></div>
    </div>
    <div class="player-tools">
      <button class="icon-button" :class="{ active: lyrics.panelOpen }" :aria-label="t('player.showLyrics')" :aria-pressed="lyrics.panelOpen" :disabled="!player.current" @click="lyrics.panelOpen = !lyrics.panelOpen"><OIcon name="lyrics" /></button>
      <button class="icon-button queue-toggle" :class="{ active: player.queueOpen }" :aria-label="t('player.showQueue')" :aria-pressed="player.queueOpen" @click="player.queueOpen = !player.queueOpen"><OIcon name="queue" /></button>
      <div class="player-volume">
        <button
          ref="volumeButtonRef"
          type="button"
          class="icon-button volume-button"
          :class="{ active: volumeOpen }"
          :aria-label="t('player.volume')"
          :aria-expanded="volumeOpen"
          @click="toggleVolume"
        >
          <OIcon :name="volumeIcon" :size="18" />
        </button>
        <span class="volume-inline-icon" aria-hidden="true">
          <OIcon :name="volumeIcon" :size="18" />
        </span>
        <Teleport to="body" :disabled="!isCompactVolume">
          <Transition name="volume-popover" :css="isCompactVolume">
            <div
              v-if="!isCompactVolume || volumeOpen"
              ref="volumePopoverRef"
              class="volume-popover glass"
              :class="{ open: volumeOpen, 'volume-popover-floating': isCompactVolume }"
            >
              <input
                ref="volumeSliderRef"
                :aria-label="t('player.volume')"
                class="volume-slider"
                type="range"
                min="0"
                max="1"
                step="0.01"
                :value="player.volume"
                :aria-valuetext="`${Math.round(player.volume * 100)} %`"
                @input="player.setVolume(Number(($event.target as HTMLInputElement).value))"
              >
            </div>
          </Transition>
        </Teleport>
      </div>
      <button class="icon-button" :aria-label="t('player.expandAction')" :disabled="!player.current" @click="player.expanded = true"><OIcon name="expand" :size="18" /></button>
    </div>
    <span class="mini-progress" :style="{ '--progress': progress }" aria-hidden="true" />
  </footer>

  <Transition name="side-panel">
    <aside v-if="lyrics.panelOpen && !player.expanded" class="lyrics-panel glass" :aria-label="t('lyrics.title')">
      <header><div><h2>{{ t('lyrics.title') }}</h2><p>{{ player.current?.title }}</p></div><button class="icon-button" :aria-label="t('player.closeLyrics')" @click="lyrics.panelOpen = false"><OIcon name="close" /></button></header>
      <LyricsPanel @retry="retryLyrics" />
    </aside>
  </Transition>

  <Transition name="side-panel">
    <PlaybackQueue v-if="player.queueOpen" />
  </Transition>

  <Teleport to="body">
    <Transition name="immersive-shell" :css="!phone" v-on="phone ? { leave: onImmersiveLeave, 'leave-cancelled': onImmersiveLeaveCancelled } : {}">
      <ImmersivePlayer v-if="player.expanded && player.current" @retry="retryLyrics" />
    </Transition>
  </Teleport>
</template>
