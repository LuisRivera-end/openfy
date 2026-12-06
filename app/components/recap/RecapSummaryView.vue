<script setup lang="ts">
import '../../assets/recap.css'
import type { RecapSummary, RecapTrack } from '../../../shared/types/recap'
import { renderSummaryCardBlob, shareOrDownloadPng } from '../../lib/recap-card'
import {
  capitalizeFirst,
  formatDateRange,
  formatDayMonth,
  formatHourLabel,
  formatHoursMinutesParts,
  formatMinutes,
  formatMinutesText,
  formatPeriodLabel,
  formatStreakSpan,
  hasDiscoveries,
  isFirstHistoryPeriod,
  minutesFromMs,
  sourcePercentages,
} from '../../lib/recap-format'

const props = defineProps<{
  summary: RecapSummary
}>()

const emit = defineEmits<{
  openStory: []
}>()

const watchStoryBtn = ref<HTMLButtonElement | null>(null)
defineExpose({ watchStoryBtn })

const { t, tp, resolvedLocale } = useI18n()
const player = usePlayerStore()
const library = useLibraryStore()

const periodTitle = computed(() =>
  formatPeriodLabel(props.summary.periodId, props.summary.partial, resolvedLocale.value, t),
)

const headerSub = computed(() => {
  const range = formatDateRange(props.summary.from, props.summary.to, resolvedLocale.value)
  const days = tp('recap.meta.activeDay', props.summary.totals.activeDays)
  return t('recap.meta.rangeDays', { range, days })
})

const totalDurationLabel = computed(() => {
  const { hasHours, hoursText, minutesText } = formatHoursMinutesParts(props.summary.totals.listenedMs, resolvedLocale.value, tp)
  if (hasHours) {
    return t('recap.meta.hoursAndMinutes', { hours: hoursText, minutes: minutesText })
  }
  return t('recap.meta.minutesOnlyTotal', { minutes: minutesText })
})

const maxGenreMs = computed(() => Math.max(1, ...props.summary.top.genres.map(g => g.listenedMs)))
const maxHourMins = computed(() => Math.max(1, ...props.summary.habits.hours))
const weekdayMinutes = computed(() => props.summary.habits.weekdays.map(ms => minutesFromMs(ms)))
const maxWeekdayMins = computed(() => Math.max(1, ...weekdayMinutes.value))
const sources = computed(() => sourcePercentages(props.summary.discoveries.sources.localMs, props.summary.discoveries.sources.youtubeMs))

const habitsHeadingMeta = computed(() => {
  const favHour = props.summary.habits.favoriteHour
  const favDay = props.summary.habits.favoriteWeekday
  const hourStr = favHour !== null ? formatHourLabel(favHour) : ''
  const hourMins = favHour !== null ? (props.summary.habits.hours[favHour] || 0).toLocaleString(resolvedLocale.value) : ''
  const dayStr = favDay !== null ? capitalizeFirst(t(`recap.weekdays.full${favDay}`), resolvedLocale.value) : ''
  const dayMins = favDay !== null ? (weekdayMinutes.value[favDay] || 0).toLocaleString(resolvedLocale.value) : ''
  if (favHour !== null && favDay !== null) {
    return t('recap.sections.habitsSummary', { hour: hourStr, hourMins, day: dayStr, dayMins })
  }
  if (favHour !== null) return t('recap.sections.habitsHourOnly', { hour: hourStr, hourMins })
  if (favDay !== null) return t('recap.sections.habitsDayOnly', { day: dayStr, dayMins })
  return ''
})

const hourChartAria = computed(() => {
  const fav = props.summary.habits.favoriteHour ?? 0
  return t('recap.sections.hourChartAria', {
    hour: formatHourLabel(fav),
    minutes: formatMinutesText(props.summary.habits.hours[fav] || 0, resolvedLocale.value, tp),
  })
})

const weekdayChartAria = computed(() => {
  const summaryText = weekdayMinutes.value
    .map((m, i) => `${t(`recap.weekdays.full${i}`)} ${m}`)
    .join(', ')
  return t('recap.sections.weekdayChartAria', { summary: summaryText })
})

