<script setup lang="ts">
import { bandCoefficients, EQ_BANDS, EQ_MAX_GAIN_DB, magnitudeDb } from '../../shared/utils/equalizer'

const props = defineProps<{ bands: readonly number[]; preamp: number; enabled: boolean; preampDragging: boolean }>()
const emit = defineEmits<{ band: [index: number, db: number] }>()
const { t, locale } = useI18n()
const appearance = useAppearanceStore()
const phone = useMediaQuery('(width < 480px)')
const plotWidth = 1000
const plotHeight = 224
const plotInset = 22
const gainSpan = plotHeight - 2 * plotInset
const sampleRate = 44100
const sampleCount = 121
const gainStep = 0.5
const gainLines = [12, 6, 0, -6, -12]
const logBands = EQ_BANDS.map(frequency => Math.log(frequency))
const bandX = (index: number) => (index + 0.5) * plotWidth / EQ_BANDS.length
const gainY = (db: number) => plotHeight / 2 - db * gainSpan / (2 * EQ_MAX_GAIN_DB)
const bandLabel = (frequency: number) => frequency >= 1000 ? `${frequency / 1000}K` : String(frequency)
const numberFormat = computed(() => new Intl.NumberFormat(locale.value, {
  maximumFractionDigits: 1, signDisplay: 'exceptZero',
}))
const gainText = (db: number) => t('settings.equalizer.gain', { value: numberFormat.value.format(db) })
const bandNames = computed(() => EQ_BANDS.map(frequency => t('settings.equalizer.band', {
  frequency: frequency >= 1000
    ? t('settings.equalizer.khz', { value: frequency / 1000 })
    : t('settings.equalizer.hz', { value: frequency }),
})))

let interval = 0
const samples = Array.from({ length: sampleCount }, (_, index) => {
  const first = logBands[0]!
  const last = logBands[logBands.length - 1]!
  const logFrequency = first + (last - first) * index / (sampleCount - 1)
  while (interval < logBands.length - 2 && logFrequency > logBands[interval + 1]!) interval++
  const start = logBands[interval]!
  const fraction = (logFrequency - start) / (logBands[interval + 1]! - start)
  return { frequency: Math.exp(logFrequency), x: bandX(interval + fraction).toFixed(2) }
})

const bandValues = computed<readonly number[]>((previous) => {
  const bands = props.bands
  return previous && bands.every((db, index) => db === previous[index]) ? previous : bands
})
const response = computed(() => {
  const filters = bandValues.value.flatMap((db, index) => db === 0 ? [] : [bandCoefficients(index, db, sampleRate)])
  const preamp = props.preamp
  return samples.map(({ frequency }) =>
    filters.reduce((sum, filter) => sum + magnitudeDb(filter, frequency, sampleRate), preamp))
})
const shownResponse = shallowRef(response.value)
const draggingBand = ref<number>()
const focusedBand = ref<number>()
const shownBand = computed(() => draggingBand.value ?? focusedBand.value)
const animate = computed(() => appearance.effectiveMotionUi && appearance.effects
  && draggingBand.value === undefined && !props.preampDragging)
let frame = 0

watch([response, animate], ([db, motion]) => {
  cancelAnimationFrame(frame)
  if (!motion || db === shownResponse.value) {
    shownResponse.value = db
    return
  }
  const from = shownResponse.value
  const start = performance.now()
  const tick = (time: number) => {
    const progress = Math.min(1, (time - start) / 170)
    const eased = 1 - (1 - progress) ** 3
    shownResponse.value = progress === 1 ? db : db.map((target, index) => from[index]! + (target - from[index]!) * eased)
    if (progress < 1) frame = requestAnimationFrame(tick)
  }
  frame = requestAnimationFrame(tick)
})
const curvePath = computed(() => shownResponse.value.map((db, index) =>
  `${index === 0 ? 'M' : 'L'}${samples[index]!.x},${gainY(db).toFixed(2)}`).join(' '))
const fillPath = computed(() =>
  `${curvePath.value} L${bandX(EQ_BANDS.length - 1)},${gainY(0)} L${bandX(0)},${gainY(0)} Z`)

const clampGain = (db: number) => Math.max(-EQ_MAX_GAIN_DB, Math.min(EQ_MAX_GAIN_DB, db))

function bandKey(event: KeyboardEvent, index: number) {
  if (event.altKey || event.ctrlKey || event.metaKey) return
  const db = props.bands[index]!
  const targets: Record<string, number> = {
    ArrowUp: db + gainStep, ArrowRight: db + gainStep, ArrowDown: db - gainStep, ArrowLeft: db - gainStep,
    PageUp: db + 3, PageDown: db - 3, Home: 0, End: EQ_MAX_GAIN_DB,
  }
  if (!Object.hasOwn(targets, event.key)) return
  event.preventDefault()
  emit('band', index, clampGain(targets[event.key]!))
}

type BandPointer = { id: number; index: number; x: number; y: number; db: number; moved: boolean }
type Tap = { index: number; x: number; y: number; time: number }
let pointer: BandPointer | undefined
let previousTap: Tap | undefined

