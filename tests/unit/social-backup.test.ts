import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { Backup } from '../../social/client/backup'
import { SocialController } from '../../social/client/controller'
import { cancelInvite, offlineHandle, pendingFor, rememberInvite, updateInvites } from '../../social/client/near'
import type { Host } from '../../social/client/host'
import { Transport, type Login } from '../../social/client/transport'
import { serveSocial } from '../../social/service/api'
import { openLocal, localIdentity } from '../../social/service/local'
import { catalog, emptyCatalog, playlistTracks, type Catalog } from '../../social/shared/catalog'
import type { Publication, SelfProfile } from '../../social/shared/policy'
import { BACKUP } from '../../social/shared/policy'
import { randomId, recoveryCode } from '../../social/shared/vault'
import fixture from '../fixtures/social-contract.json'

const device = vi.hoisted(() => new Map<string, unknown>())
vi.mock('../../social/client/storage', () => ({
  async readSecure(k: string) { return structuredClone(device.get(k)) },
  async writeSecure(k: string, value: unknown) { device.set(k, structuredClone(value)) },
  async erase(k: string) { device.delete(k) },
}))
const origin = 'http://127.0.0.1:4188'
const initial = catalog(fixture.library)
const source = initial.playlists[0]!.id
let db: ReturnType<typeof openLocal>
let local: Catalog, client: Transport, backup: Backup, me: SelfProfile, online: boolean
let actions: string[], legacy: boolean
const host = { export: async () => structuredClone(local) } as Host
function rename(c: Catalog, name: string) { return { ...c, playlists: c.playlists.map(p => ({ ...p, name })) } }
async function signIn(name: string) {
  const login = await client.send<Login>('login', { handle: name, visibility: 'public', email: name + '@example.test',
    password: 'testing123', register: true, terms: true, boot: randomId() })
  client.auth = login
  me = await client.send<SelfProfile>('me')
  backup = new Backup(client, host)
  await backup.run(me)
}
beforeEach(async () => {
  device.clear()
  db = openLocal()
  online = true
  local = structuredClone(initial)
  client = new Transport(origin)
  actions = []
  legacy = false
  vi.stubGlobal('fetch', async (input: string, options: RequestInit) => {
    if (!online) throw new Error('test offline')
    actions.push(input.slice(origin.length + 4))
    // An earlier service accepted JSON only and did not know these actions.
    if (legacy && !String(new Headers(options.headers).get('content-type')).startsWith('application/json'))
      return Response.json({ error: 'invalid', message: 'El contenido no es válido.' }, { status: 400 })
    if (legacy && input.endsWith('/config')) return Response.json({ version: 1, local: true })
    if (legacy && input.endsWith('/library/save')) return Response.json({ error: 'missing' }, { status: 404 })
    return serveSocial(new Request(input, options), db.storage, { origin, local: localIdentity })
  })
  await signIn('aurora')
})
afterEach(() => { db.db.close(); vi.unstubAllGlobals() })

async function publish() {
  const p = local.playlists[0]!
  const item = await client.send<Publication>('playlist/publish', { source, name: p.name, songs: playlistTracks(local, p),
    rule: { audience: 'everyone', listed: true, follow: true, selected: [], copy: 'readers' } })
  me = await client.send<SelfProfile>('me')
  return item
}
const guest = new Transport(origin)
const current = (id: string) => guest.send<Publication>('playlist', { id })

function favorites(from: number, count: number): Catalog {
  const songs = Array.from({ length: count }, (_, i) => ({
    ...initial.songs[0]!, videoId: 'ref' + String(i + from).padStart(8, '0'), title: 'Tema ' + (i + from),
  }))
  return { ...emptyCatalog(), songs, favorites: songs.map(s => 'youtube:' + s.videoId) }
}

