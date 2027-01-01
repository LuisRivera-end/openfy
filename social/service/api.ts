import { delta } from '../shared/profile-delta'
import { record } from '../shared/catalog'
import { DAY } from '../shared/policy'
import { googleResult, landing } from './landing'
import { activity, changePrivate, status } from './activity'
import { encounter } from './encounters'
import { completeRemoval, deviceAction, devices, googleAvailable, googlePoll, googleReturn, googleStart, link, openSession, readSession, reauthenticate, removeIdentity } from './identity'
import { library } from './library'
import { getMedia, moderation, report, upload } from './media'
import { digest, getAccount, signed, strictId, type Account, type Context, type Identified, type SharedList, type Settings } from './model'
import { people, profileUpdate, relationshipUpdate, removeAccountData, self, visibleProfile } from './people'
import { playlist, publish, subscribe, subscriptions, summary, withdraw } from './playlists'
import { CatalogChanged } from './track-catalog'
import { ApiError, conflict, quota, requireThat, Transaction, unavailable, type Storage } from './storage'

// inline: accepts the session inside a simple POST, library/save and activity over the event channel.
const configuration = (settings: Settings) => ({ ...(settings.notify && { events: 1 }), inline: 1, local: !!settings.local,
  firebase: settings.firebaseKey, google: googleAvailable(settings), version: 1 })
// Read committed rows again. The write transaction still holds the revisions it replaced.
async function afterwards(c: Context): Promise<Identified> {
  const tx = new Transaction(c.tx.db, c.now)
  const account = await tx.get<Account>('user:' + c.account!.id)
  requireThat(account && c.device, 'session', 'Inicia sesión para continuar.', 401)
  return { ...c, tx, account, device: c.device }
}
// These may return the caller's account with the result, instead of a second request.
const updates = ['relationship','playlist/publish','playlist/withdraw','playlist/subscribe','private','media/upload','media/remove','device/activity','device/revoke','link']
async function withAccount(c: Context, data: unknown) {
  if (c.body.withMe !== true || !c.account || !updates.includes(c.action)) return data
  try {
    const next = await afterwards(c)
    const person = c.action === 'relationship'
      ? await visibleProfile(next, await getAccount(next.tx, c.body.id), true).catch(() => undefined) : undefined
    return { ...record(data), me: await self(next), person }
  } catch { return data } // The client reads its account separately, never repeats the write.
}
async function execute(c: Context): Promise<unknown> {
  const { tx, action, settings, body } = c
  if (settings.disable?.includes(action.split('/')[0]!) && !['logout','delete','report','playlist/withdraw','media/remove','private','relationship','near/stop','invite/cancel'].includes(action))
    throw new ApiError(503, 'paused', 'Esta función está en pausa. Tu biblioteca sigue en el dispositivo.')
  switch (action) {
    case 'config': return configuration(settings)
    case 'google/start': return googleStart(c)
    case 'google/poll': return googlePoll(c)
    case 'login': return openSession(c)
    case 'identity/cleanup': return completeRemoval(c)
    case 'people': return people(c)
    case 'profile': return delta(await visibleProfile(c, await getAccount(tx, body.id), true), body.base, body.tags)
    case 'playlist':
    case 'playlist/copy': return playlist(c)
    case 'media': return getMedia(c)
    case 'report': return report(c)
  }
  signed(c)
  switch (action) {
    case 'me': return self(c)
    case 'reauth': return reauthenticate(c)
    case 'link': return link(c)
    case 'devices': return devices(c)
    case 'logout':
    case 'device/activity':
    case 'device/revoke': return deviceAction(c)
    case 'profile/update': return profileUpdate(c)
    case 'relationship': return relationshipUpdate(c)
    case 'playlist/publish': return publish(c)
    case 'playlist/withdraw': return withdraw(c)
    case 'playlist/subscribe': return subscribe(c)
    case 'subscriptions': return subscriptions(c)
    case 'library/read':
    case 'library/prepare':
    case 'library/save':
    case 'library/commit': return library(c)
    case 'start': {
      const state = await activity(c)
      // One launch request can carry the configuration, the account and its friends.
      if (body.full === true) c.afterCommit = async () => {
        const initial = { ...state, config: configuration(settings) }
        try {
          const next = await afterwards(c)
          const friends = (next.account.home || body.withFriends === true) && !settings.disable?.includes('people')
            ? await people({ ...next, action: 'people', body: { group: 'friends' } }) : undefined
          return { ...initial, me: await self(next), friends }
        } catch { return initial }
      }
      return state
    }
    case 'activity':
    case 'status': {
      const state = await activity(c)
      const outdated = action === 'status' && body.version !== undefined && body.version !== state.version
      const withFriends = body.withFriends === true && !settings.disable?.includes('people')
      if (withFriends || outdated) {
        // Do not make an activity write depend on the revisions of other listeners.
        // Only read the caller's first page, using the ordinary visibility checks.
        c.afterCommit = async () => {
          try {
            const next = outdated ? await afterwards(c) : c
            return { ...state, ...(outdated && { me: await self(next as Identified) }),
              ...(withFriends && { friends: await people({ ...next, action: 'people', body: { group: 'friends' } }) }) }
          }
          catch { return state } // The client retries the read separately, never the write.
        }
      }
      return state
    }
    case 'private': return changePrivate(c)
    case 'near/start':
    case 'near/stop':
    case 'near/resolve':
    case 'invite/create':
    case 'invite/cancel':
    case 'invite/register':
    case 'invite/mutual':
    case 'invite/redeem': return encounter(c)
    case 'media/remove':
    case 'media/upload': return upload(c)
    case 'moderation':
    case 'moderation/evidence':
    case 'moderation/resolve': return moderation(c)
    case 'delete':
      requireThat(body.confirm === c.account.handle, 'confirm', 'Escribe tu nombre de usuario para eliminar tu cuenta.')
      if (body.libraryRev !== undefined && body.libraryRev !== c.account.libraryRev) throw conflict()
      await removeIdentity(c)
      return removeAccountData(c)
    default: throw unavailable()
  }
}

