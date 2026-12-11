<script setup lang="ts">
import { formatTime } from '../../shared/utils/media'

const { t, tp } = useI18n()
const store = useSpotifyImportStore()
const fileInput = ref<HTMLInputElement>()
const confirmingCancel = ref(false)
const heading = ref<HTMLElement>()
const cancelButton = ref<HTMLButtonElement>()
const keepButton = ref<HTMLButtonElement>()
const reviewHeading = ref<HTMLElement>()

const job = computed(() => (store.job?.phase === 'cancelled' ? null : store.job))
const processedPercent = computed(() => {
  const total = job.value?.totals.tracks ?? 0
  return total ? Math.min(100, Math.round(((job.value?.progress.processed ?? 0) / total) * 100)) : 0
})

/** Announced only when the phase changes, not on every counter update. */
const phaseAnnouncement = computed(() => {
  switch (job.value?.phase) {
    case 'running': return t('spotifyImport.progress.title')
    case 'paused': return t('spotifyImport.paused')
    case 'failed': return t('spotifyImport.failed.title')
    case 'complete': return t('spotifyImport.complete.title')
    default: return ''
  }
})

onMounted(() => { void store.open() })
onBeforeUnmount(() => { store.close() })

function selectFile(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  input.value = ''
  if (file) void store.upload(file)
}

async function openCancel() {
  confirmingCancel.value = true
  await nextTick()
  keepButton.value?.focus()
}

async function closeCancel() {
  confirmingCancel.value = false
  await nextTick()
  cancelButton.value?.focus()
}

async function confirmCancel() {
  confirmingCancel.value = false
  await store.cancel()
  // The cancel button is gone once the job is discarded; the heading keeps focus in the section.
  await nextTick()
  if (!job.value) heading.value?.focus()
}

/** Resolves a review item, then moves focus to the next item, or to the review heading when none is left. */
async function resolveReview(index: number, videoId: string | null) {
  const position = store.pendingReview.findIndex(item => item.index === index)
  await store.resolve(index, videoId)
  // On failure the item stays and the store shows the error; focus stays where it was.
  if (store.pendingReview.some(item => item.index === index)) return
  await nextTick()
  const next = store.pendingReview[position]
  if (next) {
    document.querySelector<HTMLElement>(`[data-review-index="${next.index}"] button`)?.focus()
  } else {
    reviewHeading.value?.focus()
  }
}
</script>

