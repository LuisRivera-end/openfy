import { desktopEvents } from './desktop-events'

export interface SyncAvailableEvent {
  type: 'syncAvailable'
  revision: number
}

type Listener = (event: SyncAvailableEvent) => void

interface Subscriber {
  listener: Listener
  deviceId?: string
  onClose?: () => void
}

const COALESCE_WINDOW_MS = 500
const subscribers = new Set<Subscriber>()
let revision = 0
let burstTimer: ReturnType<typeof setTimeout> | undefined
let desktopBound = false

function flushBurst() {
  burstTimer = undefined
  if (!subscribers.size) return
  revision++
  const payload: SyncAvailableEvent = { type: 'syncAvailable', revision }
  for (const subscriber of [...subscribers]) {
    try { subscriber.listener(payload) } catch { /* Ignore closed or broken subscriber callbacks. */ }
  }
}

function onDesktopEvent(event: { type: string }) {
  if (event.type !== 'libraryChanged' && event.type !== 'telemetryChanged') return
  if (!subscribers.size || burstTimer) return
  burstTimer = setTimeout(flushBurst, COALESCE_WINDOW_MS)
  burstTimer.unref?.()
}

function ensureDesktopSubscription() {
  if (desktopBound) return
  desktopEvents.on('change', onDesktopEvent)
  desktopBound = true
}

export function subscribeSyncEvents(
  listener: Listener,
  options: { deviceId?: string; onClose?: () => void } = {},
): () => void {
  ensureDesktopSubscription()
  const entry: Subscriber = { listener, deviceId: options.deviceId, onClose: options.onClose }
  subscribers.add(entry)
  return () => {
    subscribers.delete(entry)
    if (!subscribers.size && burstTimer) {
      clearTimeout(burstTimer)
      burstTimer = undefined
    }
  }
}

export function closeSyncEventStreams(deviceId: string): void {
  for (const subscriber of [...subscribers]) {
    if (subscriber.deviceId !== deviceId) continue
    subscribers.delete(subscriber)
    try { subscriber.onClose?.() } catch { /* Ignore cleanup errors on closing streams. */ }
  }
  if (!subscribers.size && burstTimer) {
    clearTimeout(burstTimer)
    burstTimer = undefined
  }
}

export function currentSyncEventRevision(): number {
  return revision
}
