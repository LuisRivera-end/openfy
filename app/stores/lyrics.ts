import { defineStore } from 'pinia'
import { localDatabase } from '../lib/local'
import { playbackKey } from '../../shared/utils/playback'
import { lyricsSignature, sameLyricsSignature } from '../../shared/utils/lyrics'
import type { PlaybackEntry } from '../../shared/types/music'
import { LYRICS_FORMAT, type LyricsResult, type LyricsSignature } from '../../shared/types/lyrics'

export const useLyricsStore = defineStore('lyrics', () => {
  const library = useLibraryStore()
  const panelOpen = ref(false)
  const result = ref<LyricsResult | null>(null)
  const loading = ref(false)
  const error = ref('')
  const storageError = ref('')
  const offline = ref(false)
  const requests = new Map<string, { key: string; signature: LyricsSignature; promise: Promise<LyricsResult | null> }>()
  const latestSignatures = new Map<string, string>()
  const retryAt = new Map<string, { at: number; limited: boolean }>()
  let activeTarget: { entry: PlaybackEntry; duration?: number } | null = null
  let generation = 0
  let backfilling = false
  let backfillAgain = false

  function signature(entry: PlaybackEntry, duration?: number) {
    const measured = entry.source === 'youtube' ? library.youtubeSongMap.get(entry.song.videoId)?.localAudio?.duration : undefined
    return lyricsSignature(entry, entry.source === 'local' ? library.trackMap.get(entry.trackId) : undefined, measured ?? duration)
  }

  function pruneRetryAt(now = Date.now(), clearUnthrottled = false) {
    for (const [key, item] of retryAt) {
      if (item.at <= now || (clearUnthrottled && !item.limited)) retryAt.delete(key)
    }
  }

  function clearActiveTarget() { activeTarget = null }

  async function resolve(entry: PlaybackEntry, duration?: number, refresh = false): Promise<LyricsResult | null> {
    const key = playbackKey(entry)
    const expected = signature(entry, duration)
    const intent = JSON.stringify(expected)
    latestSignatures.set(key, intent)
    try {
      const saved = await localDatabase().lyrics.get(key).catch(() => undefined)
      const cached = saved && sameLyricsSignature(saved.signature, expected) ? saved : undefined
      const downloaded = useDownloadsStore().records[key]
      const hasDownload = !!downloaded?.assetId || !!library.youtubeSongMap.get(entry.source === 'youtube' ? entry.song.videoId : '')?.localAudio
      if (hasDownload && !refresh && cached && cached.status !== 'not_found' && cached.format === LYRICS_FORMAT) return cached
      const connected = library.connected && navigator.onLine
      if (!connected) return cached || null
      const now = Date.now()
      if (!refresh && cached && cached.format === LYRICS_FORMAT && cached.expiresAt > now) return cached
      pruneRetryAt(now)
      const cooldown = retryAt.get(key)
      if (cooldown && cooldown.at > now && (!refresh || cooldown.limited)) {
        if (cached) return cached
        throw new Error('El servicio de letras está ocupado. Reintenta en unos momentos.')
      }
      const requestKey = JSON.stringify([key, expected])
      const existing = requests.get(requestKey)?.promise ?? (!refresh
        ? [...requests.values()].find(active => active.key === key && sameLyricsSignature(active.signature, expected))?.promise
        : undefined)
      if (existing) return existing
      const work = (async () => {
        try {
          const value = await $fetch<LyricsResult>('/api/lyrics/resolve', { method: 'POST',
            body: { entry, duration, refresh }, timeout: 30000, retry: 0 })
          if (latestSignatures.get(key) === intent) await localDatabase().lyrics.put(JSON.parse(JSON.stringify(value))).catch(() => {
            storageError.value = 'La letra se puede leer, pero no se pudo guardar sin conexión en este dispositivo.'
          })
          retryAt.delete(key)
          return value
        } catch (failure: any) {
          const limited = Number(failure?.data?.data?.retryAfter) > 0
          const seconds = limited ? Number(failure.data.data.retryAfter) : 60
          retryAt.set(key, { at: Date.now() + seconds * 1000, limited })
          if (cached && cached.status !== 'not_found') return cached
          throw new Error(failure?.data?.message || 'No se pudieron consultar las letras. Vuelve a intentarlo.')
        }
      })()
      requests.set(requestKey, { key, signature: expected, promise: work })
      try { return await work } finally { requests.delete(requestKey) }
    } finally {
      if (latestSignatures.get(key) === intent) latestSignatures.delete(key)
    }
  }

  async function show(entry?: PlaybackEntry, duration?: number, refresh = false) {
    activeTarget = entry ? { entry, duration } : null
    const own = ++generation
    const key = entry ? playbackKey(entry) : ''
    const keepVisible = !refresh && !!entry && result.value?.key === key && result.value.status !== 'not_found'
    if (!keepVisible) {
      result.value = null
      loading.value = !!entry
    }
    error.value = ''
    storageError.value = ''
    offline.value = !library.connected || !navigator.onLine
    if (!entry) return
    try {
      const value = await resolve(entry, duration, refresh)
      if (own === generation) {
        result.value = value
        offline.value = !library.connected || !navigator.onLine
      }
    } catch (failure) {
      if (own === generation) error.value = failure instanceof Error ? failure.message : 'No se pudieron consultar las letras.'
    } finally { if (own === generation) loading.value = false }
  }

  /** Runs separately from the audio download queue; a lyrics failure cannot fail audio. */
  async function backfill() {
    if (backfilling) { backfillAgain = true; return }
    if (!library.connected || !navigator.onLine) return
    backfilling = true
    try {
      for (const record of await localDatabase().downloads.toArray()) {
        if (!library.connected || !navigator.onLine) break
        if (record.state !== 'ready') continue
        const entry = record.entry || library.collectionMap.get(record.trackId)?.entry
        if (!entry) continue
        const saved = await localDatabase().lyrics.get(playbackKey(entry)).catch(() => undefined)
        if (saved && saved.status !== 'not_found' && saved.format === LYRICS_FORMAT && sameLyricsSignature(saved.signature, signature(entry))) continue
        let stop = false
        const updated = await resolve(entry).catch(() => { stop = true; return null })
        if (stop || (updated && updated.format !== LYRICS_FORMAT)) break
      }
    } finally {
      backfilling = false
      if (backfillAgain) { backfillAgain = false; void backfill().catch(() => {}) }
    }
  }

  async function onOnline() {
    if (!library.connected || !navigator.onLine) return
    pruneRetryAt(Date.now(), true)
    void backfill().catch(() => {})
    if (!activeTarget) return
    const staleResult = !result.value || result.value.format !== LYRICS_FORMAT || (result.value.status === 'not_found' && result.value.expiresAt <= Date.now())
    if (error.value || offline.value || staleResult) {
      await show(activeTarget.entry, activeTarget.duration, false)
    }
  }

  return { panelOpen, result, loading, error, storageError, offline, signature, resolve, show, clearActiveTarget, backfill, onOnline }
})
