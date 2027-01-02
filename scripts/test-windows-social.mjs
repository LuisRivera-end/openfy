// Exercise the exact Windows bundle with an in-memory store, loopback identity and no public traffic.
import { strict as assert } from 'node:assert'
import { once } from 'node:events'
import { createServer } from 'node:net'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { setTimeout as wait } from 'node:timers/promises'
import { start } from '../desktop/Openfy.Windows/Assets/Social/session.mjs'

const reservation = createServer().listen(0, '127.0.0.1')
await once(reservation, 'listening')
const port = reservation.address().port
await new Promise(resolve => reservation.close(resolve))
const origin = 'http://127.0.0.1:' + port
const server = spawn(process.execPath, ['scripts/social-local.mjs', '--test', '--memory'], {
  env: { ...process.env, OPENFY_SOCIAL_PORT: String(port) }, windowsHide: true, stdio: ['ignore','pipe','inherit'],
})
const nativeFetch = globalThis.fetch
let requests = 0, sockets = 0, live = 0, peak = 0
globalThis.fetch = (url, options) => {
  assert.equal(new URL(url).origin, origin)
  requests++
  return nativeFetch(url, options)
}
globalThis.WebSocket = class extends WebSocket {
  constructor(url) {
    assert.equal(url, origin.replace('http:', 'ws:') + '/v1/events')
    super(url)
    sockets++
    this.addEventListener('open', () => { peak = Math.max(peak, ++live) })
    this.addEventListener('close', () => live--)
  }
}
const stored = new Map()
let view, form, account, identity, visit = 0
const receive = start(m => {
  if (m.action === 'record') {
    if (m.op === 'write') stored.set(m.name, structuredClone(m.value))
    if (m.op === 'delete') stored.delete(m.name)
    void receive({ action: 'reply', id: m.id, data: structuredClone(stored.get(m.name)) })
  } else if (m.action === 'catalog') void receive({ action: 'reply', id: m.id, data: {} })
  else if (m.action === 'view') view = m
  else if (m.action === 'identity') identity = m
  else if (m.action === 'status') account = m
  else if (m.action === 'form') form = m
})
async function show(visible) {
  if (visible) visit++
  await receive({ action: 'visibility', visible, visit, foreground: true })
}
async function command(target, value = '') { await receive({ action: 'command', target, value, visit }) }
async function until(test, what) {
  for (let i = 0; i < 150 && !test(); i++) await wait(100)
  assert.ok(test(), what + ' ' + (view?.error || ''))
}
const shown = (route, key) => form?.visit === visit && form.route === route && form.nodes.some(n => n.key === key)
async function input(key, data, seq) { await receive({ action: 'input', target: view.route, key, data, seq, visit }) }
try {
  await Promise.race([once(server.stdout, 'data'), once(server, 'exit').then(() => { throw Error('Servidor local no disponible') })])
  await receive({ action: 'init', origin, process: randomUUID().replaceAll('-', ''), foreground: true,
    forms: ['auth', 'edit', 'privacy', 'account', 'backup', 'moderation', 'near', 'playlist', 'collection', 'share'] })
  await show(true)
  assert.equal(view.route, 'friends')
  assert.equal(requests, 0)
  await command('auth')
  await until(() => shown('auth', 'switch'), 'Falta el acceso')
  await input('switch')
  await until(() => shown('auth', 'terms'), 'Falta el registro')
  const handle = 'test_' + randomUUID().slice(0, 8)
  const fields = { email: handle + '@example.test', password: 'Solo-para-pruebas', handle, name: handle }
  for (const [key, value] of Object.entries(fields)) await input(key, value, 1)
  await input('visibility', 'public')
  await input('terms', true)
  await input('submit')
  await until(() => account?.signed && view.route === 'mine', 'No se creó la cuenta')
  const { login } = stored.get('active-session')
  await command('near')
  const key = 'pending:' + origin + '/' + login.owner
  await until(() => stored.get(key)?.issued?.id, 'Falta la invitación guardada')
  await command('account')
  await until(() => form?.route === 'account' && JSON.stringify(form.nodes).includes('Windows'), 'El dispositivo no se identifica como Windows')
  await command('mine')
  assert.equal(view.profile.id, login.owner)
  assert.equal(identity.owner, login.owner)
  assert.ok(identity.theme['--of-top'])
  assert.deepEqual(identity.theme, view.profile.theme)
  assert.equal(JSON.stringify(view).includes(login.session), false)
  await command('friends')
  assert.equal(view.base, 'mine')
  assert.equal(view.profile.id, login.owner)
  await command('search')
  await command('back')
  assert.equal(view.route, 'friends')
  await command('forward')
  assert.equal(view.route, 'search')
  await command('dismissDrawer')
  assert.equal(view.route, 'mine')
  await command('edit')
  await command('friends')
  assert.equal(view.base, 'edit')
  await command('dismissDrawer')
  assert.equal(view.route, 'edit')
  await command('back')
  await command('friends')
  await command('private')
  assert.equal(account.private, true)
  for (let i = 0; i < 50 && !live; i++) await wait(100)
  assert.equal(live, 1)
  await wait(300)
  const before = requests
  for (let i = 0; i < 10; i++) {
    await show(false)
    await show(true)
    assert.equal(view.form, false)
    assert.ok(view.minutes > 0)
    await command('search')
    await command('back')
    await command('mine')
    assert.equal(view.route, 'mine')
    await command('back')
    assert.equal(view.route, 'friends')
    await wait(50)
  }
  await wait(350)
  const extra = requests - before
  assert.equal(extra, 0)
  assert.equal(peak, 1)
  assert.equal(sockets, 1)
  const other = 'peer_' + randomUUID().slice(0, 8)
  const res = await fetch(origin + '/v1/login', { method: 'POST', headers: { 'content-type': 'text/plain' },
    body: JSON.stringify({ data: { handle: other, email: other + '@example.test', password: 'Solo-para-pruebas',
      register: true, terms: true, visibility: 'public', boot: randomUUID().replaceAll('-', '') } }) })
  assert.ok(res.ok)
  const peer = await res.json()
  await command('search')
  await command('query', '@' + other)
  assert.equal(view.rows[0].id, peer.owner)
  await command('profile', peer.owner)
  assert.equal(view.profile.id, peer.owner)
  await command('follow', peer.owner)
  assert.equal(view.profile.rel.follower, true)
  await command('back')
  assert.equal(view.route, 'search')
  assert.equal(view.rows[0].id, peer.owner)
  await command('forward')
  assert.equal(view.profile.id, peer.owner)
  await command('friends')
  assert.equal(view.base, 'profile')
  await command('dismissDrawer')
  assert.equal(view.profile.id, peer.owner)
  await command('back')
  await command('back')
  await command('following')
  assert.equal(view.rows[0].id, peer.owner)
  await show(false)
  await show(true)
  // Signing out while something else is running waits for it instead of being lost.
  const running = command('following')
  await receive({ action: 'signout', owner: login.owner })
  await running
  assert.equal(account.signed, false)
  assert.equal(identity.theme, undefined)
  assert.ok(!stored.has('active-session'))
  console.log({ visits: 10, extraHttp: extra, sockets, peak, signedOut: true })
} finally {
  server.kill()
  if (server.exitCode === null && server.signalCode === null) await once(server, 'exit')
  // The controller normally lives for the entire backend process.
  process.exitCode ??= 0
  setTimeout(() => process.exit(process.exitCode), 100).unref()
}
