import { createApp, h, ref } from 'vue'
import type { ProfilePalette } from '../client/profile-theme'
import SocialPanel from '../client/SocialPanel.vue'
import { SocialController } from '../client/controller'
import type { YouTubeSong } from '../../shared/types/music'
import { errorMessage, type Host, type Playback } from '../client/host'
import { catalog, record, type Catalog } from '../shared/catalog'
import { randomId } from '../shared/vault'
import { parseReference } from '../shared/links'
import { windowsProfile } from './windows-profile'
import { useInstallationKey } from '../client/storage'

type Sender = { postMessage: (message: string) => void }
type BridgeWindow = Window & {
  chrome?: { webview?: Sender & { addEventListener(name: string, fn: (event: MessageEvent) => void): void } }
  webkit?: { messageHandlers?: { social?: Sender } }
  OpenfySocial?: Sender
  openfyReceiveSocial?: (data: unknown) => void
}
const shell = window as BridgeWindow
const android = location.origin === 'https://social.openfy.invalid'
let bridge = shell.OpenfySocial || shell.webkit?.messageHandlers?.social || shell.chrome?.webview
const platform = android || shell.OpenfySocial ? 'Android' : shell.chrome?.webview ? 'Windows' : 'iPhone'
const visit = ref(0)
const panel = ref<InstanceType<typeof SocialPanel>>()
const visible = ref(false)
const source = ref('')
let previewClock: { token: string, cue: number, update?: (seconds: number) => void } | undefined
const requests = new Map<string, { accept: (value: unknown) => void, reject: (reason: Error) => void, timer: number, renew: () => void }>()
function send(action: string, body: object = {}) {
  if (!bridge) throw new Error('El reproductor no está disponible.')
  bridge.postMessage(JSON.stringify({ v: 1, action, ...body }))
}
function request(action: string, payload: object = {}) {
  const id = randomId()
  return new Promise<unknown>((accept, reject) => {
    const expire = () => {
      requests.delete(id)
      reject(new Error('El reproductor no respondió. Vuelve a intentarlo.'))
    }
    const timeout = action === 'export' ? 180000 : action === 'preview' ? 56000 : 30000
    const call = { accept, reject, timer: window.setTimeout(expire, timeout), renew() {
      clearTimeout(this.timer)
      this.timer = window.setTimeout(expire, timeout)
    } }
    requests.set(id, call)
    send(action, { id, ...payload })
  })
}
if (platform === 'iPhone' && shell.webkit?.messageHandlers?.social) {
  useInstallationKey(async () => {
    const raw = await request('installationKey')
    if (typeof raw !== 'string') throw new Error('No se pudo abrir el llavero del iPhone.')
    return raw
  })
}
const host: Host = {
  platform, async export() { return catalog(await request('catalog')) },
  async save(value: Catalog) { await request('save', { library: catalog(value) }) },
  async exportFile(value: Catalog) { await request('export', { library: catalog(value) }) },
  async searchSongs(query, cursor) {
    return await request('searchSongs', { query, cursor }) as { songs: YouTubeSong[], nextCursor?: string }
  },
  preview(song, start, done, progress) {
    const token = randomId()
    const clock = { token, cue: start, update: progress }
    previewClock = clock
    const complete = (failed = false) => {
      if (previewClock === clock) previewClock = undefined
      done(failed)
    }
    const stop = () => send('stopPreview', { token })
    void request('preview', { videoId: song.videoId, start, token }).then(() => complete(), () => {
      stop()
      complete(true)
    })
    return Object.assign(stop, { scrub(cue?: number) {
      clock.cue = cue ?? -1
      send('scrubPreview', { token, start: cue })
    } })
  },
  play(songs, start) { send('play', { songs, start }) },
  external(url) { send('external', { url }) },
  status(value) { send('status', value) },
  close() { send('close') },
  near(id: string) { send('near', { token: id }) },
  ...(platform === 'Windows' ? {} : { scan() { send('scan') } }),
}
const client = new SocialController(host, import.meta.env.VITE_OPENFY_SOCIAL_ORIGIN || '')
const card = platform === 'Windows' ? windowsProfile(client, send) : undefined
const shortcut = ref<'mine' | 'edit' | 'privacy' | 'account'>()
let started = false
let active = false
let foreground = true
function receive(input: unknown) {
  const m = record(input)
  if (m.v !== 1) return
  switch (m.action) {
    case 'previewProgress': {
      const clock = previewClock
      if (clock && clock.token === m.token && clock.cue === m.start && typeof m.elapsed === 'number') {
        requests.get(String(m.id))?.renew()
        clock.update?.(m.elapsed)
      }
      break
    }
    case 'hello': if (!started) send('ready'); break
    case 'reply': {
      const id = String(m.id)
      const call = requests.get(id)
      if (!call) return
      clearTimeout(call.timer)
      requests.delete(id)
      if (m.error) call.reject(new Error(String(m.error)))
      else call.accept(m.data)
      break
    }
    case 'profileAction':
      if (platform === 'Windows' && m.visit === visit.value && visible.value) {
        if (m.command === 'friends') panel.value?.friends()
        if (m.command === 'back') panel.value?.back()
        if (m.command === 'play') panel.value?.playProfile()
      }
      break
    case 'card': if (card) card.value = m.expanded === true; break
    case 'signout':
      // The shell already asked for confirmation. Ignore it if the account changed meanwhile.
      if (card && client.state.me && client.state.me.id === m.owner)
        void client.logout().catch(e => { client.state.error = errorMessage(e) })
      break
    case 'visibility': {
      if (card && typeof m.visit === 'number') visit.value = m.visit
      shortcut.value = card && (m.shortcut === 'mine' || m.shortcut === 'edit' || m.shortcut === 'privacy' || m.shortcut === 'account')
        ? m.shortcut : undefined
      active = m.visible === true
      const before = foreground, opened = active
      foreground = m.foreground !== false
      source.value = typeof m.source === 'string' ? m.source : ''
      visible.value = active
      document.documentElement.classList.toggle('light', m.light === true)
      document.documentElement.dataset.theme = typeof m.theme === 'string' && ['glass', 'clay', 'minimal', 'material'].includes(m.theme) ? m.theme : 'classic'
      for (const name of ['bg','text','accent','surface','raised','text-muted','on-accent']) {
        const hex = record(m.palette)[name]
        if (typeof hex === 'string' && /^#[0-9a-f]{6}$/i.test(hex)) document.documentElement.style.setProperty('--' + name, hex)
      }
      if (!started) {
        started = true
        client.state.foreground = foreground
        if (typeof m.process === 'string' && /^[0-9a-f]{32}$/.test(m.process)) client.process = m.process
        void client.init()
      }
      // A theme change repeats this message. Only a new visit needs the service.
      else if (foreground !== before || active && !opened) client.visibility(foreground)
      break
    }
    case 'playback': client.updatePlayback(m as unknown as Playback); break
    case 'changed': client.libraryChanged(typeof m.edited === 'string' ? m.edited : undefined); break
    case 'scan': client.state.scan = String(m.value || ''); break
    case 'near': if (active && foreground) client.state.near = String(m.value || ''); break
  }
}
window.addEventListener('pagehide', () => { client.visibility(false); host.near?.('') })
shell.openfyReceiveSocial = receive
shell.chrome?.webview?.addEventListener('message', event => receive(event.data))
function onPalette(p?: ProfilePalette) {
  const root = document.documentElement
  if (p) root.style.setProperty('--profile-bg', p['--of-bg'])
  else root.style.removeProperty('--profile-bg')
  send('profileTheme', { visit: visit.value, background: p?.['--of-top'], surface: p?.['--of-lift'],
    muted: p?.['--of-muted'], edge: p?.['--of-bg'], light: p?.colorScheme === 'light' })
}
createApp({ setup: () => () => {
  if (!visible.value) return null
  const target = parseReference(source.value)
  return h(SocialPanel, { ref: panel, onPalette,
    onDrawer(active) { send('drawer', { visit: visit.value, active }) },
    onHeading(value) { if (card) send('profileHeading', { visit: visit.value, ...value }) },
    key: visit.value + source.value, client, target, shortcut: shortcut.value, source: target ? undefined : source.value })
} }).mount('#social')
if (android) {
  window.addEventListener('message', e => {
    if (bridge || e.data !== 'openfy-social' || e.ports.length !== 1) return
    const port = e.ports[0]!
    port.onmessage = event => {
      if (typeof event.data !== 'string') return
      try { receive(JSON.parse(event.data)) } catch { /* Drop malformed native messages. */ }
    }
    bridge = port
    send('ready')
  })
} else send('ready')