function startBand(event: PointerEvent, index: number) {
  if (!event.isPrimary || event.button !== 0 || pointer) return
  pointer = { id: event.pointerId, index, x: event.clientX, y: event.clientY, db: props.bands[index]!, moved: false }
  draggingBand.value = index
  if (phone.value) {
    const handle = event.currentTarget as HTMLElement
    handle.focus({ preventScroll: true })
    handle.setPointerCapture(event.pointerId)
  }
}

function moveBand(event: PointerEvent) {
  if (!pointer || pointer.id !== event.pointerId) return
  const dy = pointer.y - event.clientY
  if (Math.hypot(event.clientX - pointer.x, dy) > 5) pointer.moved = true
  if (!phone.value || !pointer.moved) return
  const db = dy === 0 ? pointer.db : clampGain(Math.round((pointer.db + dy * 2 * EQ_MAX_GAIN_DB / gainSpan) / gainStep) * gainStep)
  if (db !== props.bands[pointer.index]) emit('band', pointer.index, db)
}

function endBand(event: PointerEvent) {
  if (!pointer || pointer.id !== event.pointerId) return
  const { index, x, y, moved } = pointer
  pointer = undefined
  draggingBand.value = undefined
  if (event.type !== 'pointerup' || event.pointerType === 'mouse' || moved
      || Math.hypot(event.clientX - x, event.clientY - y) > 5) {
    previousTap = undefined
    return
  }
  const time = performance.now()
  if (previousTap?.index === index && time - previousTap.time <= 320
      && Math.hypot(event.clientX - previousTap.x, event.clientY - previousTap.y) <= 24) {
    emit('band', index, 0)
    previousTap = undefined
  } else {
    previousTap = { index, x: event.clientX, y: event.clientY, time }
  }
}

function inputBand(event: Event, index: number) {
  emit('band', index, (event.currentTarget as HTMLInputElement).valueAsNumber)
}

onMounted(() => {
  // A native slider can finish its gesture outside its own box.
  window.addEventListener('pointerup', endBand)
  window.addEventListener('pointercancel', endBand)
})
onBeforeUnmount(() => {
  cancelAnimationFrame(frame)
  window.removeEventListener('pointerup', endBand)
  window.removeEventListener('pointercancel', endBand)
})
</script>

