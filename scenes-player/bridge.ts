import { nextTick, reactive, ref, shallowReactive, type InjectionKey, type Ref } from 'vue'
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
  | { type: 'options'; locale: LocaleId; effects: boolean; idle: boolean; expanded: boolean; motion: boolean; force24: boolean; theme: Record<string, string>; transparency: 'default' | 'on' | 'off' }
  | { type: 'dismiss' }

type PlayerMessage =
  | { type: 'ready' | 'painted' | 'activity' | 'escape' | 'toggle' | 'failed' }
  | { type: 'menu'; open: boolean }
  | { type: 'size'; height: number }
  | { type: 'favorite'; id: string }
  | { type: 'seek'; id: string; seconds: number }

interface WebViewBridge {
  postMessage(message: PlayerMessage): void
  addEventListener(event: 'message', handler: (event: MessageEvent<HostMessage>) => void): void
}

const host = (window as Window & { chrome?: { webview?: WebViewBridge } }).chrome?.webview
export const send = (message: PlayerMessage) => host?.postMessage(message)
export const settings = location.search === '?settings'
export const menu = ref(false)
export const options = reactive({
  locale: 'es-MX' as LocaleId, effects: true, force24: false, idle: false, motion: true, transparency: 'default' as 'default' | 'on' | 'off',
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

export function connect() {
  host?.addEventListener('message', ({ data }) => {
    switch (data.type) {
      case 'track':
        const initial = !player.current
        player.current = data.track
        // An occluded settings window does not necessarily receive animation frames.
        if (initial) void nextTick(() => send({ type: 'painted' }))
        break
      case 'cover':
        if (player.current?.id === data.id) player.current = { ...player.current, artwork: data.artwork }
        break
      case 'options':
        options.locale = data.locale
        document.documentElement.lang = data.locale
        options.idle = data.idle
        options.effects = data.effects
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
        player.expanded = data.expanded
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
  })
  send({ type: 'ready' })
}
