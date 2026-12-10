<script setup lang="ts">
import '../../assets/recap.css'
import gsap from 'gsap'
import type { PlaybackEntry } from '../../../shared/types/music'
import type { RecapGroup, RecapSummary, RecapTrack } from '../../../shared/types/recap'
import { albumDominant } from '../../../shared/utils/album-tint'
import { loadArtwork } from '../../composables/useArtwork'
import { hasPrimedRecapAudio } from '../../composables/useRecapAudio'
import { renderStorySlideCardBlob, shareOrDownloadPng } from '../../lib/recap-card'
import {
  buildStorySlides,
  capitalizeFirst,
  collectCoverUrls,
  contiguousTrackDwellMs,
  formatDateRange,
  formatDayMonth,
  formatHourLabel,
  formatHoursMinutesParts,
  formatMinutes,
  formatMinutesText,
  formatPeriodLabel,
  formatPeriodLower,
  formatStreakSpan,
  minutesFromMs,
  normalizeTrackGradientColor,
  parsePeriodParts,
  peakHourWindow,
  streakCalendarMonth,
  type RecapSlideKind,
} from '../../lib/recap-format'

const props = defineProps<{
  summary: RecapSummary
  open: boolean
  fallbackFocus?: HTMLElement | null
}>()

const emit = defineEmits<{
  close: []
}>()

const { t, tp, resolvedLocale } = useI18n()
const appearance = useAppearanceStore()
const library = useLibraryStore()
const recap = useRecapStore()

const storyAudio = useRecapAudio()
const effectiveMuted = computed(() => !storyAudio.started.value || storyAudio.muted.value)

function playCurrentSlideAudio() {
  const dwellMs = contiguousTrackDwellMs(slides.value, currentIndex.value)
  return storyAudio.play(currentSlide.value.trackKey ?? null, dwellMs || undefined)
}

function startAudioFromGesture() {
  if (!storyAudio.started.value) {
    storyAudio.start()
  }
}

defineExpose({ startAudioFromGesture })

function toggleMute() {
  if (!storyAudio.started.value) {
    storyAudio.start()
    if (storyAudio.muted.value) {
      storyAudio.toggleMute()
    } else {
      void playCurrentSlideAudio()
    }
    return
  }
  storyAudio.toggleMute()
}

const dialogRef = ref<HTMLElement>()
const stageRef = ref<HTMLElement>()
const slideBodyRef = ref<HTMLElement>()
const closeBtnRef = ref<HTMLButtonElement>()

const systemReduced = useMediaQuery('(prefers-reduced-motion: reduce)')
const isReduced = computed(() => systemReduced.value || !appearance.effects || !appearance.effectiveMotionUi)
const slides = computed(() => buildStorySlides(props.summary))
const currentIndex = ref(0)
const currentSlide = computed(() => slides.value[currentIndex.value] ?? slides.value[0]!)

const manualPaused = ref(false)
const holdPaused = ref(false)
const hiddenPaused = ref(import.meta.client ? document.hidden : false)
const sharePaused = ref(false)
const paused = computed(() => manualPaused.value || holdPaused.value || hiddenPaused.value || sharePaused.value)

const progressFill = ref(0)
let rafId = 0
let lastTick = 0
let elapsedMs = 0

// Animated counter display refs (kept at final value when reduced motion is active).
const displayTotalMinutes = ref(0)
const displayHourMinutes = ref(0)
const displayStreakDays = ref(0)
const displayNewTracks = ref(0)
const displayNewArtists = ref(0)

const periodLabel = computed(() =>
  formatPeriodLabel(props.summary.periodId, props.summary.partial, resolvedLocale.value, t),
)
const periodLower = computed(() => formatPeriodLower(props.summary.periodId, resolvedLocale.value))
const brandSubtitle = computed(() =>
  paused.value && !isReduced.value
    ? t('recap.story.pausedPrefix', { period: periodLabel.value })
    : periodLabel.value,
)

const totalMinutes = computed(() => minutesFromMs(props.summary.totals.listenedMs))
const hoursAndMins = computed(() => formatHoursMinutesParts(props.summary.totals.listenedMs, resolvedLocale.value, tp))
const topTrack = computed(() => props.summary.top.tracks[0] ?? null)
const topGenre = computed(() => props.summary.top.genres[0] ?? null)
const maxGenreMs = computed(() => Math.max(1, ...props.summary.top.genres.map(g => g.listenedMs)))
const topGenrePct = computed(() => {
  const sum = props.summary.top.genres.reduce((acc, g) => acc + g.listenedMs, 0)
  return topGenre.value && sum > 0 ? Math.round((topGenre.value.listenedMs / sum) * 100) : 0
})

const favHour = computed(() => props.summary.habits.favoriteHour ?? 0)
const favHourMinutes = computed(() => props.summary.habits.hours[favHour.value] || 0)
const maxHourMinutes = computed(() => Math.max(1, ...props.summary.habits.hours))
const hourWindow = computed(() => peakHourWindow(props.summary.habits.hours, favHour.value))

const favWeekday = computed(() => props.summary.habits.favoriteWeekday ?? 0)
const weekdayMinutes = computed(() => props.summary.habits.weekdays.map(ms => minutesFromMs(ms)))
const maxWeekdayMinutes = computed(() => Math.max(1, ...weekdayMinutes.value))
const secondWeekday = computed(() => {
  const sorted = props.summary.habits.weekdays
    .map((ms, index) => ({ index, ms }))
    .sort((a, b) => b.ms - a.ms)
  return sorted[1] && sorted[1].ms > 0 ? sorted[1] : null
})

const streakInfo = computed(() => props.summary.habits.longestStreak)
const biggestDay = computed(() => props.summary.habits.biggestDay)
const streakCalendar = computed(() => {
  const { year, month, count } = streakCalendarMonth(props.summary)
  const title = capitalizeFirst(
    formatPeriodLabel(`${year}-${String(month).padStart(2, '0')}`, false, resolvedLocale.value, t),
    resolvedLocale.value,
  )
  const days = Array.from({ length: count }, (_, idx) => {
    const day = idx + 1
    const iso = `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`
    const inStreak = Boolean(streakInfo.value && iso >= streakInfo.value.from && iso <= streakInfo.value.to)
    const isBiggest = biggestDay.value?.day === iso
    return { day, iso, inStreak, isBiggest }
  })
  const biggestInStreak = Boolean(
    streakInfo.value && biggestDay.value && biggestDay.value.day >= streakInfo.value.from && biggestDay.value.day <= streakInfo.value.to,
  )
  const biggestWeekday = biggestDay.value
    ? capitalizeFirst(
        t(`recap.weekdays.full${new Date(biggestDay.value.day + 'T12:00:00Z').getUTCDay()}`),
        resolvedLocale.value,
      )
    : ''
  return { title, count, days, biggestInStreak, biggestWeekday }
})

const introTitle = computed(() => {
  const parts = parsePeriodParts(props.summary.periodId)
  return props.summary.partial
    ? t('recap.story.introTitleYearPartial', { year: parts.year })
    : t('recap.story.introTitleYear', { year: parts.year })
})

const introCovers = computed(() => {
  const list = collectCoverUrls(props.summary, 512, 3)
  return [list[0] ?? null, list[1] ?? list[0] ?? null, list[2] ?? list[0] ?? null]
})

const summaryCovers = computed(() => collectCoverUrls(props.summary, 128, 4))

const currentArtwork = computed(() => {
  const id = currentSlide.value.id
  if (id === 'topTrack' || id === 'topTracks') return props.summary.top.tracks[0]?.artwork ?? null
  if (id === 'topArtist' || id === 'topArtists') return props.summary.top.artists[0]?.artwork ?? null
  if (id === 'topAlbum' || id === 'topAlbums') return props.summary.top.albums[0]?.artwork ?? null
  if (id === 'discoveries') return props.summary.discoveries.topNew[0]?.artwork ?? null
  return props.summary.top.tracks[0]?.artwork ?? null
})

function playbackEntryForTrack(track: RecapTrack | null | undefined): PlaybackEntry | undefined {
  if (!track) return undefined
  if (track.item?.entry) return track.item.entry
  if (track.source === 'local') return { source: 'local', trackId: track.key }
  const videoId = track.key.replace(/^youtube:/, '')
  const saved = library.youtubeSongMap.get(videoId)
  if (saved) return { source: 'youtube', song: saved.song }
  return {
    source: 'youtube',
    song: {
      videoId,
      title: track.title,
      artists: [track.artist],
      album: track.album,
      artwork: track.artwork,
      duration: null,
    },
  }
}

