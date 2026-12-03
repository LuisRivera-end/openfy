<script setup lang="ts">
import { activeLyricsTime, activeLyricsWord } from '../../shared/utils/lyrics'
import { formatTime } from '../../shared/utils/media'
import { turnedPlayerKey } from '../composables/useMobileBigPicture'
const props = withDefaults(defineProps<{
  variant?: 'panel' | 'immersive'
  anchor?: number
  snapOnLoad?: boolean
  depth?: boolean
  bigPicture?: boolean
  changingScene?: boolean
  anchorOffset?: number
}>(), { variant: 'panel', anchor: .5, snapOnLoad: false, depth: false })
const emit = defineEmits<{ retry: [] }>()
const { t } = useI18n()
const lyrics = useLyricsStore()
const player = usePlayerStore()
const downloads = useDownloadsStore()
const appearance = useAppearanceStore()
const viewport = ref<HTMLElement>()
const turned = inject(turnedPlayerKey, undefined)
const turnedScroll = useTurnedScroll(turned, () => viewport.value)
const following = ref(true)
const pictureAnchor = computed(() => props.anchorOffset === undefined ? `${props.anchor * 100}%` : `${props.anchorOffset}px`)
// The clock follows timeupdate, and every animation frame while a line with word timing plays.
const clock = ref(player.livePosition())
let frame = 0
let anchorAudio = -1, anchorPerf = 0, lastClock = clock.value
let initialSync = props.snapOnLoad, followGeneration = 0
let resizeObserver: ResizeObserver | undefined
let singingEl: HTMLElement | null = null
// While sweeping, timeupdate only corrects real jumps (seeks) so the word never flickers backwards.
watch(() => player.position, value => { if (!frame || Math.abs(value - clock.value) > .75) resetClockAnchor(value) })
const activeTime = computed(() => activeLyricsTime(lyrics.result?.lines || [], clock.value))
const activeIndex = computed(() => activeTime.value === null ? -1 : (lyrics.result?.lines || []).findIndex(line => line.time === activeTime.value))
const activeLine = computed(() => activeIndex.value < 0 ? undefined : lyrics.result?.lines[activeIndex.value])
const nextLineTime = computed(() => lyrics.result?.lines.find(line => activeTime.value !== null && line.time > activeTime.value)?.time ?? null)
const wordTimed = computed(() => lyrics.result?.status === 'synced' && !!lyrics.result.lines.some(line => line.words?.length))
const wordIndex = computed(() => activeLyricsWord(activeLine.value, nextLineTime.value, clock.value)?.index ?? -1)
const wordGroups = computed(() => {
  const words = activeLine.value?.words
  if (!words?.length) return [] as number[]
  const groups: number[] = []
  let group = 0
  for (let i = 0; i < words.length; i++) {
    groups.push(group)
    if (/\s$/.test(words[i]!.text)) group++
  }
  return groups
})
const activeWordGroup = computed(() => wordIndex.value >= 0 ? (wordGroups.value[wordIndex.value] ?? -1) : -1)
function resetClockAnchor(position = player.livePosition()) {
  anchorAudio = position
  anchorPerf = performance.now()
  lastClock = position
  clock.value = position
}
function smoothPosition(now: number) {
  const raw = player.livePosition()
  if (anchorAudio < 0 || Math.abs(raw - anchorAudio) > .15 || raw < anchorAudio - .02) {
    anchorAudio = raw
    anchorPerf = now
    lastClock = raw
    return raw
  }
  if (raw !== anchorAudio) {
    anchorAudio = raw
    anchorPerf = now
  }
  // Audio element currentTime advances in coarse buffer steps; interpolate smoothly between ticks.
  const extrapolated = anchorAudio + Math.min(.06, Math.max(0, (now - anchorPerf) / 1000))
  lastClock = Math.max(lastClock, extrapolated)
  return lastClock
}
function refreshSingingEl() {
  const next = viewport.value?.querySelector<HTMLElement>('.lyrics-word.singing') ?? null
  if (singingEl && singingEl !== next) singingEl.style.removeProperty('--p')
  singingEl = next
}
/** Only the sung word's fill variable changes per frame; Vue re-renders when the word or line changes. */
function sweep(now: number) {
  frame = 0
  if (!player.playing || document.hidden || !wordTimed.value) return
  const prevLine = activeIndex.value
  const prevWord = wordIndex.value
  clock.value = smoothPosition(now)
  if (activeIndex.value === prevLine && wordIndex.value === prevWord) paint()
  frame = requestAnimationFrame(sweep)
}
function paint() {
  const state = activeLyricsWord(activeLine.value, nextLineTime.value, clock.value)
  if (singingEl && !singingEl.isConnected) refreshSingingEl()
  singingEl?.style.setProperty('--p', String(state?.progress ?? 0))
}
function restartSweep() {
  cancelAnimationFrame(frame); frame = 0
  if (player.playing && !document.hidden && wordTimed.value) {
    resetClockAnchor()
    frame = requestAnimationFrame(sweep)
  } else {
    resetClockAnchor(player.livePosition())
    void nextTick(() => { refreshSingingEl(); paint() })
  }
}
watch([() => player.playing, wordTimed], restartSweep)
watch([wordIndex, activeIndex, () => lyrics.result, viewport], () => { refreshSingingEl(); paint() }, { flush: 'post' })
/** Distance from the active line drives the immersive fall-off; capped so long songs stay cheap to restyle. */
const distance = (index: number) => activeIndex.value < 0 ? 4 : Math.min(4, Math.abs(index - activeIndex.value))
const upcomingOpacity = [1, .52, .33, .21, .11, .06] as const
function lineStyle(index: number) {
  const delta = index - activeIndex.value
  if (props.bigPicture) {
    const blur = following.value && appearance.effects && appearance.effectiveMotionUi && Math.abs(delta) >= 2
      ? `${Math.min(3.2, (Math.abs(delta) - 1) * 1.1).toFixed(2)}px`
      : '0px'
    return {
      '--lyric-strength': delta < 0 ? .08 : upcomingOpacity[Math.min(delta, upcomingOpacity.length - 1)],
      '--lyric-blur': blur,
    }
  }
  return { '--d': distance(index) }
}
const manualKeys = new Set(['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End', ' '])

