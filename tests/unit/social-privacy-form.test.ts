import { nextTick, shallowReactive } from 'vue'
import { expect, test, vi } from 'vitest'
import type { SocialController } from '../../social/client/controller'
import { SocialError } from '../../social/client/transport'
import { openForm, type Node, type View } from '../../social/native/forms/model'
import { privacyForm } from '../../social/native/forms/privacy'

const policy = (audience: string, selected: string[] = []) => ({ audience, selected })
function setup(extra: object = {}, groups: Record<string, object[]> = {}, platform = 'Windows') {
  const me = { id: 'owner', handle: 'prueba', name: 'Prueba', version: 3, visibility: 'private', search: 'name', discover: true, home: false,
    privacy: { online: policy('onlyMe'), now: policy('friends'), last: policy('onlyMe') },
    followers: [], following: [], blocked: [], incoming: [], audienceNames: {}, lists: [], ...extra }
  const state = shallowReactive({ busy: false, error: '', notice: '', pending: false, privateUntil: 0, now: 1, me } as Record<string, any>)
  const request = vi.fn<(action: string, data: any) => Promise<any>>(async (action, data) =>
    action === 'people' ? [{ id: 'bea', handle: 'bea_1', name: 'Bea', rel: {} }] : { ...state.me, ...data, version: 4 })
  const client = {
    state, request, host: { platform }, group: vi.fn(async (name: string) => groups[name] ?? []),
    mutate: vi.fn(async (..._: any[]) => { state.me = { ...state.me, version: state.me.version + 1, blocked: [] } }),
    refresh: vi.fn(async (next?: object) => { if (next) state.me = next }),
    async run(fn: () => Promise<unknown>) {
      if (state.busy) return
      state.busy = true
      state.error = state.notice = ''
      try { return await fn() } catch (e) { state.error = (e as Error).message } finally { state.busy = false }
    },
  }
  const go = vi.fn(), views: View[] = []
  const form = openForm(() => privacyForm({ client: client as unknown as SocialController, go, external: vi.fn() }), v => views.push(v as View), e => { throw e })
  const last = () => views[views.length - 1]!
  const node = (key: string) => last().nodes.find(n => n.key === key) as Node & Record<string, any>
  const tap = async (key: string, value?: unknown) => { form.receive({ key, value }); for (let i = 0; i < 12; i++) await nextTick() }
  const back = async () => { form.back(); await nextTick() }
  return { state, client, request, go, last, node, tap, back }
}

test('saves the choices and returns to the profile', async () => {
  const { tap, request, go, state } = setup()
  await tap('discover', false)
  await tap('search', 'exact')
  await tap('audience.last', 'followers')
  await tap('submit')
  expect(request).toHaveBeenCalledWith('profile/update', expect.objectContaining({ version: 3, visibility: 'private', search: 'exact', discover: false, home: false, reviewed: false,
    privacy: { online: policy('onlyMe'), now: policy('friends'), last: policy('followers') }, requests: {}, lists: {} }))
  expect(go).toHaveBeenCalledWith('mine')
  expect(state.notice).toBe('Cambios guardados.')
})
test('a private account reviews lists and requests before opening', async () => {
  const rule = { ...policy('friends'), listed: true, follow: true, copy: 'members' }
  const { tap, back, request, last, node } = setup({ lists: [{ id: 'l1', version: 7, name: 'Viaje', rule }], anthem: { title: 'Horizonte' } },
    { incoming: [{ id: 'caro', handle: 'caro', rel: { follower: true } }] })
  await tap('visibility', 'public')
  expect(node('submit').label).toBe('Revisar antes de abrir')
  await tap('submit')
  expect(request).not.toHaveBeenCalled()
  expect(last().title).toBe('Antes de abrir tu cuenta')
  expect(node('anthem').text).toContain('Horizonte')
  expect(node('request.caro').label).toBe('@caro · Tendrás una nueva amistad si aceptas')
  expect(node('submit').disabled).toBe(true)
  await back()
  expect(last().title).toBe('Privacidad')
  await tap('submit')
  await tap('request.caro', 'accept')
  await tap('list.l1.copy', 'none')
  await tap('submit')
  expect(request).toHaveBeenCalledWith('profile/update', expect.objectContaining({ visibility: 'public', reviewed: true, requests: { caro: 'accept' },
    lists: { l1: { version: 7, name: 'Viaje', rule: { ...rule, copy: 'none' } } } }))
})
test('chooses people and explains what each visitor sees', async () => {
  const { tap, node, request, last, state } = setup()
  expect(node('preview').text).toContain('Amigo: Ahora\nSeguidor: nada')
  await tap('audience.now', 'selected')
  await tap('audience.now.find')
  expect(request).toHaveBeenCalledWith('people', { group: 'followers' })
  await tap('audience.now.person.bea')
  expect(node('audience.now.person.bea').end).toBe('check')
  expect(node('audience.now.remove.bea').label).toBe('@bea_1')
  expect(node('preview').text).toContain('@bea_1: nada')
  await tap('visibility', 'public')
  expect(node('preview').text).toContain('@bea_1: Ahora')
  state.privateUntil = 5
  await nextTick()
  expect(node('preview').text).toContain('@bea_1: nada')
  await tap('audience.now.remove.bea')
  expect(last().nodes.some(n => n.key === 'audience.now.remove.bea')).toBe(false)
})
test('removes followers and unblocks at once, keeping the draft', async () => {
  const ana = { id: 'ana', handle: 'ana', rel: {} }
  const { tap, node, client, request, state } = setup({ followers: ['ana'], blocked: [{ id: 'dan', handle: 'dan' }] }, { followers: [ana] })
  await tap('home', true)
  await tap('followers')
  await tap('follower.ana')
  expect(client.mutate).toHaveBeenCalledWith('relationship', { id: 'ana', version: 3, change: 'remove' }, expect.any(String))
  expect(state.notice).toContain('@ana')
  expect(node('follower.ana')).toBeUndefined()
  state.me = { ...state.me, blocked: [{ id: 'dan', handle: 'dan' }] }
  await nextTick()
  await tap('blocked.dan')
  expect(client.mutate).toHaveBeenLastCalledWith('relationship', { id: 'dan', change: 'unblock' }, expect.any(String))
  await tap('submit')
  expect(request).toHaveBeenCalledWith('profile/update', expect.objectContaining({ version: 5, home: true }))
})
test('mentions Discord only where Openfy talks to it', () => {
  expect(setup().node('privateHint').text).toContain('y en Discord')
  for (const platform of ['Android', 'iPhone']) expect(setup({}, {}, platform).node('privateHint').text).not.toContain('Discord')
})
test('offers the newer version after a conflict', async () => {
  const { tap, node, request, state } = setup()
  request.mockRejectedValueOnce(new SocialError('conflict', 'Cambió', 409))
  await tap('home', true)
  await tap('submit')
  expect(node('submit').disabled).toBe(true)
  state.me = { ...state.me, version: 9 }
  await tap('reload')
  expect(node('stale')).toBeUndefined()
  expect(node('home').value).toBe(false)
})
