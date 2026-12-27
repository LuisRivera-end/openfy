<script setup lang="ts">
import '../../assets/recap.css'
import type { RecapSummary } from '../../../shared/types/recap'
import { clearPrimedRecapAudio } from '../../composables/useRecapAudio'
import { formatPeriodLabel, parsePeriodParts } from '../../lib/recap-format'

const { t, resolvedLocale } = useI18n()
const route = useRoute()
const library = useLibraryStore()
const recap = useRecapStore()

const periodId = computed(() => {
  const raw = route.params.period
  return typeof raw === 'string' ? raw.trim() : ''
})

const summary = ref<RecapSummary | null>(null)
const summaryViewRef = ref<{ watchStoryBtn: HTMLButtonElement | null } | null>(null)
const storyModalRef = ref<{ startAudioFromGesture: () => void } | null>(null)
const loading = ref(false)
const loadError = ref<'notFound' | 'loadError' | 'offline' | ''>('')
const storyOpen = ref(false)

function openStoryFromGesture() {
  storyModalRef.value?.startAudioFromGesture()
  storyOpen.value = true
}

let loadGen = 0

async function loadCurrent(resetStory = true) {
  const own = ++loadGen
  if (resetStory) storyOpen.value = false
  if (!periodId.value) {
    summary.value = null
    loadError.value = ''
    await recap.loadPeriods()
    return
  }

  // Monthly recaps are no longer offered: their URLs show the not-found state.
  if (parsePeriodParts(periodId.value).kind === 'month') {
    summary.value = null
    loading.value = false
    loadError.value = 'notFound'
    return
  }

  loading.value = true
  loadError.value = ''
  const hadSummary = Boolean(summary.value && summary.value.periodId === periodId.value)
  if (!hadSummary) {
    summary.value = recap.summaries[periodId.value] ?? null
  }
  const result = await recap.loadSummary(periodId.value)
  if (own !== loadGen) return
  loading.value = false

  if (result.summary) {
    summary.value = result.summary
    if (!recap.isSeen(result.summary.periodId)) {
      storyOpen.value = true
    } else {
      clearPrimedRecapAudio()
    }
  } else if (!hadSummary) {
    summary.value = null
    loadError.value = result.error === 'notFound'
      ? 'notFound'
      : result.error === 'offline'
        ? 'offline'
        : 'loadError'
  }
}

useHead({
  title: () => {
    const label = summary.value
      ? formatPeriodLabel(summary.value.periodId, summary.value.partial, resolvedLocale.value, t)
      : periodId.value
        ? t('recap.title')
        : t('recap.listTitle')
    return t('app.pageTitle', { title: label })
  },
})

onMounted(() => {
  void useStartupStore().track(loadCurrent(true))
})

watch(periodId, () => {
  void loadCurrent(true)
})

watch(() => library.connected, (connected) => {
  if (connected) void loadCurrent(false)
})
</script>

<template>
  <RecapListView v-if="!periodId" />

  <div v-else-if="loading && !summary" class="page-content">
    <DetailBar phone-only :title="t('recap.title')" fallback="/recap" />
    <p class="muted" role="status">{{ t('recap.states.loading') }}</p>
  </div>

  <div v-else-if="!summary" class="page-content">
    <DetailBar phone-only :title="t('recap.title')" fallback="/recap" />
    <div class="recap-page-back">
      <NuxtLink to="/recap" class="recap-back-link">
        <OIcon name="back" :size="18" />
        {{ t('recap.listTitle') }}
      </NuxtLink>
    </div>
    <div class="empty-state">
      <OIcon name="headphones" :size="44" />
      <h2>{{ loadError === 'notFound' ? t('recap.states.notFound') : t('recap.states.loadError') }}</h2>
      <p v-if="loadError === 'offline'">{{ t('connection.pcOfflineNotice') }}</p>
      <div class="recap-actions">
        <NuxtLink to="/recap" class="recap-btn recap-btn-primary">
          {{ t('recap.listTitle') }}
        </NuxtLink>
        <button
          v-if="loadError !== 'notFound'"
          type="button"
          class="recap-btn recap-btn-secondary"
          @click="loadCurrent(true)"
        >
          {{ t('common.retry') }}
        </button>
      </div>
    </div>
  </div>

  <template v-else>
    <RecapSummaryView ref="summaryViewRef" :summary="summary" @open-story="openStoryFromGesture" />
    <RecapStoryModal
      ref="storyModalRef"
      :summary="summary"
      :open="storyOpen"
      :fallback-focus="summaryViewRef?.watchStoryBtn ?? null"
      @close="storyOpen = false"
    />
  </template>
</template>
