import { nextTick, shallowReactive } from 'vue'
import { afterEach, expect, test, vi } from 'vitest'
import sharp from 'sharp'
import contract from '../fixtures/social-crop-contract.json'
import { cropRect, moveCrop } from '../../social/client/crop'
import type { SocialController } from '../../social/client/controller'
import { SocialError } from '../../social/client/transport'
import { emptyCatalog } from '../../social/shared/catalog'
import { editForm } from '../../social/native/forms/edit'
import { openForm, type Node, type View } from '../../social/native/forms/model'

vi.mock('../../social/client/media', () => ({ rememberUpload: vi.fn(async () => {}) }))
afterEach(() => { vi.useRealTimers() })
const song = (n: number, duration = 200) => ({ videoId: 'video-' + String(n).padStart(5, '0'), title: 'Canción ' + n, artists: ['Artista'], album: null, artwork: null, duration })
function setup(extra: object = {}) {
  const songs = Array.from({ length: 45 }, (_, i) => song(i))
  const cloud = { ...emptyCatalog(), songs, favorites: songs.map(s => 'youtube:' + s.videoId) }
  const me = { id: 'owner', handle: 'prueba', name: 'Prueba', bio: '', version: 3, moderator: true, pendingMedia: [], ...extra }
  const state = shallowReactive({ busy: false, error: '', notice: '', foreground: true, lost: false, otherLibrary: false, cloud, local: emptyCatalog(), me } as Record<string, any>)
  const scrub = vi.fn(), stop = vi.fn(), preview = vi.fn((..._: any[]) => Object.assign(stop, { scrub }))
  const request = vi.fn<(action: string, data: any) => Promise<any>>(async (_, data) => ({ ...state.me, ...data, version: 4 }))
  const client = {
    state, request, transport: { auth: { owner: 'owner' } },
    refresh: vi.fn(async (next?: object) => { if (next) state.me = next }),
    host: { preview, searchSongs: vi.fn(async () => ({ songs: [song(900)], nextCursor: null })) },
    async run(fn: () => Promise<unknown>) {
      if (state.busy) return
      state.busy = true
      state.error = state.notice = ''
      try { return await fn() } catch (e) { state.error = (e as Error).message } finally { state.busy = false }
    },
  }
  const go = vi.fn(), pick = vi.fn(), views: View[] = []
  const form = openForm(() => editForm({ client: client as unknown as SocialController, go, external: vi.fn(), pick }), v => views.push(v as View), e => { throw e })
  const settle = async () => { for (let i = 0; i < 12; i++) await nextTick() }
  const last = () => views[views.length - 1]!
  const node = (key: string) => [...last().nodes, ...last().sheet?.nodes ?? []].find(n => n.key === key) as Node & Record<string, any>
  const tap = async (key: string, value?: unknown) => { form.receive({ key, value }); await settle() }
  return { state, client, request, go, pick, form, settle, last, node, tap, preview, scrub, stop }
}

