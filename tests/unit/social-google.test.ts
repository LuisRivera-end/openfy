import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { serveSocial } from '../../social/service/api'
import { openLocal } from '../../social/service/local'
import { digest, token, type Settings } from '../../social/service/model'
import { Transport } from '../../social/client/transport'

const origin = 'https://openfy-social.example.test'
const callback = origin + '/v1/google/return'
const secret = token(32)
const oauthState = 'opaque/state+from-provider=='
const providerSession = 'private-provider-session'
let options: Settings
let database: ReturnType<typeof openLocal>
const outbound = vi.fn<typeof fetch>()

beforeEach(() => {
  options = { origin, googleManaged: true, firebaseKey: 'fixture', firebaseProject: 'fixture', now: 1_800_000_000_000 }
  database = openLocal()
  vi.stubGlobal('fetch', outbound.mockReset())
})
afterEach(() => {
  vi.unstubAllGlobals()
  database.db.close()
})

function route(request: Request) {
  return serveSocial(request, database.storage, options)
}
async function post(path: string, body: object = {}, code = 200) {
  const response = await route(new Request(origin + '/v1/' + path, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body),
  }))
  expect(response.status).toBe(code)
  return response.json()
}
function grant(state = oauthState) {
  const query = new URLSearchParams({
    response_type: 'code', client_id: 'test-client', redirect_uri: callback, scope: 'openid email', state,
  })
  return { authUri: 'https://accounts.google.com/o/oauth2/auth?' + query, providerId: 'google.com', sessionId: providerSession }
}
function finish(state = oauthState) {
  return route(new Request(callback + '?' + new URLSearchParams({ code: 'test-code', state })))
}
function pending() {
  return database.db.prepare("SELECT data FROM social_docs WHERE id LIKE 'google:%'").all()
}

test('the provider is opt-in and a partial manual configuration never advertises it', async () => {
  options.googleManaged = false
  options.googleId = 'client'
  expect((await post('config')).google).toBe(false)
  expect((await post('google/start', { proof: await digest(secret) }, 503)).error).toBe('provider')
  expect(outbound).not.toHaveBeenCalled()
})

test('managed Google checks the response, callback and provider before opening a handoff', async () => {
  const response = grant()
  const wrong = [
    { ...response, providerId: 'another' }, { ...response, sessionId: '' }, grant(''),
    { ...response, authUri: response.authUri.replace('accounts.google.com', 'example.test') },
    { ...response, authUri: response.authUri.replace('response_type=code', 'response_type=token') },
    { ...response, authUri: response.authUri.replace(encodeURIComponent(callback), encodeURIComponent(origin + '/open')) },
    { ...response, authUri: response.authUri + '&redirect_uri=' + encodeURIComponent(callback) },
  ]
  for (const value of wrong) {
    outbound.mockResolvedValueOnce(Response.json(value))
    const result = await post('google/start', { proof: await digest(secret) }, 503)
    expect(result.error).toBe('provider')
  }
  expect(pending()).toHaveLength(0)
})

