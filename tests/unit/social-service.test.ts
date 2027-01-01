import { afterEach, beforeEach, describe, expect, test } from 'vitest'
import sharp from 'sharp'
import { serveSocial } from '../../social/service/api'
import { openLocal, localIdentity } from '../../social/service/local'
import { digest, token, type Settings } from '../../social/service/model'
import { RECOUNT, quota, Transaction } from '../../social/service/storage'
import { catalog, mergeCatalog, playlistTracks, reconcile } from '../../social/shared/catalog'
import { ACTIVITY_BUDGET, audiences, emptyGraph, ENCOUNTER_MS, liveProfile, mediaMode, permits, SIX_HOURS, DAY, PRESENCE_MS } from '../../social/shared/policy'
import { recoveryCode, seal, unlock } from '../../social/shared/vault'
import { inspectJpeg } from '../../social/shared/jpeg'
import { parseReference, shareText } from '../../social/shared/links'
import fixture from '../fixtures/social-contract.json'

const origin = 'http://127.0.0.1:4188'
const boot = token()
const sample = catalog(fixture.library)
const list = sample.playlists[0]!
const songs = playlistTracks(sample, list)
const rule = { audience: 'everyone', selected: [], listed: true, copy: 'readers', follow: true }
const privacy = { online: rule, now: rule, last: rule }
const pass = 'openfy-test-password'
type Visitor = { session: string, owner: string, device: string }
let store: ReturnType<typeof openLocal>
let options: Settings
beforeEach(async () => {
  store = openLocal()
  options = { local: localIdentity, origin, operator: 'test:' + await digest('mod@example.test'), now: 1_800_000_000_000 }
})
afterEach(() => store.db.close())
async function call(action: string, who?: Visitor, data: object = {}, status = 200, operation?: string) {
  const req = new Request(origin + '/v1/' + action, { method: 'POST', body: JSON.stringify(data),
    headers: { 'content-type': 'application/json', ...(who && { Authorization: 'Bearer ' + who.session }),
      ...(operation && { 'x-openfy-operation': operation }) } })
  const response = await serveSocial(req, store.storage, options)
  const row = await response.json()
  expect(response.status, action + ': ' + JSON.stringify(row).slice(0, 140)).toBe(status)
  expect(response.headers.get('Cache-Control')).toContain('no-store')
  return row
}
async function login(handle: string, visibility = 'public', register = true): Promise<Visitor> {
  return call('login', undefined, { handle, visibility, email: handle + '@example.test', password: pass, register, terms: true, boot })
}
async function update(a: Visitor, body: object) {
  const me = await call('me', a)
  return call('profile/update', a, { version: me.version, ...body })
}
const change = (a: Visitor, b: Visitor, action: string) => call('relationship', a, { change: action, id: b.owner })
const publish = (who: Visitor) => call('playlist/publish', who, { name: list.name, source: list.id, songs, rule })
test('a profile song requires approval, stays out of search and is removed explicitly', async () => {
  const a = await login('musica', 'private'), b = await login('visita')
  const song = fixture.profileSong
  expect(song.autoplay).toBe(false)
  const track = songs.find(t => t.videoId === song.videoId)!
  const me = await update(a, { anthem: { ...track, start: song.start, artwork: song.cover + '?secret=1', path: 'PERSONAL' } })
  expect(me.anthem).toMatchObject({ videoId: song.videoId, artwork: song.cover, start: song.start })
  expect((await update(a, { anthem: { ...track, artwork: song.cover } })).anthem.start).toBe(song.start)
  for (const start of [-1, 0.5, 165, '0']) {
    await call('profile/update', a, { version: (await call('me', a)).version, anthem: { ...track, start } }, 400)
  }
  expect(JSON.stringify(me.anthem)).not.toContain('PERSONAL')
  const visit = () => call('profile', b, { id: a.owner })
  expect((await visit()).anthem).toBeUndefined()
  await change(b, a, 'follow')
  await change(a, b, 'accept')
  expect((await visit()).anthem).toEqual(me.anthem)
  expect((await call('people', b, { query: '@musica' }))[0].anthem).toBeUndefined()
  const p = await publish(a)
  expect((await visit()).lists[0].firstVideo).toBe(songs[0]!.videoId)
  expect((await call('playlist', b, { id: p.id, ifVersion: p.version })).unchanged).toBe(true)
  await call('profile/update', a, { version: (await call('me', a)).version, anthem: { ...songs[0], source: 'local' } }, 400)
  await update(a, { anthem: null })
  expect((await visit()).anthem).toBeUndefined()
})
test('references never activate another host, authenticate a session or leak the target to a link preview', async () => {
  const publicService = 'https://social.example.test'
  for (const link of fixture.links) {
    const target = parseReference(link)!
    expect(target).toBeDefined()
    const text = shareText(publicService, target.kind, target.id)
    expect(parseReference(text, publicService)).toEqual(target)
    expect(parseReference(text, 'https://another.example.test')).toBeUndefined()
    const response = await serveSocial(new Request(text), store.storage, options)
    expect(response.status).toBe(200)
    expect(response.headers.get('Content-Security-Policy')).toContain("frame-ancestors 'none'")
    expect(response.headers.get('Referrer-Policy')).toEqual('no-referrer')
    const body = await response.text()
    expect(body).not.toContain(target.id)
    expect(body).not.toContain('https://')
    expect(shareText(origin, target.kind, target.id)).not.toContain('127.0.0.1')
  }
  for (const link of fixture.invalidLinks) expect(parseReference(link)).toBeUndefined()
})
test('all audiences, dual clocks and catalog boundaries match the shared fixture', () => {
  const { privacy: p } = fixture
  const owner = { ...emptyGraph(), id: 'self', followers: ['friend','follower'], following: ['friend'], blocked: ['blocked'], suspended: false, visibility: 'public' as const }
  for (const audience of audiences) expect(p.viewers.map(person => permits(owner, person === 'guest' ? undefined : person, { audience, selected: ['selected'] }))).toEqual(p[audience])
  expect(p.viewers.map(person => permits({ ...owner, visibility: 'private' }, person === 'guest' ? undefined : person, { audience: 'everyone', selected: [] }))).toEqual(p.privateEveryone)
  expect({ privateMs: SIX_HOURS, lastMs: DAY, presenceMs: PRESENCE_MS, encounterMs: ENCOUNTER_MS }).toEqual(fixture.timers)
  expect(list.trackIds).toEqual(fixture.expectedTrackIds)
  expect(sample.playlists).toHaveLength(1)
  expect(JSON.stringify(sample)).not.toMatch(/PERSONAL|00000000-0000|localAudio/)
  expect(mergeCatalog(sample, sample)).toEqual(sample)
  expect(reconcile(catalog({}), sample, sample).value.playlists).toEqual([])
  expect(reconcile(sample, sample, catalog({})).value.playlists).toEqual([])
  expect([1e6, 600000, 200000, 100000, 0].map(limit => mediaMode({ used: 0, reserved: 0, viewsLeft: 1, pending: 0, limit }))).toEqual(fixture.availability)
})
test('two racing SQLite batches cannot both publish after a block', async () => {
  const a = new Transaction(store.storage, 1), b = new Transaction(store.storage, 1)
  await a.load(['same'])
  await b.load(['same'])
  a.put('same', 'first')
  b.put('same', 'second')
  b.put('unrelated', 'leak')
  await a.commit()
  await expect(b.commit()).rejects.toMatchObject({ status: 409 })
  expect(await new Transaction(store.storage, 2).get('unrelated')).toBeUndefined()
})
test('conditional reads still verify the viewer, copy grant and current revision before returning a cache hit', async () => {
  const a = await login('editora'), b = await login('lector')
  const one = await publish(a)
  const watch = { id: one.id, ifVersion: one.version, withStatus: true }
  const hit = await call('playlist', b, watch)
  expect(hit).toMatchObject({ unchanged: true, canCopy: true, following: false, status: { version: (await call('me', b)).version } })
  expect(hit).not.toHaveProperty('songs')
  expect(hit).not.toHaveProperty('source')
  expect(await call('playlist', undefined, watch)).not.toHaveProperty('status')
  await call('playlist/subscribe', b, { id: one.id, enabled: true })
  expect((await call('playlist', b, watch)).following).toBe(true)
  const index = await call('subscriptions', b, { conditional: true })
  expect(index.items).toHaveLength(1)
  const check = await call('subscriptions', b, { conditional: true, tag: index.tag, withStatus: true })
  expect(check).not.toHaveProperty('items')
  expect(check.status.version).toBe((await call('me', b)).version)
  const refs = songs.map(t => t.videoId)
  const two = await call('playlist/publish', a, { ...one, rule: { ...rule, copy: 'none' }, songs: refs })
  const changed = await call('playlist', b, watch)
  expect(changed).toMatchObject({ unchanged: true, canCopy: false, version: two.version })
  expect((await call('subscriptions', b, { conditional: true, tag: index.tag })).items[0].canCopy).toBe(false)
  await call('playlist/copy', b, { ...watch, version: two.version }, 404)
  const extra = { ...songs[0]!, videoId: 'abcdefghijk', title: 'Nueva' }
  const order = [extra, ...songs.slice().reverse()]
  const three = await call('playlist/publish', a, { ...two, songs: [extra, ...refs.slice().reverse()], automatic: true })
  const delta = await call('playlist', b, watch)
  expect(delta).toMatchObject({ version: three.version, order: order.map(s => s.videoId), songs: [extra] })
  expect((await call('playlist', b, { id: one.id })).songs).toEqual(order)
  const four = await call('playlist/publish', a, { ...three, rule, songs: refs })
  await call('playlist/copy', b, { ...watch, version: three.version }, 409)
  expect((await call('playlist/copy', b, { ...watch, version: four.version, ifVersion: four.version })).unchanged).toBe(true)
  await change(a, b, 'block')
  await call('playlist', b, { ...watch, ifVersion: four.version }, 404)
  await call('playlist/copy', b, { ...watch, ifVersion: four.version, version: four.version }, 404)
  expect((await call('subscriptions', b))).toEqual([])
  expect((await call('subscriptions', b, { conditional: true, tag: index.tag })).items).toEqual([])
  await call('playlist/withdraw', a, { id: one.id, version: four.version })
  await call('playlist', undefined, watch, 404)
})
test('the common catalog deduplicates across owners without exposing variants, private references or local data', async () => {
  const a = await login('autora', 'private'), b = await login('lector')
  const count = (prefix: string) => store.db.prepare('SELECT count(*) AS n FROM social_docs WHERE id GLOB ?').get(prefix + '*')!.n
  const entryCount = () => store.db.prepare("SELECT count(*) AS n FROM social_docs d,json_each(d.data) t WHERE d.id GLOB 'part:directory:*' AND d.data <> 'true'").get()!.n
  const one = await publish(a)
  const refs = songs.map(s => s.videoId)
  const raw = () => JSON.parse(store.db.prepare('SELECT data FROM social_docs WHERE id=?').get('list:' + one.id)!.data as string)
  expect(raw().songs).toBeUndefined()
  expect(raw().tracks.map((s: string) => s.slice(0, 11))).toEqual(refs)
  expect(entryCount()).toBe(2)
  expect(count('part:catalog:')).toBe(1)
  await call('playlist', b, { id: one.id }, 404)
  await call('playlist/publish', b, { source: list.id, name: 'Prueba', rule, songs: refs }, 400)
  await call('playlist/publish', b, { source: list.id, name: 'Prueba', rule, songs: [raw().tracks[0]] }, 400)
  await call('playlist/publish', b, { source: list.id, name: 'Prueba', rule, songs: [fixture.library.songs[2]] }, 400)
  const pub = await publish(b)
  expect(entryCount()).toBe(2)
  expect(count('part:catalog:')).toBe(1)
  const variant = { ...songs[0]!, title: 'Título alternativo' }
  const edited = await call('playlist/publish', b, { ...pub, songs: [variant, refs[1]] })
  expect((await call('playlist', a, { id: one.id })).songs).toEqual(songs)
  expect((await call('playlist', undefined, { id: pub.id })).songs).toEqual([variant, songs[1]])
  expect((await call('playlist', a, { id: pub.id, ifVersion: pub.version })).songs).toEqual([variant])
  await call('delete', a, { confirm: 'autora', email: 'autora@example.test', password: pass })
  expect(entryCount()).toBe(1)
  expect((await call('playlist', undefined, { id: pub.id })).songs).toEqual([variant, songs[1]])
  const data = store.db.prepare("SELECT data FROM social_docs WHERE id GLOB 'part:catalog:*'").all()
  expect(JSON.stringify(data)).not.toContain('PERSONAL')
  expect(JSON.stringify(data)).not.toContain(songs[0]!.videoId)
  await call('playlist/withdraw', b, edited)
  expect(entryCount()).toBe(0)
  expect(count('part:catalog:')).toBe(0)
  expect(count('part:directory:')).toBe(0)
})
test('existing inline publications open without a migration and convert only on a confirmed edit', async () => {
  const a = await login('autora')
  const p = await publish(a)
  const { db } = store
  const key = 'list:' + p.id
  const raw = JSON.parse(db.prepare('SELECT data FROM social_docs WHERE id=?').get(key)!.data as string)
  delete raw.tracks
  delete raw.changed
  delete raw.contentVersion
  raw.songs = songs
  raw.version = 4
  db.prepare('UPDATE social_docs SET data=? WHERE id=?').run(JSON.stringify(raw), key)
  db.exec("DELETE FROM social_docs WHERE id GLOB 'part:catalog:*' OR id GLOB 'part:directory:*'")
  expect((await call('playlist', undefined, { id: p.id })).songs).toEqual(songs)
  expect((await call('me', a)).lists[0].count).toBe(2)
  expect((await call('playlist', undefined, { id: p.id, ifVersion: 4 })).unchanged).toBe(true)
  const before = db.prepare('SELECT data FROM social_docs WHERE id=?').get(key)
  options.storageBytes = 1
  await call('playlist/publish', a, { ...p, version: 4, songs: songs.map(t => t.videoId) }, 429)
  expect(db.prepare('SELECT data FROM social_docs WHERE id=?').get(key)).toEqual(before)
  expect(db.prepare("SELECT id FROM social_docs WHERE id GLOB 'part:directory:*'").get()).toBeUndefined()
  delete options.storageBytes
  await call('playlist/publish', a, { ...p, version: 4, songs: songs.map(t => t.videoId) })
  expect((await call('playlist', undefined, { id: p.id })).songs).toEqual(songs)
  expect((await call('playlist', undefined, { id: p.id, ifVersion: 2 })).songs).toEqual(songs)
  expect((await call('playlist', undefined, { id: p.id, ifVersion: 4 })).unchanged).toBe(true)
})
test('a publication between the catalog page and directory reads cannot lose a reference', async () => {
  const a = await login('ana'), b = await login('bia')
  const query = store.storage.query
  let interleaved = false
  store.storage.query = async function<T>(sql: string, ...args: (string|number|null)[]) {
    const rows = await query<T>(sql, ...args)
    if (!interleaved && args.some(key => String(key).startsWith('part:catalog:'))) {
      interleaved = true
      await publish(b)
    }
    return rows
  }
  const first = await publish(a)
  expect(interleaved).toBe(true)
  const count = () => store.db.prepare("SELECT json_extract(t.value,'$.uses') AS uses FROM social_docs d, json_each(d.data) t WHERE d.id GLOB 'part:catalog:*'").all().map(r => r.uses)
  expect(count()).toEqual([2, 2])
  await call('playlist/withdraw', a, first)
  expect(count()).toEqual([1, 1])
})
test('parallel publishers can reuse the same catalog without double counting operations or losing an edit', async () => {
  const authors = await Promise.all(['ada', 'bert', 'cora', 'dan', 'eli'].map(h => login(h)))
  const lists = await Promise.all(authors.map(a => publish(a)))
  const docs = () => store.db.prepare("SELECT data FROM social_docs WHERE id GLOB 'part:catalog:*'").all()
  expect(docs()).toHaveLength(1)
  const counts = () => Object.values(JSON.parse(docs()[0]!.data as string) as Record<string, { uses: number }>).map(x => x.uses)
  expect(counts()).toEqual([5, 5])
  const op = token()
  const edit = { ...lists[0], name: 'Cambios', songs: [songs[0]!.videoId] }
  const a = authors[0]!
  const changed = await call('playlist/publish', a, edit, 200, op)
  expect(await call('playlist/publish', a, edit, 200, op)).toEqual(changed)
  await call('playlist/publish', a, edit, 409)
  expect(counts().sort()).toEqual([4, 5])
  options.storageBytes = 1
  await Promise.all(authors.map((who, i) => call('playlist/withdraw', who, i ? lists[i] : changed)))
  expect(docs()).toHaveLength(0)
})
test('directory splits keep the correct order after overlapping publications, reordering and deletion', async () => {
  const a = await login('autora'), b = await login('invitado')
  const rows = Array.from({ length: 320 }, (_, i) => ({ ...songs[0]!, title: 'Tema ' + i, videoId: String(i).padStart(8, '0') + 'xyz' }))
  const first = await call('playlist/publish', a, { name: 'A', source: list.id, rule, songs: rows })
  const subset = rows.filter((_, i) => i % 3 === 0).reverse()
  const second = await call('playlist/publish', b, { name: 'B', source: list.id, rule, songs: subset })
  const count = () => store.db.prepare("SELECT count(*) AS n FROM social_docs d, json_each(d.data) t WHERE d.id GLOB 'part:catalog:*'").get()!.n
  expect(count()).toBe(rows.length)
  await call('playlist/withdraw', a, first)
  expect(count()).toBe(subset.length)
  expect((await call('playlist', a, { id: second.id })).songs).toEqual(subset)
  await call('delete', b, { confirm: 'invitado', email: 'invitado@example.test', password: pass })
  expect(count()).toBe(0)
  expect(store.db.prepare("SELECT id FROM social_docs WHERE id GLOB 'part:directory:*' AND data<>'true'").get()).toBeUndefined()
})
test('a playlist assembled from many different pages resolves only its own entries and releases the last references', async () => {
  const a = await login('artista'), b = await login('oyente')
  const rows = Array.from({ length: 130 }, (_, i) => ({ ...songs[0]!, title: 'Canción ' + i, videoId: 'song' + String(i).padStart(7, '0') }))
  // Simulate titles which entered the catalog on different dates.
  for (const [i, song] of rows.entries()) {
    if (i % 40 === 0) options.now! += 61_000
    const source = 'f00d0000-0000-4000-9000-' + String(i).padStart(12, '0')
    await call('playlist/publish', a, { name: 'Sesión ' + i, source, rule, songs: [song] })
  }
  const shared = await call('playlist/publish', b, { name: 'Todos', source: list.id, rule, songs: rows })
  expect((await call('playlist', undefined, { id: shared.id })).songs).toEqual(rows)
  await call('delete', a, { confirm: 'artista', email: 'artista@example.test', password: pass })
  expect((await call('playlist', undefined, { id: shared.id })).songs).toEqual(rows)
  await call('playlist/withdraw', b, shared)
  expect(store.db.prepare("SELECT id FROM social_docs WHERE id GLOB 'part:catalog:*'").get()).toBeUndefined()
  expect(store.db.prepare("SELECT id FROM social_docs WHERE id GLOB 'part:directory:*' AND data<>'true'").get()).toBeUndefined()
})
test('public guests, explicit copy policy, follow, updates, revocation, idempotent writes', async () => {
  const alice = await login('alice'), bob = await login('bob')
  const p = await publish(alice)
  expect((await call('playlist', undefined, { id: p.id })).songs).toEqual(songs)
  await call('playlist/copy', undefined, { id: p.id, version: 1 })
  await call('playlist/subscribe', bob, { id: p.id, enabled: true })
  await call('playlist/publish', alice, { ...p, name: 'Cambio', source: list.id, songs: songs.slice(0, 1), rule: { ...rule, copy: 'members' } })
  expect((await call('subscriptions', bob))[0]).toMatchObject({ version: 2, count: 1, name: 'Cambio' })
  await call('playlist/copy', undefined, { id: p.id, version: 2 }, 404)
  await call('playlist/copy', bob, { id: p.id, version: 2 })
  const operation = token()
  for (let n = 0; n < 2; n++) await call('relationship', alice, { id: bob.owner, change: 'block' }, 200, operation)
  await call('playlist', bob, { id: p.id }, 404)
  expect(await call('subscriptions', bob)).toEqual([])
  expect(await call('people', bob, { query: 'alice' })).toEqual([])
  await call('profile', alice, { id: bob.owner }, 404)
  await change(alice, bob, 'unblock')
  expect((await call('me', bob)).followers).toHaveLength(0)
  await call('playlist/withdraw', alice, { id: p.id, version: 2 })
  await call('playlist', undefined, { id: p.id }, 404)
  await call('playlist/publish', alice, { ...p, source: list.id, songs, automatic: true }, 409)
})
test.each(['public', 'private'])('direct links, profile listings and copying agree across all playlist policies on a %s account', async visibility => {
  const owner = await login('author', visibility)
  const stranger = await login('stranger'), friend = await login('friend')
  const follower = await login('follower'), chosen = await login('chosen'), denied = await login('denied')
  for (const who of [friend, follower]) {
    await change(who, owner, 'follow')
    if (visibility === 'private') await change(owner, who, 'accept')
  }
  await change(owner, friend, 'follow')
  await change(denied, owner, 'follow')
  await change(owner, denied, 'block')
  const viewers = [undefined, stranger, follower, friend, chosen, denied]
  let previous: { id: string, version: number } | undefined
  for (const audience of audiences) for (const copy of ['readers', 'members', 'none']) for (const listed of [true, false]) {
    const policy = { audience, copy, listed, follow: true, selected: [chosen.owner] }
    const p = await call('playlist/publish', owner, { ...previous, source: list.id, name: list.name, songs, rule: policy })
    previous = { id: p.id, version: p.version }
    for (const [index, reader] of viewers.entries()) {
      const allowed = fixture.privacy[audience][index] && (visibility === 'public' || fixture.privacy.privateEveryone[index])
      const copying = allowed && (copy === 'readers' || copy === 'members' && !!reader)
      const item = await call('playlist', reader, { id: p.id }, allowed ? 200 : 404)
      const profile = await call('profile', reader, { id: owner.owner }, reader === denied ? 404 : 200)
      expect(profile.lists?.length ?? 0).toBe(allowed && listed ? 1 : 0)
      if (allowed) {
        expect(item.canCopy).toBe(copying)
        expect(item.canFollow).toBe(!!reader)
        expect(item).not.toHaveProperty('rule')
        expect(item).not.toHaveProperty('source')
      } else expect(item).not.toHaveProperty('songs')
      const result = await call('playlist/copy', reader, previous, copying ? 200 : 404)
      if (copying) expect(result.songs).toEqual(songs)
      else expect(result).not.toHaveProperty('songs')
    }
  }
}, 30_000)

