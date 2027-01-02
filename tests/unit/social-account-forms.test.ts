import { nextTick, shallowReactive } from 'vue'
import { afterEach, expect, test, vi } from 'vitest'
import type { SocialController } from '../../social/client/controller'
import { SocialError } from '../../social/client/transport'
import type { FormContext } from '../../social/native/forms/access'
import { accountForm } from '../../social/native/forms/account'
import { backupForm } from '../../social/native/forms/backup'
import { collectionForm } from '../../social/native/forms/collection'
import { moderationForm } from '../../social/native/forms/moderation'
import { nearForm } from '../../social/native/forms/near'
import { openForm, type Action, type Form, type Node, type View } from '../../social/native/forms/model'

const secure = vi.hoisted(() => new Map<string, unknown>())
vi.mock('../../social/client/storage', () => ({
  readSecure: async (name: string) => structuredClone(secure.get(name)), writeSecure: async (name: string, value: unknown) => { secure.set(name, structuredClone(value)) },
  erase: async (name: string) => { secure.delete(name) }, cachePut: async () => undefined,
}))
// The bundles of the apps replace this value: the host decides when there is no network.
vi.stubGlobal('navigator', { onLine: true })
const closing: (() => void)[] = []
afterEach(() => { closing.splice(0).forEach(fn => fn()); secure.clear() })

const id = (n: number) => String(n).padStart(32, '0')
const song = (n: number) => ({ videoId: 'video' + String(n).padStart(6, '0'), title: 'Canción ' + n, artists: ['Marea'], album: 'Costa', artwork: null, duration: 200 })
const library = (count = 0, name = 'Viaje') => ({ songs: Array.from({ length: count }, (_, i) => song(i)), favorites: [] as string[], savedAlbums: [] as object[],
  playlists: count ? [{ id: 'aaaaaaaa-0000-4000-8000-000000000001', name, trackIds: Array.from({ length: count }, (_, i) => 'youtube:' + song(i).videoId) }] : [] })

function setup(create: (ctx: FormContext) => Form, options: { me?: object, state?: object, answers?: Record<string, unknown>, list?: string, share?: boolean, copy?: () => Promise<unknown> } = {}) {
  const me = { id: id(1), handle: 'prueba', name: 'Prueba', version: 3, visibility: 'public', mode: 'automatic', libraryRev: 4, device: 'd1', googleLinked: false, discover: true,
    followers: [], following: [], blocked: [], incoming: [], subscriptions: [], audienceNames: {}, lists: [], ...options.me }
  const state = shallowReactive({ busy: false, error: '', notice: '', foreground: true, online: true, lost: false, locked: false, sync: '', conflicts: [], otherLibrary: false,
    origin: 'https://social.test', config: { google: true }, cloud: library(), local: library(), near: '', scan: '', inviteRevision: 0, watchedLists: [], me, ...options.state } as Record<string, any>)
  const request = vi.fn(async (action: string, _data?: any): Promise<any> => {
    const answer = options.answers?.[action]
    if (answer instanceof Error) throw answer
    return typeof answer === 'function' ? answer(_data) : answer
  })
  const client = {
    state, request, mutate: vi.fn(async (action: string, data: any) => request(action, data)), refresh: vi.fn(async () => undefined), pulse: vi.fn(async () => undefined),
    synchronize: vi.fn(async (_: any) => undefined), forget: vi.fn(async () => undefined), logout: vi.fn(async () => undefined), libraryChanged: vi.fn(),
    readPlaylist: vi.fn(async (list: string) => request('playlist', list)), readSubscriptions: vi.fn(async () => ({ items: [] })),
    backup: { rev: 4, code: 'c0de' }, transport: { origin: state.origin, auth: { owner: id(1) }, email: vi.fn(async () => ({ idToken: 'token' })), google: vi.fn(async () => ({ idToken: 'google' })) },
    host: { platform: 'Android', play: vi.fn(), save: vi.fn(async () => undefined), exportFile: vi.fn(async () => undefined), near: vi.fn(), scan: vi.fn() },
    async run(fn: () => Promise<unknown>) {
      if (state.busy) return
      state.busy = true
      state.error = state.notice = ''
      try { return await fn() } catch (e) { state.error = (e as Error).message } finally { state.busy = false }
    },
  }
  const go = vi.fn(), copy = vi.fn(options.copy ?? (async () => undefined)), share = vi.fn(async () => undefined), views: View[] = []
  const form = openForm(() => create({ client: client as unknown as SocialController, go, external: vi.fn(), copy, list: options.list, ...(options.share !== false && { share }) }),
    v => views.push(v as View), e => { throw e })
  closing.push(form.close)
  const settle = async () => { for (let i = 0; i < 6; i++) { await new Promise(done => setTimeout(done)); await nextTick() } }
  const last = () => views[views.length - 1]!
  const all = () => [...last().nodes, ...(last().sheet?.nodes ?? [])]
  const node = (key: string) => all().find(n => n.key === key) as Node & Record<string, any>
  const action = (key: string) => all().flatMap(n => n.kind === 'actions' ? n.items : n.kind === 'row' ? n.actions ?? [] : []).find(a => a.key === key) as Action
  const tap = async (key: string, value?: unknown) => { form.receive({ key, value }); await settle() }
  const back = async () => { form.back(); await settle() }
  return { state, client, request, go, copy, share, form, last, node, action, tap, back, settle }
}
const devices = [{ id: 'd1', name: 'PC', enabled: true, created: Date.UTC(2027, 0, 2) }, { id: 'd2', name: 'Teléfono', enabled: false, created: Date.UTC(2027, 0, 1) }]