function playbackEntryForGroup(group: RecapGroup | null | undefined): PlaybackEntry | undefined {
  if (!group) return undefined
  const match = [...props.summary.top.tracks, ...props.summary.discoveries.topNew]
    .find(tr => tr.key === group.trackKey)
  if (match) return playbackEntryForTrack(match)
  if (group.trackKey && !group.trackKey.startsWith('youtube:')) {
    return { source: 'local', trackId: group.trackKey }
  }
  if (group.trackKey?.startsWith('youtube:')) {
    const videoId = group.trackKey.slice(8)
    const saved = library.youtubeSongMap.get(videoId)
    if (saved) return { source: 'youtube', song: saved.song }
  }
  if (group.name && group.subtitle) {
    return {
      source: 'youtube',
      song: {
        videoId: group.trackKey?.replace(/^youtube:/, '') || '',
        title: group.name,
        artists: [group.subtitle],
        album: group.name,
        albumId: group.id,
        artwork: group.artwork,
        duration: null,
      },
    }
  }
  return undefined
}

const topTrackEntry = computed(() => playbackEntryForTrack(topTrack.value))
const topTrackMotion = useMotionArt(
  computed(() => props.open && currentSlide.value.id === 'topTrack' && !isReduced.value),
  topTrackEntry,
)

const topAlbum = computed(() => props.summary.top.albums[0] ?? null)
const topAlbumEntry = computed(() => playbackEntryForGroup(topAlbum.value))
const topAlbumMeta = computed(() => {
  if (!topAlbum.value) return ''
  const mins = t('recap.meta.minuteShort', { count: formatMinutes(topAlbum.value.listenedMs, resolvedLocale.value) })
  const plays = t('recap.meta.playShort', { count: topAlbum.value.plays.toLocaleString(resolvedLocale.value) })
  return topAlbum.value.subtitle ? `${topAlbum.value.subtitle} · ${mins} · ${plays}` : `${mins} · ${plays}`
})

// Extract dominant colors from the top 5 tracks' covers for a smooth multi-stop vertical gradient.
const TRACK_GRADIENT_FALLBACKS = ['#166b5b', '#4d228f', '#7a5210', '#2b4f6e', '#106482']
const trackDominantColors = ref<string[]>([])
let trackColorGen = 0

async function extractTrackDominant(source: string): Promise<string | null> {
  if (!import.meta.client || !source) return null
  try {
    const image = await loadArtwork(source, 128)
    const size = 64
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = size
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    if (!ctx) return null
    ctx.drawImage(image, 0, 0, size, size)
    return albumDominant(ctx.getImageData(0, 0, size, size).data, size, size, 4)
  } catch {
    return null
  }
}

watch(
  () => [props.open, ...props.summary.top.tracks.slice(0, 5).map(tr => tr.artwork ?? '')],
  async ([isOpen]) => {
    if (!import.meta.client || !isOpen) return
    const own = ++trackColorGen
    const topFive = props.summary.top.tracks.slice(0, 5)
    if (!topFive.length) {
      trackDominantColors.value = []
      return
    }
    const resolved = await Promise.all(
      topFive.map((tr, idx) =>
        tr.artwork
          ? extractTrackDominant(tr.artwork).then(c => normalizeTrackGradientColor(c ?? TRACK_GRADIENT_FALLBACKS[idx % TRACK_GRADIENT_FALLBACKS.length]!))
          : Promise.resolve(normalizeTrackGradientColor(TRACK_GRADIENT_FALLBACKS[idx % TRACK_GRADIENT_FALLBACKS.length]!)),
      ),
    )
    if (own === trackColorGen) {
      trackDominantColors.value = resolved
    }
  },
  { immediate: true },
)

const topTracksGradient = computed(() => {
  const count = Math.min(5, props.summary.top.tracks.length)
  if (count <= 0) return ''
  const colors = Array.from({ length: count }, (_, idx) =>
    normalizeTrackGradientColor(trackDominantColors.value[idx] ?? TRACK_GRADIENT_FALLBACKS[idx % TRACK_GRADIENT_FALLBACKS.length]!),
  )
  if (colors.length === 1) return colors[0]!
  // Align each color stop with its row inside the -8% inset gradient layer (hero at ~32%, row 5 at ~82%).
  const stops = colors.map((color, idx) => {
    const pct = 32 + (idx / (colors.length - 1)) * 50
    return `${color} ${pct.toFixed(1)}%`
  })
  return `linear-gradient(180deg, ${colors[0]} 0%, ${stops.join(', ')}, ${colors[colors.length - 1]} 100%)`
})

function buildSlideAnnouncement(): string {
  const id = currentSlide.value.id
  if (id === 'intro') return `${introTitle.value}. ${formatDateRange(props.summary.from, props.summary.to, resolvedLocale.value)}`
  if (id === 'minutes') return `${t('recap.story.minutesTitle')}: ${formatMinutesText(totalMinutes.value, resolvedLocale.value, tp)}`
  if (id === 'topTrack' && topTrack.value) return `${t('recap.story.topTrackTitle')}: ${topTrack.value.title}, ${topTrack.value.artist}`
  if (id === 'topTracks') return `${t('recap.story.topTracksTitle', { count: props.summary.top.tracks.length })}: ${topTrack.value?.title ?? ''}`
  if (id === 'topArtist') return `${t('recap.story.topArtistTitle')}: ${props.summary.top.artists[0]?.name ?? ''}`
  if (id === 'topArtists') return `${t('recap.story.topArtistsTitleYear')}: ${props.summary.top.artists[0]?.name ?? ''}`
  if (id === 'topAlbum') return `${t('recap.story.topAlbumTitle')}: ${props.summary.top.albums[0]?.name ?? ''}`
  if (id === 'topAlbums') return `${t('recap.story.topAlbumsTitle')}: ${props.summary.top.albums[0]?.name ?? ''}`
  if (id === 'topGenres' && topGenre.value) return t('recap.story.topGenresTitle', { genre: topGenre.value.name })
  if (id === 'hour') return `${t('recap.story.hourTitle')}: ${formatHourLabel(favHour.value)}`
  if (id === 'weekday') return t('recap.story.weekdayTitle', { weekday: t(`recap.weekdays.plural${favWeekday.value}`) })
  if (id === 'streak') return `${t('recap.story.streakTitle')}: ${tp('recap.meta.day', streakInfo.value?.days ?? 0)}`
  if (id === 'discoveries') return `${t('recap.story.discoveriesTitle')}: ${props.summary.discoveries.newTracks} ${t('recap.story.discoveriesNewSongs')}`
  return t('recap.story.summaryTitle', { period: periodLower.value })
}

const liveAnnouncement = ref('')

// Reset counters cleanly
function setFinalCounters() {
  displayTotalMinutes.value = totalMinutes.value
  displayHourMinutes.value = favHourMinutes.value
  displayStreakDays.value = streakInfo.value?.days ?? 0
  displayNewTracks.value = props.summary.discoveries.newTracks
  displayNewArtists.value = props.summary.discoveries.newArtists
}

// GSAP slide animation context
let gsapCtx: gsap.Context | null = null
let activeTimeline: gsap.core.Timeline | null = null

function clearSlideAnimations() {
  activeTimeline?.kill()
  activeTimeline = null
  gsapCtx?.revert()
  gsapCtx = null
}

function animateCounter(
  tl: gsap.core.Timeline,
  target: Ref<number>,
  finalValue: number,
  durationSec: number,
  atSec: number,
  fromOne = false,
) {
  if (finalValue <= 0) {
    target.value = 0
    return
  }
  const startValue = fromOne || finalValue <= 30 ? 1 : Math.round(finalValue * 0.65)
  target.value = startValue
  const state = { val: startValue }
  tl.to(state, {
    val: finalValue,
    duration: durationSec,
    ease: 'power4.out',
    onUpdate: () => {
      target.value = Math.round(state.val)
    },
  }, atSec)
}