async function follow() {
  if (!following.value || document.hidden) return
  const own = ++followGeneration
  await nextTick()
  if (own !== followGeneration || !following.value) return
  const container = viewport.value
  const line = container?.querySelector<HTMLElement>('[aria-current="true"]') ?? (props.bigPicture ? container?.querySelector<HTMLElement>('.lyrics-line, .lyrics-gap') : undefined)
  if (!container || !line || !container.clientHeight) return
  const rect = line.getBoundingClientRect(), outer = container.getBoundingClientRect()
  const vertical = turned?.value ? outer.right - rect.right + rect.width / 2 : rect.top - outer.top + rect.height / 2
  const scale = (turned?.value ? outer.width : outer.height) / container.clientHeight || 1
  const anchor = props.anchorOffset ?? container.clientHeight * props.anchor
  const snap = initialSync || props.changingScene || (props.bigPicture && !appearance.effects) || prefersReducedMotion()
  container.scrollTo({ top: container.scrollTop + vertical / scale - anchor, behavior: snap ? 'instant' : 'smooth' })
  initialSync = false
}
function resume() { following.value = true; void follow() }
function seek(time: number) {
  player.seek(time)
  if (props.bigPicture && !following.value) resume()
}
watch([() => props.anchorOffset, () => props.changingScene], () => { initialSync = true; void follow() }, { flush: 'post' })
watch(activeIndex, (next, previous) => {
  if (props.bigPicture && Math.abs(next - previous) > 2) initialSync = true
  void follow()
})
if (turned) watch(turned, () => { initialSync = true; void follow() })
watch(() => lyrics.result, () => {
  following.value = true
  resetClockAnchor(props.snapOnLoad ? player.position : player.livePosition())
  if (props.snapOnLoad) { initialSync = true; viewport.value?.scrollTo({ top: 0, behavior: 'instant' }) }
  void follow()
})
onMounted(() => { void follow(); restartSweep(); document.addEventListener('visibilitychange', follow); document.addEventListener('visibilitychange', restartSweep) })
watch(viewport, value => { resizeObserver?.disconnect(); if (props.depth && value) { resizeObserver = new ResizeObserver(() => { initialSync = true; void follow() }); resizeObserver.observe(value) } })
onBeforeUnmount(() => { resizeObserver?.disconnect(); cancelAnimationFrame(frame); document.removeEventListener('visibilitychange', follow); document.removeEventListener('visibilitychange', restartSweep) })
</script>

