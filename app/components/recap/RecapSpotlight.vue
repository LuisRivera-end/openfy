<script setup lang="ts">
import gsap from 'gsap'
import type { PlaybackEntry } from '../../../shared/types/music'
import type { RecapGroup } from '../../../shared/types/recap'
import { largeArtworkUrl } from '../../../shared/utils/artwork'
import { formatMinutes } from '../../lib/recap-format'

const props = withDefaults(defineProps<{
  items: RecapGroup[]
  variant: 'artist' | 'album'
  title: string
  metaText?: string
  motionEntry?: PlaybackEntry
  paused?: boolean
  reduced?: boolean
}>(), {
  metaText: '',
  motionEntry: undefined,
  paused: false,
  reduced: false,
})

const { t, resolvedLocale } = useI18n()
const rootRef = ref<HTMLElement>()
const settled = ref(false)

const leadItem = computed(() => props.items[0] ?? null)
const secondaryItems = computed(() => props.items.slice(1, 5))
const leadArtworkSource = computed(() => {
  const raw = leadItem.value?.artwork
  if (!raw) return null
  try {
    return largeArtworkUrl(raw)
  } catch {
    return raw
  }
})
const hasLeadArtwork = computed(() => Boolean(leadArtworkSource.value))
const artistMeta = computed(() => {
  if (props.metaText) return props.metaText
  if (props.variant !== 'artist' || !leadItem.value) return ''
  const mins = t('recap.meta.minuteShort', { count: formatMinutes(leadItem.value.listenedMs, resolvedLocale.value) })
  const plays = t('recap.meta.playShort', { count: leadItem.value.plays.toLocaleString(resolvedLocale.value) })
  return `${mins} · ${plays}`
})
const itemsKey = computed(() =>
  props.items.map(item => `${item.id}:${item.name}:${item.artwork ?? ''}`).join('|'),
)

// Motion art is enabled only for the album spotlight and only after the reveal reaches its final state.
const motionEnabled = computed(() => props.variant === 'album' && settled.value && Boolean(props.motionEntry) && !props.reduced)
const motion = useMotionArt(motionEnabled, computed(() => props.motionEntry))

let gsapCtx: gsap.Context | null = null
let activeTimeline: gsap.core.Timeline | null = null

function cleanupTimeline() {
  activeTimeline?.kill()
  activeTimeline = null
  gsapCtx?.revert()
  gsapCtx = null
}

function scatterOffset(index: number): { x: number; y: number } {
  // Push secondary thumbnails outward from center along their quadrant vectors.
  const vectors = [
    { x: -58, y: -40 },
    { x: 58, y: -36 },
    { x: -54, y: 52 },
    { x: 54, y: 52 },
  ]
  return vectors[index] ?? { x: 0, y: 48 }
}

function buildTimeline() {
  cleanupTimeline()
  settled.value = false
  const scopeEl = rootRef.value
  if (!scopeEl || !leadItem.value) return

  gsapCtx = gsap.context(() => {
    const mm = gsap.matchMedia()
    mm.add(
      {
        motion: '(prefers-reduced-motion: no-preference)',
        reduced: '(prefers-reduced-motion: reduce)',
      },
      (context) => {
        const prefersReduced = Boolean(context.conditions?.reduced) || props.reduced

        if (prefersReduced) {
          settled.value = true
          gsap.set('.spotlight-intro-head', { autoAlpha: 0 })
          gsap.set('.spotlight-sat', { autoAlpha: 0 })
          if (props.variant === 'artist') {
            gsap.set('.spotlight-lead-cluster', { autoAlpha: 0 })
            gsap.set('.spotlight-artist-hero', { autoAlpha: 1 })
            gsap.set('.spotlight-artist-frame', { scale: 1, y: 0, opacity: 1 })
            gsap.set('.spotlight-final-copy', { autoAlpha: 1, y: 0 })
          } else {
            gsap.set('.spotlight-album-frame', { scale: 1, y: 0, opacity: 1 })
            gsap.set('.spotlight-final-copy', { autoAlpha: 1, y: 0 })
          }
          return
        }

        const tl = gsap.timeline({
          onComplete: () => {
            settled.value = true
          },
        })
        activeTimeline = tl

        if (props.variant === 'artist') {
          gsap.set('.spotlight-artist-hero', { autoAlpha: 0 })
          gsap.set('.spotlight-artist-frame', { scale: 0.72, y: -20, opacity: 0.25 })
          gsap.set('.spotlight-final-copy', { autoAlpha: 0, y: 16 })

          tl.from('.spotlight-sat', { opacity: 0, scale: 0.88, duration: 0.22, stagger: 0.03, ease: 'power2.out' }, 0)
            .from('.spotlight-lead-cluster', { opacity: 0, scale: 0.9, duration: 0.24, ease: 'power2.out' }, 0)

          secondaryItems.value.forEach((_, idx) => {
            const offset = scatterOffset(idx)
            tl.to(`.spotlight-sat-${idx + 1}`, {
              x: offset.x,
              y: offset.y,
              scale: 0.76,
              opacity: 0.16,
              duration: 0.42,
              ease: 'power3.out',
            }, 0.2)
          })

          tl.to('.spotlight-intro-head', { autoAlpha: 0, y: -10, duration: 0.26, ease: 'power1.out' }, 0.22)
            .to('.spotlight-sat', { autoAlpha: 0, duration: 0.28, ease: 'power1.out' }, 0.48)
            .to('.spotlight-lead-cluster', { scale: 1.85, y: 56, duration: 0.42, ease: 'power2.inOut' }, 0.26)
            .to('.spotlight-artist-hero', { autoAlpha: 1, duration: 0.28, ease: 'power1.out' }, 0.36)
            .to('.spotlight-artist-frame', {
              scale: 1,
              y: 0,
              opacity: 1,
              duration: 0.5,
              ease: 'power2.out',
            }, 0.36)
            .to('.spotlight-lead-cluster', { autoAlpha: 0, duration: 0.22, ease: 'power1.out' }, 0.48)
            .to('.spotlight-final-copy', { autoAlpha: 1, y: 0, duration: 0.34, ease: 'power1.out' }, 0.74)
        } else {
          // Render cover at final 1:1 pixel dimensions and scale down at t=0 so the settled cover stays razor-sharp.
          gsap.set('.spotlight-album-frame', { scale: 0.46, y: -12, opacity: 1 })
          gsap.set('.spotlight-final-copy', { autoAlpha: 0, y: 16 })

          tl.from('.spotlight-sat', { opacity: 0, scale: 0.88, duration: 0.22, stagger: 0.03, ease: 'power2.out' }, 0)

          secondaryItems.value.forEach((_, idx) => {
            const offset = scatterOffset(idx)
            tl.to(`.spotlight-sat-${idx + 1}`, {
              x: offset.x,
              y: offset.y,
              scale: 0.76,
              opacity: 0.24,
              duration: 0.42,
              ease: 'power3.out',
            }, 0.2)
          })

          tl.to('.spotlight-intro-head', { autoAlpha: 0, y: -10, duration: 0.26, ease: 'power1.out' }, 0.22)
            .to('.spotlight-sat', { autoAlpha: 0, duration: 0.28, ease: 'power1.out' }, 0.5)
            .to('.spotlight-album-frame', { scale: 1, y: 0, duration: 0.62, ease: 'power2.inOut' }, 0.26)
            .to('.spotlight-final-copy', { autoAlpha: 1, y: 0, duration: 0.34, ease: 'power1.out' }, 0.76)
        }

        if (props.paused) tl.pause()
      },
    )
  }, scopeEl)
}