test('the account lists its sessions and closes another one', async () => {
  const { tap, request, client, node, settle } = setup(accountForm, { answers: { devices } })
  await settle()
  expect(node('device.d1').label).toBe('PC · Este equipo')
  expect(node('device.d1.close')).toBeUndefined()
  await tap('device.d2.activity', true)
  expect(request).toHaveBeenCalledWith('device/activity', { id: 'd2', enabled: true })
  expect(client.pulse).toHaveBeenCalledWith(true)
  await tap('device.d2.close')
  expect(request).toHaveBeenCalledWith('device/revoke', expect.objectContaining({ id: 'd2' }))
})
test('signing out asks first', async () => {
  const { tap, back, client, last } = setup(accountForm, { answers: { devices } })
  await tap('signout')
  expect(last().sheet?.title).toBe('¿Cerrar sesión?')
  await back()
  expect(last().sheet).toBeUndefined()
  expect(client.logout).not.toHaveBeenCalled()
  await tap('signout')
  await tap('leaveConfirm')
  expect(client.logout).toHaveBeenCalledOnce()
})
test('linking Google asks for the identity only when the service needs it', async () => {
  const answers: Record<string, unknown> = { devices, link: new SocialError('reauth', 'Confirma tu identidad.', 401) }
  const { tap, node, state, request } = setup(accountForm, { answers })
  await tap('google')
  expect(state.error).toBe('Confirma tu identidad.')
  await tap('email', 'yo@prueba.test')
  await tap('password', 'secreta-123')
  await tap('verify')
  expect(request).toHaveBeenCalledWith('reauth', { idToken: 'token' })
  expect(node('password')).toBeUndefined()
})
test('removing the account needs the exact name and a verified export', async () => {
  const { tap, node, client, request, go, state } = setup(accountForm, { answers: { devices, delete: {} } })
  await tap('delete')
  expect(node('verify').disabled).toBe(true)
  await tap('confirmation', 'prueba')
  expect(node('verify').disabled).toBe(false)
  await tap('choice', 'export')
  expect(node('verify').disabled).toBe(true)
  await tap('export')
  expect(client.host.exportFile).toHaveBeenCalledOnce()
  await tap('verified', true)
  await tap('email', 'yo@prueba.test')
  await tap('password', 'secreta-123')
  await tap('verify')
  expect(request).toHaveBeenCalledWith('delete', { idToken: 'token', confirm: 'prueba', libraryRev: 4 })
  expect(client.forget).toHaveBeenCalledOnce()
  expect(go).toHaveBeenCalledWith('friends')
  expect(state.notice).toBe('Se ha eliminado tu cuenta de Openfy.')
})
test('a copy that changed meanwhile stops the removal', async () => {
  const { tap, client, request, state } = setup(accountForm, { answers: { devices } })
  await tap('delete')
  await tap('confirmation', 'prueba')
  client.backup.rev = 3
  await tap('email', 'yo@prueba.test')
  await tap('password', 'secreta-123')
  await tap('verify')
  expect(state.error).toContain('Tu copia cambió')
  expect(request.mock.calls.some(([name]) => name === 'delete')).toBe(false)
})

