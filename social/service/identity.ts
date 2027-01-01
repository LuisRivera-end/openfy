import { emptyGraph, initialMood, privateSignals, DAY } from '../shared/policy'
import { cleanText, record } from '../shared/catalog'
import { ApiError, requireThat, conflict, type Transaction } from './storage'
import { checkName, clearActivity, digest, handleOf, mayReview, save, saveDevice, strictId, token, validSessionError,
  type Body, type Settings, type Context, type Device, type Account, type Identified } from './model'

interface Grant {
  proof: string, expires: number, providerSession?: string, idToken?: string, used?: boolean,
  failure?: 'cancelled'|'provider'|'link'
}
async function firebase(settings: Settings, method: string, data: Body) {
  requireThat(settings.firebaseKey, 'configuration', 'El servicio de cuentas aún no está configurado.', 503)
  const res = await fetch('https://identitytoolkit.googleapis.com/v1/accounts:' + method + '?key=' +
    encodeURIComponent(settings.firebaseKey), { method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify(data), redirect: 'manual' })
  if (!res.ok) throw new ApiError(403, 'credentials', 'No se pudo verificar la identidad. Vuelve a iniciar sesión.')
  return record(await res.json())
}
export function googleAvailable(settings: Settings) {
  return !!(settings.firebaseKey && (settings.googleManaged || settings.googleId && settings.googleSecret))
}
const googleCallback = '/v1/google/return'
const googleAuthorize = 'https://accounts.google.com/o/oauth2/v2/auth'
const managedState = (value: string) => digest('google.firebase:' + value)
const validProviderState = (value: string) => value.length >= 16 && value.length <= 4096 && !/[\u0000-\u001f\u007f]/.test(value)
async function beginManagedGoogle(settings: Settings) {
  const continueUri = settings.origin + googleCallback
  try {
    const data = await firebase(settings, 'createAuthUri', {
      continueUri, providerId: 'google.com', authFlowType: 'CODE_FLOW', oauthScope: 'openid email',
      customParameter: { prompt: 'select_account' },
    })
    requireThat(data.providerId === 'google.com' && typeof data.authUri === 'string' &&
      typeof data.sessionId === 'string' && data.sessionId.length > 0 && data.sessionId.length <= 4096)
    const url = new URL(data.authUri)
    const query = url.searchParams
    const raw = query.get('state') || ''
    requireThat(url.origin === 'https://accounts.google.com' && !url.username && !url.password && !url.hash &&
      ['/o/oauth2/auth', '/o/oauth2/v2/auth'].includes(url.pathname) &&
      ['state','redirect_uri','client_id','response_type'].every(k => query.getAll(k).length === 1) &&
      query.get('redirect_uri') === continueUri && query.get('client_id') && query.get('response_type') === 'code' &&
      validProviderState(raw))
    // The clients allow only Google's v2 authorization endpoint. Keep the provider's state
    // and any PKCE parameters intact. A different, fixed-length handle is used for polling.
    query.set('scope', 'openid email')
    query.set('prompt', 'select_account')
    return { state: await managedState(raw), url: googleAuthorize + '?' + query, providerSession: data.sessionId }
  } catch {
    throw new ApiError(503, 'provider', 'No se pudo iniciar el acceso con Google. Inténtalo de nuevo o usa tu correo.')
  }
}
export async function googleStart(ctx: Context) {
  const { settings, body, now, tx } = ctx
  requireThat(googleAvailable(settings), 'provider', 'Google no está disponible en este servidor.', 503)
  requireThat(typeof body.proof === 'string' && /^[a-f0-9]{64}$/.test(body.proof))
  const expires = now + 300_000
  if (settings.googleManaged) {
    const { state, url, providerSession } = await beginManagedGoogle(settings)
    const key = 'google:' + state
    requireThat(!await tx.get(key), 'provider', 'Repite el acceso con Google.', 503)
    tx.put(key, { proof: body.proof, expires, providerSession }, { expires })
    return { state, url }
  }
  requireThat(settings.googleId && settings.googleSecret)
  const state = token(32)
  tx.put('google:' + state, { proof: body.proof, expires }, { expires })
  const params = new URLSearchParams({ client_id: settings.googleId, response_type: 'code',
    redirect_uri: settings.origin + googleCallback, scope: 'openid email', prompt: 'select_account', state })
  return { state, url: googleAuthorize + '?' + params }
}
export async function googleReturn(tx: Transaction, settings: Settings, params: URLSearchParams) {
  const state = params.get('state') || '', code = params.get('code')
  requireThat(googleAvailable(settings) && params.getAll('state').length === 1 &&
    (settings.googleManaged ? validProviderState(state) : /^[\da-f]{64}$/.test(state)))
  const key = 'google:' + (settings.googleManaged ? await managedState(state) : state)
  const grant = await tx.get<Grant>(key)
  requireThat(grant && !grant.used && grant.expires > tx.now && !!grant.providerSession === !!settings.googleManaged)
  const { providerSession, proof, expires } = grant
  const fail = (failure: NonNullable<Grant['failure']>) => {
    tx.put(key, { proof, expires, used: true, failure }, { expires })
    return false
  }
  const error = params.get('error')
  if (error) return fail(error === 'access_denied' ? 'cancelled' : 'provider')
  requireThat(code && code.length < 4096 && params.getAll('code').length === 1)
  try {
    const result = providerSession
      ? await firebase(settings, 'signInWithIdp', {
        requestUri: settings.origin + googleCallback + '?' + new URLSearchParams({ state, code }),
        sessionId: providerSession, returnSecureToken: true,
      })
      : await exchangeGoogle(settings, code)
    if (result.needConfirmation) return fail('link')
    if (typeof result.idToken !== 'string' || !result.idToken ||
        providerSession && result.providerId !== 'google.com') return fail('provider')
    tx.put(key, { proof, expires, used: true, idToken: result.idToken }, { expires })
  } catch {
    // Complete the handoff without returning a provider error or callback parameters to the browser.
    return fail('provider')
  }
  return true
}
async function exchangeGoogle(settings: Settings, code: string) {
  requireThat(settings.googleId && settings.googleSecret)
  const response = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', redirect: 'manual',
    body: new URLSearchParams({ client_id: settings.googleId, client_secret: settings.googleSecret, code,
      redirect_uri: settings.origin + googleCallback, grant_type: 'authorization_code' }) })
  requireThat(response.ok)
  const google = record(await response.json())
  requireThat(typeof google.id_token === 'string')
  return firebase(settings, 'signInWithIdp', { requestUri: settings.origin + googleCallback,
    postBody: new URLSearchParams({ id_token: google.id_token, providerId: 'google.com' }).toString(), returnSecureToken: true })
}
export async function googlePoll(ctx: Context) {
  const { body, tx, now } = ctx
  requireThat(typeof body.state === 'string' && /^[a-f0-9]{64}$/.test(body.state) && typeof body.secret === 'string')
  const key = 'google:' + body.state
  const grant = await tx.get<Grant>(key)
  requireThat(grant && grant.expires > now && grant.proof === await digest(body.secret), 'signin', 'La ventana de acceso caducó.', 401)
  if (body.cancel === true || grant.failure) {
    tx.remove(key)
    return { failure: grant.failure || 'cancelled' }
  }
  if (!grant.idToken) return { waiting: true }
  tx.remove(key)
  return { idToken: grant.idToken }
}
async function identify(ctx: Context) {
  if (ctx.settings.local) return ctx.settings.local.authenticate(ctx.body, ctx.tx)
  const idToken = ctx.body.idToken
  requireThat(typeof idToken === 'string' && idToken.length <= 12000, 'credentials', 'Confirma tu identidad.', 403)
  const result = await firebase(ctx.settings, 'lookup', { idToken })
  const user = record(Array.isArray(result.users) && result.users[0])
  requireThat(typeof user.localId === 'string' && !user.disabled && user.emailVerified === true,
    'verify', 'Confirma tu correo antes de iniciar sesión.', 403)
  // The provider validated the token above. Require recent sign-in for sensitive changes.
  let authTime = 0
  try {
    const claim = JSON.parse(atob(idToken.split('.')[1]!.replace(/-/g, '+').replace(/_/g, '/')))
    if (claim.sub === user.localId && claim.aud === ctx.settings.firebaseProject &&
      claim.iss === 'https://securetoken.google.com/' + ctx.settings.firebaseProject &&
      Number.isSafeInteger(claim.auth_time)) authTime = claim.auth_time * 1000
  } catch { /* Invalid tokens cannot create a session. */ }
  requireThat(authTime > ctx.now - 300_000 && authTime <= ctx.now + 60_000, 'reauth', 'Vuelve a confirmar tu identidad.', 403)
  const googleLinked = Array.isArray(user.providerUserInfo)
    ? user.providerUserInfo.some(provider => record(provider).providerId === 'google.com') : undefined
  return { uid: 'firebase:' + user.localId, verified: true, googleLinked }
}
// An Openfy account may have two Firebase identities. An email login on one
// cannot rule out Google access through the other one.
function markProvider(a: Account, googleLinked?: boolean) {
  const previous = a.googleLinked
  if (googleLinked === true || a.identities.length === 1 && googleLinked === false) a.googleLinked = googleLinked
  return previous !== a.googleLinked
}
export async function openSession(ctx: Context) {
  const { body, tx, now } = ctx
  const identity = await identify(ctx)
  requireThat(identity.verified)
  const key = 'uid:' + identity.uid
  const id = await tx.get<string>(key)
  let a: Account
  if (!id) {
    if (!ctx.settings.local) {
      const pending = await tx.get<{ expires: number }>(await removalKey(identity.uid))
      if (pending && pending.expires > now)
        throw new ApiError(409, 'deleting', 'Tu perfil ya se eliminó. Completa la baja de este acceso antes de volver a registrarte.')
    }
    if (!body.handle) {
      requireThat(!ctx.settings.local, 'credentials', 'El correo o la contraseña no coinciden.', 403)
      return { needsProfile: true }
    }
    requireThat(body.terms === true, 'terms', 'Acepta las normas de la comunidad para crear el perfil.')
    const handle = handleOf(body.handle)
    requireThat(!await tx.get('alias:' + handle), 'handleTaken', 'Este nombre de usuario ya está en uso.', 409)
    a = { id: token(), identities: [identity.uid], devices: [], handle, name: checkName(body.name || handle, 48), bio: '',
      search: 'name', discover: true, home: false, mode: body.mode === 'advanced' ? 'advanced' : 'automatic', libraryRev: 0,
      privacy: privateSignals(), mood: initialMood(), pending: {}, version: 0, epoch: 1, created: now, suspended: false,
      subscriptions: [], publications: [], visibility: body.visibility === 'public' ? 'public' : 'private', ...emptyGraph() }
    tx.put('alias:' + handle, a.id, { owner: a.id })
    tx.put(key, a.id, { owner: a.id })
  } else {
    const found = await tx.get<Account>('user:' + id)
    requireThat(found && !found.suspended, 'suspended', 'La cuenta no está disponible.', 403)
    a = found
  }
  markProvider(a, identity.googleLinked)
  const secret = token(32)
  const d: Device = { id: token(), owner: a.id, name: cleanText(body.device, 48) || 'Openfy', secret: await digest(secret),
    enabled: true, created: now, verified: now, expires: now + DAY * 30, boot: strictId(body.boot), sequence: 0 }
  const old = await tx.many<Device>(a.devices.map(x => 'device:' + x))
  a.devices = old.filter(x => x.expires > now).map(x => x.id)
  if (a.devices.length >= 16) {
    const removed = a.devices.shift()!
    tx.remove('device:' + removed)
    await clearActivity(tx, a)
  }
  a.devices.push(d.id)
  save(tx, a)
  saveDevice(tx, d)
  return { session: a.id + '.' + d.id + '.' + secret, owner: a.id, device: d.id, mode: a.mode }
}
export async function readSession(ctx: Context, authorization: string | null) {
  if (authorization == null) return
  const m = /^Bearer ([a-f0-9]{32})\.([a-f0-9]{32})\.([a-f0-9]{64})$/.exec(authorization)
  if (!m) return validSessionError()
  const [, owner, device, secret] = m
  await ctx.tx.load(['device:' + device, 'user:' + owner])
  const d = await ctx.tx.get<Device>('device:' + device)
  const a = await ctx.tx.get<Account>('user:' + owner)
  if (!a || !d || a.suspended || d.owner !== a.id || !a.devices.includes(d.id) ||
    d.expires <= ctx.now || d.secret !== await digest(secret!)) return validSessionError()
  ctx.device = d
  ctx.account = a
  ctx.admin = mayReview(a, ctx.settings)
}
export async function reauthenticate(ctx: Identified) {
  const id = await identify(ctx)
  requireThat(id.verified && ctx.account.identities.includes(id.uid), 'credentials', 'Usa la misma cuenta para confirmar.', 403)
  if (markProvider(ctx.account, id.googleLinked)) save(ctx.tx, ctx.account)
  ctx.device.verified = ctx.now
  saveDevice(ctx.tx, ctx.device)
  return { ok: true }
}
export function recent(ctx: Identified) {
  requireThat(ctx.device.verified + 300_000 > ctx.now, 'reauth', 'Vuelve a confirmar tu identidad.', 403)
}
export async function link(ctx: Identified) {
  recent(ctx)
  const id = await identify(ctx)
  const key = 'uid:' + id.uid
  const owner = await ctx.tx.get<string>(key)
  const pending = await ctx.tx.get<{expires: number}>(await removalKey(id.uid))
  if (pending && pending.expires > ctx.now) throw new ApiError(409, 'deleting', 'Completa primero la baja del acceso anterior.')
  if (owner && owner !== ctx.account.id) throw conflict()
  if (!owner) {
    requireThat(ctx.account.identities.length < 2)
    ctx.account.identities.push(id.uid)
    ctx.tx.put(key, ctx.account.id, { owner: ctx.account.id })
  }
  const changed = markProvider(ctx.account, id.googleLinked)
  if (changed || !owner) save(ctx.tx, ctx.account)
  return { ok: true, googleLinked: ctx.account.googleLinked }
}
export async function devices(ctx: Identified) {
  const rows = await ctx.tx.many<Device>(ctx.account.devices.map(id => 'device:' + id))
  return rows.filter(x => x.expires > ctx.now).map(({ id, name, created, enabled }) => ({ id, name, created, enabled }))
}
export async function deviceAction(ctx: Identified) {
  const { account: a, tx, device: d, body } = ctx
  const id = ctx.action === 'logout' ? d.id : strictId(body.id)
  const target = await tx.get<Device>('device:' + id)
  requireThat(target && target.owner === a.id && a.devices.includes(id))
  if (ctx.action === 'device/activity') {
    target.enabled = body.enabled === true
    saveDevice(tx, target)
  } else {
    a.devices = a.devices.filter(x => x !== id)
    tx.remove('device:' + id)
  }
  const active = await tx.get<{device: string}>('activity:' + a.id)
  if (active?.device === id) await clearActivity(tx, a)
  save(tx, a)
  return { ok: true }
}
const removalKey = async (uid: string) => 'removal:' + await digest(uid)
// A provider call cannot participate in a D1 transaction. Revoke the account
// atomically, then clean up the credential. Never persist a token for retries.
function afterRemoval(ctx: Context, key: string, others: number) {
  ctx.afterCommit = async () => {
    try {
      await firebase(ctx.settings, 'delete', { idToken: ctx.body.idToken })
      await ctx.tx.db.batch([['DELETE FROM social_docs WHERE id=?', key]])
      return { deleted: true, pendingIdentities: others }
    } catch {
      return { deleted: true, pendingIdentities: others + 1 }
    }
  }
}
export async function completeRemoval(ctx: Context) {
  requireThat(!ctx.settings.local && ctx.body.confirm === true)
  const identity = await identify(ctx)
  const key = await removalKey(identity.uid)
  const pending = await ctx.tx.get<{ expires: number }>(key)
  requireThat(pending && pending.expires > ctx.now && !await ctx.tx.get('uid:' + identity.uid),
    'credentials', 'No hay ninguna baja pendiente para este acceso.', 403)
  afterRemoval(ctx, key, 0)
}
export async function removeIdentity(ctx: Identified) {
  const identity = await identify(ctx)
  requireThat(ctx.account.identities.includes(identity.uid), 'credentials', 'Confirma la cuenta que quieres eliminar.', 403)
  if (ctx.settings.local) {
    for (const uid of ctx.account.identities) ctx.tx.remove('local:' + uid)
  } else {
    const expires = ctx.now + 30 * DAY
    for (const uid of ctx.account.identities) ctx.tx.put(await removalKey(uid), { expires }, { expires })
    afterRemoval(ctx, await removalKey(identity.uid), ctx.account.identities.length - 1)
  }
}
