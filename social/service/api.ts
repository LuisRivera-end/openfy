import { delta } from '../shared/profile-delta'
import { record } from '../shared/catalog'
import { DAY } from '../shared/policy'
import { googleResult, landing } from './landing'
import { activity, changePrivate, status } from './activity'
import { encounter } from './encounters'
import { completeRemoval, deviceAction, devices, googleAvailable, googlePoll, googleReturn, googleStart, link, openSession, readSession, reauthenticate, removeIdentity } from './identity'
import { library } from './library'
import { getMedia, moderation, report, upload } from './media'
import { digest, getAccount, signed, strictId, type Context, type Settings } from './model'
import { people, profileUpdate, relationshipUpdate, removeAccountData, self, visibleProfile } from './people'
import { playlist, publish, subscribe, subscriptions, withdraw } from './playlists'
import { CatalogChanged } from './track-catalog'
import { ApiError, conflict, quota, requireThat, Transaction, unavailable, type Storage } from './storage'

async function execute(c: Context): Promise<unknown> {
  const { tx, action, settings, body } = c
  if (settings.disable?.includes(action.split('/')[0]!) && !['logout','delete','report','playlist/withdraw','media/remove','private','relationship','near/stop','invite/cancel'].includes(action))
    throw new ApiError(503, 'paused', 'Esta función está en pausa. Tu biblioteca sigue en el dispositivo.')
  switch (action) {
    case 'config': return { ...(settings.notify && { events: 1 }), local: !!settings.local, firebase: settings.firebaseKey, google: googleAvailable(settings), version: 1 }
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
    case 'library/commit': return library(c)
    case 'start': return activity(c)
    case 'activity':
    case 'status': {
      const state = await activity(c)
      if (body.withFriends === true && !settings.disable?.includes('people')) {
        // Do not make an activity write depend on the revisions of other listeners.
        // Only read the caller's first page, using the ordinary visibility checks.
        c.afterCommit = async () => {
          try { return { ...state, friends: await people({ ...c, action: 'people', body: { group: 'friends' } }) } }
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
const maxBytes = (action: string) => action === 'library/prepare' ? 9_000_000 :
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
    requireThat(request.headers.get('content-type')?.split(';')[0] === 'application/json')
    const raw = await readBody(request, maxBytes(action))
    const body = record(JSON.parse(raw))
    let c: Context = { tx, now, body, action, settings, admin: false }
    await readSession(c, request.headers.get('Authorization'))
    if (Object.hasOwn(limited, action) && !(c.account && action === 'people' && body.group)) {
      const minute = Math.floor(now / 60_000)
      await quota(db, 'limit:' + minute + ':' + action + ':' + (c.account?.id ?? await digest(minute + '/' + settings.ip)),
        limited[action]!, 1, now + 120_000)
    }
    const op = request.headers.get('x-openfy-operation')
    // Do not cache readable responses, session tokens, device approvals or permission checks.
    const idempotent = !!op && c.account && ['relationship','playlist/publish','playlist/withdraw','library/commit','private','playlist/subscribe'].includes(action)
    const opKey = idempotent ? 'op:' + c.device!.id + ':' + strictId(op) : ''
    const hash = opKey ? await digest(action + '\n' + raw) : ''
    // Two independent authors can publish the same video concurrently. Retry
    // only a changed catalog snapshot or commit, never a stale list, quota
    // charge, credential exchange or account deletion. Each attempt validates
    // the session, source, list version and idempotency record again.
    for (let attempt = 0; ; attempt++) {
      if (attempt) {
        c = { tx: new Transaction(db, now, settings.storageBytes), now, body, action, settings, admin: false }
        await readSession(c, request.headers.get('Authorization'))
      }
      if (opKey) {
        const previous = await c.tx.get<{hash: string, result: unknown, expires?: number}>(opKey)
        if (previous && (previous.expires ?? Infinity) > now) {
          requireThat(previous.hash === hash, 'reused', 'La operación ya se utilizó.', 409)
          if (action === 'private') { signed(c); return result(status(c)) }
          return result(previous.result)
        }
      }
      let data: unknown
      try { data = await execute(c) }
      catch (error) {
        if (!(error instanceof CatalogChanged) || action !== 'playlist/publish') throw error
        if (attempt >= 4) throw conflict()
        continue
      }
      if (opKey) c.tx.put(opKey, { hash, result: data, expires: now + DAY }, { owner: c.account!.id, expires: now + DAY })
      try { await c.tx.commit() }
      catch (error) {
        if (attempt < 4 && (action === 'playlist/publish' || action === 'playlist/withdraw') &&
            error instanceof ApiError && error.code === 'conflict') continue
        throw error
      }
      if (settings.notify) {
        const users = c.tx.changed('user:')
        const lists = c.tx.changed('list:')
        const active = c.tx.changed('activity:')
        if (action === 'delete' && c.account) users.push(c.account.id)
        const sensitive = ['relationship','private','delete','device/activity','device/revoke','logout','moderation/resolve','start'].includes(action)
          || action === 'profile/update' && ('visibility' in body || 'privacy' in body || 'search' in body)
        if (users.length || active.length || lists.length) {
          // A committed mutation must never be replayed because notification failed.
          await settings.notify({ kind: sensitive ? 'access' : lists.length ? 'list' : users.length ? 'account' : 'activity',
            users: [...new Set([...users, ...active])], lists, actor: c.device?.id, privacy: ['private', 'device/activity', 'start'].includes(action) }).catch(() => undefined)
        }
      }
      return result(c.afterCommit ? await c.afterCommit() : data)
    }
  } catch (error) {
    if (error instanceof ApiError) return result({ error: error.code, message: error.message }, error.status)
    if (error instanceof SyntaxError || error instanceof DOMException && error.name === 'InvalidCharacterError')
      return result({ error: 'invalid', message: 'El contenido no es válido.' }, 400)
    return result({ error: 'unavailable', message: 'Servicio no disponible. Los cambios locales se conservan.' }, 503)
  }
}