test.each(['automatic', 'advanced'] as const)('a new device merges 80 + 30 favorites with 10 overlaps exactly once (%s)', async mode => {
  const code = mode === 'advanced' ? recoveryCode() : undefined
  local = favorites(0, 80)
  await backup.run(me, { mode, code })
  expect(backup.cloud.favorites).toHaveLength(80)
  const old = structuredClone(device)
  const original = structuredClone(local)
  device.clear()
  local = favorites(70, 30)
  const next = new Backup(client, host)
  const previousRev = me.libraryRev
  if (mode === 'advanced') {
    await expect(next.run(me)).rejects.toThrow(/código de recuperación/)
    await expect(next.run(me, { code: recoveryCode() })).rejects.toThrow(/No se pudo abrir/)
    expect((await client.send<SelfProfile>('me')).libraryRev).toBe(previousRev)
    expect(JSON.stringify(await client.send('library/read'))).not.toContain('Tema 0')
  }
  await next.run(me, { code })
  await next.run(me, { force: true })
  expect(next.cloud).toEqual(favorites(0, 100))
  expect(me.libraryRev).toBe(previousRev + 1)
  expect(local).toEqual(favorites(70, 30))
  device.clear()
  for (const [key, value] of old) device.set(key, value)
  local = original
  const restored = new Backup(client, host)
  await restored.run(me)
  expect(restored.cloud).toEqual(next.cloud)
  expect((await client.send<SelfProfile>('me')).lists).toEqual([])
  expect(me.libraryRev).toBe(previousRev + 1)
})

test('a mixed 50-track playlist keeps all files on its original device, including downloaded catalog audio', async () => {
  const refs = favorites(0, 40)
  const tracks = refs.favorites.slice()
  for (let i = 0; i < 10; i++) tracks.splice(3 * i, 0, 'local-file-' + i)
  const raw = { ...refs, favorites: [], playlists: [{ id: source, name: 'De viaje', trackIds: tracks }],
    songs: refs.songs.map(s => ({ ...s, localAudio: { path: 'PRIVATE/download' } })),
    localTracks: tracks.filter(key => key.startsWith('local-')).map(id => ({ id, path: 'PRIVATE/' + id })) }
  local = raw
  await backup.run(me)
  const cloud = structuredClone(backup.cloud)
  expect(local.playlists[0]?.trackIds).toHaveLength(50)
  expect(cloud.playlists[0]?.trackIds).toEqual(refs.favorites)
  expect(cloud.songs).toEqual(refs.songs)
  expect(JSON.stringify(await client.send('library/read'))).not.toMatch(/PRIVATE|local-file|localAudio/)
  expect((await client.send<SelfProfile>('me')).lists).toEqual([])
  device.clear()
  local = emptyCatalog()
  const other = new Backup(client, host)
  await other.run(me)
  expect(other.cloud).toEqual(cloud)
  expect(raw.playlists[0]?.trackIds).toHaveLength(50)
})

test('an HTTPS service cannot select the loopback password adapter on first run or on relaunch', async () => {
  const remote = new Transport('https://example.test')
  await expect(remote.configuration()).rejects.toThrow('incompatible')
  await expect(remote.email({ local: true, version: 1, google: false }, 'nobody@example.test', 'password', 'login'))
    .rejects.toThrow('solo funcionan en este equipo')
  expect(await client.configuration()).toMatchObject({ version: 1, local: true })
})

test('a local key failure revokes the new session and prevents an accidental background sign-in', async () => {
  const c = new SocialController({ ...host, platform: 'iPhone', status() {} })
  c.transport.origin = origin
  const previous = await client.send('devices')
  const brokenKey = vi.spyOn(device, 'set').mockImplementationOnce(() => { throw new Error('Key unavailable') })
  try {
    await expect(c.signIn({ email: 'aurora@example.test', password: 'testing123' })).rejects.toThrow('Key unavailable')
    expect(c.transport.auth).toBeUndefined()
    await c.pulse(true)
    expect(c.state.me).toBeUndefined()
    expect(await client.send('devices')).toEqual(previous)
  } finally { brokenKey.mockRestore(); c.destroy() }
})