<template>
  <section class="lyrics-view" :class="[`lyrics-${props.variant}`, { 'lyrics-picture': props.bigPicture, 'lyrics-browsing': !following }]" :style="props.bigPicture ? { '--picture-lyrics-anchor': pictureAnchor } : undefined" :aria-label="t('lyrics.ariaLabel')" :aria-busy="lyrics.loading">
    <div v-if="lyrics.loading" class="lyrics-message" role="status"><OIcon name="loading" class="spin" /><p>{{ t('lyrics.loading') }}</p></div>
    <div v-else-if="lyrics.error" class="lyrics-message" role="status"><p>{{ lyrics.error }}</p><button class="button subtle" @click="emit('retry')">{{ t('lyrics.retry') }}</button></div>
    <div v-else-if="!lyrics.result || lyrics.result.status === 'not_found'" class="lyrics-message" role="status">
      <OIcon name="lyrics" :size="32" /><p>{{ lyrics.offline ? t('lyrics.offlineEmpty') : t('lyrics.empty') }}</p>
      <span v-if="lyrics.offline && downloads.readyIds.has(player.current?.id || '')">{{ t('lyrics.offlineAudioAvailable') }}</span>
      <span v-else-if="lyrics.offline">{{ t('lyrics.offlineConnectPc') }}</span>
      <button v-else class="button subtle" @click="emit('retry')">{{ t('lyrics.retry') }}</button>
    </div>
    <div v-else-if="lyrics.result.status === 'instrumental'" class="lyrics-message" role="status"><OIcon name="music" :size="32" /><p>{{ t('lyrics.instrumental') }}</p></div>
    <template v-else>
      <div class="lyrics-mode"><span>{{ lyrics.result.status !== 'synced' ? t('lyrics.plain') : wordTimed ? t('lyrics.wordSynced') : t('lyrics.synced') }}</span><span v-if="lyrics.offline">{{ t('lyrics.offlineTag') }}</span></div>
      <div class="lyrics-scroll-shell" :class="{ 'has-depth': props.depth }"><div ref="viewport" class="lyrics-scroll" v-bind="turnedScroll" tabindex="0" :aria-label="t('lyrics.versesLabel')" @wheel.passive="following = false" @touchstart.passive="following = false" @pointerdown="following = false" @keydown="manualKeys.has($event.key) && (following = false)">
        <template v-if="lyrics.result.status === 'synced'">
          <template v-for="(line, index) in lyrics.result.lines" :key="index">
            <button v-if="line.text" class="lyrics-line"
              :class="{ current: line.time === activeTime, past: activeTime !== null && line.time < activeTime }"
              :style="lineStyle(index)" :aria-current="line.time === activeTime ? 'true' : undefined"
              :aria-label="`${line.text} · ${formatTime(line.time)}`" @click="seek(line.time)">
              <template v-if="wordTimed && line.words && line.time === activeTime"><span v-for="(word, w) in line.words" :key="w" class="lyrics-word" :class="{ sung: w < wordIndex, singing: w === wordIndex, 'word-active': activeWordGroup >= 0 && wordGroups[w] === activeWordGroup }">{{ word.text }}</span></template>
              <template v-else>{{ line.text }}</template>
            </button>
            <div v-else class="lyrics-gap" :style="props.bigPicture ? lineStyle(index) : undefined" :aria-current="line.time === activeTime ? 'true' : undefined" aria-hidden="true">···</div>
          </template>
        </template>
        <p v-else class="lyrics-plain">{{ lyrics.result.plainText }}</p>
      </div></div>
      <!-- Its space is always reserved: appearing must not shift a verse away from the finger that is tapping it. -->
      <button v-if="lyrics.result.status === 'synced'" class="button subtle lyrics-follow" :class="{ 'lyrics-follow-idle': following }" :tabindex="following ? -1 : undefined" @click="resume"><OIcon name="down" :size="16" />{{ t('lyrics.followPlayback') }}</button>
    </template>
    <p v-if="lyrics.storageError" class="lyrics-storage" role="status">{{ lyrics.storageError }}</p>
    <footer v-if="lyrics.result?.attribution" class="lyrics-attribution"><a v-if="lyrics.result.sourceUrl" :href="lyrics.result.sourceUrl" target="_blank" rel="noopener noreferrer">{{ lyrics.result.attribution }}</a><span v-else>{{ lyrics.result.attribution }}</span></footer>
  </section>
</template>