<template>
  <section class="settings-panel spotify-import" aria-labelledby="spotify-import-title">
    <p class="sr-only" aria-live="polite">{{ phaseAnnouncement }}</p>
    <h2 id="spotify-import-title" ref="heading" tabindex="-1">{{ t('spotifyImport.title') }}</h2>
    <p class="muted">{{ t('spotifyImport.intro') }}</p>

    <p v-if="store.error" class="notice error spotify-import-notice" role="alert">
      <span>{{ store.error }}</span>
    </p>

    <!-- No job: pick the export. -->
    <div v-if="!job" class="setting-row">
      <div>
        <h3>{{ t('spotifyImport.chooseTitle') }}</h3>
        <p>{{ t('spotifyImport.chooseDesc') }}</p>
      </div>
      <button type="button" class="button subtle" :disabled="store.busy" @click="fileInput?.click()">
        {{ store.busy ? t('spotifyImport.uploading') : t('spotifyImport.chooseFile') }}
      </button>
      <input ref="fileInput" type="file" hidden accept=".zip,.json,application/zip,application/json" @change="selectFile">
    </div>

    <!-- Preview: totals before starting. -->
    <template v-else-if="job.phase === 'preview'">
      <dl class="spotify-stats">
        <div><dt>{{ t('spotifyImport.preview.tracks') }}</dt><dd>{{ job.totals.tracks }}</dd></div>
        <div><dt>{{ t('spotifyImport.preview.saved') }}</dt><dd>{{ job.totals.saved }}</dd></div>
        <div><dt>{{ t('spotifyImport.preview.playlists') }}</dt><dd>{{ job.totals.playlists }}</dd></div>
      </dl>
      <div class="setting-actions spotify-import-actions">
        <button type="button" class="button subtle" :disabled="store.busy" ref="cancelButton" @click="openCancel">{{ t('spotifyImport.cancel.button') }}</button>
        <button type="button" class="button primary" :disabled="store.busy" @click="store.start">{{ t('spotifyImport.preview.start') }}</button>
      </div>
    </template>

    <!-- Running or paused: progress. -->
    <template v-else-if="job.phase === 'running' || job.phase === 'paused'">
      <p v-if="job.phase === 'paused'" class="notice spotify-import-notice">
        <span>{{ t('spotifyImport.paused') }}</span>
      </p>
      <progress :value="processedPercent" max="100" :aria-label="t('spotifyImport.progress.title')" />
      <p class="muted">
        {{ t('spotifyImport.progress.processed', { processed: job.progress.processed, total: job.totals.tracks }) }}
      </p>
      <dl class="spotify-stats">
        <div><dt>{{ t('spotifyImport.progress.matched') }}</dt><dd>{{ job.progress.matched }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.review') }}</dt><dd>{{ job.progress.review }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.missing') }}</dt><dd>{{ job.progress.missing }}</dd></div>
      </dl>
      <div class="setting-actions spotify-import-actions">
        <button type="button" class="button subtle" ref="cancelButton" @click="openCancel">{{ t('spotifyImport.cancel.button') }}</button>
      </div>
    </template>

    <!-- Failed: the job keeps its progress and can be resumed. -->
    <template v-else-if="job.phase === 'failed'">
      <p class="notice error spotify-import-notice" role="alert">
        <span>{{ job.error || t('spotifyImport.errors.connection') }}</span>
      </p>
      <dl class="spotify-stats">
        <div><dt>{{ t('spotifyImport.progress.matched') }}</dt><dd>{{ job.progress.matched }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.review') }}</dt><dd>{{ job.progress.review }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.missing') }}</dt><dd>{{ job.progress.missing }}</dd></div>
      </dl>
      <div class="setting-actions spotify-import-actions">
        <button type="button" class="button subtle" ref="cancelButton" @click="openCancel">{{ t('spotifyImport.cancel.button') }}</button>
        <button type="button" class="button primary" :disabled="store.busy" @click="store.start">{{ t('spotifyImport.failed.resume') }}</button>
      </div>
    </template>

    <!-- Complete: review uncertain matches, then list what was not found. -->
    <template v-else-if="job.phase === 'complete'">
      <h3 class="spotify-subtitle">{{ t('spotifyImport.complete.title') }}</h3>
      <dl class="spotify-stats">
        <div><dt>{{ t('spotifyImport.progress.matched') }}</dt><dd>{{ job.progress.matched }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.omitted') }}</dt><dd>{{ job.progress.omitted }}</dd></div>
        <div><dt>{{ t('spotifyImport.progress.missing') }}</dt><dd>{{ job.progress.missing }}</dd></div>
      </dl>

      <h3 ref="reviewHeading" class="spotify-subtitle" tabindex="-1">{{ t('spotifyImport.review.title') }}</h3>
      <p v-if="!store.pendingReview.length" class="muted">{{ t('spotifyImport.review.empty') }}</p>
      <template v-else>
        <p><strong>{{ tp('spotifyImport.review.count', store.pendingReview.length) }}</strong></p>
        <p class="muted">{{ t('spotifyImport.review.desc') }}</p>
      </template>
      <ul class="spotify-list">
        <li v-for="item in store.pendingReview" :key="item.index" class="spotify-entry" :data-review-index="item.index">
          <div class="spotify-track">
            <strong>{{ item.track.title }}</strong>
            <span class="muted">{{ item.track.artists.join(', ') }}</span>
          </div>
          <ul class="spotify-candidates" :aria-label="t('spotifyImport.review.candidates', { title: item.track.title })">
            <li v-for="candidate in item.candidates.slice(0, 3)" :key="candidate.videoId">
              <button
                type="button"
                class="spotify-candidate"
                :disabled="store.resolving !== null"
                :aria-label="t('spotifyImport.review.choose', { title: candidate.title, artists: candidate.artists.join(', ') })"
                @click="resolveReview(item.index, candidate.videoId)"
              >
                <strong>{{ candidate.title }}</strong>
                <span class="muted">
                  {{ candidate.artists.join(', ') }}<template v-if="candidate.duration !== null"> · {{ formatTime(candidate.duration) }}</template>
                </span>
              </button>
            </li>
          </ul>
          <button
            type="button"
            class="button subtle spotify-omit"
            :disabled="store.resolving !== null"
            :aria-label="t('spotifyImport.review.omitAria', { title: item.track.title })"
            @click="resolveReview(item.index, null)"
          >
            {{ t('spotifyImport.review.omit') }}
          </button>
        </li>
      </ul>

      <template v-if="store.missing.length">
        <h3 class="spotify-subtitle">{{ t('spotifyImport.missing.title') }}</h3>
        <p><strong>{{ tp('spotifyImport.missing.count', store.missing.length) }}</strong></p>
        <p class="muted">{{ t('spotifyImport.missing.desc') }}</p>
        <ul class="spotify-list">
          <li v-for="item in store.missing" :key="item.index" class="spotify-entry">
            <div class="spotify-track">
              <strong>{{ item.track.title }}</strong>
              <span class="muted">{{ item.track.artists.join(', ') }}</span>
            </div>
          </li>
        </ul>
      </template>

      <div class="setting-actions spotify-import-actions">
        <button type="button" class="button subtle" ref="cancelButton" @click="openCancel">{{ t('spotifyImport.cancel.button') }}</button>
      </div>
    </template>

    <!-- Cancel needs a second tap: discarding the job is not undoable. -->
    <div v-if="confirmingCancel" class="spotify-confirm" role="group" :aria-label="t('spotifyImport.cancel.confirm')" @keydown.esc="closeCancel">
      <p><strong>{{ t('spotifyImport.cancel.confirm') }}</strong></p>
      <p class="muted">{{ t('spotifyImport.cancel.desc') }}</p>
      <div class="setting-actions spotify-import-actions">
        <button ref="keepButton" type="button" class="button subtle" @click="closeCancel">{{ t('spotifyImport.cancel.keep') }}</button>
        <button type="button" class="button danger" :disabled="store.busy" @click="confirmCancel">{{ t('spotifyImport.cancel.button') }}</button>
      </div>
    </div>
  </section>
</template>

<style scoped>
.spotify-import-notice { margin: 0 0 16px; }
.spotify-import-actions { margin-top: 18px; }
.spotify-import progress { margin: 18px 0 10px; }
.spotify-subtitle { margin: 26px 0 10px; font-size: 15px; }
.spotify-stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(120px, 1fr)); gap: 12px; margin: 16px 0 0; }
.spotify-stats > div { padding: 12px 14px; border-radius: 12px; background: color-mix(in srgb, var(--overlay) 4.3%, transparent); }
.spotify-stats dt { color: var(--text-subtle); font-size: 12px; }
.spotify-stats dd { margin: 4px 0 0; font-size: 20px; font-weight: 650; }
.spotify-list { display: grid; gap: 12px; margin: 0; padding: 0; list-style: none; }
.spotify-entry { display: grid; gap: 10px; padding: 14px 0; border-bottom: 1px solid var(--line); }
.spotify-track { display: grid; gap: 4px; min-width: 0; }
.spotify-track span { font-size: 12px; }
.spotify-candidates { display: grid; gap: 8px; margin: 0; padding: 0; list-style: none; }
.spotify-candidate {
  display: grid; gap: 3px; width: 100%; min-height: 44px; padding: 10px 14px; border-radius: 12px; text-align: left;
  background: color-mix(in srgb, var(--overlay) 4.3%, transparent); border: 1px solid color-mix(in srgb, var(--overlay) 6.3%, transparent);
}
.spotify-candidate:disabled { opacity: .5; }
.spotify-candidate span { font-size: 12px; }
.spotify-omit { justify-self: start; }
.spotify-confirm { margin-top: 22px; padding: 16px; border-radius: 12px; background: color-mix(in srgb, var(--overlay) 4.3%, transparent); }
.spotify-confirm p { margin: 0 0 8px; }
</style>
