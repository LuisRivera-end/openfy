import { defineStore } from 'pinia'
import type { RecapPeriod, RecapPeriods, RecapSummary } from '../../shared/types/recap'
import { readLocal, writeLocal } from '../lib/local'
import { isHomePeriodEligible, seenStorageKey } from '../lib/recap-format'

const SEEN_KEY = 'openfy-recap-seen'

function readSeenStorage(): string[] {
  if (!import.meta.client) return []
  try {
    const raw = localStorage.getItem(SEEN_KEY)
    if (!raw) return []
    const parsed = JSON.parse(raw)
    return Array.isArray(parsed) ? parsed.filter((id): id is string => typeof id === 'string') : []
  } catch {
    return []
  }
}

function writeSeenStorage(ids: string[]) {
  if (!import.meta.client) return
  try {
    localStorage.setItem(SEEN_KEY, JSON.stringify(ids))
  } catch {}
}

/** The recap lists annual seasons only; monthly periods are no longer offered. */
function yearPeriods(list: readonly RecapPeriod[]): RecapPeriod[] {
  return list.filter(period => period.kind === 'year')
}

export interface RecapLoadResult {
  summary: RecapSummary | null
  statusCode?: number
  error?: string
}

export const useRecapStore = defineStore('recap', () => {
  const library = useLibraryStore()
  const periods = ref<RecapPeriod[]>([])
  const periodsReady = ref(false)
  const loadingPeriods = ref(false)
  const periodsError = ref('')
  const summaries = ref<Record<string, RecapSummary>>({})
  const seenIds = ref<string[]>(readSeenStorage())

  /** The season the home card offers, seen or not. */
  const homePeriod = computed<RecapPeriod | null>(() => {
    return periods.value.find(period => isHomePeriodEligible(period)) ?? null
  })

  const homeSummary = computed<RecapSummary | null>(() => {
    if (!homePeriod.value) return null
    return summaries.value[homePeriod.value.id] ?? null
  })

  function isSeen(periodId: string): boolean {
    const key = seenStorageKey(periodId)
    return seenIds.value.includes(key)
  }

  function markSeen(periodId: string) {
    const key = seenStorageKey(periodId)
    if (!key || seenIds.value.includes(key)) return
    seenIds.value = [...seenIds.value, key]
    writeSeenStorage(seenIds.value)
  }

  let periodsPromise: Promise<RecapPeriod[]> | null = null
  const summaryPromises = new Map<string, Promise<RecapLoadResult>>()

  async function loadPeriods(force = false): Promise<RecapPeriod[]> {
    if (periodsPromise && !force) return periodsPromise
    periodsPromise = (async () => {
      loadingPeriods.value = true
      periodsError.value = ''
      try {
        const cached = await readLocal<RecapPeriods>('recap-periods').catch(() => undefined)
        if (cached?.periods?.length && !periods.value.length) {
          periods.value = yearPeriods(cached.periods)
        }
        if (!library.connected) {
          return periods.value
        }
        try {
          const result = await $fetch<RecapPeriods>('/api/recap', { timeout: 10000, retry: 0 })
          periods.value = yearPeriods(result.periods)
          await writeLocal('recap-periods', result).catch(() => {})
        } catch {
          if (!periods.value.length && cached?.periods) periods.value = yearPeriods(cached.periods)
          if (!periods.value.length) periodsError.value = 'loadError'
        }
        return periods.value
      } finally {
        periodsReady.value = true
        loadingPeriods.value = false
        periodsPromise = null
      }
    })()
    return periodsPromise
  }

  function loadSummary(periodId: string): Promise<RecapLoadResult> {
    const existing = summaryPromises.get(periodId)
    if (existing) return existing

    const promise = (async (): Promise<RecapLoadResult> => {
      const key = `recap:${periodId}`
      const cached = await readLocal<RecapSummary>(key).catch(() => undefined)
      if (cached) {
        summaries.value = { ...summaries.value, [periodId]: cached }
      }
      if (!library.connected) {
        return cached
          ? { summary: cached }
          : { summary: null, error: 'offline' }
      }
      try {
        const fresh = await $fetch<RecapSummary>(`/api/recap/${encodeURIComponent(periodId)}`, {
          timeout: 10000,
          retry: 0,
        })
        summaries.value = { ...summaries.value, [periodId]: fresh }
        await writeLocal(key, fresh).catch(() => {})
        return { summary: fresh }
      } catch (failure: unknown) {
        if (cached) return { summary: cached }
        const statusCode = typeof failure === 'object' && failure !== null && 'statusCode' in failure
          ? Number((failure as { statusCode?: number }).statusCode)
          : typeof failure === 'object' && failure !== null && 'response' in failure
            ? Number((failure as { response?: { status?: number } }).response?.status)
            : undefined
        return { summary: null, statusCode, error: statusCode === 404 || statusCode === 400 ? 'notFound' : 'loadError' }
      }
    })().finally(() => {
      if (summaryPromises.get(periodId) === promise) {
        summaryPromises.delete(periodId)
      }
    })

    summaryPromises.set(periodId, promise)
    return promise
  }

  async function ensureHomeRecap() {
    await loadPeriods()
    const target = homePeriod.value
    if (target && !summaries.value[target.id]) {
      await loadSummary(target.id)
    }
  }

  return {
    periods,
    periodsReady,
    loadingPeriods,
    periodsError,
    summaries,
    seenIds,
    homePeriod,
    homeSummary,
    isSeen,
    markSeen,
    loadPeriods,
    loadSummary,
    ensureHomeRecap,
  }
})
