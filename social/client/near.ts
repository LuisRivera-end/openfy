import { checksum, randomId } from '../shared/vault'
import { readSecure, writeSecure } from './storage'
import type { SocialController } from './controller'
import { accountScope } from './transport'
import { DAY, type VisibleProfile } from '../shared/policy'

export interface SavedEncounter { id: string, type: 'invitation'|'proximity', created: number, own?: string, cancelling?: boolean }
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
  if (!c.transport.auth || key(c) !== initial) return
  await writeSecure(initial, state)
  if (c.transport.auth && key(c) === initial) c.state.inviteRevision++
}
export async function updateInvites(c: SocialController) {
  if (!c.state.me || !c.state.online) return
  const k = key(c)
  // Retractions take priority over issuing codes and resolving saved encounters.
  for (const row of (await load(c)).pending) {
    if (row.cancelling) await sendCancellation(c, k, row)
  }
  const state = await load(c)
  for (const row of state.codes!) {
    if (!c.transport.auth || k !== key(c)) return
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
    if (!c.transport.auth || k !== key(c)) return
    if (!item.cancelling && item.type === 'proximity' && item.own) {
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
  if (state.pending.some(row => row.id === value.id && row.cancelling)) return state.pending
  state.pending = state.pending.filter(row => row.id !== value.id)
  if (!remove) {
    if (state.pending.length >= 30) throw new Error('Descarta un encuentro pendiente antes de guardar otro.')
    state.pending.push(value)
  }
  await store(c, k, state)
  return state.pending
}
async function sendCancellation(c: SocialController, k: string, value: SavedEncounter) {
  if (!c.transport.auth || k !== key(c)) return
  await c.request('invite/cancel', { type: value.type, id: value.id, secret: value.own })
  if (!c.transport.auth || k !== key(c)) return
  const state = await load(c)
  state.pending = state.pending.filter(row => row.id !== value.id || !row.cancelling)
  await store(c, k, state)
}
export async function cancelInvite(c: SocialController, value: SavedEncounter, outgoing = false) {
  // A received QR contains no outgoing consent. Discard it locally without contacting its issuer.
  if (value.type === 'invitation' && !outgoing && !value.cancelling) return rememberInvite(c, value, true)
  const k = key(c)
  const state = await load(c)
  const cancel = { ...value, cancelling: true }
  if (outgoing) {
    for (const row of state.codes!) {
      if ((await checksum('of-qr-1:' + row.secret)).slice(0, 32) === value.id) {
        cancel.own = row.secret
        state.codes = state.codes!.filter(r => r.secret !== row.secret)
        break
      }
    }
  }
  state.pending = [...state.pending.filter(row => row.id !== value.id), cancel]
  await store(c, k, state)
  if (c.state.online || value.cancelling) {
    try { await sendCancellation(c, k, cancel) }
    catch { /* Leave the retraction queued for the next connection or manual retry. */ }
  }
  return pendingFor(c)
}
export async function resolveInvite(c: SocialController, item: SavedEncounter) {
  if (item.cancelling) throw new Error('La cancelación sigue pendiente.')
  if (item.type === 'proximity') {
    if (!item.own) throw new Error('Este encuentro ha caducado.')
    const result = await c.request<{profile?: VisibleProfile}>('invite/mutual',
      { id: item.id, secret: item.own, created: item.created })
    if (!result.profile) throw new Error('Pendiente de que la otra persona confirme y se conecte.')
    return result.profile
  }
  return c.request<VisibleProfile>('invite/redeem', { id: item.id })
}