<template>
  <div class="equalizer-band-editor" :class="{ 'is-off': !enabled }" role="group" aria-labelledby="equalizer-bands-label">
    <div class="equalizer-band-heading">
      <h3 id="equalizer-bands-label">{{ t('settings.equalizer.bands') }}</h3>
      <span v-if="shownBand !== undefined" class="equalizer-band-value" aria-hidden="true">
        {{ gainText(bands[shownBand]!) }}
      </span>
    </div>
    <div class="equalizer-chart-scroll">
      <div class="equalizer-chart" :style="{ '--equalizer-plot-height': `${plotHeight}px`, '--equalizer-plot-inset': `${plotInset}px` }">
        <div class="equalizer-plot">
          <svg class="equalizer-plot-svg" :viewBox="`0 0 ${plotWidth} ${plotHeight}`" preserveAspectRatio="none" aria-hidden="true">
            <line
              v-for="db in gainLines" :key="db" class="equalizer-grid-line" :class="{ 'equalizer-grid-zero': db === 0 }"
              :x1="bandX(0)" :x2="bandX(EQ_BANDS.length - 1)" :y1="gainY(db)" :y2="gainY(db)" vector-effect="non-scaling-stroke"
            />
            <svg :y="plotInset" :width="plotWidth" :height="gainSpan" :viewBox="`0 ${plotInset} ${plotWidth} ${gainSpan}`" overflow="hidden">
              <path class="equalizer-response-fill" :d="fillPath" />
              <path class="equalizer-response-line" :d="curvePath" vector-effect="non-scaling-stroke" />
            </svg>
          </svg>
          <template v-for="(frequency, index) in EQ_BANDS" :key="frequency">
            <div
              v-if="phone" class="equalizer-handle" role="slider" tabindex="0" aria-orientation="vertical"
              :style="{ left: `${100 * bandX(index) / plotWidth}%`, top: `${gainY(bands[index]!)}px` }"
              :aria-label="bandNames[index]" :aria-valuemin="-EQ_MAX_GAIN_DB" :aria-valuemax="EQ_MAX_GAIN_DB"
              :aria-valuenow="bands[index]" :aria-valuetext="gainText(bands[index]!)"
              @keydown="bandKey($event, index)" @pointerdown="startBand($event, index)" @pointermove="moveBand"
              @lostpointercapture="endBand" @dblclick="emit('band', index, 0)"
              @focus="focusedBand = index" @blur="focusedBand = undefined"
            >
              <svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true"><circle cx="9" cy="9" r="7" /></svg>
            </div>
            <div v-else class="equalizer-band-lane" :style="{ left: `${100 * bandX(index) / plotWidth}%` }">
              <input
                class="equalizer-band-range" type="range" aria-orientation="vertical"
                :aria-label="bandNames[index]" :min="-EQ_MAX_GAIN_DB" :max="EQ_MAX_GAIN_DB" :step="gainStep"
                :value="bands[index]" :aria-valuetext="gainText(bands[index]!)"
                @input="inputBand($event, index)" @keydown="bandKey($event, index)" @pointerdown="startBand($event, index)"
                @pointermove="moveBand" @dblclick="emit('band', index, 0)"
                @focus="focusedBand = index" @blur="focusedBand = undefined"
              >
              <span class="equalizer-band-rail" aria-hidden="true" />
              <span class="equalizer-band-thumb" :style="{ top: `${gainY(bands[index]!)}px` }" aria-hidden="true" />
            </div>
          </template>
        </div>
        <div class="equalizer-frequencies" aria-hidden="true">
          <span v-for="frequency in EQ_BANDS" :key="frequency">{{ bandLabel(frequency) }}</span>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.equalizer-band-editor {
  --plot-accent: var(--accent);
  min-width: 0;
}
.equalizer-band-editor.is-off {
  --plot-accent: color-mix(in srgb, var(--accent) 50%, var(--text-muted));
}
.equalizer-band-heading {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
  min-height: 26px;
  margin-bottom: 8px;
}
.equalizer-band-heading h3 {
  font-size: 13px;
}
.equalizer-band-value {
  color: var(--text-muted);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
}
.equalizer-chart-scroll {
  background: var(--surface-alt);
  border-radius: var(--clay-radius, 12px);
  box-shadow: inset 0 0 0 1px var(--line);
}
.equalizer-plot {
  position: relative;
  height: var(--equalizer-plot-height);
}
.equalizer-plot-svg {
  display: block;
  width: 100%;
  height: 100%;
  pointer-events: none;
}
.equalizer-grid-line {
  stroke: color-mix(in srgb, var(--text-muted) 28%, transparent);
}
.equalizer-grid-zero {
  stroke: var(--text-muted);
}
.equalizer-response-fill {
  fill: var(--plot-accent);
  opacity: .15;
}
.is-off .equalizer-response-fill {
  opacity: .075;
}
.equalizer-response-line {
  fill: none;
  stroke: var(--plot-accent);
  stroke-width: 2;
  stroke-linecap: round;
  stroke-linejoin: round;
}
.equalizer-band-lane {
  position: absolute;
  inset-block: 0;
  width: 10%;
  translate: -50% 0;
}
.equalizer-band-rail, .equalizer-band-thumb {
  position: absolute;
  left: 50%;
  pointer-events: none;
}
.equalizer-band-rail {
  inset-block: var(--equalizer-plot-inset);
  border-left: 1px solid var(--text-muted);
}
.equalizer-band-thumb {
  width: 18px;
  height: 18px;
  translate: -50% -50%;
  background: var(--plot-accent);
  border: 2px solid var(--surface-alt);
  border-radius: 50%;
}
.equalizer-band-lane .equalizer-band-range {
  --range-inset: calc(var(--equalizer-plot-inset) - 8px);
  position: absolute;
  inset: var(--range-inset) 0 auto;
  z-index: 1;
  writing-mode: vertical-lr;
  direction: rtl;
  width: 100%;
  height: calc(100% - 2 * var(--range-inset));
  margin: 0;
  opacity: 0;
  cursor: ns-resize;
  touch-action: manipulation;
}
:root .equalizer-band-editor .equalizer-band-lane .equalizer-band-range[type="range"]::-webkit-slider-runnable-track {
  width: 100%;
  height: 100%;
  border: 0;
}
:root .equalizer-band-editor .equalizer-band-lane .equalizer-band-range[type="range"]::-webkit-slider-thumb {
  width: 16px;
  height: 16px;
  margin: 0;
}
:root .equalizer-band-editor .equalizer-band-lane .equalizer-band-range[type="range"]::-moz-range-thumb {
  width: 16px;
  height: 16px;
  border: 0;
}
.equalizer-band-range:focus-visible ~ .equalizer-band-thumb {
  outline: 2px solid var(--focus);
  outline-offset: 2px;
}
.equalizer-handle {
  position: absolute;
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  translate: -50% -50%;
  touch-action: none;
  user-select: none;
  cursor: ns-resize;
}
.equalizer-handle svg {
  fill: var(--plot-accent);
  stroke: var(--surface-alt);
  stroke-width: 2;
  pointer-events: none;
}
.equalizer-handle:focus-visible {
  z-index: 2;
  outline: 2px solid var(--focus);
  outline-offset: -3px;
  border-radius: 10px;
}
.equalizer-frequencies {
  display: grid;
  grid-template-columns: repeat(10, minmax(0, 1fr));
  align-items: center;
  min-height: 36px;
  padding-bottom: 6px;
  text-align: center;
  color: var(--text-muted);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
}
@media (width < 480px) {
  .equalizer-chart-scroll {
    overflow-x: auto;
    scrollbar-width: thin;
    scrollbar-color: var(--text-muted) transparent;
  }
  .equalizer-chart {
    /* Ten separate hit areas, including when all gains are at 0 dB. */
    min-width: 450px;
  }
  .equalizer-frequencies {
    min-height: 44px;
  }
}
</style>
