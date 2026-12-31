import { computed, nextTick, reactive, ref, shallowReactive, type InjectionKey, type Ref } from 'vue'
import { translate } from '../shared/utils/locale'
import type { LocaleId, TranslationParams } from '../shared/types/locale'
import type { LyricsLine } from '../shared/types/lyrics'

interface Track {
  id: string
  title: string
  artist: string
  favorite: boolean
  artwork: string | null
  palette: string[]
  lines: LyricsLine[] | null
}

type HostMessage =
  | { type: 'track'; track: Track }
  | { type: 'cover'; id: string; artwork: string | null }
  | { type: 'clock'; position: number; duration: number; playing: boolean; bass: number; mid: number; high: number }
  | { type: 'options'; insets?: [number, number, number, number]; locale: LocaleId; effects: boolean; idle: boolean; expanded: boolean; covered?: boolean; motion: boolean; force24: boolean; theme: Record<string, string>; transparency: 'default' | 'on' | 'off' }
  | { type: 'dismiss' | 'open' | 'dispose' }
  | { type: 'setup' | 'preferences'; preferences: string }

type PlayerMessage =
  | { type: 'preferences'; value: string }
  | { type: 'tap' }
  | { type: 'ready' | 'painted' | 'activity' | 'escape' | 'toggle' | 'failed' }
  | { type: 'menu'; open: boolean }
  | { type: 'size'; height: number }
  | { type: 'favorite'; id: string }
  | { type: 'seek'; id: string; seconds: number }

interface WebViewBridge {
  postMessage(message: PlayerMessage): void
  addEventListener(event: 'message', handler: (event: MessageEvent<HostMessage>) => void): void
}

type NativeWindow = Window & {
  chrome?: { webview?: WebViewBridge }
  webkit?: { messageHandlers?: { scenes?: { postMessage: (message: PlayerMessage) => void } } }
  receiveScene?: (data: HostMessage) => void
  openfyStorage?: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>
}
const native = window as NativeWindow
const host = native.chrome?.webview
let androidPort: MessagePort | undefined
export const mobile = location.hash === '#settings' || location.hash === '#stage'
export const mac = location.hash === '#settings-mac' || location.hash === '#stage-mac'
export const transport = mobile && location.protocol === 'https:' ? 'android' : mobile || mac ? 'webkit' : 'webview2'
export const settings = location.hash === '#settings' || location.hash === '#settings-mac'
  || (transport === 'webview2' && location.search === '?settings')
export const visible = ref(!mac)
export const maxFps = computed(() => options.force24 ? 24 : mobile ? 30 : mac ? 60 : undefined)
let disposed = false
export function send(message: PlayerMessage) {
  if (disposed) return
  if (transport === 'webview2') host?.postMessage(message)
  else if (androidPort) androidPort.postMessage(JSON.stringify(message))
  else native.webkit?.messageHandlers?.scenes?.postMessage(message)
}

// The WKWebView file origin may have no storage. The app owns a device-local
// settings dictionary. Never store artwork, playback information or session keys.
let replaceStorage: ((value: string) => boolean) | undefined
function installStorage(value: string) {
  const entries = new Map<string, string>()
  const serialized = () => JSON.stringify(Object.fromEntries(entries))
  const allowed = (key: string) => /^openfy-(?:big-picture-(?:single-)?scene|scenes-)/.test(key)
  function load(text: string) {
    try {
      const saved = Object.entries(JSON.parse(text))
      entries.clear()
      for (const [key, item] of saved) {
        if (allowed(key) && typeof item === 'string') entries.set(key, item)
      }
      return true
    } catch { return false /* Keep the current values, or the defaults, after a corrupt preference. */ }
  }
  load(value)
  // A choice made outside the page is already saved: only send back what the page adds to it.
  let known: string | undefined
  replaceStorage = text => {
    if (!load(text)) return false
    known = serialized()
    return true
  }
  let scheduled = false
  function publish() {
    if (scheduled) return
    scheduled = true
    queueMicrotask(() => {
      scheduled = false
      const value = serialized()
      if (value === known) return
      known = undefined
      send({ type: 'preferences', value })
    })
  }
  native.openfyStorage = {
    getItem: key => entries.get(key) ?? null,
    setItem(key, item) {
      if (allowed(key) && entries.get(key) !== item) { entries.set(key, item); publish() }
    },
    removeItem(key) { if (entries.delete(key)) publish() },
  }
}
export const menu = ref(false)
export const options = reactive({
  locale: 'es-MX' as LocaleId, effects: true, force24: false, idle: false, covered: false, motion: true, transparency: 'default' as 'default' | 'on' | 'off',
})
export const turnedPlayerKey: InjectionKey<Ref<boolean>> = Symbol('turned')
export const useI18n = () => ({ t: (key: string, args?: TranslationParams) => translate(options.locale, key, args) })

