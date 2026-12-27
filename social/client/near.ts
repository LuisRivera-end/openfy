import { checksum, randomId } from '../shared/vault'
import { readSecure, writeSecure } from './storage'
import type { SocialController } from './controller'
import type { VisibleProfile } from '../shared/policy'
import { SocialError } from './transport'
export interface SavedEncounter { id: string, type: 'invitation'|'proximity', created: number, own?: string }
interface Offline { secret?: string, pending: SavedEncounter[], issued?: {id: string, expires: number} }
const key = (c: SocialController) => 'pending:' + c.state.me!.id
async function load(c: SocialController) {
  const state = await readSecure<Offline>(key(c)) ?? { pending: [] }
  state.pending = state.pending.filter(row => row.created + 86_400_000 > Date.now())
  return state
}
export async function updateInvites(c: SocialController) {
  if (!c.state.me || !c.state.online) return
  const k = key(c)
  const state = await load(c)
  if (state.secret) {
    await c.request('invite/register', { secret: state.secret })
  }
  if (!state.issued || state.issued.expires - Date.now() < 300_000) state.issued = await c.request('invite/create')
  if (c.state.me && key(c) === k) await writeSecure(k, state)
}
export async function offlineHandle(c: SocialController) {
  const state = await load(c)
  if (!state.secret) {
    state.secret = randomId() + randomId()
    await writeSecure(key(c), state)
  }
  return (await checksum('of-near-1:' + state.secret)).slice(0, 32)
}
export async function pendingFor(c: SocialController) { return (await load(c)).pending }
export async function getInvite(c: SocialController) {
  const state = await load(c)
  if (state.issued && state.issued.expires > Date.now()) {
    const result = state.issued
    delete state.issued
    await writeSecure(key(c), state)
    return result.id
  }
  if (!c.state.online || !navigator.onLine) return offlineHandle(c)
  return (await c.request<{id: string}>('invite/create')).id
}
export async function rememberInvite(c: SocialController, value: SavedEncounter, remove = false) {
  const state = await load(c)
  state.pending = state.pending.filter(row => row.id !== value.id)
  if (!remove && state.pending.length < 30) state.pending.push(value)
  await writeSecure(key(c), state)
  return state.pending
}
export async function resolveInvite(c: SocialController, item: SavedEncounter) {
  if (item.type === 'proximity') {
    const state = await load(c)
    if (!state.secret) throw new Error('Este encuentro ha caducado.')
    const result = await c.request<{profile?: VisibleProfile}>('invite/mutual', { id: item.id, secret: state.secret })
    if (!result.profile) throw new Error('Pendiente de que la otra persona confirme y se conecte.')
    return result.profile
  }
  return c.request<VisibleProfile>('invite/redeem', { id: item.id })
}