test('end-to-end protection waits until the code is kept', async () => {
  const { tap, node, client } = setup(backupForm)
  await tap('protect')
  expect(node('generated').text.replace(/[\s-]/g, '')).toMatch(/^[a-f0-9]{64}$/i)
  expect(node('submit').disabled).toBe(true)
  const code = node('generated').text
  await tap('saved', true)
  await tap('submit')
  expect(client.synchronize).toHaveBeenCalledWith(expect.objectContaining({ mode: 'advanced', code, force: true }))
  expect(node('generated')).toBeUndefined()
})
test('every conflict needs a decision', async () => {
  const conflicts = [{ id: 'a', key: 'k1', local: { id: 'a', name: 'Viaje', trackIds: ['x'] }, remote: undefined }]
  const { tap, node, client } = setup(backupForm, { state: { conflicts } })
  expect(node('submit').disabled).toBe(true)
  expect(node('conflict.k1.choice').options.map((o: any) => o.value)).toEqual(['', 'remote', 'local'])
  await tap('conflict.k1.choice', 'local')
  await tap('submit')
  expect(client.synchronize).toHaveBeenCalledWith(expect.objectContaining({ resolve: { k1: 'local' } }))
})
test('a locked library rejects an incomplete code', async () => {
  const { tap, state, client } = setup(backupForm, { me: { mode: 'advanced' }, state: { locked: true } })
  await tap('code', '1234')
  await tap('submit')
  expect(state.error).toBe('Escribe tu código completo.')
  expect(client.synchronize).not.toHaveBeenCalled()
})

test('moderation shows the evidence and records a decision', async () => {
  const report = { id: 'r1', owner: id(2), kind: 'avatar', reason: 'Suplantación', text: 'Bea', created: 1, priority: 2, automatic: true }
  const { tap, node, form, request, state, settle } = setup(moderationForm, { me: { moderator: true },
    answers: { moderation: [report], 'moderation/evidence': { parts: ['AAAA'], fps: 1 } } })
  await settle()
  await tap('report.r1')
  expect(node('evidence')).toMatchObject({ kind: 'portrait', owner: id(2), avatar: 'evidence-r1', only: 'avatar' })
  expect(await form.media(id(2), 'evidence-r1', 'avatar')).toMatchObject({ parts: ['AAAA'] })
  expect(await form.media(id(3), 'evidence-r1', 'avatar')).toBeUndefined()
  await tap('submit')
  expect(state.error).toBe('Selecciona una acción.')
  await tap('decision', 'approved')
  await tap('reason', 'Correcto')
  await tap('submit')
  expect(request).toHaveBeenCalledWith('moderation/resolve', { id: 'r1', decision: 'approved', reason: 'Correcto' })
})

