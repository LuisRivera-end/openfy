import { createApp, watch, shallowRef, h, nextTick } from 'vue'
import { SocialController } from '../client/controller'
import { SocialError, accountScope, type Login } from '../client/transport'
import { type Host } from '../client/host'
import { emptyCatalog, catalog } from '../shared/catalog'
import { randomId } from '../shared/vault'
import { readSecure, erase, purge, useInstallationKey } from '../client/storage'
import { connectRecords } from './form-records'
import Forms from './Forms.vue'
import { shortcutCommand, shortcutKey, shortcutMouseKey } from '../../shared/utils/shortcuts'

type Packet = Record<string, any>
type Bridge = { postMessage(data: string): void, addEventListener(name: 'message', listener: (e: MessageEvent) => void): void }
const shell = window as unknown as { chrome?: { webview?: Bridge }, webkit?: { messageHandlers?: { social?: Pick<Bridge, 'postMessage'> } },
  openfyReceiveSocial?: (m: Packet) => void }
const webview = shell.chrome?.webview
const apple = shell.webkit?.messageHandlers?.social
// Android hands over a private message port once its local page has loaded. The Mac and the iPhone share their bridge.
const platform = webview ? 'Windows' : apple ? import.meta.env.VITE_OPENFY_SOCIAL_MAC ? 'Mac' : 'iPhone' : 'Android'
const desktop = platform === 'Windows' || platform === 'Mac'
let bridge: Pick<Bridge, 'postMessage'> | undefined = webview ?? apple
let visit = 0, target = ''
const page = shallowRef<Packet>()
const profileStyle = shallowRef<Record<string, string>>()
function send(action: string, fields: object = {}) {
  bridge?.postMessage(JSON.stringify({ v: 1, visit, target, action, ...fields }))
}
// The web view receives these events instead of the native window. Only relay recognized bindings, never typed text.
function shortcut(e: KeyboardEvent | MouseEvent, key: string | null) {
  if (!key || !page.value || target === 'share' || e.defaultPrevented || e.metaKey || platform === 'Mac' && (e.ctrlKey || e.altKey) || document.querySelector('dialog[open],.of-shade')) return
  const element = e.target instanceof HTMLElement ? e.target : null
  const editable = !!element?.closest('textarea,select,input:not([type=button],[type=range],[type=checkbox],[type=radio]),[contenteditable=true]')
  if (e instanceof KeyboardEvent && (e.isComposing || e.repeat && !key.startsWith('Arrow'))) return
  if (key === 'Space' && element?.closest('button,a[href],summary,input,[role=button],[role=slider],[role=tab]')) return
  const input = { key, ctrl: e.ctrlKey, shift: e.shiftKey, alt: e.altKey }
  const command = shortcutCommand({ ...input, editable })
  if (!command || command === 'close') return
  e.preventDefault()
  if (e.type !== 'mousedown') send('shortcut', input)
}
if (desktop) window.addEventListener('keydown', e => shortcut(e, shortcutKey(e)))
// The Mac window sees the side buttons before the page does.
if (platform === 'Windows') {
  window.addEventListener('mousedown', e => shortcut(e, shortcutMouseKey(e.button)))
  window.addEventListener('mouseup', e => shortcut(e, shortcutMouseKey(e.button)))
}
const pending = new Map<string, { done: (m: Packet) => void, renew: () => void }>()
function request(action: string, fields: object = {}) {
  const id = randomId()
  return new Promise<any>((resolve, reject) => {
    let timer: number
    const renew = () => {
      clearTimeout(timer)
      timer = window.setTimeout(() => { pending.delete(id); reject(Error('Openfy no respondió.')) },
        action === 'preview' ? 56000 : 180000)
    }
    pending.set(id, { renew, done(m) {
      clearTimeout(timer)
      pending.delete(id)
      if (m.error) reject(new SocialError(m.code, m.error, m.status))
      else resolve(m.data ?? undefined)
    } })
    renew()
    send(action, { ...fields, id })
  })
}
const call = (method: string, ...args: unknown[]) => request('call', { method, args })
connectRecords(call)
// The former iPhone page encrypted its records with a key from the Keychain. Only the migration asks for it.
if (platform === 'iPhone') useInstallationKey(async () => String(await request('installationKey')))
let clock: { token: string, cue: number, progress?: (elapsed: number) => void } | undefined
const host: Host = {
  platform, async export() { return catalog(await request('catalog')) },
  async save(library) { await request('save', { library: catalog(library) }) },
  async exportFile(library) { await request('export', { library: catalog(library) }) },
  searchSongs(query, cursor) { return request('searchSongs', { query, cursor }) },
  preview(song, start, done, progress) {
    const token = randomId()
    const active = clock = { token, cue: start, progress }
    const stop = () => send('stopPreview', { token })
    void request('preview', { videoId: song.videoId, start, token }).then(() => done(false), () => { stop(); done(true) })
      .finally(() => { if (clock === active) clock = undefined })
    return Object.assign(stop, { scrub(start?: number) {
      active.cue = start ?? -1
      send('scrubPreview', { token, start })
    } })
  },
  play(songs, start) { send('play', { songs, start }) },
  external(url) { send('external', { url }) },
  near(token) { send('near', { token }) },
  close() { send('close') }, status() {},
  ...(!desktop && { scan() { send('scan') } }),
}
// Never start a second session. The local facade supplies Vue state and forwards operations to its owner.
const client = new SocialController(host)
const s = client.state
for (const method of ['connect','signIn','refresh','group','logout','forget','pulse','mutate','request','readPlaylist','readSubscriptions'])
  Object.assign(client, { [method]: (...args: unknown[]) => call(method, ...args) })