function runSlideEntrance(targetEl?: Element | HTMLElement | null) {
  clearSlideAnimations()
  const scopeEl = targetEl instanceof HTMLElement ? targetEl : slideBodyRef.value
  if (!props.open || !scopeEl) return

  const slideId = currentSlide.value.id
  setFinalCounters()

  // topArtist and topAlbum manage their own GSAP reveal timeline inside RecapSpotlight.
  if (slideId === 'topArtist' || slideId === 'topAlbum') return

  if (isReduced.value) return

  gsapCtx = gsap.context(() => {
    const mm = gsap.matchMedia()
    mm.add('(prefers-reduced-motion: no-preference)', () => {
      const tl = gsap.timeline({ defaults: { ease: 'power3.out' } })
      activeTimeline = tl

      if (slideId === 'intro') {
        const arcs = stageRef.value?.querySelector('.story-arcs')
        if (arcs) tl.from(arcs, { opacity: 0, duration: 0.52 }, 0)
        tl.from('.intro-tile', { y: 22, scale: 0.95, opacity: 0, duration: 0.56, stagger: 0.06 }, 0.08)
          .from('.story-head', { y: 14, opacity: 0, duration: 0.48 }, 0.26)
          .from('.intro-period-strip', { opacity: 0, duration: 0.36 }, 0.44)
      } else if (slideId === 'minutes') {
        tl.from('.story-head', { y: 12, opacity: 0, duration: 0.42 }, 0)
          .from('.minutes-stage', { scale: 0.94, opacity: 0, duration: 0.52 }, 0.12)
          .from('.stat-cell', { y: 12, opacity: 0, duration: 0.38, stagger: 0.07 }, 0.48)
        animateCounter(tl, displayTotalMinutes, totalMinutes.value, 0.78, 0.14)
      } else if (slideId === 'topTrack') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.top-track-art', { scale: 0.92, y: 16, opacity: 0, duration: 0.62 }, 0.09)
          .from('.top-track-meta', { y: 14, opacity: 0, duration: 0.42 }, 0.34)
      } else if (slideId === 'topTracks' || slideId === 'topArtists') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.track-hero, .artist-hero', { scale: 0.94, opacity: 0, duration: 0.5 }, 0.1)
          .from('.rank-item', { y: 12, opacity: 0, duration: 0.38, stagger: 0.07 }, 0.26)
      } else if (slideId === 'topAlbums') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.album-hero', { scale: 0.95, opacity: 0, duration: 0.46 }, 0.1)
          .from('.album-disc', { x: -24, opacity: 0, duration: 0.54 }, 0.28)
          .from('.rank-item', { y: 12, opacity: 0, duration: 0.38, stagger: 0.07 }, 0.32)
      } else if (slideId === 'topGenres') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.genre-row', { y: 10, opacity: 0, duration: 0.36, stagger: 0.065 }, 0.14)
          .from('.genre-fill', { scaleX: 0, duration: 0.68, stagger: 0.07, ease: 'power4.out' }, 0.22)
      } else if (slideId === 'hour') {
        tl.from('.story-head, .hour-hero-block', { y: 12, opacity: 0, duration: 0.44, stagger: 0.08 }, 0)
          .from('.hour-chart-card', { opacity: 0, duration: 0.36 }, 0.2)
          .from('.hour-bar', { scaleY: 0, duration: 0.54, stagger: 0.016, ease: 'power4.out' }, 0.26)
        animateCounter(tl, displayHourMinutes, favHourMinutes.value, 0.62, 0.28)
      } else if (slideId === 'weekday') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.4 }, 0)
          .from('.weekday-bar', { scaleY: 0, duration: 0.58, stagger: 0.055, ease: 'power4.out' }, 0.16)
          .from('.weekday-val', { opacity: 0, duration: 0.26, stagger: 0.055 }, 0.4)
      } else if (slideId === 'streak') {
        tl.from('.story-head', { y: 12, opacity: 0, duration: 0.46 }, 0)
          .from('.streak-calendar', { opacity: 0, duration: 0.34 }, 0.16)
          .from('.streak-day.is-streak', { scale: 0.85, opacity: 0.35, duration: 0.26, stagger: 0.028 }, 0.28)
          .from('.biggest-day-band', { y: 14, opacity: 0, duration: 0.42 }, 0.68)
        animateCounter(tl, displayStreakDays, streakInfo.value?.days ?? 0, 0.56, 0.05, true)
      } else if (slideId === 'discoveries') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.discovery-box', { y: 12, opacity: 0, duration: 0.44, stagger: 0.08 }, 0.1)
          .from('.rank-item', { y: 12, opacity: 0, duration: 0.38, stagger: 0.085 }, 0.36)
        animateCounter(tl, displayNewTracks, props.summary.discoveries.newTracks, 0.66, 0.12)
        animateCounter(tl, displayNewArtists, props.summary.discoveries.newArtists, 0.56, 0.18)
      } else if (slideId === 'summary') {
        tl.from('.story-head', { y: 10, opacity: 0, duration: 0.38 }, 0)
          .from('.mini-share-card', { scale: 0.95, y: 18, opacity: 0, duration: 0.58 }, 0.1)
          .from('.story-actions-stack > *', { y: 12, opacity: 0, duration: 0.38, stagger: 0.08 }, 0.34)
      }

      if (paused.value) tl.pause()
    })
  }, scopeEl)
}

function onSlideEnter(el: Element) {
  runSlideEntrance(el)
}

watch(paused, (isPaused) => {
  if (props.open) {
    if (isPaused) storyAudio.pause()
    else storyAudio.resume()
  }
  if (!activeTimeline) return
  if (isPaused) activeTimeline.pause()
  else activeTimeline.resume()
})

// Auto-advance timer (disabled when reduced motion is active or on the final summary slide).
function stopTimer() {
  if (rafId) {
    cancelAnimationFrame(rafId)
    rafId = 0
  }
}

function tick(now: number) {
  const dwell = currentSlide.value.dwellMs
  if (!props.open || isReduced.value || dwell === null) {
    progressFill.value = dwell === null || isReduced.value ? 100 : 0
    rafId = 0
    return
  }
  if (!paused.value) {
    if (lastTick > 0) elapsedMs += now - lastTick
    const ratio = Math.min(1, elapsedMs / dwell)
    progressFill.value = ratio * 100
    if (ratio >= 1) {
      lastTick = 0
      nextSlide(false)
      return
    }
  }
  lastTick = now
  rafId = requestAnimationFrame(tick)
}

function startSlideTimer() {
  stopTimer()
  elapsedMs = 0
  lastTick = 0
  const dwell = currentSlide.value.dwellMs
  if (!props.open) return
  if (isReduced.value || dwell === null) {
    progressFill.value = 100
    return
  }
  progressFill.value = 0
  rafId = requestAnimationFrame(tick)
}

let userClosed = false
let reachedLastSlide = false

function goToSlide(index: number, manual = true) {
  const bounded = Math.max(0, Math.min(slides.value.length - 1, index))
  sharePaused.value = false
  manualPaused.value = false
  currentIndex.value = bounded
  if (bounded >= slides.value.length - 1 || currentSlide.value.id === 'summary') {
    reachedLastSlide = true
    recap.markSeen(props.summary.periodId)
  }
  if (manual) {
    liveAnnouncement.value = buildSlideAnnouncement()
  }
}

function prevSlide() {
  if (currentIndex.value === 0) {
    // Restart first slide cleanly
    liveAnnouncement.value = buildSlideAnnouncement()
    startSlideTimer()
    void nextTick(() => runSlideEntrance(slideBodyRef.value))
    return
  }
  goToSlide(currentIndex.value - 1, true)
}

function nextSlide(manual = true) {
  if (currentIndex.value >= slides.value.length - 1) return
  goToSlide(currentIndex.value + 1, manual)
}

function closeDialog() {
  userClosed = true
  recap.markSeen(props.summary.periodId)
  void storyAudio.stop()
  stopTimer()
  clearSlideAnimations()
  setBackgroundInert(false)
  emit('close')
}

// Lazy/intent-driven share PNG rendering, cached per slide + locale and cancelling stale renders.
const SHARE_PREPARE_DELAY_MS = 1200
const shareBlobCache = new Map<string, Blob>()
const sharingSlide = ref(false)
const waitingForShareBlob = ref(false)
const shareStatus = ref('')
let slideShareGen = 0
let shareInFlightKey = ''
let sharePrepareTimer: ReturnType<typeof setTimeout> | null = null

function shareCacheKey(slideId: RecapSlideKind): string {
  return `${props.summary.periodId}:${slideId}:${resolvedLocale.value}`
}

function clearSharePrepareTimer() {
  if (sharePrepareTimer !== null) {
    clearTimeout(sharePrepareTimer)
    sharePrepareTimer = null
  }
}

