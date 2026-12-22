// Keep speculative work bounded even when several video shelves are mounted.
let pending = false
let sessionStarted = false
let lastId = ''
let lastAt = 0

export function useVideoPreparation() {
  const metered = useMeteredNetwork()
  const library = useLibraryStore()
  let timer: ReturnType<typeof setTimeout> | undefined

  const allowed = () => !metered.value && library.connected && navigator.onLine && !document.hidden
  function startSession() {
    if (sessionStarted || !allowed()) return
    sessionStarted = true
    void $fetch('/api/music/video/prepare', { method: 'POST', retry: 0 })
      .catch(() => { sessionStarted = false })
  }
  function cancel() { clearTimeout(timer) }
  function prepare(id?: string | null) {
    cancel()
    if (!id || pending || !allowed()) return
    const now = Date.now()
    if (now - lastAt < (lastId === id ? 30_000 : 1000)) return
    lastId = id
    lastAt = now
    pending = true
    // Playback never waits for this hint. The regular media requests can join it.
    void $fetch('/api/music/video/prepare', { method: 'POST', query: { videoId: id }, retry: 0 })
      .catch(() => {}).finally(() => { pending = false })
  }
  function schedule(id: string | null | undefined, event: PointerEvent | FocusEvent) {
    cancel()
    if ('pointerType' in event && event.pointerType !== 'mouse') return
    timer = setTimeout(() => prepare(id), 180)
  }
  onBeforeUnmount(cancel)
  onDeactivated(cancel)
  return { startSession, schedule, cancel, prepare }
}