test('the sixteenth sign-in in the same IP minute is refused until the next window', async () => {
  options.now = Math.floor(options.now! / 60_000) * 60_000
  for (let i = 0; i < 15; i++) await call('login', undefined, { email: 'invalid' }, 400)
  await call('login', undefined, { email: 'invalid' }, 429)
  options.now += 60_000
  await login('alice')
})
test('the owner can review lists without downloading tracks and a simultaneous block wins', async () => {
  const a = await login('alice', 'private'), b = await login('bob'), c = await login('carol')
  const p = await publish(a)
  await change(b, a, 'follow')
  const before = await call('me', a)
  expect(before.lists[0]).toMatchObject({ count: songs.length, rule })
  expect(before.lists[0]).not.toHaveProperty('songs')
  const chosen = { ...rule, audience: 'selected', selected: [b.owner, c.owner] }
  await update(a, { visibility: 'public', reviewed: true, requests: { [b.owner]: 'block' },
    lists: { [p.id]: { version: p.version, rule: chosen } } })
  const after = await call('me', a)
  expect(after.lists[0].rule.selected).toEqual([c.owner])
  expect(after.audienceNames).toEqual({ [c.owner]: 'carol' })
  const friend = await call('profile', c, { id: a.owner })
  expect(friend.lists[0].count).toBe(songs.length)
  expect(friend.lists[0]).not.toHaveProperty('rule')
  expect(friend).not.toHaveProperty('audienceNames')
  expect((await call('playlist', c, { id: p.id })).songs).toEqual(songs)
  await call('playlist', b, { id: p.id }, 404)
  await change(a, b, 'unblock')
  await call('playlist', b, { id: p.id }, 404)
  await change(a, c, 'block')
  await change(a, c, 'unblock')
  await call('playlist', c, { id: p.id }, 404)
})
test('private approval, mutual following, stale public review and exact-name search', async () => {
  const a = await login('alice', 'private'), b = await login('bob'), c = await login('carol')
  const p = await publish(a)
  expect((await call('profile', undefined, { id: a.owner })).lists).toBeUndefined()
  await change(b, a, 'follow')
  await call('playlist', b, { id: p.id }, 404)
  const before = await call('me', a)
  await change(c, a, 'follow')
  await call('profile/update', a, { version: before.version, visibility: 'public', reviewed: true }, 409)
  await change(a, b, 'accept')
  await change(a, b, 'follow')
  expect(await call('people', b, { group: 'friends' })).toHaveLength(1)
  await call('playlist', b, { id: p.id })
  await update(a, { visibility: 'public', reviewed: true, requests: { [c.owner]: 'reject' }, lists: { [p.id]: p }, search: 'exact' })
  expect(await call('people', undefined, { query: 'alice' })).toEqual([])
  expect(await call('people', undefined, { query: '@alice' })).toHaveLength(1)
  await update(a, { visibility: 'private' })
  expect((await call('me', a)).followers).toEqual([b.owner])
})
test('bundled activity and status project only reciprocal friends and respect privacy, blocks and the operator pause', async () => {
  const a = await login('alice'), b = await login('bob'), stranger = await login('carla')
  const body = { withFriends: true, query: 'carla', group: 'followers', offset: 100 }
  await call('status', undefined, body, 401)
  await change(a, b, 'follow')
  await change(b, a, 'follow')
  await change(stranger, a, 'follow')
  await update(b, { privacy })
  const active = { sequence: 1, manual: true, playing: true, song: songs[0], boot, epoch: 1, event: token() }
  await call('activity', b, active)
  const allowed = await call('people', a, { group: 'friends' })
  expect(allowed).toHaveLength(1)
  expect(allowed[0]).toMatchObject({ id: b.owner, now: songs[0] })
  expect((await call('status', a, body)).friends).toEqual(allowed)
  expect((await call('activity', a, { ...active, ...body })).friends).toEqual(allowed)
  expect(await call('status', a)).not.toHaveProperty('friends')
  await call('private', b, { epoch: 1, enabled: true })
  const hidden = await call('status', a, body)
  expect(hidden.friends).toEqual(await call('people', a, { group: 'friends' }))
  expect(hidden.friends[0]).not.toHaveProperty('now')
  expect(hidden.friends[0]).not.toHaveProperty('last')
  options.disable = ['people']
  expect(await call('status', a, body)).not.toHaveProperty('friends')
  options.disable = []
  await change(b, a, 'block')
  expect((await call('status', a, body)).friends).toEqual([])
})
test('profile and home can expire visible fields without a new poll and never receive private presence timestamps', async () => {
  const a = await login('alice')
  const hidden = { audience: 'onlyMe', selected: [] }
  await update(a, { privacy })
  const show = () => call('profile', undefined, { id: a.owner })
  await call('activity', a, { sequence: 1, manual: true, playing: true, song: songs[0], boot, epoch: 1, event: token() })
  const snapshot = await show()
  expect(snapshot.activeUntil).toBe(options.now! + PRESENCE_MS)
  expect(liveProfile(snapshot, snapshot.activeUntil - 1).now).toEqual(songs[0])
  const idle = liveProfile(snapshot, snapshot.activeUntil)
  expect(idle.online).toBeUndefined()
  expect(idle.now).toBeUndefined()
  expect(liveProfile(snapshot, options.now! + DAY - 1).last?.song).toEqual(songs[0])
  expect(liveProfile(snapshot, options.now! + DAY).last).toBeUndefined()
  await update(a, { privacy: { online: hidden, now: hidden, last: rule } })
  const lastOnly = await show()
  expect(lastOnly.last.song).toEqual(songs[0])
  expect(lastOnly).not.toHaveProperty('activeUntil')
})