test('only the initiating client can retrieve the result and provider data expires with the handoff', async () => {
  outbound.mockResolvedValueOnce(Response.json(grant()))
  const attempt = await post('google/start', { proof: await digest(secret) })
  const auth = new URL(attempt.url)
  expect(auth.origin + auth.pathname).toBe('https://accounts.google.com/o/oauth2/v2/auth')
  expect(auth.searchParams.get('state')).toBe(oauthState)
  expect(attempt.state).toMatch(/^[\da-f]{64}$/)
  expect(JSON.stringify(attempt)).not.toContain(providerSession)
  expect((await finish(attempt.state)).status).toBe(400)
  expect(outbound).toHaveBeenCalledTimes(1)
  outbound.mockResolvedValueOnce(Response.json({ idToken: 'result', providerId: 'google.com' }))
  const done = await finish()
  expect(done.status).toBe(200)
  expect(await done.text()).not.toMatch(/private-provider-session|test-code|opaque\/state|result/)
  const exchange = JSON.parse(String(outbound.mock.calls[1]![1]!.body))
  expect(exchange.sessionId).toBe(providerSession)
  expect(new URL(exchange.requestUri).searchParams.get('state')).toBe(oauthState)
  expect(JSON.stringify(pending())).not.toContain(providerSession)
  expect((await finish()).status).toBe(400)
  await post('google/poll', { state: attempt.state, secret: token() }, 401)
  expect(await post('google/poll', { state: attempt.state, secret })).toEqual({ idToken: 'result' })
  expect(pending()).toHaveLength(0)
  await post('google/poll', { state: attempt.state, secret }, 401)
  outbound.mockResolvedValueOnce(Response.json(grant('another-state-from-google')))
  const later = await post('google/start', { proof: await digest(secret) })
  options.now! += 300_000
  expect((await finish('another-state-from-google')).status).toBe(400)
  await post('google/poll', { state: later.state, secret }, 401)
  expect(outbound).toHaveBeenCalledTimes(3)
})

test('a provider mismatch after consent never signs the caller in', async () => {
  outbound.mockResolvedValueOnce(Response.json(grant()))
  const attempt = await post('google/start', { proof: await digest(secret) })
  outbound.mockResolvedValueOnce(Response.json({ idToken: 'unusable', providerId: 'other' }))
  expect((await finish()).status).toBe(200)
  expect(JSON.stringify(pending())).not.toContain('unusable')
  expect(await post('google/poll', { state: attempt.state, secret })).toEqual({ failure: 'provider' })
  expect(pending()).toHaveLength(0)
})

test('a check cut off while the app is suspended never discards the consent', async () => {
  vi.useFakeTimers()
  try {
    const replies: (object | 'cut')[] = [{ state: 'handle', url: 'https://accounts.google.com/o/oauth2/v2/auth?state=x' },
      'cut', 'cut', { waiting: true }, { idToken: 'result' }]
    outbound.mockImplementation(async () => {
      const reply = replies.shift()!
      if (reply === 'cut') throw new TypeError('The network connection was lost.')
      return Response.json(reply)
    })
    const open = vi.fn()
    const access = new Transport(origin).google(open, () => false)
    const result = expect(access).resolves.toEqual({ idToken: 'result' })
    await vi.waitFor(() => expect(open).toHaveBeenCalled())
    await vi.advanceTimersByTimeAsync(30_000)
    await result
    expect(open).toHaveBeenCalledTimes(1)
    expect(replies).toHaveLength(0)
  } finally { vi.useRealTimers() }
})

test('an answer that rejects the handoff still ends the wait, and so does cancelling without a connection', async () => {
  vi.useFakeTimers()
  try {
    const start = { state: 'handle', url: 'https://accounts.google.com/o/oauth2/v2/auth?state=x' }
    outbound.mockResolvedValueOnce(Response.json(start))
      .mockResolvedValueOnce(Response.json({ error: 'signin', message: 'La ventana de acceso caducó.' }, { status: 401 }))
    const open = vi.fn()
    const rejected = expect(new Transport(origin).google(open, () => false)).rejects.toThrow('La ventana de acceso caducó.')
    await vi.waitFor(() => expect(open).toHaveBeenCalledTimes(1))
    await vi.advanceTimersByTimeAsync(5_000)
    await rejected
    expect(outbound).toHaveBeenCalledTimes(2)
    let cancelled = false
    outbound.mockReset().mockResolvedValueOnce(Response.json(start)).mockRejectedValue(new TypeError('offline'))
    const stopped = expect(new Transport(origin).google(open, () => cancelled)).rejects.toThrow('Se canceló el acceso con Google.')
    await vi.waitFor(() => expect(open).toHaveBeenCalledTimes(2))
    await vi.advanceTimersByTimeAsync(5_000)
    cancelled = true
    await vi.advanceTimersByTimeAsync(5_000)
    await stopped
  } finally { vi.useRealTimers() }
})