watch(() => props.paused, (isPaused) => {
  if (!activeTimeline) return
  if (isPaused) activeTimeline.pause()
  else activeTimeline.resume()
})

watch(() => [props.variant, props.reduced, itemsKey.value], () => {
  void nextTick(buildTimeline)
})

onMounted(() => {
  buildTimeline()
})

onBeforeUnmount(() => {
  cleanupTimeline()
})
</script>

<template>
  <div
    ref="rootRef"
    class="recap-spotlight"
    :class="[`is-${variant}`, { 'is-settled': settled, 'is-reduced': reduced }]"
  >
    <!-- Final-state ambient background derived from the lead portrait or cover (stays inactive until settled) -->
    <div
      v-if="hasLeadArtwork"
      class="spotlight-ambient-layer"
      :class="{ 'is-visible': settled }"
      aria-hidden="true"
    >
      <AmbientCanvas
        v-if="settled && leadArtworkSource"
        :artwork="leadArtworkSource"
        :palette="[]"
        :playing="!paused && !reduced"
      />
      <div class="spotlight-ambient-scrim" />
    </div>

    <div class="story-head spotlight-intro-head" aria-hidden="true">
      <p class="story-title">{{ title }}</p>
    </div>

    <!-- Initial 5-item scatter stage -->
    <div class="spotlight-stage-items" aria-hidden="true">
      <div
        v-for="(item, idx) in secondaryItems"
        :key="item.id || `${item.name}|${idx}`"
        class="spotlight-sat"
        :class="[`spotlight-sat-${idx + 1}`, { 'is-circle': variant === 'artist' }]"
      >
        <RecapArtwork
          :src="item.artwork"
          :size="256"
          :circle="variant === 'artist'"
          :fallback-initial="variant === 'artist' ? item.name : ''"
        />
      </div>

      <div v-if="variant === 'artist' && leadItem" class="spotlight-lead-cluster">
        <RecapArtwork
          :src="leadArtworkSource"
          :size="1024"
          circle
          :fallback-initial="leadItem.name"
        />
      </div>
    </div>

    <!-- Artist variant final hero: centered rounded-square portrait + final copy -->
    <div
      v-if="variant === 'artist' && leadItem"
      class="spotlight-artist-hero"
      :class="hasLeadArtwork ? 'has-media' : 'has-fallback-hero'"
    >
      <div class="spotlight-artist-portrait-wrap">
        <div class="spotlight-artist-frame">
          <RecapArtwork
            :src="leadArtworkSource"
            :alt="hasLeadArtwork ? leadItem.name : ''"
            :size="1024"
            :fallback-initial="leadItem.name"
          />
        </div>
      </div>
      <div class="spotlight-final-copy spotlight-artist-copy">
        <p class="spotlight-kicker">{{ title }}</p>
        <h1 class="spotlight-artist-title">{{ leadItem.name }}</h1>
        <p v-if="artistMeta" class="spotlight-artist-meta">{{ artistMeta }}</p>
      </div>
    </div>

    <!-- Album variant center cover + final copy -->
    <div v-if="variant === 'album' && leadItem" class="spotlight-album-stage">
      <div class="spotlight-album-cover-wrap">
        <div class="spotlight-album-frame">
          <RecapArtwork :src="leadItem.artwork" :alt="leadItem.name" :size="512" />
          <MotionArt
            v-if="settled && motion.url.value"
            :key="motion.url.value"
            :src="motion.url.value"
            :playing="!paused && !reduced"
            @failed="motion.failed"
          />
        </div>
      </div>
      <div class="spotlight-final-copy spotlight-album-copy">
        <p class="spotlight-kicker">{{ title }}</p>
        <h1 class="spotlight-album-title">{{ leadItem.name }}</h1>
        <p v-if="metaText" class="spotlight-album-meta">{{ metaText }}</p>
      </div>
    </div>
  </div>
</template>