test('selecting or preloading a track before play cannot consume the last-listen event', async () => {
  const a = await login('alice')
  await update(a, { privacy })
  const event = token()
  const show = () => call('profile', undefined, { id: a.owner })
  await call('activity', a, { sequence: 1, manual: true, playing: false, boot, epoch: 1, event })
  expect((await show()).last).toBeUndefined()
  await call('activity', a, { sequence: 2, manual: false, playing: true, song: songs[0], boot, epoch: 1, event })
  expect((await show()).last?.song).toEqual(songs[0])
  const started = options.now
  options.now! += 90_000
  await call('activity', a, { sequence: 3, manual: false, playing: true, song: songs[0], boot, epoch: 1, event })
  expect((await show()).last?.at).toBe(started)
})

test('the last manual device wins, private sessions span devices and only the origin restarts them', async () => {
  const a = await login('alice'), b = await login('alice', 'public', false)
  await update(a, { privacy })
  const show = async () => call('profile', undefined, { id: a.owner })
  const send = (v: Visitor, sequence: number, manual: boolean, song: unknown, epoch = 1) => call('activity', v,
    { sequence, manual, playing: true, boot, song, epoch, event: token() })
  await send(a, 1, true, songs[0])
  await send(b, 1, false, songs[1])
  expect((await show()).now).toEqual(songs[0])
  await send(b, 2, true, songs[1])
  expect((await show()).now).toEqual(songs[1])
  const blocked = await call('private', a, { enabled: true, epoch: 1 })
  expect(blocked.mayShowDiscord).toBe(false)
  expect((await show()).last).toBeUndefined()
  await call('start', b, { boot: token(), previous: boot })
  expect((await call('status', b)).privateUntil).toBe(options.now! + SIX_HOURS)
  await call('start', a, { boot: token(), previous: boot })
  expect((await call('status', b)).privateUntil).toBe(0)
  expect((await send(b, 3, true, songs[0])).ignored).toBe(true)
  await call('private', a, { enabled: true, epoch: 3 })
  options.now! += SIX_HOURS - 1
  expect((await call('status', a)).mayShowDiscord).toBe(false)
  options.now!++
  expect((await call('status', a)).mayShowDiscord).toBe(true)
  expect((await show()).last.song).toEqual(songs[1])
  options.now! += DAY - SIX_HOURS
  expect((await show()).last).toBeUndefined()
})
test('a storage limit rolls back the entire upload and retains one draft per device', async () => {
  const a = await login('alice')
  const input = { rev: 0, copy: { mode: 'automatic', data: fixture.library } }
  const old = await call('library/prepare', a, input)
  const fresh = await call('library/prepare', a, input)
  await call('library/read', a, old, 404)
  const current = await call('library/read', a, fresh)
  await call('library/commit', a, { ...fresh, proof: current.proof })
  const size = () => store.db.prepare("SELECT COUNT(*) AS n FROM social_docs WHERE id LIKE 'part:%'").get()?.n
  expect(size()).toBe(1)
  options.storageBytes = 1
  const result = await call('library/prepare', a, { ...input, rev: 1 }, 429)
  expect(result.error).toBe('capacity')
  expect(size()).toBe(1)
  expect((await call('library/read', a)).copy.data).toEqual(sample)
  await call('playlist/publish', a, { name: list.name, source: list.id, songs, rule }, 429)
  expect((await call('me', a)).lists).toHaveLength(0)
  await call('delete', a, { confirm: 'alice', email: 'alice@example.test', password: pass, libraryRev: 0 }, 409)
  await call('delete', a, { confirm: 'alice', email: 'alice@example.test', password: pass, libraryRev: 1 })
  expect(size()).toBe(0)
})
test('the last intact backup survives loss of an advanced key, interrupted migration and a stale client', async () => {
  const a = await login('alice'), b = await login('alice', 'public', false)
  const initial = { copy: { mode: 'automatic', data: fixture.library }, rev: 0 }
  const first = await call('library/prepare', a, initial)
  expect((await call('library/read', b)).rev).toBe(0)
  const check = await call('library/read', a, first)
  await call('library/commit', a, { ...first, proof: check.proof })
  const code = recoveryCode()
  const encrypted = await seal(a.owner, 2, code, sample)
  const second = await call('library/prepare', b, { rev: 1, change: true, copy: { mode: 'advanced', data: encrypted } })
  expect((await call('library/read', a)).copy.data).toEqual(sample)
  const draft = await call('library/read', b, second)
  await call('library/commit', a, { ...second, proof: draft.proof }, 404)
  await call('library/commit', b, { ...second, proof: draft.proof })
  const active = await call('library/read', a)
  expect(JSON.stringify(active)).not.toContain('Viaje')
  await expect(unlock(a.owner, 2, recoveryCode(), active.copy.data)).rejects.toThrow()
  const opened = await unlock(a.owner, 2, code, active.copy.data)
  expect(opened.value).toEqual(sample)
  await call('library/prepare', a, initial, 409)
  await call('library/prepare', a, { ...initial, rev: 2, change: true }, 403)
  const back = await call('library/prepare', a, { ...initial, rev: 2, change: true, unlock: opened.secret })
  const backRead = await call('library/read', a, back)
  await call('library/commit', a, { ...back, proof: backRead.proof })
  expect((await call('library/read', b)).copy.data).toEqual(sample)
})
test('nearby requires both foreground sessions, a QR is single-use and cancellation and expiry are enforced', async () => {
  const a = await login('alice'), b = await login('bob')
  const near = await call('near/start', a), other = await call('near/start', b)
  const pair = { id: near.id, self: other.id }
  expect((await call('near/resolve', b, pair)).name).toBe('alice')
  await call('near/stop', a, near)
  await call('near/resolve', b, pair, 404)
  const invite = await call('invite/create', a)
  await call('invite/redeem', b, invite)
  await call('invite/redeem', b, invite, 404)
  const next = await call('near/start', a)
  options.now! += ENCOUNTER_MS
  await call('near/resolve', b, { ...pair, id: next.id }, 404)
})
test('an offline code is single-use after reconnect, while a radio encounter needs reciprocal confirmation', async () => {
  const a = await login('alice'), b = await login('bob'), c = await login('carol')
  const created = options.now!
  const first = token(32), second = token(32)
  const qr = { id: (await digest('of-qr-1:' + first)).slice(0, 32) }
  const left = { secret: first, created, id: (await digest('of-near-1:' + second)).slice(0, 32) }
  const right = { secret: second, created, id: (await digest('of-near-1:' + first)).slice(0, 32) }
  await call('invite/redeem', b, qr, 404)
  expect(await call('invite/register', a, { secret: first, created })).toEqual(qr)
  await call('invite/redeem', b, qr)
  await call('near/stop', a, qr)
  await call('invite/register', a, { secret: first, created })
  await call('invite/redeem', c, qr, 404)
  await call('invite/register', c, { secret: first, created }, 404)
  expect(await call('invite/mutual', a, left)).toEqual({ pending: true })
  expect(await call('invite/mutual', c, { ...right, secret: token(32) })).toEqual({ pending: true })
  expect((await call('invite/mutual', b, right)).profile.id).toBe(a.owner)
  expect((await call('invite/mutual', a, left)).profile.id).toBe(b.owner)
  await update(a, { discover: false })
  await call('invite/mutual', b, right, 404)
  await call('invite/mutual', a, left, 403)
  await update(a, { discover: true })
  await change(b, a, 'block')
  await call('invite/mutual', a, left, 404)
  options.now! += DAY
  await call('invite/mutual', b, right, 400)
  await call('invite/register', a, { secret: first, created }, 400)
})
test('revocations survive retried uploads, unauthorized attempts and a pause of new invitations', async () => {
  const a = await login('alice'), b = await login('bob'), c = await login('carol')
  const issued = await call('invite/create', a)
  await call('invite/cancel', c, { id: issued.id, type: 'invitation' })
  expect((await call('invite/redeem', b, { id: issued.id })).id).toBe(a.owner)
  const second = await call('invite/create', a)
  const firstRadio = token(32), secondRadio = token(32), created = options.now!
  const left = { secret: firstRadio, created, id: (await digest('of-near-1:' + secondRadio)).slice(0, 32) }
  const right = { secret: secondRadio, created, id: (await digest('of-near-1:' + firstRadio)).slice(0, 32) }
  expect(await call('invite/mutual', a, left)).toEqual({ pending: true })
  options.disable = ['invite']
  await call('invite/cancel', a, { ...left, type: 'proximity' })
  await call('invite/cancel', a, { id: second.id, type: 'invitation' })
  options.disable = []
  await call('invite/redeem', b, { id: second.id }, 404)
  await call('invite/mutual', a, left, 404)
  expect(await call('invite/mutual', b, right)).toEqual({ pending: true })
  const secret = token(32)
  const offline = { secret, id: (await digest('of-qr-1:' + secret)).slice(0, 32), type: 'invitation' }
  await call('invite/cancel', a, offline)
  await call('invite/register', a, { secret, created })
  await call('invite/redeem', b, { id: offline.id }, 404)
})