test('idle clients send no requests, explicit refresh combines state and falls back to paging', async () => {
  const other = new Transport(origin)
  other.auth = await other.send<Login>('login', { handle: 'elena', visibility: 'public', email: 'elena@example.test',
    password: 'testing123', register: true, terms: true, boot: randomId() })
  const all = { audience: 'friends', selected: [] }
  const { version } = await client.send<SelfProfile>('me')
  await client.send('profile/update', { version, home: true, privacy: { now: all, last: all, online: all } })
  await client.send('relationship', { change: 'follow', id: other.auth.owner })
  await other.send('relationship', { change: 'follow', id: me.id })
  const c = new SocialController({ ...host, platform: 'Windows', status() {} })
  c.transport.origin = origin
  try {
    await c.signIn({ email: 'aurora@example.test', password: 'testing123' })
    vi.useFakeTimers()
    await c.pulse(true)
    const send = vi.spyOn(c.transport, 'send')
    await vi.advanceTimersByTimeAsync(360_000)
    await c.pulse()
    expect(send).not.toHaveBeenCalled()
    await c.pulse(true)
    expect(send.mock.calls.map(call => call[0])).toEqual(['status'])
    expect(send.mock.calls[0]?.[1]).toMatchObject({ withFriends: true })
    send.mockClear()
    send.mockResolvedValueOnce(await client.send('status'))
    await vi.advanceTimersByTimeAsync(30_000)
    await c.pulse(true)
    expect(send.mock.calls.map(call => call[0])).toEqual(['status', 'people'])
    expect(c.state.friends.map(friend => friend.id)).toEqual([other.auth.owner])
    await other.send('relationship', { change: 'block', id: me.id })
    await vi.advanceTimersByTimeAsync(30_000)
    await c.pulse(true)
    expect(c.state.friends).toEqual([])
  } finally { c.destroy(); vi.useRealTimers() }
})

test('refreshing the account between playback and the next poll respects a private session on a second device', async () => {
  const all = { audience: 'everyone', selected: [] }
  const { version, epoch } = await client.send<SelfProfile>('me')
  await client.send('profile/update', { version, privacy: { now: all, last: all, online: all } })
  const c = new SocialController({ ...host, platform: 'Windows', status() {} })
  c.transport.origin = origin
  try {
    await c.signIn({ email: 'aurora@example.test', password: 'testing123' })
    vi.useFakeTimers()
    await client.send('private', { enabled: true, epoch })
    c.updatePlayback({ playing: true, manual: true, song: initial.songs[0] })
    await client.send('private', { enabled: false, epoch: epoch + 1 })
    // The account page can fetch a newer epoch before the periodic status sees it.
    await c.refresh()
    await vi.advanceTimersByTimeAsync(360)
    await vi.advanceTimersByTimeAsync(90_000)
    await c.pulse()
    const profile = await guest.send<SelfProfile>('profile', { id: me.id })
    expect(profile.now).toBeUndefined()
    expect(profile.last).toBeUndefined()
  } finally { c.destroy(); vi.useRealTimers() }
})

test('discarding a saved encounter offline retracts uploaded consent on the next connection', async () => {
  const c = new SocialController({ ...host, platform: 'Android', status() {} })
  c.transport.origin = origin
  c.transport.auth = client.auth
  c.state.me = me
  const first = await offlineHandle(), second = await offlineHandle(), created = Date.now()
  const request = { id: second.id, own: first.secret, type: 'proximity' as const, created }
  try {
    await rememberInvite(c, request)
    await updateInvites(c)
    online = false
    expect((await cancelInvite(c, request))[0]?.cancelling).toBe(true)
    online = true
    c.state.online = true
    await updateInvites(c)
    expect(await pendingFor(c)).toEqual([])
    await expect(client.send('invite/mutual', { id: second.id, secret: first.secret, created })).rejects.toMatchObject({ status: 404 })
  } finally { c.destroy() }
})