const streakFact = computed(() => {
  const streak = props.summary.habits.longestStreak
  if (!streak) return ''
  const span = formatStreakSpan(streak.from, streak.to, resolvedLocale.value)
  return `${tp('recap.meta.day', streak.days)} (${span.from} – ${span.to})`
})

const biggestDayFact = computed(() => {
  const biggest = props.summary.habits.biggestDay
  if (!biggest) return ''
  return `${formatDayMonth(biggest.day, resolvedLocale.value)} · ${t('recap.meta.minuteShort', { count: formatMinutes(biggest.listenedMs, resolvedLocale.value) })}`
})

const showHabits = computed(() => {
  const h = props.summary.habits
  return h.favoriteHour !== null || h.favoriteWeekday !== null || Boolean(h.longestStreak) || Boolean(h.biggestDay)
})

const firstHistoryPeriod = computed(() => isFirstHistoryPeriod(props.summary))
const showDiscoveries = computed(() => hasDiscoveries(props.summary))

function playTrack(track: RecapTrack) {
  if (!track.item) return
  void player.playEntries([track.item.entry])
}

// Prebuild the share PNG Blob whenever the summary or locale changes so the tap gesture is preserved on iOS.
const prebuiltBlob = ref<Blob | null>(null)
const sharing = ref(false)
const shareError = ref('')
let shareGen = 0

async function buildShareBlob() {
  if (!import.meta.client) return
  const own = ++shareGen
  prebuiltBlob.value = null
  try {
    const blob = await renderSummaryCardBlob(props.summary, {
      locale: resolvedLocale.value,
      t,
      tp,
    })
    if (own === shareGen) prebuiltBlob.value = blob
  } catch {
    if (own === shareGen) prebuiltBlob.value = null
  }
}

watch([() => props.summary, resolvedLocale], () => {
  void buildShareBlob()
}, { immediate: true })

async function handleShare() {
  if (sharing.value) return
  sharing.value = true
  shareError.value = ''
  try {
    const blob = prebuiltBlob.value ?? await renderSummaryCardBlob(props.summary, {
      locale: resolvedLocale.value,
      t,
      tp,
    })
    const filename = `${t('recap.story.summaryShareFilePrefix')}-${props.summary.periodId}.png`
    await shareOrDownloadPng(blob, filename, `${t('recap.title')} · ${periodTitle.value}`)
  } catch {
    shareError.value = t('recap.states.shareError')
  } finally {
    sharing.value = false
  }
}
</script>