test('private retries never replay an old Discord grant or restart the clock', async () => {
  const a = await login('alice'), device = await login('alice', 'public', false)
  const op = token()
  await call('private', a, { enabled: false, epoch: 1 }, 200, op)
  const status = await call('private', device, { enabled: true, epoch: 2 })
  options.now! += 60_000
  expect(await call('private', a, { enabled: false, epoch: 1 }, 200, op))
    .toMatchObject({ mayShowDiscord: false, now: options.now, privateUntil: status.privateUntil })
  await call('private', a, { epoch: 3 }, 400)
})
test('request limits count UTF-8 bytes without trusting a length header and failed reservations consume nothing', async () => {
  await call('config', undefined, { data: 'á'.repeat(80_000) }, 413)
  await expect(quota(store.storage, 'sample', 2, 3, options.now!)).rejects.toMatchObject({ status: 429 })
  expect(await quota(store.storage, 'sample', 2, 2, options.now!)).toBe(2)
  await expect(quota(store.storage, 'sample', 2, 1, options.now!)).rejects.toMatchObject({ status: 429 })
})
test('activity pacing slows and pauses at the daily budget without preventing a private session', async () => {
  const a = await login('alice')
  await update(a, { privacy })
  const day = Math.floor(options.now! / DAY)
  const send = (sequence: number) => call('activity', a, { epoch: 1, sequence, playing: true, boot, event: token(), song: songs[0] })
  const seed = (n: number) => store.db.prepare('INSERT OR REPLACE INTO social_limits(id,value,expires) VALUES(?,?,?)')
    .run('activity:' + day, n, (day + 2) * DAY)
  seed(ACTIVITY_BUDGET * .7 - 4)
  expect(await send(1)).toMatchObject({ heartbeatMs: 105_000, friendsMs: 60_000 })
  seed(ACTIVITY_BUDGET * .9 - 2)
  expect(await send(2)).toMatchObject({ heartbeatMs: 0, friendsMs: 120_000 })
  seed(ACTIVITY_BUDGET - 1)
  expect(await send(3)).toMatchObject({ ignored: true, pausedUntil: (day + 1) * DAY })
  expect((await call('private', a, { epoch: 1, enabled: true })).mayShowDiscord).toBe(false)
  await call('private', a, { epoch: 2, enabled: false })
  options.now = (day + 1) * DAY
  const resumed = await call('activity', a, { epoch: 3, sequence: 4, boot, playing: true, event: token(), song: songs[0] })
  expect(resumed.heartbeatMs).toBe(90_000)
  expect(resumed.pausedUntil).toBeUndefined()
})
test('only the operator can review the reported resource, and revocation wins over cache', async () => {
  const a = await login('alice'), b = await login('bob'), mod = await login('mod')
  const original = await sharp({ create: { width: 64, height: 64, channels: 3, background: 'blue' } }).jpeg().withMetadata().toBuffer()
  await call('media/upload', a, { kind: 'banner', parts: [original.toString('base64')] }, 400)
  const clean = inspectJpeg(original, true)
  const jpeg = original.subarray(0, clean.bytes).toString('base64')
  expect(inspectJpeg(Buffer.from(jpeg, 'base64'))).toEqual({ width: 64, height: 64, bytes: clean.bytes })
  expect(await sharp(Buffer.from(jpeg,'base64')).metadata()).toMatchObject({ width: 64, height: 64, hasProfile: false })
  const appended = Buffer.concat([Buffer.from(jpeg, 'base64'), Buffer.from('extra')])
  await call('media/upload', a, { kind: 'banner', parts: [appended.toString('base64')] }, 400)
  const file = { kind: 'banner', parts: [jpeg], fps: 1 }
  const m = await call('media/upload', a, { ...file, poster: jpeg })
  const descriptor = store.db.prepare('SELECT json_type(data,\'$.poster\') AS poster FROM social_docs WHERE id=?').get('media:' + m.id)
  expect(descriptor).toMatchObject({ poster: null })
  const request = { owner: a.owner, kind: 'banner', id: m.id }
  await call('media', b, request, 404)
  await call('moderation', b, {}, 404)
  await call('moderation/resolve', mod, { id: m.id, decision: 'approved', reason: 'Validada' })
  expect((await call('media', b, request)).parts).toEqual([jpeg])
  expect((await call('media', b, { ...request, poster: true })).parts).toEqual([jpeg])
  const now = new Date(options.now!)
  const start = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)
  const end = Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1)
  const views = Math.ceil(500 * (end - options.now!) / DAY)
  for (const [budget, mode] of [[1_100_000, 'full'], [700_000, 'light'], [300_000, 'tap'], [150_000, 'poster'], [40_000, 'none']] as const) {
    options.transferBytes = budget * views
    const result = await call('media', b, request)
    expect(result.mode).toBe(mode)
    expect(Boolean(result.parts)).toBe(mode !== 'none')
    if (mode === 'tap' || mode === 'poster') expect(result.still).toBe(true)
    const total = () => store.db.prepare('SELECT value FROM social_limits WHERE id=?').get('traffic:' + start)
    const previous = total()
    expect(await call('media', b, { ...request, cached: true })).toMatchObject({ mode, cached: true })
    expect(total()).toEqual(previous)
  }
  delete options.transferBytes
  await call('report', undefined, { ...request, reason: 'Revisar el banner' })
  await call('report', undefined, { ...request, reason: 'Revisar el banner' })
  await call('report', b, { ...request, reason: 'Revisar el banner' })
  expect((await call('moderation', mod))).toHaveLength(2)
  const evidence = () => store.db.prepare("SELECT id FROM social_docs WHERE id LIKE 'evidence:%'").all()
  expect(evidence()).toHaveLength(1)
  await call('media/remove', a, file)
  await call('media', b, { ...request, cached: true }, 404)
  const r = (await call('moderation', mod))[0]
  expect((await call('moderation/evidence', mod, { id: r.id })).parts).toEqual([jpeg])
  await call('moderation/resolve', mod, { id: r.id, decision: 'dismissed', reason: 'Se eliminó' })
  expect(evidence()).toHaveLength(1)
  const remaining = (await call('moderation', mod))[0]
  options.now! += DAY * 7
  await call('moderation/evidence', mod, { id: remaining.id }, 404)
  await call('moderation/resolve', mod, { id: remaining.id, decision: 'dismissed', reason: 'Retirada' })
  expect(evidence()).toHaveLength(0)
})
test('logout, remote revocation and deletion reject all previous sessions without deleting other accounts', async () => {
  const a = await login('alice'), device = await login('alice', 'public', false), b = await login('bob')
  await change(a, b, 'follow')
  await call('device/revoke', a, { id: device.device })
  await call('me', device, {}, 401)
  await call('delete', a, { confirm: 'alice', email: 'alice@example.test', password: pass })
  expect((await call('me', b)).followers).toEqual([])
  await call('me', a, {}, 401)
  await call('profile', undefined, { id: a.owner }, 404)
  expect(await store.storage.query('SELECT id FROM social_docs WHERE owner=?', a.owner)).toEqual([])
})
test('removing an owner clears subscriptions and selected audiences even between non-followers', async () => {
  const a = await login('alice'), b = await login('bob')
  const shared = await publish(a)
  await call('playlist/subscribe', b, { id: shared.id, enabled: true })
  const policy = { ...rule, audience: 'selected', selected: [a.owner] }
  await update(b, { privacy: { ...privacy, last: policy } })
  const other = await call('playlist/publish', b, { name: list.name, source: list.id, rule: policy, songs })
  await call('delete', a, { confirm: 'alice', email: 'alice@example.test', password: pass })
  const me = await call('me', b)
  expect(me.subscriptions).toEqual([])
  expect(me.privacy.last.selected).toEqual([])
  expect((await call('playlist', b, { id: other.id })).rule.selected).toEqual([])
})
test('a temporary pause stops publishing but allows blocking, revoking and reporting', async () => {
  const a = await login('alice'), b = await login('bob')
  const p = await publish(a)
  options.disable = ['playlist','media','report','relationship','private','activity']
  await call('playlist/publish', a, { ...p, songs, rule }, 503)
  await call('report', b, { owner: a.owner, kind: 'profile', reason: 'Perfil de prueba' })
  await call('private', a, { enabled: true, epoch: 1 })
  await change(a, b, 'block')
  await call('playlist/withdraw', a, { id: p.id, version: p.version })
  options.disable = []
  await call('playlist', undefined, { id: p.id }, 404)
  await call('profile', b, { id: a.owner }, 404)
})

