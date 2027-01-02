import { ENCOUNTER_MS, DAY, relationship } from '../shared/policy'
import { digest, getAccount, strictId, token, type Identified, type Invitation } from './model'
import { requireThat, unavailable } from './storage'
import { visibleProfile } from './people'

interface Confirmation { owner: string, expires: number, cancelled?: boolean }

// Radio exchanges convey only short-lived opaque IDs. A QR invitation is not a LAN pairing credential.
export async function encounter(ctx: Identified) {
  const { action, account: a, now, tx, body } = ctx
  if (action === 'invite/cancel') {
    const id = strictId(body.id)
    const secret = typeof body.secret === 'string' && /^[0-9a-f]{64}$/.test(body.secret) ? body.secret : ''
    if (body.type === 'proximity') {
      requireThat(secret)
      const own = (await digest('of-near-1:' + secret)).slice(0, 32)
      const k = 'mutual:' + own + ':' + id
      const previous = await tx.get<Confirmation>(k)
      if (!previous || previous.owner === a.id && !previous.cancelled) {
        // An offline upload can arrive after the cancellation. Keep a spent marker
        // even when the original confirmation has not reached this server yet.
        const expires = previous?.expires ?? now + DAY
        tx.put(k, { owner: a.id, expires, cancelled: true }, { owner: a.id, expires })
      }
    } else {
      requireThat(body.type === 'invitation')
      const k = 'enc:' + id
      const previous = await tx.get<Invitation>(k)
      if (previous?.owner === a.id && previous.type === 'invite' && !previous.redeemed) {
        tx.put(k, { ...previous, redeemed: true }, { owner: a.id, expires: previous.expires })
      } else if (!previous && secret && (await digest('of-qr-1:' + secret)).slice(0, 32) === id) {
        const expires = now + DAY
        tx.put(k, { owner: a.id, id, type: 'invite', redeemed: true, opened: now, expires }, { owner: a.id, expires })
      }
    }
    // Never reveal whether a code exists or belongs to somebody else.
    return { ok: true }
  }
  if (action === 'invite/register' || action === 'invite/mutual') {
    requireThat(typeof body.secret === 'string' && /^[0-9a-f]{64}$/.test(body.secret))
    const qr = action === 'invite/register'
    const own = (await digest((qr ? 'of-qr-1:' : 'of-near-1:') + body.secret)).slice(0, 32)
    const created = Number(body.created)
    requireThat(Number.isSafeInteger(created) && created <= now + 300_000 && created + DAY > now,
      'expired', 'El encuentro ha caducado.')
    const expires = Math.min(now, created) + DAY
    if (qr) {
      const registration = 'enc:' + own
      const previous = await tx.get<Invitation>(registration)
      if (previous && previous.owner !== a.id) throw unavailable()
      if (!previous) tx.put(registration, { owner: a.id, id: own, type: 'invite', opened: created, expires }, { owner: a.id, expires })
      return { id: own }
    }
    requireThat(a.discover, 'hidden', 'Activa «Conectar cerca» en Privacidad.', 403)
    const other = strictId(body.id)
    if (own === other) throw unavailable()
    const k = 'mutual:' + own + ':' + other
    const answer = await tx.get<Confirmation>('mutual:' + other + ':' + own)
    const previous = await tx.get<Confirmation>(k)
    if (previous && (previous.cancelled || previous.owner !== a.id || previous.expires <= now)) throw unavailable()
    if (!previous) tx.put(k, {owner: a.id, expires}, {owner: a.id, expires})
    if (!answer || answer.cancelled || answer.expires <= now) return { pending: true }
    const b = await getAccount(tx, answer.owner)
    if (a.id === b.id || !b.discover || !relationship(b, a.id).available) throw unavailable()
    return { profile: await visibleProfile(ctx, b) }
  }
  if (action === 'near/stop') {
    const old = await tx.get<Invitation>('enc:' + strictId(body.id))
    if (old?.owner === a.id && old.type === 'near') tx.remove('enc:' + old.id)
    return { ok: true }
  }
  if (action === 'near/start' || action === 'invite/create') {
    const near = action === 'near/start'
    if (near) requireThat(a.discover, 'hidden', 'Activa «Conectar cerca» en Privacidad.', 403)
    const id = near && typeof body.secret === 'string' && /^[0-9a-f]{64}$/.test(body.secret)
      ? (await digest('of-near-1:' + body.secret)).slice(0, 32) : token()
    const invitation: Invitation = { owner: a.id, id, type: near ? 'near' : 'invite', opened: now,
      expires: now + (near ? ENCOUNTER_MS : DAY) }
    tx.put('enc:' + id, invitation, { owner: a.id, expires: invitation.expires })
    return { id, expires: invitation.expires }
  }
  const id = strictId(body.id)
  const other = await tx.get<Invitation>('enc:' + id)
  if (!other || other.owner === a.id || other.expires <= now) throw unavailable()
  const b = await getAccount(tx, other.owner)
  if (!relationship(b, a.id).available) throw unavailable()
  if (action === 'near/resolve') {
    const caller = await tx.get<Invitation>('enc:' + strictId(body.self))
    if (!caller || !a.discover || !b.discover || caller.owner !== a.id || caller.type !== 'near' ||
      other.type !== 'near' || caller.expires <= now) throw unavailable()
  } else {
    if (other.type !== 'invite' || other.redeemed) throw unavailable()
    // Keep the spent marker up to expiry. A delayed registration must not reopen an offline QR.
    tx.put('enc:' + id, { ...other, redeemed: true }, { owner: other.owner, expires: other.expires })
  }
  return visibleProfile(ctx, b)
}
