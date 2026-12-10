<script setup lang="ts">
import '../../assets/recap.css'
import { primeRecapAudio } from '../../composables/useRecapAudio'
import { collectCoverUrls, formatPeriodLabel, minutesFromMs } from '../../lib/recap-format'

const { t, tp, resolvedLocale } = useI18n()
const recap = useRecapStore()
const library = useLibraryStore()

function rowCovers(periodId: string): string[] {
  return collectCoverUrls(recap.summaries[periodId], 128, 4)
}

function rowHighlight(periodId: string): string {
  const s = recap.summaries[periodId]
  if (!s) return ''
  const topTrack = s.top.tracks[0]?.title
  const topArtist = s.top.artists[0]?.name
  if (topTrack && topArtist) return `${t('recap.story.summaryTopTrack')}: ${topTrack} · ${t('recap.story.summaryTopArtist')}: ${topArtist}`
  if (topTrack) return `${t('recap.story.summaryTopTrack')}: ${topTrack}`
  return ''
}

watch(() => recap.periods, (list) => {
  for (const p of list.slice(0, 6)) {
    if (!recap.summaries[p.id]) void recap.loadSummary(p.id)
  }
}, { immediate: true })
</script>

<template>
  <div class="page-content">
    <DetailBar phone-only :title="t('recap.listTitle')" fallback="/most-played" />

    <header class="recap-header">
      <div>
        <h1>{{ t('recap.listTitle') }}</h1>
        <p class="recap-header-sub">{{ t('recap.listSubtitle') }}</p>
      </div>
    </header>

    <p v-if="!library.connected && recap.periods.length" class="muted" role="status" style="margin-top: 14px;">
      {{ t('recap.states.offlineNotice') }}
    </p>

    <p v-if="recap.loadingPeriods && !recap.periods.length" class="muted" role="status" style="margin-top: 24px;">
      {{ t('recap.states.loading') }}
    </p>

    <p v-else-if="recap.periodsError && !recap.periods.length" class="muted" role="status" style="margin-top: 24px;">
      {{ t('recap.states.loadError') }}
      <button type="button" class="catalog-text-button" @click="recap.loadPeriods(true)">
        {{ t('common.retry') }}
      </button>
    </p>

    <section v-else-if="recap.periods.length" class="recap-list" :aria-label="t('recap.listAria')">
      <NuxtLink
        v-for="period in recap.periods"
        :key="period.id"
        :to="`/recap/${encodeURIComponent(period.id)}`"
        class="recap-row"
        @click="primeRecapAudio"
      >
        <RecapMosaic :covers="rowCovers(period.id)" variant="row" />
        <div class="recap-row-copy">
          <div class="recap-row-title">
            <strong>{{ formatPeriodLabel(period.id, period.partial, resolvedLocale, t) }}</strong>
            <span v-if="period.partial" class="status-chip">{{ t('recap.partialBadge') }}</span>
          </div>
          <span class="recap-row-meta">
            {{ tp('recap.meta.minuteFull', minutesFromMs(period.listenedMs)) }} · {{ tp('recap.meta.activeDay', period.activeDays) }}<template v-if="period.kind === 'year' && period.partial"> · {{ t('recap.partialAvailableSince') }}</template>
          </span>
          <span v-if="period.kind === 'year' && period.partial" class="recap-row-meta">
            {{ t('recap.partialRowHint') }}
          </span>
          <span v-else-if="rowHighlight(period.id)" class="recap-row-meta">
            {{ rowHighlight(period.id) }}
          </span>
        </div>
        <span class="recap-row-chevron" aria-hidden="true">
          <OIcon name="forward" :size="20" />
        </span>
      </NuxtLink>
    </section>

    <div v-else class="empty-state">
      <OIcon name="headphones" :size="44" />
      <h2>{{ t('recap.states.emptyTitle') }}</h2>
      <p>{{ t('recap.states.emptySubtitle') }}</p>
      <NuxtLink to="/most-played" class="recap-btn recap-btn-primary">
        {{ t('recap.states.emptyAction') }}
      </NuxtLink>
    </div>
  </div>
</template>