test('leaving a private session does not resurrect a track on resume or after 90 seconds', async () => {
  const all = { audience: 'everyone', selected: [] }
  const { version } = await client.send<SelfProfile>('me')
  await client.send('profile/update', { version, privacy: { now: all, last: all, online: all } })
  const c = new SocialController({ ...host, platform: 'Android', status() {} })
  c.transport.origin = origin
  try {
    await c.signIn({ email: 'aurora@example.test', password: 'testing123' })
    vi.useFakeTimers()
    const sent = vi.spyOn(c.transport, 'send')
    async function settleActivity() {
      // Fake timers run the debounce but do not wait for Web Crypto or SQLite.
      await vi.advanceTimersByTimeAsync(360)
      expect(sent.mock.lastCall?.[0]).toBe('activity')
      await sent.mock.results.at(-1)!.value
      sent.mockClear()
      await vi.advanceTimersByTimeAsync(90_000)
      await c.pulse()
      expect(sent).not.toHaveBeenCalled()
    }
    await c.privateSession(true)
    c.updatePlayback({ playing: true, manual: true, song: initial.songs[0] })
    await c.privateSession(false)
    c.updatePlayback({ playing: false, song: initial.songs[0], manual: true })
    c.updatePlayback({ playing: true, song: initial.songs[0], manual: true })
    await settleActivity()
    const profile = () => guest.send<SelfProfile>('profile', { id: me.id })
    expect((await profile()).now).toBeUndefined()
    expect((await profile()).last).toBeUndefined()
    c.updatePlayback({ playing: true, song: initial.songs[1], manual: true })
    await settleActivity()
    expect((await profile()).now).toMatchObject({ videoId: initial.songs[1]!.videoId })
  } finally { c.destroy(); vi.useRealTimers() }
})

test('an intentional edit propagates; a restore, a later private edit and a silent import never publish', async () => {
  const p = await publish()
  expect(me.lists?.[0]?.source).toBe(source)
  expect((await current(p.id)).source).toBeUndefined()
  expect((await current(p.id)).fingerprint).toBeUndefined()
  local = rename(initial, 'Noche')
  await backup.run(me, { edited: [source] })
  expect(await current(p.id)).toMatchObject({ name: 'Noche', version: 2 })
  local = rename(initial, 'Restauración')
  await backup.run(me)
  local = rename(initial, 'Tras importar')
  await backup.run(me, { edited: [source] })
  expect(await current(p.id)).toMatchObject({ name: 'Noche', version: 2 })
  expect(backup.cloud.playlists[0]?.name).toBe('Tras importar')
})
test('an explicit offline edit can be resumed, while a later withdrawal is definitive', async () => {
  const p = await publish()
  online = false
  local = rename(local, 'Antes de conectar')
  await expect(backup.run(me, { edited: [source] })).rejects.toMatchObject({ code: 'offline' })
  backup = new Backup(client, host)
  online = true
  await backup.run(me)
  expect(await current(p.id)).toMatchObject({ name: 'Antes de conectar', version: 2 })
  online = false
  local = rename(local, 'No publicar')
  await expect(backup.run(me, { edited: [source] })).rejects.toMatchObject({ code: 'offline' })
  online = true
  await client.send('playlist/withdraw', { id: p.id, version: 2 })
  me = await client.send<SelfProfile>('me')
  await backup.run(me)
  await expect(current(p.id)).rejects.toMatchObject({ status: 404 })
  expect(me.lists).toEqual([])
})
test('a new device sees private and public copies without withdrawing a missing local source', async () => {
  const p = await publish()
  local = emptyCatalog()
  device.clear()
  backup = new Backup(client, host)
  await backup.run(me)
  expect(backup.cloud).toEqual(initial)
  const previous = backup.cloud.playlists[0]!
  await backup.run(me, { source: previous, edit: c => rename(c, 'Desde otro equipo') })
  expect(await current(p.id)).toMatchObject({ name: 'Desde otro equipo', version: 2 })
  await expect(backup.run(me, { source: previous, edit: c => rename(c, 'Obsoleto') })).rejects.toThrow(/otro equipo/)
})
test('conflicts require an explicit decision bound to the current revision and keep ordinary copies private', async () => {
  const p = await publish()
  const deviceOne = structuredClone(device)
  device.clear()
  local = emptyCatalog()
  const other = new Backup(client, host)
  await other.run(me)
  await other.run(me, { source: initial.playlists[0]!, edit: c => rename(c, 'Desde el móvil') })
  device.clear()
  for (const [key, value] of deviceOne) device.set(key, value)
  local = rename(initial, 'Desde el escritorio')
  await expect(backup.run(me, { edited: [source] })).rejects.toThrow(/dos equipos/)
  const conflict = backup.conflicts[0]!
  expect(conflict.remote?.name).toBe('Desde el móvil')
  await expect(backup.run(me, { resolve: { obsolete: 'local' } })).rejects.toThrow(/dos equipos/)
  await backup.run(me, { resolve: { [conflict.key]: 'both' } })
  expect(backup.cloud.playlists.map(p => p.name)).toEqual(['Desde el móvil','Desde el escritorio · Este equipo'])
  expect(new Set(backup.cloud.playlists.map(p => p.id)).size).toBe(2)
  expect(await current(p.id)).toMatchObject({ name: 'Desde el móvil', version: 2 })
})
test('a second account on the same installation cannot inherit the first account’s catalog', async () => {
  const p = await publish()
  await client.send('logout')
  client.auth = undefined
  await signIn('otra')
  expect(backup.cloud.playlists).toEqual([])
  expect(backup.cloud.favorites).toEqual([])
  expect(await current(p.id)).toMatchObject({ name: initial.playlists[0]!.name })
  await backup.run(me, { combine: true })
  expect(backup.cloud).toEqual(initial)
  expect(me.lists).toEqual([])
})
test('cached library data is bound to both its service and owner', async () => {
  expect(await backup.saved(me.id)).toEqual(initial)
  expect(await backup.saved(randomId())).toBeUndefined()
  const other = new Backup(new Transport('https://another.example.test'), host)
  expect(await other.saved(me.id)).toBeUndefined()
})