test('saves the profile and returns to it', async () => {
  const { tap, request, go, state } = setup()
  await tap('name', 'Nuevo nombre')
  await tap('submit')
  expect(request).toHaveBeenCalledWith('profile/update', { version: 3, handle: 'prueba', name: 'Nuevo nombre', bio: '', mood: undefined, anthem: null })
  expect(go).toHaveBeenCalledWith('mine')
  expect(state.notice).toBe('Cambios guardados.')
})
test('rejects an invalid name or handle without calling the service', async () => {
  const { tap, request, state } = setup()
  await tap('handle', 'a b')
  await tap('submit')
  expect(state.error).toContain('3 a 24')
  await tap('name', '  ')
  await tap('submit')
  expect(state.error).toBe('Escribe un nombre visible.')
  expect(request).not.toHaveBeenCalled()
})
test('offers the newer version after a conflict', async () => {
  const { tap, request, node, state } = setup()
  request.mockRejectedValueOnce(new SocialError('conflict', 'Cambió', 409))
  await tap('name', 'Local')
  await tap('submit')
  expect(node('stale')).toBeTruthy()
  state.me = { ...state.me, name: 'Remoto', version: 9 }
  await tap('reload')
  expect(node('name').value).toBe('Remoto')
  expect(node('stale')).toBeUndefined()
})
test('chooses, crops and uploads a picture', async () => {
  const { tap, request, pick, last, node, form, state } = setup()
  await tap('portrait', 'avatar')
  expect(last().sheet).toMatchObject({ key: 'menu', title: 'Foto de perfil' })
  expect(node('mediaView').disabled).toBe(true)
  await tap('mediaPick')
  expect(pick).toHaveBeenCalledWith('avatar')
  expect(last().sheet).toBeUndefined()
  await tap('@picked', { animated: false })
  expect(node('mediaCrop')).toMatchObject({ kind: 'crop', media: 'avatar', label: 'Guardar foto' })
  await tap('@encoding')
  expect(last().sheet?.locked).toBe(true)
  form.back()
  expect(last().sheet?.key).toBe('crop')
  const picture = await sharp({ create: { width: 256, height: 256, channels: 3, background: '#208060' } }).jpeg().withExif({ IFD0: { Artist: 'privado' } }).toBuffer()
  request.mockResolvedValueOnce({ id: 'new', pending: false, me: { ...state.me, version: 5, avatar: { id: 'new' } } })
  await tap('@encoded', { parts: [picture.toString('base64')], poster: null, fps: 1, owner: 'other' })
  const sent = request.mock.calls.find(([action]) => action === 'media/upload')![1]
  expect(sent).toEqual({ kind: 'avatar', parts: [expect.any(String)], poster: undefined, fps: 1, withMe: true })
  expect(picture.includes('privado')).toBe(true)
  expect(Buffer.from(sent.parts[0], 'base64').includes('privado')).toBe(false)
  expect(last().sheet).toBeUndefined()
  expect(node('portrait').avatar).toBe('new')
})
test('keeps the cropper open when the file cannot be prepared', async () => {
  const { tap, request, last, node, state } = setup()
  await tap('portrait', 'banner')
  await tap('@picked', { error: 'format' })
  expect(state.error).toContain('65 MB')
  expect(last().sheet).toBeUndefined()
  await tap('@picked', { animated: true })
  expect(node('mediaClip')).toBeTruthy()
  await tap('@encoding')
  await tap('@encoded', { error: 'detail' })
  expect(node('mediaError').text).toContain('recorte más corto')
  await tap('@encoded', { parts: ['AAAA'], fps: 1 })
  await tap('@encoding')
  await tap('@encoded', { parts: [], fps: 1 })
  expect(request).not.toHaveBeenCalled()
  expect(last().sheet?.locked).toBe(false)
})
test('asks before removing a picture', async () => {
  const { tap, request, last } = setup({ avatar: { id: 'old' } })
  await tap('portrait', 'avatar')
  await tap('mediaRemove')
  expect(request).not.toHaveBeenCalled()
  await tap('mediaDelete')
  expect(request).toHaveBeenCalledWith('media/remove', { kind: 'avatar', withMe: true })
  expect(last().sheet).toBeUndefined()
})
test('pages the library and picks a fragment', async () => {
  const { tap, last, node, preview, scrub, stop, form } = setup()
  await tap('song')
  await tap('group:favorites')
  const songs = () => last().sheet!.nodes.filter(n => n.key.startsWith('song:')).length
  expect(songs()).toBe(40)
  await tap('songMore')
  expect(songs()).toBe(45)
  await tap('song:video-00003')
  expect(node('songClip')).toMatchObject({ value: 0, max: 170, length: 30, shown: '0:00 – 0:30' })
  await tap('songPlay')
  expect(preview).toHaveBeenCalled()
  await tap('songClip', { start: 61.4, held: true })
  await tap('songClip', { start: 400, held: false })
  expect(scrub.mock.calls).toEqual([[undefined], [170]])
  await tap('songUse')
  expect(stop).toHaveBeenCalled()
  expect(last().sheet).toBeUndefined()
  expect(node('song').detail).toBe('Artista · 2:50 – 3:20')
  await tap('song')
  form.back()
  expect(last().sheet).toBeUndefined()
})
test('searches the catalogue after a pause', async () => {
  vi.useFakeTimers()
  const { tap, client, node } = setup()
  await tap('song')
  await tap('songQuery', 'zz')
  expect(client.host.searchSongs).not.toHaveBeenCalled()
  await vi.advanceTimersByTimeAsync(400)
  expect(client.host.searchSongs).toHaveBeenCalledWith('zz', undefined)
  expect(node('song:video-00900')).toBeTruthy()
})
test('shows the background only without a banner', async () => {
  const mood = { color: '#2db997', effect: 'still', speed: 1, intensity: 65 }
  const { tap, node } = setup({ mood })
  expect(node('speed')).toBeUndefined()
  await tap('effect', 'aurora')
  await tap('speed', 2.3)
  await tap('color', 'rojo')
  expect(node('speed').value).toBe(2.25)
  expect(node('color').value).toBe('#2db997')
  expect(setup({ mood, banner: { id: 'b' } }).node('color')).toBeUndefined()
})
test('crops with the same rectangle as the native apps', () => {
  for (const { size, view, crop, rect, move } of contract.cases) {
    expect(Object.values(cropRect(size[0]!, size[1]!, view[0]!, view[1]!, crop)).map(n => +n.toFixed(6))).toEqual(rect)
    const next = moveCrop(size[0]!, size[1]!, view[0]!, view[1]!, crop, move.zoom, move.from, move.to)
    expect([next.x, next.y, next.zoom].map(n => +n.toFixed(6))).toEqual(move.result)
  }
})
