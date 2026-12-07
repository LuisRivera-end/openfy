<script setup lang="ts">
import gsap from 'gsap'
import type { PlaybackEntry } from '../../../shared/types/music'
import type { RecapGroup } from '../../../shared/types/recap'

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

const rootRef = ref<HTMLElement>()
const settled = ref(false)

const leadItem = computed(() => props.items[0] ?? null)
const secondaryItems = computed(() => props.items.slice(1, 5))
const hasLeadArtwork = computed(() => Boolean(leadItem.value?.artwork))

// Motion art is enabled only for the album spotlight and only after the reveal reaches its final state.
const motionEnabled = computed(() => props.variant === 'album' && settled.value && Boolean(props.motionEntry))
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
            gsap.set('.spotlight-artist-hero .artist-backdrop', { clipPath: 'inset(0% 0% 0% 0% round 0px)', opacity: 1 })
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
          gsap.set('.spotlight-artist-hero .artist-backdrop', { clipPath: 'inset(26% 18% 28% 18% round 28px)', opacity: 0.4 })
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
            .to('.spotlight-lead-cluster', { scale: 1.9, y: -24, duration: 0.44, ease: 'power2.inOut' }, 0.26)
            .to('.spotlight-artist-hero', { autoAlpha: 1, duration: 0.34, ease: 'power1.out' }, 0.38)
            .to('.spotlight-artist-hero .artist-backdrop', {
              clipPath: 'inset(0% 0% 0% 0% round 0px)',
              opacity: 1,
              duration: 0.54,
              ease: 'power2.inOut',
            }, 0.38)
            .to('.spotlight-lead-cluster', { autoAlpha: 0, duration: 0.24, ease: 'power1.out' }, 0.56)
            .to('.spotlight-final-copy', { autoAlpha: 1, y: 0, duration: 0.34, ease: 'power1.out' }, 0.78)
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

watch(() => [props.variant, props.reduced, props.items[0]?.name], () => {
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
    <!-- Album final-state Big Picture ambient background (stays inactive until settled) -->
    <div
      v-if="variant === 'album'"
      class="spotlight-ambient-layer"
      :class="{ 'is-visible': settled }"
      aria-hidden="true"
    >
      <AmbientCanvas
        v-if="settled && leadItem?.artwork"
        :artwork="leadItem.artwork"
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
          :src="leadItem.artwork"
          :size="512"
          circle
          :fallback-initial="leadItem.name"
        />
      </div>
    </div>

    <!-- Artist variant final hero: reuses artist page hero classes & backdrop treatment -->
    <div
      v-if="variant === 'artist' && leadItem"
      class="artist-stage spotlight-artist-hero"
      :class="hasLeadArtwork ? 'has-media' : 'has-portrait'"
    >
      <div class="artist-backdrop" :class="{ 'has-artwork': hasLeadArtwork }" aria-hidden="true">
        <RecapArtwork
          v-if="hasLeadArtwork"
          :src="leadItem.artwork"
          :alt="leadItem.name"
          :size="1024"
          :fallback-initial="leadItem.name"
        />
      </div>
      <div v-if="!hasLeadArtwork" class="spotlight-artist-monogram" aria-hidden="true">
        <RecapArtwork
          :src="null"
          :size="512"
          circle
          :fallback-initial="leadItem.name"
        />
      </div>
      <div class="artist-stage-content spotlight-final-copy spotlight-artist-copy">
        <p class="spotlight-kicker">{{ title }}</p>
        <div class="catalog-artist-copy">
          <h1>{{ leadItem.name }}</h1>
        </div>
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
            :playing="!paused"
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
