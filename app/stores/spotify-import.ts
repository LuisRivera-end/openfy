import type { SpotifyImportJob, SpotifyReviewItem } from '../../shared/types/spotify-import'
import { SPOTIFY_IMPORT_LIMITS } from '../../shared/types/spotify-import'

const POLL_INTERVAL_MS = 2000
/** Statuses whose server message is already user-facing Spanish (see server/api/spotify-import). */
const SERVER_MESSAGE_STATUSES = new Set([400, 409, 413, 415])

function failureMessage(error: unknown, fallback: string) {
  const { statusCode, data } = error as { statusCode?: number; data?: { message?: string } }
  return statusCode !== undefined && SERVER_MESSAGE_STATUSES.has(statusCode) && data?.message ? data.message : fallback
}

/** State of the Spotify import: one job at a time, polled while it runs or is paused. */
export const useSpotifyImportStore = defineStore('spotifyImport', () => {
  const { t } = useI18n()
  const job = ref<SpotifyImportJob | null>(null)
  const review = ref<SpotifyReviewItem[]>([])
  const busy = ref(false)
  const resolving = ref<number | null>(null)
  const error = ref('')
  let reviewJobId = ''
  let watching = false
  let polling = false
  let timer: ReturnType<typeof setInterval> | undefined

  const pendingReview = computed(() => review.value.filter(item => item.status === 'review'))
  const missing = computed(() => review.value.filter(item => item.status === 'missing'))

  function syncPolling() {
    const phase = job.value?.phase
    const shouldPoll = watching && !document.hidden && (phase === 'running' || phase === 'paused')
    if (shouldPoll && !timer) timer = setInterval(() => { void tick() }, POLL_INTERVAL_MS)
    if (!shouldPoll && timer) { clearInterval(timer); timer = undefined }
  }

  async function loadReview(id: string) {
    const items = await $fetch<SpotifyReviewItem[]>(`/api/spotify-import/${id}/review`, { retry: 0 })
    // The user may have cancelled or uploaded another file while the list was loading.
    if (job.value?.id !== id) return
    review.value = items
    reviewJobId = id
  }

  async function refresh() {
    const next = await $fetch<SpotifyImportJob | null>('/api/spotify-import', { retry: 0, cache: 'no-store' })
    job.value = next
    if (next?.phase === 'complete') {
      if (reviewJobId !== next.id) await loadReview(next.id)
    } else {
      review.value = []
      reviewJobId = ''
    }
    syncPolling()
  }

  async function tick() {
    if (polling) return
    polling = true
    try { await refresh() }
    catch { error.value = t('spotifyImport.errors.connection') }
    finally { polling = false }
  }

  function onVisibility() {
    syncPolling()
    if (!document.hidden && watching) void tick()
  }

  /** Called when the view mounts: loads the current job and polls while it is active. */
  async function open() {
    watching = true
    document.addEventListener('visibilitychange', onVisibility)
    error.value = ''
    try { await refresh() }
    catch { error.value = t('spotifyImport.errors.connection') }
  }

  /** Called when the view unmounts: no polling survives the screen. */
  function close() {
    watching = false
    document.removeEventListener('visibilitychange', onVisibility)
    syncPolling()
  }

  async function upload(file: File) {
    if (busy.value) return
    error.value = ''
    if (file.size > SPOTIFY_IMPORT_LIMITS.archiveBytes) { error.value = t('spotifyImport.errors.tooLarge'); return }
    busy.value = true
    try {
      job.value = await $fetch<SpotifyImportJob>('/api/spotify-import', {
        method: 'POST',
        body: file,
        headers: { 'Content-Type': 'application/octet-stream' },
        retry: 0,
        timeout: 0,
      })
      review.value = []
      reviewJobId = ''
    } catch (failure) {
      error.value = failureMessage(failure, t('spotifyImport.errors.upload'))
    } finally {
      busy.value = false
      syncPolling()
    }
  }

  /** Starts a previewed job, or resumes a failed one (both use the same endpoint). */
  async function start() {
    const id = job.value?.id
    if (!id || busy.value) return
    error.value = ''
    busy.value = true
    try {
      job.value = await $fetch<SpotifyImportJob>(`/api/spotify-import/${id}/start`, { method: 'POST', retry: 0 })
    } catch (failure) {
      error.value = failureMessage(failure, t('spotifyImport.errors.start'))
    } finally {
      busy.value = false
      syncPolling()
    }
  }

  /** Picks a candidate (videoId) for a review item, or omits it (null). */
  async function resolve(index: number, videoId: string | null) {
    const id = job.value?.id
    if (!id || resolving.value !== null) return
    error.value = ''
    resolving.value = index
    try {
      await $fetch(`/api/spotify-import/${id}/review`, { method: 'POST', body: { index, videoId }, retry: 0 })
      review.value = review.value.filter(item => item.index !== index)
      await refresh()
    } catch (failure) {
      error.value = failureMessage(failure, t('spotifyImport.errors.review'))
    } finally {
      resolving.value = null
    }
  }

  /** Cancels and discards the job; songs and playlists already saved stay in the library. */
  async function cancel() {
    const id = job.value?.id
    if (!id || busy.value) return
    error.value = ''
    busy.value = true
    try {
      await $fetch(`/api/spotify-import/${id}`, { method: 'DELETE', retry: 0 })
      job.value = null
      review.value = []
      reviewJobId = ''
    } catch (failure) {
      error.value = failureMessage(failure, t('spotifyImport.errors.cancel'))
    } finally {
      busy.value = false
      syncPolling()
    }
  }

  return { job, review, pendingReview, missing, busy, resolving, error, open, close, refresh, upload, start, resolve, cancel }
})
