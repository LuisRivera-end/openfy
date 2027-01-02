import { nextTick, shallowReactive } from 'vue'
import { expect, test, vi } from 'vitest'
import type { SocialController } from '../../social/client/controller'
import { SocialError } from '../../social/client/transport'
import { accessForm } from '../../social/native/forms/access'
import { openForm, type Node } from '../../social/native/forms/model'

function setup(config: object | undefined = { local: false, google: true, firebase: 'fixture', version: 1 }) {
  const state = shallowReactive({ busy: false, error: '', notice: '', locked: false, config } as Record<string, any>)
  const client = {
    state, connect: vi.fn(async () => { await nextTick(); state.config = { local: false, google: true, version: 1 } }),
    signIn: vi.fn<(fields: object) => Promise<boolean>>(async () => true), request: vi.fn(async () => ({ pendingIdentities: 0 })),
    transport: { email: vi.fn(async () => ({ idToken: 'id' })), google: vi.fn() },
    async run(fn: () => Promise<unknown>) {
      if (state.busy) return
      state.busy = true
      state.error = state.notice = ''
      try { return await fn() } catch (e) { state.error = (e as Error).message } finally { state.busy = false }
    },
  }
  const go = vi.fn(), external = vi.fn(), failed = vi.fn(), views: { title: string, nodes: Node[] }[] = []
  const form = openForm(() => accessForm({ client: client as unknown as SocialController, go, external }), v => views.push(v as never), failed)
  const settle = async () => { for (let i = 0; i < 8; i++) await nextTick() }
  const last = () => views[views.length - 1]!
  const node = (key: string) => last().nodes.find(n => n.key === key)
  return { state, client, go, external, failed, views, form, settle, last, node }
}

test('describes access with native controls and no handlers in the message', () => {
  const { last, node } = setup()
  expect(last().title).toBe('Inicia sesión')
  expect(last().nodes.map(n => n.key)).toEqual(['google', 'email', 'password', 'submit', 'switch', 'reset', 'verify'])
  expect(node('google')).toEqual({ kind: 'button', key: 'google', label: 'Continuar con Google', tone: 'outline', disabled: false })
})
test('connects after the command that opened it releases the controller', async () => {
  const state = shallowReactive({ busy: true, error: '', notice: '' } as Record<string, any>)
  const connect = vi.fn(async () => { state.config = { local: false } })
  const client = { state, connect, async run(fn: () => Promise<unknown>) {
    if (state.busy) return
    state.busy = true
    try { return await fn() } finally { state.busy = false }
  } }
  const form = openForm(() => accessForm({ client: client as unknown as SocialController, go: vi.fn(), external: vi.fn() }), vi.fn(), vi.fn())
  expect(connect).not.toHaveBeenCalled()
  state.busy = false
  await nextTick()
  expect(connect).toHaveBeenCalledOnce()
  form.close()
})
test('echoes the last keystroke and signs in', async () => {
  const { form, node, client, settle, go, views } = setup()
  form.receive({ key: 'email', seq: 3, value: 'ana@example.test' })
  expect(node('email')).toMatchObject({ value: 'ana@example.test', seq: 3 })
  form.receive({ key: 'password', seq: 1, value: 'segura-123' })
  expect(node('password')).toMatchObject({ seq: 1 })
  expect(node('password')).not.toHaveProperty('value')
  form.receive({ key: 'submit' })
  form.receive({ key: 'submit' })
  await settle()
  expect(client.transport.email).toHaveBeenCalledOnce()
  expect(client.transport.email).toHaveBeenCalledWith(expect.anything(), 'ana@example.test', 'segura-123', 'login')
  expect(node('password')).toMatchObject({ value: '', seq: 1 })
  expect(JSON.stringify(views)).not.toContain('segura-123')
  expect(go).toHaveBeenCalledWith('mine')
})
test('a new identity creates a profile only after accepting the rules', async () => {
  const { form, node, client, settle, state, last, go } = setup()
  client.signIn.mockResolvedValueOnce(false)
  form.receive({ key: 'email', value: 'ana@example.test' })
  form.receive({ key: 'password', value: 'segura-123' })
  form.receive({ key: 'submit' })
  await settle()
  expect(last().title).toBe('Crea tu perfil')
  expect(node('password')).toBeUndefined()
  form.receive({ key: 'handle', value: 'ana_1' })
  form.receive({ key: 'visibility', value: 'otra' })
  form.receive({ key: 'submit' })
  await settle()
  expect(state.error).toBe('Lee y acepta las normas para crear tu perfil.')
  form.receive({ key: 'terms', value: true })
  form.receive({ key: 'submit' })
  await settle()
  expect(client.signIn).toHaveBeenLastCalledWith({ idToken: 'id', handle: 'ana_1', name: '', visibility: 'private', mode: 'automatic', terms: true, register: false })
  expect(go).toHaveBeenCalledWith('mine')
})
test('offers to finish a pending removal', async () => {
  const { form, client, settle, last, state } = setup()
  client.signIn.mockRejectedValueOnce(new SocialError('deleting', 'Baja pendiente.', 409))
  form.receive({ key: 'email', value: 'ana@example.test' })
  form.receive({ key: 'password', value: 'segura-123' })
  form.receive({ key: 'submit' })
  await settle()
  expect(last().nodes.map(n => n.key)).toEqual(['removal', 'remove', 'cancel'])
  form.receive({ key: 'remove' })
  await settle()
  expect(client.request).toHaveBeenCalledWith('identity/cleanup', { idToken: 'id', confirm: true })
  expect(state.notice).toBe('Se eliminó el acceso de Openfy.')
})
test('Google opens outside and closing the form cancels the wait', async () => {
  const { form, client, settle, node, external, views } = setup()
  let cancelled = () => false
  client.transport.google.mockImplementation((open: (url: string) => void, stop: () => boolean) => {
    open('https://accounts.google.com/o/oauth2/v2/auth?state=x')
    cancelled = stop
    return new Promise(() => {})
  })
  form.receive({ key: 'google' })
  await settle()
  expect(external).toHaveBeenCalledOnce()
  expect(node('cancelGoogle')).toBeDefined()
  expect(cancelled()).toBe(false)
  const count = views.length
  form.close()
  expect(cancelled()).toBe(true)
  form.receive({ key: 'email', value: 'x' })
  await settle()
  expect(views).toHaveLength(count)
})
test('connects by itself and then shows the access', async () => {
  const { client, settle, last } = setup(null as never)
  expect(last().nodes[0]).toMatchObject({ key: 'state', text: 'Preparando el acceso…' })
  await settle()
  expect(client.connect).toHaveBeenCalledOnce()
  expect(last().nodes[0]!.key).toBe('google')
})