const collection = (kind: 'playlist'|'collection'|'share') => (ctx: FormContext) => collectionForm(ctx, kind)
const rule = { audience: 'friends', selected: [], copy: 'none', listed: true, follow: true }
test('a local playlist is published and its link can be copied', async () => {
  const local = library(2), published = { id: id(9), name: 'Viaje', owner: id(1), version: 1, count: 2, rule, source: local.playlists[0]!.id }
  const { tap, node, action, request, copy, state, settle } = setup(collection('share'), { state: { local }, answers: { 'playlist/publish': published } })
  await settle()
  await tap('local.' + local.playlists[0]!.id)
  expect(node('submit').disabled).toBe(true)
  await tap('audience', 'friends')
  await tap('submit')
  expect(request).toHaveBeenCalledWith('playlist/publish', expect.objectContaining({ source: local.playlists[0]!.id, name: 'Viaje', rule }))
  expect(state.notice).toContain('Playlist compartida')
  await tap('copyLink')
  expect(copy).toHaveBeenCalledWith('https://social.test/open#openfy-playlist:v1:' + id(9))
  expect(action('copyLink').label).toBe('Copiado')
})
test('a link that could not be copied is shown to select it', async () => {
  const local = library(1), list = { id: id(9), name: 'Viaje', owner: id(1), version: 1, count: 1, rule, source: local.playlists[0]!.id }
  const { tap, last, back, node, settle } = setup(collection('share'), { me: { lists: [list] }, state: { local }, copy: async () => { throw Error() }, share: false })
  await settle()
  await tap('local.' + local.playlists[0]!.id + '.link')
  expect(last().sheet?.key).toBe('link')
  expect(node('linkText').text).toContain(id(9))
  expect(node('linkShare')).toBeUndefined()
  await back()
  expect(last().sheet).toBeUndefined()
})
const shared = (extra: object = {}) => ({ id: id(8), name: 'Costa', owner: id(2), version: 5, count: 130, following: false, canCopy: true, canFollow: true, songs: library(130).songs, ...extra })
test('a long playlist shows its songs in parts and filters all of them', async () => {
  const { tap, last, client, settle } = setup(collection('playlist'), { list: id(8), answers: { playlist: shared() } })
  await settle()
  const rows = () => last().nodes.filter(n => n.kind === 'row').length
  expect(rows()).toBe(60)
  await tap('more')
  expect(rows()).toBe(120)
  await tap('filter', 'canción 129')
  expect(rows()).toBe(1)
  await tap('track.129')
  expect(client.host.play).toHaveBeenCalledWith(expect.any(Array), 129)
})
test('copying confirms the revision on screen', async () => {
  const answers: Record<string, unknown> = { playlist: shared() }
  const { tap, last, client, state, settle } = setup(collection('playlist'), { list: id(8), answers })
  await settle()
  await tap('save')
  expect(last().sheet?.title).toBe('¿Guardar una copia?')
  await tap('confirmRun')
  expect(client.readPlaylist).toHaveBeenLastCalledWith(id(8), 5)
  expect(client.host.save).toHaveBeenCalledWith(expect.objectContaining({ playlists: [expect.objectContaining({ name: 'Costa' })] }))
  expect(state.notice).toBe('Copia privada guardada en tu biblioteca.')
})
test('a withdrawn playlist disappears and explains why', async () => {
  const answers: Record<string, unknown> = { playlist: shared() }
  const { last, state, settle } = setup(collection('playlist'), { list: id(8), answers })
  await settle()
  answers.playlist = new SocialError('unavailable', 'No disponible.', 404)
  state.frame = { changes: [id(8)] }
  await settle()
  expect(last().title).toBe('No se pudo abrir la playlist')
  expect(JSON.stringify(last())).not.toContain('Costa')
  expect(JSON.stringify(last())).toContain('Puede que se haya retirado')
})
test('reporting a playlist needs a reason', async () => {
  const { tap, request, state, last, settle } = setup(collection('playlist'), { list: id(8), answers: { playlist: shared() } })
  await settle()
  await tap('report')
  await tap('reportSend')
  expect(state.error).toContain('tres caracteres')
  await tap('reason', 'Nombre ofensivo')
  await tap('reportSend')
  expect(request).toHaveBeenCalledWith('report', { owner: id(2), id: id(8), kind: 'playlist', reason: 'Nombre ofensivo' })
  expect(last().sheet).toBeUndefined()
})
test('a private list of the account changes its order and name', async () => {
  const cloud = library(3)
  const { tap, client, settle } = setup(collection('share'), { state: { cloud } })
  await settle()
  await tap('cloud.' + cloud.playlists[0]!.id)
  await tap('edit')
  await tap('down.youtube:' + song(0).videoId)
  await tap('drop.youtube:' + song(2).videoId)
  await tap('name', 'Playa')
  await tap('submit')
  const { edit } = client.synchronize.mock.calls[0]![0]
  expect(edit(cloud).playlists[0]).toMatchObject({ name: 'Playa', trackIds: ['youtube:' + song(1).videoId, 'youtube:' + song(0).videoId] })
})

