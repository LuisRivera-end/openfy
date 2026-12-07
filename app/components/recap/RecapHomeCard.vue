<script setup lang="ts">
import '../../assets/recap.css'
import { vSpecular } from '../../composables/useMotionUi'
import { collectCoverUrls, formatMinutes, formatPeriodReadySubject } from '../../lib/recap-format'

const { t, resolvedLocale } = useI18n()
const recap = useRecapStore()

const period = computed(() => recap.homePeriod)
const summary = computed(() => recap.homeSummary)
const seen = computed(() => (period.value ? recap.isSeen(period.value.id) : false))
const covers = computed(() => collectCoverUrls(summary.value, 512, 4))

const headline = computed(() => {
  if (!period.value) return ''
  return t('recap.homeCard.readyYear', { year: formatPeriodReadySubject(period.value.id, resolvedLocale.value) })
})

const subtitle = computed(() => {
  if (!period.value) return ''
  return t('recap.homeCard.subtitle', {
    minutes: formatMinutes(period.value.listenedMs, resolvedLocale.value),
  })
})
</script>

<template>
  <NuxtLink
    v-if="period"
    v-specular
    data-home-card
    :to="`/recap/${encodeURIComponent(period.id)}`"
    class="recap-home-card"
    :class="{ 'is-seen': seen }"
    :aria-label="t('recap.homeCard.aria', { title: headline })"
  >
    <div class="recap-featured-art" aria-hidden="true">
      <svg class="recap-featured-arcs" viewBox="0 0 248 248" fill="none">
        <circle cx="124" cy="124" r="92" stroke="#6cf5ba" :stroke-opacity="seen ? 0.14 : 0.24" stroke-width="1.5" />
        <circle cx="124" cy="124" r="122" stroke="#d5c4ff" :stroke-opacity="seen ? 0.1 : 0.16" stroke-width="1" />
      </svg>
      <span v-if="!seen" class="recap-featured-dot" />
      <RecapMosaic :covers="covers" variant="home" />
    </div>
    <div class="recap-featured-band">
      <div class="recap-featured-copy">
        <strong>{{ headline }}</strong>
        <span>{{ subtitle }}</span>
      </div>
      <span class="recap-home-cta">{{ seen ? t('recap.homeCard.revisit') : t('recap.homeCard.view') }}</span>
    </div>
  </NuxtLink>
</template>