let anchor = 0
const bands = { bass: 0, mid: 0, high: 0 }
export const audioBands = () => bands
const player = shallowReactive({
  current: null as Track | null,
  playing: false, expanded: false, position: 0, duration: 0,
  livePosition() {
    // Extrapolate from the audible clock between native samples, never through a stalled host.
    const dt = player.playing ? Math.min(.15, (performance.now() - anchor) / 1000) : 0
    return Math.min(player.duration || Infinity, player.position + dt)
  },
})
export const usePlayerStore = () => player

export async function loadArtwork(src: string) {
  const image = new Image()
  image.src = src
  await image.decode()
  return image
}

export function connect(mount?: () => void, unmount?: () => void, reload?: () => void) {
  let initialized = transport === 'webview2'
  let drawnTimer: ReturnType<typeof setTimeout> | undefined
  let drawnFrame: number | undefined
  function cancelDrawn() {
    if (drawnTimer !== undefined) clearTimeout(drawnTimer)
    if (drawnFrame !== undefined) cancelAnimationFrame(drawnFrame)
    drawnTimer = drawnFrame = undefined
  }
  function dispose() {
    if (disposed) return
    disposed = true
    cancelDrawn()
    window.removeEventListener('pagehide', dispose)
    delete native.receiveScene
    unmount?.()
    delete native.openfyStorage
    replaceStorage = undefined
    player.current = null
    player.playing = false
    visible.value = false
    menu.value = false
  }
  if (mac) window.addEventListener('pagehide', dispose, { once: true })
  // The Mac removes its loading indicator with this message, so it waits for the first frame to be on screen.
  function drawn() {
    if (disposed) return
    const done = () => { cancelDrawn(); send({ type: 'painted' }) }
    drawnTimer = setTimeout(done, 1500)
    drawnFrame = requestAnimationFrame(() => { drawnFrame = requestAnimationFrame(done) })
  }
  function receive(data: HostMessage) {
    if (disposed) return
    switch (data.type) {
      case 'dispose':
        if (mac) dispose()
        break
      case 'setup':
        if (initialized) break
        initialized = true
        installStorage(data.preferences)
        mount?.()
        break
      case 'preferences':
        // Another window or the dock chose a scene. The lyrics and the picture stay while it changes.
        if (replaceStorage?.(data.preferences)) reload?.()
        break
      case 'open':
        if (!settings) menu.value = true
        break
      case 'track':
        const initial = !player.current
        player.current = data.track
        // An occluded settings window does not necessarily receive animation frames.
        if (initial) void nextTick(mac ? drawn : () => send({ type: 'painted' }))
        break
      case 'cover':
        if (player.current?.id === data.id) player.current = { ...player.current, artwork: data.artwork }
        break
      case 'options':
        options.locale = data.locale
        document.documentElement.lang = data.locale
        options.idle = data.idle
        options.effects = data.effects
        options.covered = data.covered === true
        if (mobile && !settings && data.insets) {
          const edges = ['top', 'right', 'bottom', 'left']
          data.insets.forEach((value, i) => document.documentElement.style.setProperty('--native-' + edges[i], value + 'px'))
        }
        if (settings) {
          for (const [key, color] of Object.entries(data.theme)) {
            const property = '--' + key.replace(/[A-Z]/g, c => '-' + c.toLowerCase())
            document.documentElement.style.setProperty(property, color)
          }
          document.documentElement.style.backgroundColor = data.theme.surface ?? 'transparent'
          document.documentElement.style.colorScheme = data.theme.overlay?.toLowerCase() === '#ffffff' ? 'dark' : 'light'
        }
        options.force24 = data.force24
        options.motion = data.motion
        options.transparency = data.transparency
        // On Mac expanded means the window is visible. The shared preview
        // reads player.expanded as "covered by another player".
        if (mac) visible.value = data.expanded
        else player.expanded = data.expanded
        break
      case 'clock':
        anchor = performance.now()
        player.position = data.position
        player.duration = data.duration
        player.playing = data.playing
        bands.bass = data.bass
        bands.mid = data.mid
        bands.high = data.high
        break
      case 'dismiss':
        menu.value = false
    }
  }
  if (transport === 'android') {
    // Only accept the channel transferred by the Android host to our local origin.
    window.addEventListener('message', event => {
      if (androidPort || event.data !== 'openfy-scenes' || !event.ports[0] || location.origin !== 'https://scenes.openfy.invalid') return
      androidPort = event.ports[0]
      androidPort.onmessage = e => receive(JSON.parse(e.data))
      send({ type: 'ready' })
    })
    return
  } else if (transport === 'webkit') native.receiveScene = receive
  else {
    host?.addEventListener('message', ({ data }) => receive(data))
    mount?.()
  }
  send({ type: 'ready' })
}