const headers = {
  'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'private, no-store, max-age=0',
  'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'Content-Type,Authorization,X-Openfy-Operation',
  'Access-Control-Allow-Methods': 'POST,OPTIONS', 'Access-Control-Max-Age': '7200', 'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff', 'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'",
}
const result = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers })
const limited: Record<string, number> = { login: 15, 'google/start': 20, reauth: 15, people: 160, report: 10,
  'near/start': 10, 'library/prepare': 12, 'media/upload': 6, 'invite/create': 10, relationship: 70, 'playlist/publish': 50,
  'invite/register': 12, 'invite/mutual': 40, 'invite/cancel': 60, 'invite/redeem': 20, 'near/resolve': 50, link: 10, delete: 5, 'identity/cleanup': 5 }
const maxBytes = (action: string) => action === 'library/prepare' || action === 'library/save' ? 9_000_000 :
  action === 'profile/update' ? 3_000_000 :
  action === 'media/upload' || action === 'playlist/publish' ? 1_900_000 : 160_000

async function readBody(request: Request, maximum: number) {
  const size = Number(request.headers.get('content-length') ?? 0)
  const tooLarge = new ApiError(413, 'tooLarge', 'La solicitud es demasiado grande.')
  if (!Number.isSafeInteger(size) || size < 0 || size > maximum) throw tooLarge
  const reader = request.body?.getReader()
  requireThat(reader)
  const decoder = new TextDecoder('utf-8', { fatal: true })
  let bytes = 0, raw = ''
  try {
    for (;;) {
      const { value, done } = await reader.read()
      if (done) break
      bytes += value.byteLength
      if (bytes > maximum) {
        void reader.cancel().catch(() => undefined)
        throw tooLarge
      }
      raw += decoder.decode(value, { stream: true })
    }
    return raw + decoder.decode()
  } catch (error) {
    if (error instanceof ApiError) throw error
    throw new ApiError(400, 'invalid', 'El contenido no es válido.')
  } finally { reader.releaseLock() }
}
const replayable = ['relationship','playlist/publish','playlist/withdraw','library/commit','private','playlist/subscribe']
// Each of these actions rewrites the account. Keep the last operations there instead of
// one indexed row per operation, and rebuild the answer from the committed state.
async function replay(c: Context) {
  signed(c)
  if (c.action === 'private') return status(c)
  if (c.action === 'library/commit') return { rev: c.account.libraryRev, mode: c.account.mode }
  if (c.action !== 'playlist/publish') return { ok: true }
  const id = await c.tx.get<string>('published:' + c.account.id + ':' + c.body.source)
  const list = id && await c.tx.get<SharedList>('list:' + id)
  if (!list) throw conflict()
  return { ...summary(list, c.account, c.account), source: list.source, rule: list.rule }
}
export async function serveSocial(request: Request, db: Storage, settings: Settings) {
  const url = new URL(request.url)
  const now = settings.now ?? Date.now()
  const tx = new Transaction(db, now, settings.storageBytes)
  try {
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers })
    if (request.method === 'GET' && url.pathname === '/open' && !url.search) return landing()
    if (request.method === 'GET' && url.pathname === '/v1/google/return') {
      const complete = await googleReturn(tx, settings, url.searchParams)
      await tx.commit()
      return googleResult(complete)
    }
    if (request.method !== 'POST' || !url.pathname.startsWith('/v1/')) throw unavailable()
    const action = url.pathname.slice(4)
    const type = request.headers.get('content-type')?.split(';')[0]
    requireThat(type === 'application/json' || type === 'text/plain')
    const input = record(JSON.parse(await readBody(request, maxBytes(action))))
    // A plain-text envelope is a CORS simple request, so browsers send no OPTIONS first.
    // There are no cookies: the session inside the body is the only authority in both formats.
    const plain = type === 'text/plain'
    requireThat(!plain || input.session === undefined || typeof input.session === 'string')
    const body = plain ? record(input.data ?? {}) : input
    const session = plain ? input.session === undefined ? null : 'Bearer ' + input.session : request.headers.get('Authorization')
    let c: Context = { tx, now, body, action, settings, admin: false }
    await readSession(c, session)
    if (Object.hasOwn(limited, action) && !(c.account && action === 'people' && body.group)) {
      const minute = Math.floor(now / 60_000)
      await quota(db, 'limit:' + minute + ':' + action + ':' + (c.account?.id ?? await digest(minute + '/' + settings.ip)),
        limited[action]!, 1, now + 120_000)
    }
    const op = plain ? input.operation : request.headers.get('x-openfy-operation')
    // Do not cache readable responses, session tokens, device approvals or permission checks.
    const opKey = op && c.account && replayable.includes(action) ? strictId(op) : ''
    const hash = opKey ? (await digest(c.device!.id + '\n' + action + '\n' + JSON.stringify(body))).slice(0, 32) : ''
    // Two independent authors can publish the same video concurrently. Retry
    // only a changed catalog snapshot or commit, never a stale list, quota
    // charge, credential exchange or account deletion. Each attempt validates
    // the session, source, list version and idempotency record again.
    for (let attempt = 0; ; attempt++) {
      if (attempt) {
        c = { tx: new Transaction(db, now, settings.storageBytes), now, body, action, settings, admin: false }
        await readSession(c, session)
      }
      if (opKey) {
        const previous = c.account!.ops?.find(([id, , until]) => id === opKey && until > now)
        if (previous) {
          requireThat(previous[1] === hash, 'reused', 'La operación ya se utilizó.', 409)
          return result(await withAccount(c, await replay(c)))
        }
      }
      let data: unknown
      try { data = await execute(c) }
      catch (error) {
        if (!(error instanceof CatalogChanged) || action !== 'playlist/publish') throw error
        if (attempt >= 4) throw conflict()
        continue
      }
      if (opKey) c.account!.ops = [...(c.account!.ops ?? []).filter(([, , until]) => until > now).slice(-7), [opKey, hash, now + DAY]]
      try { await c.tx.commit() }
      catch (error) {
        if (attempt < 4 && (action === 'playlist/publish' || action === 'playlist/withdraw') &&
            error instanceof ApiError && error.code === 'conflict') continue
        throw error
      }
      if (settings.notify) {
        const users = c.tx.changed('user:')
        const lists = c.tx.changed('list:')
        // An ignored update only records its order. Nobody can see a difference.
        const silent = action === 'activity' && 'ignored' in record(data) && !('pausedUntil' in record(data))
        const active = silent ? [] : c.tx.changed('activity:')
        if (action === 'delete' && c.account) users.push(c.account.id)
        const sensitive = ['relationship','private','delete','device/activity','device/revoke','logout','moderation/resolve','start'].includes(action)
          || action === 'profile/update' && ('visibility' in body || 'privacy' in body || 'search' in body)
        if (users.length || active.length || lists.length) {
          // A committed mutation must never be replayed because notification failed.
          await settings.notify({ kind: sensitive ? 'access' : lists.length ? 'list' : users.length ? 'account' : 'activity',
            users: [...new Set([...users, ...active])], lists, actor: c.device?.id, pair: action === 'relationship' || undefined,
            privacy: ['private', 'device/activity', 'start'].includes(action), presence: ['logout', 'device/revoke'].includes(action) || undefined }).catch(() => undefined)
        }
      }
      return result(c.afterCommit ? await c.afterCommit() : await withAccount(c, data))
    }
  } catch (error) {
    if (error instanceof ApiError) return result({ error: error.code, message: error.message }, error.status)
    if (error instanceof SyntaxError || error instanceof DOMException && error.name === 'InvalidCharacterError')
      return result({ error: 'invalid', message: 'El contenido no es válido.' }, 400)
    return result({ error: 'unavailable', message: 'Servicio no disponible. Los cambios locales se conservan.' }, 503)
  }
}