function cancelPendingSlideShare() {
  clearSharePrepareTimer()
  slideShareGen++
  shareInFlightKey = ''
  waitingForShareBlob.value = false
}

function scheduleSlideShare() {
  clearSharePrepareTimer()
  if (!import.meta.client || !props.open) return
  const slideId = currentSlide.value.id
  if (shareBlobCache.has(shareCacheKey(slideId))) return
  sharePrepareTimer = setTimeout(() => {
    sharePrepareTimer = null
    if (props.open && currentSlide.value.id === slideId) {
      void ensureSlideShare(slideId, false)
    }
  }, SHARE_PREPARE_DELAY_MS)
}

function onShareButtonIntent() {
  clearSharePrepareTimer()
  if (!props.open) return
  void ensureSlideShare(currentSlide.value.id, false)
}

async function ensureSlideShare(slideId: RecapSlideKind, reportErrors = false): Promise<void> {
  if (!import.meta.client || !props.open) return
  const key = shareCacheKey(slideId)
  if (shareBlobCache.has(key)) {
    if (waitingForShareBlob.value) {
      waitingForShareBlob.value = false
      shareStatus.value = ''
    }
    return
  }
  if (shareInFlightKey === key) return

  const own = ++slideShareGen
  shareInFlightKey = key
  try {
    const blob = await renderStorySlideCardBlob(props.summary, slideId, {
      locale: resolvedLocale.value,
      t,
      tp,
    })
    if (own !== slideShareGen) return
    shareBlobCache.set(key, blob)
    if (waitingForShareBlob.value) {
      waitingForShareBlob.value = false
      shareStatus.value = ''
    }
  } catch {
    if (own !== slideShareGen) return
    const hadUserTap = reportErrors || waitingForShareBlob.value
    waitingForShareBlob.value = false
    if (hadUserTap) {
      shareStatus.value = t('recap.states.shareError')
    }
  } finally {
    if (own === slideShareGen && shareInFlightKey === key) {
      shareInFlightKey = ''
    }
  }
}

async function handleShareSlide() {
  if (sharingSlide.value || waitingForShareBlob.value) return
  const slideId = currentSlide.value.id
  const cached = shareBlobCache.get(shareCacheKey(slideId))
  if (!cached) {
    // Do not await rendering inside the click gesture (iOS Safari drops user activation).
    waitingForShareBlob.value = true
    shareStatus.value = t('recap.actions.preparingImage')
    clearSharePrepareTimer()
    void ensureSlideShare(slideId, true)
    return
  }
  shareStatus.value = ''
  sharePaused.value = true
  sharingSlide.value = true
  try {
    const suffix = slideId === 'summary' ? '' : `-${slideId}`
    const filename = `${t('recap.story.summaryShareFilePrefix')}-${props.summary.periodId}${suffix}.png`
    await shareOrDownloadPng(cached, filename, `${t('recap.title')} · ${periodLabel.value}`)
  } catch {
    shareStatus.value = t('recap.states.shareError')
  } finally {
    sharingSlide.value = false
    sharePaused.value = false
  }
}

// Pointer hold-to-pause (>= 180 ms) and 1/3 left / 2/3 right tap zones
let pointerDownAt = 0
let pointerStartX = 0
let pointerStartY = 0
let holdTimer: ReturnType<typeof setTimeout> | null = null
let holdTriggered = false

function clearHoldTimer() {
  if (holdTimer !== null) {
    clearTimeout(holdTimer)
    holdTimer = null
  }
}

function isInteractiveTarget(target: EventTarget | null): boolean {
  if (!(target instanceof Element)) return false
  return Boolean(target.closest('button, a, [role="button"]'))
}

function onStagePointerDown(event: PointerEvent) {
  if (event.button !== 0 || isInteractiveTarget(event.target)) return
  pointerDownAt = performance.now()
  pointerStartX = event.clientX
  pointerStartY = event.clientY
  holdTriggered = false
  clearHoldTimer()
  holdTimer = setTimeout(() => {
    if (isReduced.value) return
    holdTriggered = true
    holdPaused.value = true
  }, 180)
}

function onStagePointerUp(event: PointerEvent) {
  clearHoldTimer()
  if (holdPaused.value) {
    holdPaused.value = false
    if (holdTriggered) {
      holdTriggered = false
      return
    }
  }
  if (!pointerDownAt || isInteractiveTarget(event.target)) {
    pointerDownAt = 0
    return
  }
  const dx = Math.abs(event.clientX - pointerStartX)
  const dy = Math.abs(event.clientY - pointerStartY)
  pointerDownAt = 0
  if (dx > 14 || dy > 14) return

  if (sharePaused.value) {
    sharePaused.value = false
    return
  }
  const rect = stageRef.value?.getBoundingClientRect()
  if (!rect || rect.width <= 0) return
  const relX = (event.clientX - rect.left) / rect.width
  if (relX < 1 / 3) prevSlide()
  else nextSlide(true)
}

function onStagePointerCancel() {
  clearHoldTimer()
  holdPaused.value = false
  holdTriggered = false
  pointerDownAt = 0
}

// Focus management, inert background & keyboard shortcuts
let previousFocus: HTMLElement | null = null
let lastTrigger: { element: HTMLElement; time: number } | null = null
let inertTarget: HTMLElement | null = null

function recordTrigger(event: Event) {
  const target = (event.target as Element | null)?.closest<HTMLElement>('button, a, [tabindex]')
  if (target && !dialogRef.value?.contains(target)) {
    lastTrigger = { element: target, time: performance.now() }
  }
}

function setBackgroundInert(active: boolean) {
  if (!import.meta.client) return
  if (active) {
    if (inertTarget) return
    const root = document.getElementById('__nuxt') ?? document.querySelector<HTMLElement>('.app-shell')
    if (root && !root.contains(dialogRef.value ?? null) && !root.inert) {
      root.inert = true
      inertTarget = root
    }
  } else if (inertTarget) {
    inertTarget.inert = false
    inertTarget = null
  }
}

function focusables(): HTMLElement[] {
  if (!dialogRef.value) return []
  return [...dialogRef.value.querySelectorAll<HTMLElement>(
    'button:not(:disabled), a[href], [tabindex]:not([tabindex="-1"])',
  )].filter((el) => {
    if (el === closeBtnRef.value) return true
    const style = getComputedStyle(el)
    return style.display !== 'none' && style.visibility !== 'hidden'
  })
}

function onKeyDown(event: KeyboardEvent) {
  if (!props.open) return
  if (event.key === 'Escape') {
    event.preventDefault()
    event.stopPropagation()
    closeDialog()
    return
  }
  if (event.key === 'ArrowLeft') {
    event.preventDefault()
    event.stopPropagation()
    prevSlide()
    return
  }
  if (event.key === 'ArrowRight') {
    event.preventDefault()
    event.stopPropagation()
    nextSlide(true)
    return
  }
  if (event.key === ' ' || event.code === 'Space') {
    const active = document.activeElement
    if (
      active instanceof HTMLInputElement ||
      active instanceof HTMLTextAreaElement ||
      active instanceof HTMLSelectElement ||
      (active instanceof HTMLElement && active.isContentEditable)
    ) {
      return
    }
    event.preventDefault()
    event.stopPropagation()
    if (sharePaused.value) sharePaused.value = false
    else manualPaused.value = !manualPaused.value
    return
  }
  if (event.key === 'Tab') {
    const list = focusables()
    if (!list.length) return
    event.preventDefault()
    const idx = list.indexOf(document.activeElement as HTMLElement)
    const delta = event.shiftKey ? -1 : 1
    const nextIdx = idx === -1 ? 0 : (idx + delta + list.length) % list.length
    list[nextIdx]?.focus({ preventScroll: true })
  }
}

function onVisibilityChange() {
  hiddenPaused.value = document.hidden
}

const overlayOpen = ref(false)
useOverlayHistory('recap-story', () => overlayOpen.value, closeDialog)

