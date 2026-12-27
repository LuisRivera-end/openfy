import { checksum, randomId } from '../shared/vault'
import { readSecure, writeSecure } from './storage'
import type { SocialController } from './controller'
import { accountScope } from './transport'
import { DAY, type VisibleProfile } from '../shared/policy'

export interface SavedEncounter { id: string, type: 'invitation'|'proximity', created: number, own?: string }
interface Offline {
  pending: SavedEncounter[]
  codes?: { secret: string, created: number }[]
  issued?: { id: string, expires: number }
}
const key = (c: SocialController) => {
  const owner = c.transport.auth?.owner
  if (!owner) throw new Error('Inicia sesión para conectar con otra persona.')
  return 'pending:' + accountScope(c.transport.origin, owner)
}
async function load(c: SocialController) {
  const state = await readSecure<Offline>(key(c)) ?? { pending: [] } as Offline
  state.pending = state.pending.filter(row => row.created + DAY > Date.now())
  state.codes = (state.codes || []).filter(row => row.created + DAY > Date.now())
  return state
}
async function store(c: SocialController, initial: string, state: Offline) {
  if (c.transport.auth && key(c) === initial) await writeSecure(initial, state)
}
export async function updateInvites(c: SocialController) {
  if (!c.state.me || !c.state.online) return
  const k = key(c)
  const state = await load(c)
  for (const row of state.codes!) {
    await c.request('invite/register', row)
    const current = await load(c)
    current.codes = current.codes!.filter(item => item.secret !== row.secret)
    await store(c, k, current)
  }
  if (!state.issued || state.issued.expires - Date.now() < 300_000) {
    const issued = await c.request<{id: string, expires: number}>('invite/create')
    await store(c, k, { ...await load(c), issued })
  }
  // Only submit encounters the person explicitly saved. Do not store a returned profile here.
  for (const item of state.pending) {
    if (item.type === 'proximity' && item.own) {
      await c.request('invite/mutual', { id: item.id, secret: item.own, created: item.created })
    }
  }
}
export async function offlineHandle() {
  const secret = randomId() + randomId()
  return { id: (await checksum('of-near-1:' + secret)).slice(0, 32), secret }
}
export async function pendingFor(c: SocialController) { return (await load(c)).pending }
export async function getInvite(c: SocialController) {
  const k = key(c)
  const state = await load(c)
  if (state.issued && state.issued.expires > Date.now()) {
    const result = state.issued
    delete state.issued
    await store(c, k, state)
    return result.id
  }
  if (c.state.online && navigator.onLine) {
    try { return (await c.request<{id: string}>('invite/create')).id }
    catch (e) { if (c.state.online) throw e }
  }
  if (state.codes!.length >= 10) throw new Error('Conéctate para activar las invitaciones que ya creaste.')
  const secret = randomId() + randomId()
  state.codes!.push({ secret, created: Date.now() })
  await store(c, k, state)
  return (await checksum('of-qr-1:' + secret)).slice(0, 32)
}
export async function rememberInvite(c: SocialController, value: SavedEncounter, remove = false) {
  const k = key(c)
  const state = await load(c)
  state.pending = state.pending.filter(row => row.id !== value.id)
  if (!remove) {
    if (state.pending.length >= 30) throw new Error('Descarta un encuentro pendiente antes de guardar otro.')
    state.pending.push(value)
  }
  await store(c, k, state)
  return state.pending
}
export async function resolveInvite(c: SocialController, item: SavedEncounter) {
  if (item.type === 'proximity') {
    if (!item.own) throw new Error('Este encuentro ha caducado.')
    const result = await c.request<{profile?: VisibleProfile}>('invite/mutual',
      { id: item.id, secret: item.own, created: item.created })
    if (!result.profile) throw new Error('Pendiente de que la otra persona confirme y se conecte.')
    return result.profile
  }
  return c.request<VisibleProfile>('invite/redeem', { id: item.id })
}