client.transport.send = (action, data, op) => call('request', action, data, op)
client.libraryChanged = edited => { void call('libraryChanged', edited).catch(() => {}) }
client.synchronize = (opts = {}) => {
  const { edit, ...options } = opts
  const base = emptyCatalog()
  if (opts.source) base.playlists.push(opts.source)
  return call('synchronize', options, edit?.(base))
}
watch(() => s.watchedLists, lists => send('watch', { data: lists.map(({ id, version }) => ({ id, version })) }))
async function migrate() {
  const saved = await readSecure<{ login: Login, origin: string }>('active-session')
  const keys = ['library-owner']
  if (saved) {
    const scope = accountScope(saved.origin, saved.login.owner)
    keys.push('account:' + scope, 'unlock:' + scope, 'pending:' + scope, 'active-session')
  }
  for (const name of keys) {
    const value = await readSecure(name)
    if (value !== undefined) await request('import', { name, value })
  }
  // Only remove the old copy after every write succeeded. The session is last for crash recovery.
  for (const name of keys) await erase(name)
  await purge('media:')
  send('imported')
}
function receive(m: Packet) {
  switch (m.action) {
    case 'hello': send('ready'); break
    case 'migrate': void migrate().catch(() => send('migrationError')); break
    case 'reply': case 'answer': pending.get(m.id)?.done(m); break
    case 'previewProgress':
      if (clock && clock.token === m.token && clock.cue === m.start) {
        pending.get(m.id)?.renew()
        clock.progress?.(m.elapsed)
      }
      break
    case 'suspendPage': s.foreground = false; break
    case 'near': s.near = m.value; break
    case 'scan': s.scan = m.value; break
    case 'back': {
      // The system gesture closes the dialog on top first, like Escape.
      const dialogs = document.querySelectorAll('dialog[open]')
      const dialog = dialogs[dialogs.length - 1]
      if (dialog) dialog.dispatchEvent(new Event('cancel', { cancelable: true }))
      else send('navigate', { command: 'back', value: '' })
      break
    }
    case 'sheetLimit':
      document.documentElement.style.setProperty('--sheet-limit', m.height + 'px')
      break
    case 'visibility':
      document.documentElement.style.setProperty('--sheet-limit', m.height + 'px')
      profileStyle.value = m.profile
      document.documentElement.classList.toggle('light', m.light === true)
      document.documentElement.dataset.theme = typeof m.theme === 'string' && ['glass', 'clay', 'minimal', 'material'].includes(m.theme) ? m.theme : 'classic'
      for (const [key, hex] of Object.entries(m.palette))
        if (typeof hex === 'string' && /^#[0-9a-f]{6}$/i.test(hex)) document.documentElement.style.setProperty('--' + key, hex)
      if (target !== m.target || visit !== m.visit) {
        page.value = undefined
        visit = m.visit
        target = m.target
        document.documentElement.classList.toggle('of-clear', !desktop && target === 'share')
        send('formReady')
      }
      break
    case 'formState': {
      if (m.visit !== visit || m.route !== target) return
      Object.assign(s, m.state)
      client.transport.origin = s.origin
      if (client.transport.auth?.device !== m.device)
        client.transport.auth = m.device ? { owner: m.owner, device: m.device, mode: s.me?.mode ?? 'automatic', session: '' } : undefined
      client.backup.rev = m.rev
      client.backup.code = m.code || ''
      Object.defineProperty(client, 'currentCatalogSong', { configurable: true, value: m.current })
      if (!page.value && m.state.origin) {
        page.value = m
        if (target === 'share' && desktop) void nextTick(() => {
          const sheet = document.querySelector('.of-sheet-collection')
          if (!sheet) return
          const resize = new ResizeObserver(() => send('sheetHeight', { height: Math.ceil(sheet.getBoundingClientRect().height) }))
          resize.observe(sheet)
        })
      }
      break
    }
  }
}
createApp({ setup: () => () => page.value ? h(Forms, { client, windows: desktop, style: profileStyle.value, route: target, list: page.value.list, key: visit + target,
  onGo: (command: string, value = '') => send('navigate', { command, value }) }) : null }).mount('#social')
if (webview) {
  webview.addEventListener('message', e => receive(e.data))
  send('ready')
} else if (apple) {
  shell.openfyReceiveSocial = receive
  send('ready')
} else window.addEventListener('message', e => {
  if (bridge || e.data !== 'openfy-social' || e.ports.length !== 1) return
  const port = e.ports[0]!
  port.onmessage = ({ data }) => {
    if (typeof data !== 'string') return
    try { receive(JSON.parse(data)) } catch { /* Drop malformed native messages. */ }
  }
  bridge = port
  send('ready')
})