test('nearby people appear only while the form listens', async () => {
  const answers = { 'near/start': { id: id(5) }, 'near/resolve': { id: id(2), name: 'Bea', handle: 'bea', avatar: { id: 'a1' } } }
  const { state, client, node, tap, go, settle, form, request } = setup(nearForm, { answers })
  await settle()
  expect(client.host.near).toHaveBeenLastCalledWith(id(5))
  state.near = id(6)
  await settle()
  expect(request).toHaveBeenCalledWith('near/resolve', { id: id(6), self: id(5) })
  expect(node('near.' + id(2)).face).toMatchObject({ owner: id(2), avatar: 'a1' })
  await tap('near.' + id(2))
  expect(go).toHaveBeenCalledWith('profile', id(2))
  form.close()
  expect(client.host.near).toHaveBeenLastCalledWith('')
  expect(request).toHaveBeenCalledWith('near/stop', { id: id(5) })
})
test('an invitation is drawn as a code and can be cancelled', async () => {
  const { tap, node, share, request, state } = setup(nearForm, { me: { discover: false }, answers: { 'invite/create': { id: 'ab'.repeat(16), expires: Date.now() + 1e7 } } })
  await tap('invite')
  const { size, bits } = node('qr')
  expect(bits).toMatch(/^[01]+$/)
  expect(bits.length).toBe(size * size)
  expect(bits.slice(0, 7)).toBe('1111111')
  await tap('share')
  expect(share).toHaveBeenCalledWith('openfy-social:v1:' + 'ab'.repeat(16), 'Openfy')
  await tap('revoke')
  expect(request).toHaveBeenCalledWith('invite/cancel', expect.objectContaining({ type: 'invitation', id: 'ab'.repeat(16) }))
  expect(node('qr')).toBeUndefined()
  expect(state.notice).toBe('Cancelación confirmada.')
})
test('a scanned code opens the person and a wrong one is explained', async () => {
  const { state, go, settle } = setup(nearForm, { me: { discover: false }, answers: { 'invite/redeem': { id: id(2) } } })
  await settle()
  state.scan = 'openfy-sync:otro'
  await settle()
  expect(state.error).toContain('invitación social')
  state.scan = 'openfy-social:v1:' + 'cd'.repeat(16)
  await settle()
  expect(go).toHaveBeenCalledWith('profile', id(2))
})
test('an unavailable invitation can be kept and discarded', async () => {
  const { tap, node, settle } = setup(nearForm, { me: { discover: false }, answers: { 'invite/redeem': new SocialError('unavailable', 'No disponible.', 404) } })
  await settle()
  await tap('invitation', 'openfy-social:v1:' + 'ef'.repeat(16))
  await tap('submit')
  await tap('keep')
  expect(node('pending.' + 'ef'.repeat(16))).toBeDefined()
  await tap('discard.' + 'ef'.repeat(16))
  expect(node('pending.' + 'ef'.repeat(16))).toBeUndefined()
})