test('profile deltas reuse only cosmetic fields still visible to the same reader', async () => {
  const { profileTags, mergeProfile } = await import('../../social/shared/profile-delta')
  const a = await login('delta_owner'), b = await login('delta_reader')
  await publish(a)
  const p = await call('profile', b, { id: a.owner })
  const query = { id: a.owner, base: p.version, tags: await profileTags(p) }
  const same = await call('profile', b, query)
  expect(same.reuse).toContain('mood')
  expect(mergeProfile(a.owner, same, p)).toEqual(p)
  await update(a, { name: 'Otro nombre', visibility: 'private' })
  const next = await call('profile', b, query)
  expect(next.reuse).not.toContain('name')
  expect(next.reuse).not.toContain('mood')
  expect(next.reuse).toContain('handle')
  const fresh = mergeProfile(a.owner, next, p)
  expect(fresh.name).toBe('Otro nombre')
  expect(fresh.mood).toBeUndefined()
  expect(fresh.lists).toBeUndefined()
  await change(a, b, 'block')
  await call('profile', b, query, 404)
})

const usage = () => store.db.prepare(`SELECT bytes, (SELECT COALESCE(SUM(octet_length(data)),0) FROM social_docs
  WHERE substr(id,1,instr(id,':')) IN ('media:','evidence:','list:','part:')) AS total FROM social_usage`).get()!