watch(() => props.open, async (isOpen) => {
  if (!import.meta.client) return
  if (isOpen) {
    const active = document.activeElement instanceof HTMLElement ? document.activeElement : null
    if (active && active !== document.body && active !== document.documentElement && active.id !== 'main' && !dialogRef.value?.contains(active)) {
      previousFocus = active
    } else if (lastTrigger && performance.now() - lastTrigger.time < 600 && lastTrigger.element.isConnected && !dialogRef.value?.contains(lastTrigger.element)) {
      previousFocus = lastTrigger.element
    } else {
      previousFocus = props.fallbackFocus ?? null
    }
    userClosed = false
    reachedLastSlide = slides.value.length <= 1
    currentIndex.value = 0
    manualPaused.value = false
    holdPaused.value = false
    sharePaused.value = false
    shareStatus.value = ''
    liveAnnouncement.value = ''
    hiddenPaused.value = document.hidden
    overlayOpen.value = true
    await nextTick()
    if (!props.open) return
    setBackgroundInert(true)
    dialogRef.value?.focus({ preventScroll: true })
    startSlideTimer()
    runSlideEntrance(slideBodyRef.value)
    scheduleSlideShare()
    if (!storyAudio.started.value && hasPrimedRecapAudio()) {
      storyAudio.start()
    }
    void playCurrentSlideAudio()
    if (paused.value) storyAudio.pause()
  } else {
    overlayOpen.value = false
    void storyAudio.stop()
    stopTimer()
    clearSlideAnimations()
    clearHoldTimer()
    cancelPendingSlideShare()
    shareStatus.value = ''
    setBackgroundInert(false)
    const target = previousFocus?.isConnected
      ? previousFocus
      : (props.fallbackFocus?.isConnected ? props.fallbackFocus : null)
    previousFocus = null
    await nextTick()
    if (!props.open && target?.isConnected) {
      requestAnimationFrame(() => {
        if (!props.open && target.isConnected) {
          target.focus({ preventScroll: true })
        }
      })
    }
  }
}, { immediate: true })

watch(currentIndex, () => {
  if (!props.open) return
  void playCurrentSlideAudio()
  if (paused.value) storyAudio.pause()
  shareStatus.value = ''
  cancelPendingSlideShare()
  startSlideTimer()
  scheduleSlideShare()
})

watch(() => props.summary, () => {
  shareBlobCache.clear()
  cancelPendingSlideShare()
  shareStatus.value = ''
  if (props.open) scheduleSlideShare()
})

watch(() => props.summary.periodId, () => {
  if (props.open) {
    const wasFirst = currentIndex.value === 0
    userClosed = false
    reachedLastSlide = slides.value.length <= 1
    currentIndex.value = 0
    startSlideTimer()
    if (wasFirst) {
      void nextTick(() => {
        runSlideEntrance(slideBodyRef.value)
      })
    }
  }
})

watch(isReduced, (reduced) => {
  if (!props.open) return
  if (reduced) {
    stopTimer()
    clearHoldTimer()
    holdPaused.value = false
    progressFill.value = 100
    setFinalCounters()
  } else {
    startSlideTimer()
  }
})

onMounted(() => {
  window.addEventListener('pointerdown', recordTrigger, { capture: true, passive: true })
  window.addEventListener('click', recordTrigger, { capture: true, passive: true })
  window.addEventListener('keydown', onKeyDown, true)
  document.addEventListener('visibilitychange', onVisibilityChange)
  if (props.open) {
    overlayOpen.value = true
  }
})

onBeforeUnmount(() => {
  void storyAudio.stop()
  window.removeEventListener('pointerdown', recordTrigger, true)
  window.removeEventListener('click', recordTrigger, true)
  window.removeEventListener('keydown', onKeyDown, true)
  document.removeEventListener('visibilitychange', onVisibilityChange)
  if (props.open && (reachedLastSlide || userClosed || currentIndex.value >= slides.value.length - 1)) {
    recap.markSeen(props.summary.periodId)
  }
  overlayOpen.value = false
  setBackgroundInert(false)
  stopTimer()
  clearSlideAnimations()
  clearHoldTimer()
  cancelPendingSlideShare()
})
</script>

