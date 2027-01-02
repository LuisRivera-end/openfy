import { accountScope, type Login } from '../client/transport'
import { erase, purge, readSecure, useInstallationKey } from '../client/storage'
import { randomId } from '../shared/vault'

// Friends used to run inside this page, which kept its records in the browser with a key that only the browser can use.
// Each app opens it once, never on screen, to hand those records to its own store. Keep the origin and the storage names.
type Packet = Record<string, any>
type Bridge = { postMessage(data: string): void }
const shell = window as unknown as {
  chrome?: { webview?: Bridge & { addEventListener(name: 'message', listener: (e: MessageEvent) => void): void } },
  webkit?: { messageHandlers?: { social?: Bridge } }, openfyReceiveSocial?: (m: Packet) => void }
const webview = shell.chrome?.webview
const apple = shell.webkit?.messageHandlers?.social
let bridge: Bridge | undefined = webview ?? apple
function send(action: string, fields: object = {}) { bridge?.postMessage(JSON.stringify({ v: 1, action, ...fields })) }
const pending = new Map<string, (m: Packet) => void>()
function request(action: string, fields: object = {}) {
  const id = randomId()
  return new Promise<unknown>((resolve, reject) => {
    pending.set(id, m => {
      pending.delete(id)
      if (m.error) reject(Error(m.error))
      else resolve(m.data)
    })
    send(action, { ...fields, id })
  })
}
// The iPhone page encrypted its records with a key from the Keychain.
if (apple) useInstallationKey(async () => String(await request('installationKey')))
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
  if (m.action === 'hello') send('ready')
  else if (m.action === 'migrate') void migrate().catch(() => send('migrationError'))
  else if (m.action === 'reply') pending.get(m.id)?.(m)
}
if (webview) {
  webview.addEventListener('message', e => receive(e.data))
  send('ready')
} else if (apple) {
  shell.openfyReceiveSocial = receive
  send('ready')
} else window.addEventListener('message', e => {
  // Android hands over a private message port once its local page has loaded.
  if (bridge || e.data !== 'openfy-social' || e.ports.length !== 1) return
  const port = e.ports[0]!
  port.onmessage = ({ data }) => {
    if (typeof data !== 'string') return
    try { receive(JSON.parse(data)) } catch { /* Drop malformed native messages. */ }
  }
  bridge = port
  send('ready')
})