<template>
  <div class="page-content">
    <DetailBar phone-only :title="periodTitle" fallback="/recap" />

    <div class="recap-page-back">
      <NuxtLink to="/recap" class="recap-back-link">
        <OIcon name="back" :size="18" />
        {{ t('recap.listTitle') }}
      </NuxtLink>
    </div>

    <header class="recap-header">
      <div>
        <h1>{{ periodTitle }}</h1>
        <p class="recap-header-sub">{{ headerSub }}</p>
      </div>
      <div class="recap-actions">
        <button ref="watchStoryBtn" type="button" class="recap-btn recap-btn-primary" @click="emit('openStory')">
          {{ t('recap.actions.watchStory') }}
        </button>
        <button type="button" class="recap-btn recap-btn-secondary" :disabled="sharing" @click="handleShare">
          {{ sharing ? t('recap.actions.preparing') : t('recap.actions.share') }}
        </button>
      </div>
    </header>

    <p v-if="!library.connected" class="muted" role="status" style="margin-top: 14px;">
      {{ t('recap.states.offlineNotice') }}
    </p>
    <p v-if="shareError" class="muted" role="status" style="margin-top: 10px;">
      {{ shareError }}
    </p>

    <div class="recap-grid-desktop">
      <!-- KPI Row -->
      <section class="recap-card recap-span-12" aria-labelledby="recap-totals-h">
        <div class="recap-card-head">
          <h2 id="recap-totals-h">{{ t('recap.sections.totals') }}</h2>
          <span>{{ totalDurationLabel }}</span>
        </div>
        <div class="kpi-hero">
          <div class="kpi-tile is-accent">
            <strong>{{ formatMinutes(summary.totals.listenedMs, resolvedLocale) }}</strong>
            <span>{{ t('recap.sections.minutesListened') }}</span>
          </div>
          <div class="kpi-tile">
            <strong>{{ summary.totals.plays.toLocaleString(resolvedLocale) }}</strong>
            <span>{{ t('recap.sections.plays') }}</span>
          </div>
          <div class="kpi-tile">
            <strong>{{ summary.totals.distinctTracks.toLocaleString(resolvedLocale) }}</strong>
            <span>{{ t('recap.sections.distinctTracks') }}</span>
          </div>
          <div class="kpi-tile">
            <strong>{{ summary.totals.distinctArtists.toLocaleString(resolvedLocale) }}</strong>
            <span>{{ t('recap.sections.distinctArtists') }}</span>
          </div>
        </div>
      </section>

      <!-- Top Tracks -->
      <section v-if="summary.top.tracks.length" class="recap-card recap-span-6" aria-labelledby="recap-tracks-h">
        <div class="recap-card-head">
          <h2 id="recap-tracks-h">{{ t('recap.sections.topTracks') }}</h2>
          <span>{{ t('recap.meta.topCount', { count: summary.top.tracks.length }) }}</span>
        </div>
        <ol class="app-rank-list">
          <li v-for="(track, index) in summary.top.tracks" :key="track.key">
            <button
              v-if="track.item"
              type="button"
              class="app-rank-row-btn"
              :class="{ 'is-top': index === 0 }"
              :aria-label="t('recap.actions.playTrack', { title: track.title })"
              @click="playTrack(track)"
            >
              <span class="app-rank-num">{{ index + 1 }}</span>
              <div class="app-rank-art">
                <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
              </div>
              <div class="app-rank-copy">
                <strong>{{ track.title }}</strong>
                <span>{{ track.album ? `${track.artist} · ${track.album}` : track.artist }}</span>
              </div>
              <div class="app-rank-stat">
                {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
              </div>
            </button>
            <div v-else class="app-rank-row" :class="{ 'is-top': index === 0 }">
              <span class="app-rank-num">{{ index + 1 }}</span>
              <div class="app-rank-art">
                <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
              </div>
              <div class="app-rank-copy">
                <strong>{{ track.title }}</strong>
                <span>{{ track.album ? `${track.artist} · ${track.album}` : track.artist }}</span>
              </div>
              <div class="app-rank-stat">
                {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
              </div>
            </div>
          </li>
        </ol>
      </section>

      <!-- Top Artists -->
      <section v-if="summary.top.artists.length" class="recap-card recap-span-6" aria-labelledby="recap-artists-h">
        <div class="recap-card-head">
          <h2 id="recap-artists-h">{{ t('recap.sections.topArtists') }}</h2>
          <span>{{ t('recap.meta.topCount', { count: summary.top.artists.length }) }}</span>
        </div>
        <ol class="app-rank-list">
          <li
            v-for="(artist, index) in summary.top.artists"
            :key="artist.name"
            class="app-rank-row"
            :class="{ 'is-top': index === 0 }"
          >
            <span class="app-rank-num">{{ index + 1 }}</span>
            <div class="app-rank-art is-circle">
              <RecapArtwork :src="artist.artwork" :alt="artist.name" :size="128" circle />
            </div>
            <div class="app-rank-copy">
              <strong>{{ artist.name }}</strong>
              <span>{{ tp('recap.meta.playFull', artist.plays) }}</span>
            </div>
            <div class="app-rank-stat">
              {{ t('recap.meta.minuteShort', { count: formatMinutes(artist.listenedMs, resolvedLocale) }) }}
            </div>
          </li>
        </ol>
      </section>

      <!-- Top Albums -->
      <section v-if="summary.top.albums.length" class="recap-card recap-span-6" aria-labelledby="recap-albums-h">
        <div class="recap-card-head">
          <h2 id="recap-albums-h">{{ t('recap.sections.topAlbums') }}</h2>
          <span>{{ t('recap.meta.topCount', { count: summary.top.albums.length }) }}</span>
        </div>
        <ol class="app-rank-list">
          <li
            v-for="(album, index) in summary.top.albums"
            :key="album.id || `${album.name}|${album.subtitle}`"
            class="app-rank-row"
            :class="{ 'is-top': index === 0 }"
          >
            <span class="app-rank-num">{{ index + 1 }}</span>
            <div class="app-rank-art">
              <RecapArtwork :src="album.artwork" :alt="album.name" :size="128" />
            </div>
            <div class="app-rank-copy">
              <strong>{{ album.name }}</strong>
              <span>{{ album.subtitle }}</span>
            </div>
            <div class="app-rank-stat">
              {{ t('recap.meta.minuteShort', { count: formatMinutes(album.listenedMs, resolvedLocale) }) }}
              <small>{{ t('recap.meta.playShort', { count: album.plays.toLocaleString(resolvedLocale) }) }}</small>
            </div>
          </li>
        </ol>
      </section>

      <!-- Top Genres -->
      <section v-if="summary.top.genres.length" class="recap-card recap-span-6" aria-labelledby="recap-genres-h">
        <div class="recap-card-head">
          <h2 id="recap-genres-h">{{ t('recap.sections.genres') }}</h2>
          <span>{{ t('recap.sections.genresMinutes') }}</span>
        </div>
        <div class="app-genre-list">
          <div v-for="genre in summary.top.genres" :key="genre.name" class="app-genre-item">
            <div class="app-genre-head">
              <strong>{{ genre.name }}</strong>
              <span>{{ t('recap.meta.minuteShort', { count: formatMinutes(genre.listenedMs, resolvedLocale) }) }}</span>
            </div>
            <div class="app-bar-track">
              <div class="app-bar-fill" :style="{ width: `${Math.max(4, (genre.listenedMs / maxGenreMs) * 100).toFixed(1)}%` }" />
            </div>
          </div>
        </div>
      </section>

      <!-- Habits -->
      <section v-if="showHabits" class="recap-card recap-span-7" aria-labelledby="recap-habits-h">
        <div class="recap-card-head">
          <h2 id="recap-habits-h">{{ t('recap.sections.habits') }}</h2>
          <span v-if="habitsHeadingMeta">{{ habitsHeadingMeta }}</span>
        </div>

        <div class="app-hour-bars" role="img" :aria-label="hourChartAria">
          <div
            v-for="(mins, hour) in summary.habits.hours"
            :key="hour"
            class="app-hour-bar"
            :class="{ 'is-peak': summary.habits.favoriteHour === hour }"
            :style="{ height: `${mins > 0 ? Math.max(6, (mins / maxHourMins) * 100) : 2}%` }"
          />
        </div>
        <div class="app-axis">
          <span>0 h</span>
          <span>6 h</span>
          <span>12 h</span>
          <span>18 h</span>
          <span v-if="summary.habits.favoriteHour !== null && ![0, 6, 12, 18, 23].includes(summary.habits.favoriteHour)">
            {{ summary.habits.favoriteHour }} h
          </span>
          <span>23 h</span>
        </div>

        <div class="app-weekday-bars" role="img" :aria-label="weekdayChartAria">
          <div
            v-for="(mins, day) in weekdayMinutes"
            :key="day"
            class="app-weekday-col"
            :class="{ 'is-peak': summary.habits.favoriteWeekday === day }"
          >
            <div class="app-weekday-bar-wrap">
              <div
                class="app-weekday-bar"
                :style="{ height: `${mins > 0 ? Math.max(6, (mins / maxWeekdayMins) * 100) : 4}%` }"
              />
            </div>
            <span>{{ t(`recap.weekdays.short${day}`) }} {{ mins }}</span>
          </div>
        </div>

        <div v-if="streakFact || biggestDayFact" class="habit-facts">
          <div v-if="streakFact" class="habit-fact">
            <span>{{ t('recap.sections.longestStreak') }}</span>
            <strong>{{ streakFact }}</strong>
          </div>
          <div v-if="biggestDayFact" class="habit-fact">
            <span>{{ t('recap.sections.biggestDay') }}</span>
            <strong>{{ biggestDayFact }}</strong>
          </div>
        </div>
      </section>

      <!-- Discoveries + Sources stacked -->
      <div class="recap-span-5 recap-stack">
        <section v-if="showDiscoveries" class="recap-card" aria-labelledby="recap-discoveries-h">
          <div class="recap-card-head">
            <h2 id="recap-discoveries-h">{{ t('recap.sections.discoveries') }}</h2>
            <span>
              {{ t('recap.sections.discoveriesMeta', {
                tracks: summary.discoveries.newTracks.toLocaleString(resolvedLocale),
                artists: summary.discoveries.newArtists.toLocaleString(resolvedLocale),
              }) }}
            </span>
          </div>
          <ol v-if="summary.discoveries.topNew.length" class="app-rank-list">
            <li v-for="(track, index) in summary.discoveries.topNew" :key="track.key">
              <button
                v-if="track.item"
                type="button"
                class="app-rank-row-btn"
                :class="{ 'is-top': index === 0 }"
                :aria-label="t('recap.actions.playTrack', { title: track.title })"
                @click="playTrack(track)"
              >
                <span class="app-rank-num">{{ index + 1 }}</span>
                <div class="app-rank-art">
                  <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
                </div>
                <div class="app-rank-copy">
                  <strong>{{ track.title }}</strong>
                  <span>{{ track.artist }}</span>
                </div>
                <div class="app-rank-stat">
                  {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                  <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
                </div>
              </button>
              <div v-else class="app-rank-row" :class="{ 'is-top': index === 0 }">
                <span class="app-rank-num">{{ index + 1 }}</span>
                <div class="app-rank-art">
                  <RecapArtwork :src="track.artwork" :alt="track.title" :size="128" />
                </div>
                <div class="app-rank-copy">
                  <strong>{{ track.title }}</strong>
                  <span>{{ track.artist }}</span>
                </div>
                <div class="app-rank-stat">
                  {{ t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, resolvedLocale) }) }}
                  <small>{{ t('recap.meta.playShort', { count: track.plays.toLocaleString(resolvedLocale) }) }}</small>
                </div>
              </div>
            </li>
          </ol>
        </section>
        <p v-else-if="firstHistoryPeriod" class="recap-discoveries-note">
          {{ t('recap.sections.discoveriesFirstPeriodNote') }}
        </p>

        <section class="recap-card" aria-labelledby="recap-sources-h">
          <div class="recap-card-head">
            <h2 id="recap-sources-h">{{ t('recap.sections.sources') }}</h2>
            <span>{{ tp('recap.meta.minuteFull', minutesFromMs(summary.totals.listenedMs)) }}</span>
          </div>
          <div
            class="app-sources-bar"
            role="img"
            :aria-label="t('recap.sections.sourcesAria', { localPct: sources.localPct, ytPct: sources.youtubePct })"
          >
            <div v-if="sources.localPct > 0" class="app-src-local" :style="{ width: `${sources.localPct}%` }" />
            <div v-if="sources.youtubePct > 0" class="app-src-yt" :style="{ width: `${sources.youtubePct}%` }" />
          </div>
          <div class="app-sources-legend">
            <div>
              <strong>{{ t('recap.sections.localPctLabel', { pct: sources.localPct }) }}</strong>
              <span>{{ tp('recap.meta.minuteFull', minutesFromMs(summary.discoveries.sources.localMs)) }}</span>
            </div>
            <div>
              <strong>{{ t('recap.sections.ytPctLabel', { pct: sources.youtubePct }) }}</strong>
              <span>{{ tp('recap.meta.minuteFull', minutesFromMs(summary.discoveries.sources.youtubeMs)) }}</span>
            </div>
          </div>
        </section>
      </div>
    </div>
  </div>
</template>