const row = (id: string) => store.db.prepare('SELECT * FROM social_docs WHERE id=?').get(id)
const activityKey = (v: Visitor) => 'activity:' + v.owner

test('updates keep or move index columns exactly as requested and the storage total follows every change', async () => {
  const tx = () => new Transaction(store.storage, 1)
  const a = tx()
  a.put('list:a', { text: 'ñ' }, { owner: 'x', expires: 5 })
  a.put('list:b', { text: 'b' }, { owner: 'x' })
  await a.commit()
  expect(usage().bytes).toBe(usage().total)
  const b = tx()
  await b.load(['list:a', 'list:b'])
  b.put('list:a', { text: 'más largo' }, { owner: 'x', expires: 5 })
  b.put('list:b', { text: 'c' }, { owner: 'y', expires: 9, search: 'c' })
  await b.commit()
  expect(row('list:a')).toMatchObject({ owner: 'x', expires: 5, search: null, data: '{"text":"más largo"}' })
  expect(row('list:b')).toMatchObject({ owner: 'y', expires: 9, search: 'c' })
  const c = tx()
  await c.load(['list:a'])
  c.put('list:a', { text: 'sin dueño' })
  await c.commit()
  expect(row('list:a')).toMatchObject({ owner: null, expires: 0 })
  // Reading a value for a response does not make this write depend on it.
  const d = tx()
  await d.load(['list:b'])
  expect(await d.peek('list:a')).toEqual({ text: 'sin dueño' })
  const e = tx()
  await e.load(['list:a'])
  e.put('list:a', { text: 'otra' })
  await e.commit()
  d.remove('list:b')
  await d.commit()
  expect(usage().bytes).toBe(usage().total)
  store.db.exec('UPDATE social_usage SET bytes=1')
  await store.storage.batch([[RECOUNT]])
  expect(usage().bytes).toBe(usage().total)
  expect(usage().bytes).toBeGreaterThan(1)
})
test('a song updates only its own row and a delayed message cannot restore a hidden selection', async () => {
  const a = await login('alice')
  await update(a, { privacy })
  const send = (sequence: number, more = {}) => call('activity', a,
    { sequence, manual: true, playing: true, song: songs[0], boot, epoch: 1, event: token(), ...more })
  await send(1)
  const device = row('device:' + a.device)
  const expires = row(activityKey(a))!.expires as number
  expect(expires % 3_600_000).toBe(0)
  expect(expires).toBeGreaterThanOrEqual(options.now! + DAY)
  expect(expires).toBeLessThan(options.now! + DAY + 3_600_000)
  expect(await send(7)).toMatchObject({ sequence: 7 })
  expect(row('device:' + a.device)).toEqual(device)
  expect((await call('status', a)).sequence).toBe(7)
  expect((await send(7)).ignored).toBe(true)
  // Turning the device off removes the song but remembers the order.
  await call('device/activity', a, { id: a.device, enabled: false })
  expect(JSON.parse(row(activityKey(a))!.data as string)).not.toHaveProperty('last')
  await call('device/activity', a, { id: a.device, enabled: true })
  expect((await send(6)).ignored).toBe(true)
  expect((await call('profile', undefined, { id: a.owner })).now).toBeUndefined()
  // A new launch starts its own order.
  const next = token()
  await call('start', a, { boot: next, previous: boot })
  expect((await call('status', a)).sequence).toBe(0)
  expect(await send(1, { boot: next })).not.toHaveProperty('ignored')
})
test('the plain-text envelope carries the session and one launch or change returns everything it updated', async () => {
  const a = await login('alice'), b = await login('bob')
  const post = async (action: string, body: unknown, headers = {}) => {
    const response = await serveSocial(new Request(origin + '/v1/' + action, { method: 'POST', body: JSON.stringify(body),
      headers: { 'content-type': 'text/plain', ...headers } }), store.storage, options)
    return { status: response.status, data: await response.json() }
  }
  expect((await post('me', { session: a.session })).data.id).toBe(a.owner)
  expect((await post('me', {}, { authorization: 'Bearer ' + a.session })).status).toBe(401)
  expect((await post('me', { session: 5 })).status).toBe(400)
  await change(b, a, 'follow')
  const operation = token()
  const follow = { session: a.session, operation, data: { id: b.owner, change: 'follow', withMe: true } }
  const first = await post('relationship', follow)
  expect(first.data.me).toEqual(await call('me', a))
  expect(first.data.me.following).toEqual([b.owner])
  expect(first.data.person).toMatchObject({ id: b.owner, rel: { follower: true } })
  expect((await post('relationship', follow)).data.me.version).toBe(first.data.me.version)
  expect((await post('relationship', { ...follow, data: { ...follow.data, change: 'unfollow' } })).data.error).toBe('reused')
  expect(store.db.prepare("SELECT count(*) AS n FROM social_docs WHERE id GLOB 'op:*'").get()!.n).toBe(0)
  const launch = (await post('start', { session: a.session, data: { boot, full: true, withFriends: true } })).data
  expect(launch).toMatchObject({ config: { inline: 1, version: 1 }, me: { id: a.owner }, friends: [{ id: b.owner }] })
  expect(await call('status', a, { version: launch.version })).not.toHaveProperty('me')
  expect((await call('status', a, { version: launch.version - 1 })).me).toEqual(launch.me)
  // A paused image service cannot leave a reference that a client would show from its cache.
  options.disable = ['media']
  expect(await call('profile', b, { id: a.owner })).not.toHaveProperty('avatar')
})
test('one atomic save replaces the copy only with a matching fingerprint, a current base and the right key', async () => {
  const a = await login('alice'), b = await login('alice', 'public', false)
  const save = async (who: Visitor, rev: number, copy: object, status = 200, more = {}) =>
    call('library/save', who, { rev, copy, proof: await digest(JSON.stringify(copy)), ...more }, status)
  const automatic = { mode: 'automatic', data: sample }
  await call('library/save', a, { rev: 0, copy: automatic, proof: token() }, 409)
  expect((await call('library/read', a)).rev).toBe(0)
  const one = await save(a, 0, automatic)
  expect(one).toEqual({ rev: 1, mode: 'automatic', version: (await call('me', a)).version })
  expect(await save(a, 0, automatic)).toEqual(one)
  await save(b, 0, automatic, 409)
  const parts = () => store.db.prepare("SELECT id FROM social_docs WHERE id GLOB 'part:*'").all()
  const before = parts()
  options.storageBytes = 1
  const renamed = { mode: 'automatic', data: { ...sample, playlists: sample.playlists.map(p => ({ ...p, name: 'Una lista con un nombre más largo' })) } }
  await save(b, 1, renamed, 429)
  expect((await call('library/read', b)).copy.data).toEqual(sample)
  delete options.storageBytes
  await save(b, 1, renamed)
  expect(parts()).toEqual(before)
  expect((await call('library/read', a)).copy).toEqual(renamed)
  const code = recoveryCode()
  const sealed = { mode: 'advanced', data: await seal(a.owner, 3, code, sample) }
  await save(a, 2, sealed, 409)
  await save(a, 2, sealed, 200, { change: true })
  const again = { mode: 'advanced', data: await seal(a.owner, 4, code, sample) }
  await save(a, 3, again, 403)
  // Each encrypted revision carries its own key for the next change.
  for (let rev = 3; rev < 13; rev++) {
    const { secret } = await unlock(a.owner, rev, code, (await call('library/read', b)).copy.data)
    await save(a, rev, { mode: 'advanced', data: await seal(a.owner, rev + 1, code, sample) }, rev < 12 ? 200 : 429, { unlock: secret })
  }
  expect((await call('library/read', b)).rev).toBe(12)
})