<template>
  <Teleport to="body">
    <div
      v-if="open"
      ref="dialogRef"
      class="recap-story-overlay"
      :class="{ 'is-reduced': isReduced }"
      :data-story-tone="currentSlide.tone"
      role="dialog"
      aria-modal="true"
      :aria-label="t('recap.story.dialogAria', { period: periodLabel })"
      tabindex="-1"
    >
      <div class="recap-story-backdrop" aria-hidden="true">
        <AmbientCanvas
          class="recap-story-ambient"
          :artwork="currentArtwork"
          :palette="[]"
          :playing="!paused && !isReduced"
        />
      </div>

      <div class="desktop-stage-corner" aria-hidden="true">
        <strong>{{ t('recap.title') }}</strong>
        <span>{{ periodLabel }}</span>
        <span class="tabular">{{ t('recap.meta.cardOfTotal', { current: currentIndex + 1, total: slides.length }) }}</span>
      </div>

      <div class="desktop-carousel">
        <button
          type="button"
          class="desktop-nav-btn"
          :disabled="currentIndex === 0"
          :aria-label="t('recap.actions.previousCard')"
          @click="prevSlide"
        >
          <OIcon name="back" :size="22" />
        </button>

        <div class="desktop-story-shell">
          <div
            ref="stageRef"
            class="story-stage"
            :class="{
              'is-ambient-stage': currentSlide.id === 'topTrack' && Boolean(topTrack?.artwork),
              'is-tracks-stage': currentSlide.id === 'topTracks',
              'is-spotlight-stage': currentSlide.id === 'topArtist' || currentSlide.id === 'topAlbum',
            }"
            @pointerdown="onStagePointerDown"
            @pointerup="onStagePointerUp"
            @pointercancel="onStagePointerCancel"
          >
            <!-- Top Track Big Picture ambient background -->
            <div v-if="currentSlide.id === 'topTrack' && topTrack?.artwork" class="story-stage-ambient" aria-hidden="true">
              <AmbientCanvas
                :artwork="topTrack.artwork"
                :palette="[]"
                :playing="!paused && !isReduced"
              />
              <div class="story-stage-scrim" />
            </div>

            <!-- Top 5 Tracks smooth vertical dominant-color gradient -->
            <div v-else-if="currentSlide.id === 'topTracks'" class="story-tracks-bg" aria-hidden="true">
              <div
                class="story-tracks-gradient"
                :class="{ 'is-paused': paused || isReduced }"
                :style="{ background: topTracksGradient }"
              />
              <div class="story-tracks-veil" />
            </div>

            <!-- Signature concentric acoustic arcs -->
            <svg class="story-arcs" viewBox="0 0 390 844" fill="none" aria-hidden="true">
              <circle cx="330" cy="210" r="180" stroke="var(--story-accent)" stroke-opacity="0.18" stroke-width="1.5" />
              <circle cx="330" cy="210" r="260" stroke="#ffffff" stroke-opacity="0.11" stroke-width="1" />
              <circle cx="60" cy="700" r="210" stroke="var(--story-accent-alt)" stroke-opacity="0.17" stroke-width="1.5" />
            </svg>

            <header class="story-chrome">
              <div
                class="story-progress"
                role="progressbar"
                :style="{ '--seg-count': slides.length }"
                :aria-label="paused ? t('recap.story.progressPausedAria', { current: currentIndex + 1, total: slides.length }) : t('recap.story.progressAria')"
                aria-valuemin="1"
                :aria-valuemax="slides.length"
                :aria-valuenow="currentIndex + 1"
              >
                <span
                  v-for="(slide, idx) in slides"
                  :key="slide.id"
                  class="story-seg"
                  :class="{ done: idx < currentIndex, active: idx === currentIndex }"
                  :style="idx === currentIndex ? { '--fill': `${progressFill.toFixed(1)}%` } : undefined"
                />
              </div>

              <div class="story-topbar">
                <div class="story-brand">
                  <RecapBrandMark class="story-brand-mark" />
                  <div class="story-brand-copy">
                    <strong>{{ currentSlide.id === 'intro' ? 'Openfy' : t('recap.title') }}</strong>
                    <span>{{ currentSlide.id === 'intro' && !paused ? t('recap.title') : brandSubtitle }}</span>
                  </div>
                </div>

                <div class="story-controls">
                  <button
                    type="button"
                    class="story-icon-btn"
                    :aria-label="t('recap.actions.mute')"
                    :aria-pressed="effectiveMuted"
                    @click="toggleMute"
                  >
                    <OIcon :name="effectiveMuted ? 'volumeMute' : 'volume'" :size="19" />
                  </button>
                  <button
                    type="button"
                    class="story-icon-btn"
                    :disabled="sharingSlide || waitingForShareBlob"
                    :aria-label="t('recap.actions.shareCard')"
                    @focus="onShareButtonIntent"
                    @pointerenter="onShareButtonIntent"
                    @pointerdown="onShareButtonIntent"
                    @click="handleShareSlide"
                  >
                    <svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                      <path d="M12 3v12" />
                      <path d="m7 8 5-5 5 5" />
                      <path d="M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4" />
                    </svg>
                  </button>
                  <button
                    ref="closeBtnRef"
                    type="button"
                    class="story-icon-btn"
                    :aria-label="t('common.close')"
                    @click="closeDialog"
                  >
                    <OIcon name="close" :size="20" />
                  </button>
                </div>
              </div>
              <p v-if="shareStatus" class="story-share-status" role="status">
                {{ shareStatus }}
              </p>
            </header>

            <!-- Live region announcing manual slide changes for screen readers -->
            <div class="sr-only" aria-live="polite" aria-atomic="true">
              {{ liveAnnouncement }}
            </div>

            <Transition name="story-fade" mode="out-in" @enter="onSlideEnter">
              <section
                :key="currentSlide.id"
                ref="slideBodyRef"
                class="story-body"
                :class="{
                  'is-spotlight': currentSlide.id === 'topArtist' || currentSlide.id === 'topAlbum',
                  'is-ranked-slide': currentSlide.id === 'topTracks' || currentSlide.id === 'topArtists' || currentSlide.id === 'topAlbums',
                }"
              >
                <!-- 01 · Intro -->
                <template v-if="currentSlide.id === 'intro'">
                  <div class="intro-mosaic" aria-hidden="true">
                    <div class="intro-tile intro-tile-main">
                      <RecapArtwork :src="introCovers[0]" :size="512" />
                    </div>
                    <div class="intro-tile intro-tile-sec">
                      <RecapArtwork :src="introCovers[1]" :size="256" />
                    </div>
                    <div class="intro-tile intro-tile-ter">
                      <RecapArtwork :src="introCovers[2]" :size="256" />
                    </div>
                  </div>
                  <div class="story-head">
                    <h1 class="story-title story-title-lg">{{ introTitle }}</h1>
                    <p class="story-sub">{{ t('recap.story.introSub') }}</p>
                  </div>
                  <div class="intro-period-strip">
                    <span>{{ formatDateRange(summary.from, summary.to, resolvedLocale) }}</span>
                    <span class="tabular">{{ tp('recap.meta.activeDay', summary.totals.activeDays) }}</span>
                  </div>
                </template>

                <!-- 02 · Minutes -->
                <template v-else-if="currentSlide.id === 'minutes'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.minutesTitle') }}</h1>
                    <p class="story-sub">
                      {{ hoursAndMins.hasHours
                        ? t('recap.story.minutesSubHours', { hours: hoursAndMins.hoursText, minutes: hoursAndMins.minutesText })
                        : t('recap.story.minutesSubShort', { minutes: hoursAndMins.minutesText }) }}
                    </p>
                  </div>
                  <div class="minutes-stage">
                    <p class="hero-number">
                      <span aria-hidden="true">{{ displayTotalMinutes.toLocaleString(resolvedLocale) }}</span>
                      <span class="sr-only">{{ totalMinutes.toLocaleString(resolvedLocale) }}</span>
                    </p>
                    <p class="hero-unit">{{ t('recap.sections.minutesListened') }}</p>
                  </div>
                  <div class="stat-strip">
                    <div class="stat-cell">
                      <strong>{{ summary.totals.plays.toLocaleString(resolvedLocale) }}</strong>
                      <span>{{ t('recap.sections.plays') }}</span>
                    </div>
                    <div class="stat-cell">
                      <strong>{{ summary.totals.distinctTracks.toLocaleString(resolvedLocale) }}</strong>
                      <span>{{ t('recap.sections.tracksShort') }}</span>
                    </div>
                    <div class="stat-cell">
                      <strong>{{ summary.totals.distinctArtists.toLocaleString(resolvedLocale) }}</strong>
                      <span>{{ t('recap.sections.artistsShort') }}</span>
                    </div>
                  </div>
                </template>

                <!-- 03 · Top Track -->
                <template v-else-if="currentSlide.id === 'topTrack' && topTrack">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.topTrackTitle') }}</h1>
                    <p class="story-sub">
                      {{ topTrack.plays > 0
                        ? t('recap.story.topTrackSubPlays', { plays: tp('recap.meta.playFull', topTrack.plays, { count: topTrack.plays.toLocaleString(resolvedLocale) }), period: periodLower })
                        : t('recap.story.topTrackSubMinutes', { minutes: formatMinutesText(minutesFromMs(topTrack.listenedMs), resolvedLocale, tp), period: periodLower }) }}
                    </p>
                  </div>
                  <div class="top-track-art-wrap">
                    <div class="top-track-art">
                      <RecapArtwork :src="topTrack.artwork" :alt="topTrack.title" :size="512" />
                      <MotionArt
                        v-if="topTrackMotion.url.value"
                        :key="topTrackMotion.url.value"
                        :src="topTrackMotion.url.value"
                        :playing="!paused && !isReduced"
                        @failed="topTrackMotion.failed"
                      />
                    </div>
                  </div>
                  <div class="top-track-meta">
                    <h2>{{ topTrack.title }}</h2>
                    <span class="top-track-artist">{{ topTrack.artist }}</span>
                    <div class="top-track-stat">
                      <span>{{ topTrack.album ? t('recap.meta.albumPrefix', { album: topTrack.album }) : t('recap.meta.singleLabel') }}</span>
                      <strong>{{ t('recap.meta.minuteShort', { count: formatMinutes(topTrack.listenedMs, resolvedLocale) }) }}</strong>
                    </div>
                  </div>
                </template>

                <!-- 04 · Top 5 Tracks -->
                <template v-else-if="currentSlide.id === 'topTracks'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.topTracksTitle', { count: summary.top.tracks.length }) }}</h1>
                    <p class="story-sub">{{ t('recap.story.topTracksSub', { period: periodLower }) }}</p>
                  </div>
                  <div v-if="summary.top.tracks[0]" class="track-hero">
                    <div class="track-hero-art">
                      <RecapArtwork :src="summary.top.tracks[0].artwork" :alt="summary.top.tracks[0].title" :size="256" />
                    </div>
                    <div class="hero-card-info">
                      <span class="hero-rank-badge">{{ t('recap.meta.rankBadge', { rank: 1 }) }}</span>
                      <h2>{{ summary.top.tracks[0].title }}</h2>
                      <p>{{ summary.top.tracks[0].artist }}</p>
                      <span class="hero-card-metric">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(summary.top.tracks[0].listenedMs, resolvedLocale) }) }} · {{ t('recap.meta.playShort', { count: summary.top.tracks[0].plays.toLocaleString(resolvedLocale) }) }}
                      </span>
                    </div>
                  </div>
                  <ol class="rank-list" start="2">
                    <li v-for="(track, idx) in summary.top.tracks.slice(1, 5)" :key="track.key" class="rank-item">
                      <span class="rank-num">{{ idx + 2 }}</span>
                      <div class="rank-art">
                        <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
                      </div>
                      <div class="rank-copy">
                        <strong>{{ track.title }}</strong>
                        <span>{{ track.artist }}</span>
                      </div>
                      <div class="rank-val">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                        <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
                      </div>
                    </li>
                  </ol>
                </template>

                <!-- 05 · Top Artist Spotlight -->
                <template v-else-if="currentSlide.id === 'topArtist' && summary.top.artists.length">
                  <RecapSpotlight
                    :key="`topArtist:${summary.periodId}`"
                    :items="summary.top.artists.slice(0, 5)"
                    variant="artist"
                    :title="t('recap.story.topArtistTitle')"
                    :paused="paused"
                    :reduced="isReduced"
                  />
                </template>

                <!-- 06 · Top 5 Artists -->
                <template v-else-if="currentSlide.id === 'topArtists'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.topArtistsTitleYear') }}</h1>
                    <p class="story-sub">
                      {{ t('recap.story.topArtistsSub', { total: summary.totals.distinctArtists.toLocaleString(resolvedLocale), count: summary.top.artists.length }) }}
                    </p>
                  </div>
                  <div v-if="summary.top.artists[0]" class="artist-hero">
                    <div class="artist-hero-pic">
                      <RecapArtwork
                        :src="summary.top.artists[0].artwork"
                        :alt="summary.top.artists[0].name"
                        :size="256"
                        circle
                        :fallback-initial="summary.top.artists[0].name"
                      />
                    </div>
                    <div class="hero-card-info">
                      <span class="hero-rank-badge">{{ t('recap.meta.rankBadge', { rank: 1 }) }}</span>
                      <h2>{{ summary.top.artists[0].name }}</h2>
                      <span class="hero-card-metric">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(summary.top.artists[0].listenedMs, resolvedLocale) }) }} · {{ t('recap.meta.playShort', { count: summary.top.artists[0].plays.toLocaleString(resolvedLocale) }) }}
                      </span>
                    </div>
                  </div>
                  <ol class="rank-list" start="2">
                    <li v-for="(artist, idx) in summary.top.artists.slice(1, 5)" :key="artist.name" class="rank-item">
                      <span class="rank-num">{{ idx + 2 }}</span>
                      <div class="rank-art is-circle">
                        <RecapArtwork
                          :src="artist.artwork"
                          :alt="artist.name"
                          :size="128"
                          circle
                          :fallback-initial="artist.name"
                        />
                      </div>
                      <div class="rank-copy">
                        <strong>{{ artist.name }}</strong>
                        <span>{{ t('recap.meta.playShort', { count: artist.plays.toLocaleString(resolvedLocale) }) }}</span>
                      </div>
                      <div class="rank-val">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(artist.listenedMs, resolvedLocale) }) }}
                      </div>
                    </li>
                  </ol>
                </template>

                <!-- 07 · Top Album Spotlight -->
                <template v-else-if="currentSlide.id === 'topAlbum' && summary.top.albums.length">
                  <RecapSpotlight
                    :key="`topAlbum:${summary.periodId}`"
                    :items="summary.top.albums.slice(0, 5)"
                    variant="album"
                    :title="t('recap.story.topAlbumTitle')"
                    :meta-text="topAlbumMeta"
                    :motion-entry="topAlbumEntry"
                    :paused="paused"
                    :reduced="isReduced"
                  />
                </template>

                <!-- 06 · Top 5 Albums -->
                <template v-else-if="currentSlide.id === 'topAlbums'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.topAlbumsTitle') }}</h1>
                    <p class="story-sub">{{ t('recap.story.topAlbumsSub') }}</p>
                  </div>
                  <div v-if="summary.top.albums[0]" class="album-hero">
                    <div class="album-sleeve-wrap">
                      <div class="album-disc" aria-hidden="true" />
                      <div class="album-sleeve">
                        <RecapArtwork :src="summary.top.albums[0].artwork" :alt="summary.top.albums[0].name" :size="256" />
                      </div>
                    </div>
                    <div class="hero-card-info">
                      <span class="hero-rank-badge">{{ t('recap.meta.rankBadge', { rank: 1 }) }}</span>
                      <h2>{{ summary.top.albums[0].name }}</h2>
                      <p>{{ summary.top.albums[0].subtitle }}</p>
                      <span class="hero-card-metric">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(summary.top.albums[0].listenedMs, resolvedLocale) }) }} · {{ t('recap.meta.playShort', { count: summary.top.albums[0].plays.toLocaleString(resolvedLocale) }) }}
                      </span>
                    </div>
                  </div>
                  <ol class="rank-list" start="2">
                    <li v-for="(album, idx) in summary.top.albums.slice(1, 5)" :key="album.id || `${album.name}|${album.subtitle}`" class="rank-item">
                      <span class="rank-num">{{ idx + 2 }}</span>
                      <div class="rank-art">
                        <RecapArtwork :src="album.artwork" :alt="album.name" :size="128" />
                      </div>
                      <div class="rank-copy">
                        <strong>{{ album.name }}</strong>
                        <span>{{ album.subtitle }}</span>
                      </div>
                      <div class="rank-val">
                        {{ t('recap.meta.minuteShort', { count: formatMinutes(album.listenedMs, resolvedLocale) }) }}
                        <small>{{ t('recap.meta.playShort', { count: album.plays.toLocaleString(resolvedLocale) }) }}</small>
                      </div>
                    </li>
                  </ol>
                </template>

                <!-- 07 · Top Genres -->
                <template v-else-if="currentSlide.id === 'topGenres' && topGenre">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.topGenresTitle', { genre: topGenre.name }) }}</h1>
                    <p class="story-sub">{{ t('recap.story.topGenresSub', { pct: topGenrePct }) }}</p>
                  </div>
                  <div class="genre-bars" role="list" :aria-label="t('recap.sections.genres')">
                    <div
                      v-for="(genre, idx) in summary.top.genres.slice(0, 5)"
                      :key="genre.name"
                      class="genre-row"
                      :class="{ 'is-first': idx === 0 }"
                      role="listitem"
                    >
                      <div class="genre-row-head">
                        <strong>{{ idx + 1 }}. {{ genre.name }}</strong>
                        <span>{{ t('recap.meta.minuteShort', { count: formatMinutes(genre.listenedMs, resolvedLocale) }) }}</span>
                      </div>
                      <div class="genre-track">
                        <div class="genre-fill" :style="{ width: `${Math.max(4, (genre.listenedMs / maxGenreMs) * 100).toFixed(1)}%` }" />
                      </div>
                    </div>
                  </div>
                </template>

                <!-- 08 · Favorite Hour -->
                <template v-else-if="currentSlide.id === 'hour'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.hourTitle') }}</h1>
                    <p class="story-sub">
                      {{ t('recap.story.hourSub', { start: hourWindow.start, end: hourWindow.end, minutes: formatMinutesText(hourWindow.minutes, resolvedLocale, tp) }) }}
                    </p>
                  </div>
                  <div class="hour-hero-block">
                    <p class="hero-number hero-number-md">{{ formatHourLabel(favHour) }}</p>
                    <p class="hero-unit">{{ t('recap.story.hourUnit', { minutes: formatMinutesText(displayHourMinutes, resolvedLocale, tp) }) }}</p>
                  </div>
                  <div
                    class="hour-chart-card"
                    role="img"
                    :aria-label="t('recap.sections.hourChartAria', { hour: formatHourLabel(favHour), minutes: formatMinutesText(favHourMinutes, resolvedLocale, tp) })"
                  >
                    <div class="hour-bars">
                      <div v-for="(mins, h) in summary.habits.hours" :key="h" class="hour-col">
                        <div
                          class="hour-bar"
                          :class="{ 'is-peak': h === favHour }"
                          :style="{
                            height: `${mins > 0 ? Math.max(5, (mins / maxHourMinutes) * 100) : 2}%`,
                            opacity: mins === 0 ? 0.35 : 1,
                          }"
                        />
                      </div>
                    </div>
                    <div class="hour-axis">
                      <span>0 h</span>
                      <span>6 h</span>
                      <span>12 h</span>
                      <span>18 h</span>
                      <span v-if="![0, 6, 12, 18, 23].includes(favHour)">{{ favHour }} h</span>
                      <span>23 h</span>
                    </div>
                  </div>
                </template>

                <!-- 09 · Favorite Weekday -->
                <template v-else-if="currentSlide.id === 'weekday'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.weekdayTitle', { weekday: t(`recap.weekdays.plural${favWeekday}`) }) }}</h1>
                    <p class="story-sub">
                      {{ secondWeekday
                        ? t('recap.story.weekdaySub', {
                            minutes: formatMinutesText(weekdayMinutes[favWeekday] || 0, resolvedLocale, tp),
                            weekday: t(`recap.weekdays.full${favWeekday}`),
                            second: t(`recap.weekdays.full${secondWeekday.index}`),
                          })
                        : t('recap.story.weekdaySubSingle', {
                            minutes: formatMinutesText(weekdayMinutes[favWeekday] || 0, resolvedLocale, tp),
                            weekday: t(`recap.weekdays.full${favWeekday}`),
                          }) }}
                    </p>
                  </div>
                  <div
                    class="weekday-chart-card"
                    role="img"
                    :aria-label="t('recap.sections.weekdayChartAria', { summary: weekdayMinutes.map((m, i) => `${t(`recap.weekdays.full${i}`)} ${m}`).join(', ') })"
                  >
                    <div class="weekday-bars">
                      <div
                        v-for="(mins, day) in weekdayMinutes"
                        :key="day"
                        class="weekday-col"
                        :class="{ 'is-peak': day === favWeekday }"
                      >
                        <span class="weekday-val">{{ mins.toLocaleString(resolvedLocale) }}</span>
                        <div class="weekday-bar-wrap">
                          <div
                            class="weekday-bar"
                            :style="{ height: `${mins > 0 ? Math.max(6, (mins / maxWeekdayMinutes) * 100) : 3}%` }"
                          />
                        </div>
                        <span class="weekday-label">{{ t(`recap.weekdays.short${day}`) }}</span>
                      </div>
                    </div>
                  </div>
                </template>

                <!-- 10 · Streak & Biggest Day -->
                <template v-else-if="currentSlide.id === 'streak'">
                  <div class="story-head">
                    <p class="hero-number hero-number-md">{{ tp('recap.meta.day', displayStreakDays) }}</p>
                    <h1 class="story-title">{{ t('recap.story.streakTitle') }}</h1>
                    <p v-if="streakInfo" class="story-sub">
                      {{ t('recap.story.streakSub', formatStreakSpan(streakInfo.from, streakInfo.to, resolvedLocale)) }}
                    </p>
                  </div>
                  <div
                    class="streak-calendar"
                    role="group"
                    :aria-label="streakInfo ? t('recap.story.streakCalendarAria', { period: streakCalendar.title, ...formatStreakSpan(streakInfo.from, streakInfo.to, resolvedLocale) }) : streakCalendar.title"
                  >
                    <div class="streak-cal-head">
                      <span>{{ streakCalendar.title }}</span>
                      <span class="tabular">
                        {{ summary.kind === 'month'
                          ? t('recap.meta.ofTotalDays', { active: summary.totals.activeDays, total: streakCalendar.count })
                          : tp('recap.meta.activeDay', summary.totals.activeDays) }}
                      </span>
                    </div>
                    <div class="streak-grid">
                      <span
                        v-for="cell in streakCalendar.days"
                        :key="cell.day"
                        class="streak-day"
                        :class="{ 'is-streak': cell.inStreak, 'is-biggest': cell.isBiggest }"
                      >
                        {{ cell.day }}
                      </span>
                    </div>
                  </div>
                  <div v-if="biggestDay" class="biggest-day-band">
                    <div>
                      <strong>{{ t('recap.story.streakBiggestTitle', { date: formatDayMonth(biggestDay.day, resolvedLocale) }) }}</strong>
                      <span>
                        {{ streakCalendar.biggestInStreak
                          ? t('recap.story.streakBiggestSubInStreak', { weekday: streakCalendar.biggestWeekday })
                          : t('recap.story.streakBiggestSub', { weekday: streakCalendar.biggestWeekday }) }}
                      </span>
                    </div>
                    <span class="biggest-day-mins">{{ t('recap.meta.minuteShort', { count: formatMinutes(biggestDay.listenedMs, resolvedLocale) }) }}</span>
                  </div>
                </template>

                <!-- 11 · Discoveries -->
                <template v-else-if="currentSlide.id === 'discoveries'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.discoveriesTitle') }}</h1>
                    <p class="story-sub">{{ t('recap.story.discoveriesSub', { period: periodLower }) }}</p>
                  </div>
                  <div class="discovery-pair">
                    <div class="discovery-box">
                      <strong>{{ displayNewTracks.toLocaleString(resolvedLocale) }}</strong>
                      <span>{{ t('recap.story.discoveriesNewSongs') }}</span>
                    </div>
                    <div class="discovery-box">
                      <strong>{{ displayNewArtists.toLocaleString(resolvedLocale) }}</strong>
                      <span>{{ t('recap.story.discoveriesNewArtists') }}</span>
                    </div>
                  </div>
                  <div v-if="summary.discoveries.topNew.length">
                    <p class="discovery-list-title">{{ t('recap.story.discoveriesTopHeading', { count: summary.discoveries.topNew.length }) }}</p>
                    <ol class="rank-list">
                      <li
                        v-for="(track, idx) in summary.discoveries.topNew.slice(0, 3)"
                        :key="track.key"
                        class="rank-item"
                        :class="{ 'is-first': idx === 0 }"
                      >
                        <span class="rank-num">{{ idx + 1 }}</span>
                        <div class="rank-art">
                          <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
                        </div>
                        <div class="rank-copy">
                          <strong>{{ track.title }}</strong>
                          <span>{{ track.artist }}</span>
                        </div>
                        <div class="rank-val">
                          {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                          <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
                        </div>
                      </li>
                    </ol>
                  </div>
                </template>

                <!-- 13 · Final Summary Card -->
                <template v-else-if="currentSlide.id === 'summary'">
                  <div class="story-head">
                    <h1 class="story-title">{{ t('recap.story.summaryTitle', { period: periodLower }) }}</h1>
                    <p class="story-sub">{{ t('recap.story.summarySub') }}</p>
                  </div>
                  <article class="mini-share-card" :aria-label="t('recap.story.summaryCardTitle')">
                    <div class="mini-share-top">
                      <div class="mini-share-total">
                        <strong>{{ formatMinutes(summary.totals.listenedMs, resolvedLocale) }}</strong>
                        <span>{{ t('recap.sections.minutesListened') }}</span>
                      </div>
                      <div class="mini-share-covers" aria-hidden="true">
                        <div v-for="(src, i) in summaryCovers" :key="i" class="mini-share-cover-item">
                          <RecapArtwork :src="src" :size="128" />
                        </div>
                      </div>
                    </div>

                    <div class="mini-share-grid">
                      <div class="mini-share-kv">
                        <span>{{ t('recap.story.summaryTopTrack') }}</span>
                        <strong>{{ topTrack?.title ?? '—' }}</strong>
                      </div>
                      <div class="mini-share-kv">
                        <span>{{ t('recap.story.summaryTopArtist') }}</span>
                        <strong>{{ summary.top.artists[0]?.name ?? '—' }}</strong>
                      </div>
                      <div class="mini-share-kv">
                        <span>{{ topGenre ? t('recap.story.summaryTopGenre') : t('recap.story.summaryTopAlbum') }}</span>
                        <strong>{{ topGenre?.name ?? summary.top.albums[0]?.name ?? '—' }}</strong>
                      </div>
                      <div class="mini-share-kv">
                        <span>{{ t('recap.story.summaryFavHour') }}</span>
                        <strong class="tabular">{{ summary.habits.favoriteHour !== null ? formatHourLabel(summary.habits.favoriteHour) : '—' }}</strong>
                      </div>
                      <div class="mini-share-kv">
                        <span>{{ t('recap.story.summaryStreak') }}</span>
                        <strong class="tabular">{{ tp('recap.meta.day', streakInfo?.days ?? 0) }}</strong>
                      </div>
                      <div class="mini-share-kv">
                        <span>{{ t('recap.story.summaryNewTracks') }}</span>
                        <strong class="tabular">{{ summary.discoveries.newTracks.toLocaleString(resolvedLocale) }}</strong>
                      </div>
                    </div>

                    <div class="mini-share-footer">
                      <strong>Openfy</strong>
                      <span>{{ periodLabel }}</span>
                    </div>
                  </article>

                  <div class="story-actions-stack">
                    <button
                      type="button"
                      class="story-btn story-btn-primary"
                      :disabled="sharingSlide || waitingForShareBlob"
                      @focus="onShareButtonIntent"
                      @pointerenter="onShareButtonIntent"
                      @pointerdown="onShareButtonIntent"
                      @click="handleShareSlide"
                    >
                      {{ waitingForShareBlob ? t('recap.actions.preparingImage') : sharingSlide ? t('recap.actions.preparing') : t('recap.actions.share') }}
                    </button>
                    <button type="button" class="story-btn story-btn-secondary" @click="closeDialog">
                      {{ t('recap.actions.viewSummary') }}
                    </button>
                  </div>
                </template>
              </section>
            </Transition>
          </div>
        </div>

        <button
          type="button"
          class="desktop-nav-btn"
          :disabled="currentIndex >= slides.length - 1"
          :aria-label="t('recap.actions.nextCard')"
          @click="nextSlide(true)"
        >
          <OIcon name="forward" :size="22" />
        </button>
      </div>

      <div class="desktop-kbd-bar">
        <span class="sr-only">{{ t('shortcuts.title') }}</span>
        <span class="kbd-pair"><kbd>←</kbd><kbd>→</kbd> {{ t('recap.story.kbdHintChange') }}</span>
        <span class="kbd-pair"><kbd>{{ t('recap.story.kbdSpace') }}</kbd> {{ paused ? t('recap.story.kbdHintResume') : t('recap.story.kbdHintPause') }}</span>
        <span class="kbd-pair"><kbd>{{ t('recap.story.kbdEsc') }}</kbd> {{ t('recap.story.kbdHintClose') }}</span>
      </div>
    </div>
  </Teleport>
</template>