test.each(['automatic', 'advanced'] as const)('a confirmed copy is the base of the next edit and nothing is downloaded while it matches (%s)', async mode => {
  const code = mode === 'advanced' ? recoveryCode() : undefined
  await backup.run(me, { mode, code })
  actions = []
  const next = new Backup(client, host)
  await next.run(me)
  expect(actions).toEqual([])
  expect(next.cloud).toEqual(catalog(local))
  local = rename(local, 'Guardada')
  const { version, libraryRev } = me
  await next.run(me)
  expect(actions).toEqual(['library/save'])
  const remote = await client.send<SelfProfile>('me')
  expect([me.libraryRev, me.version]).toEqual([remote.libraryRev, remote.version])
  expect([me.libraryRev, me.version]).toEqual([libraryRev + 1, version + 1])
  expect(next.stale).toBe(false)
  // Another device saves first. This one reads that copy once and keeps both changes.
  const original = structuredClone(device), base = structuredClone(local)
  local = { ...base, favorites: [] }
  await new Backup(client, host).run({ ...me })
  device.clear()
  for (const [key, value] of original) device.set(key, value)
  local = rename(base, 'Desde el segundo equipo')
  actions = []
  await next.run(me)
  expect(actions).toEqual(['library/save', 'library/read', 'library/save'])
  expect(next.cloud.favorites).toEqual([])
  expect(next.cloud.playlists[0]!.name).toBe('Desde el segundo equipo')
  expect(me.libraryRev).toBe(libraryRev + 3)
})
test('a client returns to the previous format when the service is rolled back, without losing its session', async () => {
  legacy = true
  actions = []
  expect((await client.send<SelfProfile>('me')).id).toBe(me.id)
  expect(client.inline).toBe(false)
  expect(actions).toEqual(['me', 'config', 'me'])
  local = rename(local, 'Con el servicio anterior')
  actions = []
  await backup.run(me)
  expect(actions).toEqual(['library/prepare', 'library/read', 'library/commit'])
  expect(backup.stale).toBe(true)
  expect(client.auth).toBeDefined()
})
async function controller(run: (c: SocialController) => Promise<void>) {
  const c = new SocialController({ ...host, platform: 'Windows', status() {} })
  c.transport.origin = origin
  try {
    actions = []
    await c.signIn({ email: 'aurora@example.test', password: 'testing123' })
    await run(c)
  } finally { c.destroy(); vi.useRealTimers() }
}
test('one request launches the account and private edits share one backup', async () => {
  await controller(async c => {
    expect(actions).toEqual(['login', 'start', 'invite/create'])
    expect(c.state.config?.inline).toBe(1)
    vi.useFakeTimers()
    const saved = vi.spyOn(c.backup, 'run')
    for (let i = 0; i < 3; i++) {
      local = rename(local, 'Cambio ' + i)
      c.libraryChanged()
      await vi.advanceTimersByTimeAsync(BACKUP.idleMs - 1000)
    }
    // Each change restarts the wait, up to a fixed limit checked below.
    expect(saved).not.toHaveBeenCalled()
    await vi.advanceTimersByTimeAsync(1000)
    expect(saved).toHaveBeenCalledTimes(1)
    await saved.mock.results[0]!.value
    for (let i = 0; i < 10; i++) { c.libraryChanged(); await vi.advanceTimersByTimeAsync(BACKUP.maxMs / 10) }
    expect(saved).toHaveBeenCalledTimes(2)
    // Leaving the app or looking at this view does not wait.
    c.libraryChanged()
    c.visibility(false)
    await vi.advanceTimersByTimeAsync(0)
    expect(saved).toHaveBeenCalledTimes(3)
    c.visibility(true)
    c.state.active = true
    c.libraryChanged()
    await vi.advanceTimersByTimeAsync(BACKUP.soonMs)
    expect(saved).toHaveBeenCalledTimes(4)
    c.state.active = false
  })
})
test('a cached image needs a fresh authorization and a change returns the account without more reads', async () => {
  const other = new Transport(origin)
  other.auth = await other.send<Login>('login', { handle: 'elena', visibility: 'public', email: 'elena@example.test',
    password: 'testing123', register: true, terms: true, boot: randomId() })
  await controller(async c => {
    const id = other.auth!.owner, image = randomId()
    const stored = JSON.parse(db.db.prepare('SELECT data FROM social_docs WHERE id=?').get('user:' + id)!.data as string)
    db.db.prepare('UPDATE social_docs SET data=? WHERE id=?').run(JSON.stringify({ ...stored, avatar: { id: image, frames: 1 } }), 'user:' + id)
    expect(await c.mayShow(id, 'avatar', image)).toBe(false)
    await c.profile(id)
    expect(await c.mayShow(id, 'avatar', image)).toBe(true)
    expect(await c.mayShow(id, 'avatar', randomId())).toBe(false)
    expect(await c.mayShow(id, 'banner', image)).toBe(false)
    vi.useFakeTimers()
    vi.advanceTimersByTime(60_001)
    expect(await c.mayShow(id, 'avatar', image)).toBe(false)
    vi.useRealTimers()
    actions = []
    const { person } = await c.mutate('relationship', { change: 'follow', id }, randomId())
    expect(actions).toEqual(['relationship'])
    expect(person?.rel.follower).toBe(true)
    expect(c.state.me?.following).toEqual([id])
    expect(await c.mayShow(id, 'avatar', image)).toBe(true)
    await other.send('relationship', { change: 'block', id: me.id })
    await expect(c.profile(id)).rejects.toMatchObject({ status: 404 })
    expect(await c.mayShow(id, 'avatar', image)).toBe(false)
  })
})

test('a new account with advanced protection uploads nothing until its recovery code is saved', async () => {
  device.clear()
  client.auth = await client.send<Login>('login', { handle: 'protegida', visibility: 'public', email: 'protegida@example.test',
    password: 'testing123', register: true, terms: true, mode: 'advanced', boot: randomId() })
  me = await client.send<SelfProfile>('me')
  expect(me).toMatchObject({ mode: 'advanced', libraryRev: 0 })
  const next = new Backup(client, host)
  await expect(next.run(me)).rejects.toThrow(/código de recuperación/)
  expect(next.locked).toBe(true)
  expect((await client.send<SelfProfile>('me')).libraryRev).toBe(0)
  await next.run(me, { code: recoveryCode(), force: true })
  expect(next.locked).toBe(false)
  expect((await client.send<SelfProfile>('me')).libraryRev).toBe(1)
})
