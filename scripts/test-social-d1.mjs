// Exercise the production Worker entry point in workerd. All identities and catalog items are synthetic.
// Miniflare intercepts every outgoing request. No account, credentials or remote database are used.
import assert from 'node:assert/strict'
import { createHash, randomBytes } from 'node:crypto'
import { createRequire } from 'node:module'
import { readFile } from 'node:fs/promises'
import { resolve } from 'node:path'
import { build } from 'esbuild'
import { runDay } from './social-d1-day.mjs'
import { verifyPublicService } from './configure-social.mjs'

const require = createRequire(import.meta.url)
const { Miniflare, Response: WorkerResponse, convertV4MiniflareOptions = options => options } =
  require(process.argv[2] ? resolve(process.argv[2]) : 'miniflare')
const origin = 'https://social.example.test'
const script = await build({ entryPoints: ['scripts/social-d1-probe.mjs'], bundle: true, write: false,
  plugins: [{ name: 'clock', setup(plugin) {
    plugin.onLoad({ filter: /[\\/]social[\\/]service[\\/]api\.ts$/ }, async ({ path }) => ({
      contents: (await readFile(path, 'utf8')).replace('settings.now ?? Date.now()', 'settings.now ?? globalThis.socialTestNow()'), loader: 'ts',
    }))
    plugin.onLoad({ filter: /[\\/]social[\\/]service[\\/]live\.ts$/ }, async ({ path }) => ({
      contents: (await readFile(path, 'utf8')).replaceAll('Date.now()', 'globalThis.socialTestNow()'), loader: 'ts',
    }))
  } }], platform: 'browser', format: 'esm', target: 'es2022' })
const fixture = JSON.parse(await readFile('tests/fixtures/social-contract.json', 'utf8'))
const hex = () => randomBytes(16).toString('hex')
const digest = x => createHash('sha256').update(x).digest('hex')
const tokens = new Map()
const managed = process.argv.includes('--firebase-google')
const pendingGoogle = new Map()
let failRemoval = false
const operatorUid = 'fixture-private-operator-id'
let googleAccount = operatorUid
function provider(user, age = 0, project = 'fixture') {
  const claim = Buffer.from(JSON.stringify({ sub: user, aud: project, iss: 'https://securetoken.google.com/' + project,
    auth_time: Math.floor((simulation.time || Date.now())/1000) - age })).toString('base64url')
  const key = 'test.' + claim + '.' + hex()
  tokens.set(key, user)
  return key
}
const events = process.argv.includes('--events')
const service = new Miniflare(convertV4MiniflareOptions({
  name: 'openfy-social',
  script: script.outputFiles[0].text,
  modules: true, compatibilityDate: '2026-06-01',
  ...(events && { durableObjects: { LIVE: { className: 'SocialLive', useSQLite: true } } }),
  d1Databases: ['SOCIAL'], bindings: {
    SOCIAL_ORIGIN: origin, FIREBASE_API_KEY: 'fixture', FIREBASE_PROJECT_ID: 'fixture', MODERATOR_FIREBASE_UID: operatorUid,
    ...(managed ? { GOOGLE_AUTH_MODE: 'firebase' } : { GOOGLE_CLIENT_ID: 'mock-client', GOOGLE_CLIENT_SECRET: 'mock-value' }),
  },
  outboundService: async request => {
    const url = new URL(request.url)
    assert.equal(request.method, 'POST')
    if (url.hostname === 'oauth2.googleapis.com' && url.pathname === '/token') {
      assert.equal(managed, false)
      const body = new URLSearchParams(await request.text())
      assert.equal(body.get('code'), 'synthetic')
      assert.equal(body.get('redirect_uri'), origin + '/v1/google/return')
      return WorkerResponse.json({ id_token: 'fixture-google' })
    }
    assert.equal(url.hostname, 'identitytoolkit.googleapis.com')
    const input = await request.json()
    if (url.pathname.endsWith('createAuthUri')) {
      assert.equal(managed, true)
      assert.equal(input.providerId, 'google.com')
      assert.equal(input.authFlowType, 'CODE_FLOW')
      assert.equal(input.continueUri, origin + '/v1/google/return')
      const sessionId = 'session-' + hex()
      const state = 'provider/' + hex() + '+='
      pendingGoogle.set(state, sessionId)
      const params = new URLSearchParams({ state, client_id: 'mock-client', redirect_uri: input.continueUri,
        response_type: 'code', scope: input.oauthScope, prompt: input.customParameter.prompt })
      return WorkerResponse.json({ providerId: 'google.com', sessionId,
        authUri: 'https://accounts.google.com/o/oauth2/auth?' + params })
    }
    if (url.pathname.endsWith('signInWithIdp')) {
      if (managed) {
        const requestUri = new URL(input.requestUri)
        assert.equal(requestUri.origin + requestUri.pathname, origin + '/v1/google/return')
        assert.equal(requestUri.searchParams.get('code'), 'synthetic')
        const state = requestUri.searchParams.get('state')
        assert.ok(pendingGoogle.has(state))
        assert.equal(input.sessionId, pendingGoogle.get(state))
        assert.equal(input.returnSecureToken, true)
        assert.equal(input.postBody, undefined)
        pendingGoogle.delete(state)
        return WorkerResponse.json({ providerId: 'google.com', idToken: provider(googleAccount) })
      }
      assert.equal(new URLSearchParams(input.postBody).get('id_token'), 'fixture-google')
      return WorkerResponse.json({ idToken: provider(googleAccount) })
    }
    const uid = tokens.get(input.idToken)
    if (!uid) return WorkerResponse.json({}, { status: 403 })
    if (url.pathname.endsWith('lookup'))
      return WorkerResponse.json({ users: [{ localId: uid, email: uid + '@example.test', emailVerified: uid !== 'unverified',
        providerUserInfo: [{ providerId: uid === googleAccount ? 'google.com' : 'password' }] }] })
    if (url.pathname.endsWith('delete')) {
      if (failRemoval) return WorkerResponse.json({}, { status: 503 })
      tokens.delete(input.idToken)
      return WorkerResponse.json({})
    }
    throw Error('Unexpected provider request')
  },
}))
let count = 0
const measures = new Map()
// The current client puts the session in a plain-text body. --previous-client sends the headers of earlier ones.
const previous = process.argv.includes('--previous-client')
const simulation = { time: 0, collect: null, envelope: false }
async function call(path, actor, fields = {}, expected = 200, op) {
  count++
  const response = await service.dispatchFetch(origin + '/v1/' + path, {
    method: 'POST', headers: { ...(simulation.envelope ? { 'Content-Type': 'text/plain' } :
      { 'Content-Type': 'application/json', ...(actor && { Authorization: 'Bearer ' + actor.session }), ...(op && { 'X-Openfy-Operation': op }) }),
      ...(simulation.time && { 'x-fixture-time': String(simulation.time) }),
      ...((simulation.time || fields.address) && { 'cf-connecting-ip': '192.0.2.' + (fields.address || 1) }) },
    body: JSON.stringify(simulation.envelope ? { session: actor?.session, operation: op, data: fields } : fields),
  })
  const value = await response.json()
  const metrics = JSON.parse(response.headers.get('x-local-d1'))
  simulation.sample?.(path, metrics, Buffer.byteLength(JSON.stringify(fields)), Buffer.byteLength(JSON.stringify(value)))
  assert.ok(metrics.queries <= 50, 'D1 per-request query ceiling')
  if (response.ok) measures.set(path, metrics)
  simulation.collect?.(path, metrics, actor?.owner ?? fields.handle, response.headers)
  assert.equal(response.status, expected, path + ' ' + (value.error || '') + ' ' + (value.message || ''))
  assert.ok(response.headers.get('cache-control')?.includes('no-store'))
  return value
}
// The running total must equal the stored documents after every kind of change above.
async function verifyUsage(db) {
  const row = await db.prepare("SELECT bytes, (SELECT COALESCE(SUM(octet_length(data)),0) FROM social_docs WHERE substr(id,1,instr(id,':')) IN ('media:','evidence:','list:','part:')) AS total FROM social_usage").first()
  assert.equal(row.bytes, row.total)
  return row.bytes
}
async function verifyCompact() {
  const boot = hex()
  const a = await call('login', null, { handle: 'compacta', visibility: 'public', terms: true, boot, idToken: provider('compacta') })
  const launch = await call('start', a, { boot, full: true, withFriends: true })
  assert.equal(launch.config.inline, 1)
  assert.deepEqual(launch.me, await call('me', a))
  assert.deepEqual(launch.friends, [])
  assert.equal('me' in await call('status', a, { version: launch.version }), false)
  const copy = { mode: 'automatic', data: fixture.library }
  await call('library/save', a, { rev: 0, copy, proof: digest('otra copia') }, 409)
  assert.equal((await call('library/read', a)).rev, 0)
  const { proof } = await call('library/read', a, { candidate: (await call('library/prepare', a, { rev: 0, copy })).candidate })
  const saved = await call('library/save', a, { rev: 0, copy, proof })
  assert.equal(saved.rev, 1)
  // A lost answer is confirmed without another revision. A stale base is rejected.
  assert.equal((await call('library/save', a, { rev: 0, copy, proof })).rev, 1)
  const other = { mode: 'automatic', data: { ...fixture.library, favorites: [] } }
  await call('library/save', a, { rev: 0, copy: other, proof: digest('otra base') }, 409)
  assert.equal((await call('status', a, { version: launch.version })).me.libraryRev, 1)
  // A session in the query string or in a header of the envelope is never accepted.
  const response = await service.dispatchFetch(origin + '/v1/me?session=' + a.session, { method: 'POST',
    headers: { 'content-type': 'text/plain', authorization: 'Bearer ' + a.session }, body: '{}' })
  assert.equal(response.status, 401)
  await response.text()
  await call('logout', a)
}
try {
  const db = await service.getD1Database('SOCIAL')
  const sql = (await readFile('social/service/schema.sql', 'utf8')).replace(/^--.*$/gm, '')
  await db.batch(sql.split(/;\s*(?:\n|$)/).filter(v => v.trim()).map(x => db.prepare(x)))
  assert.equal((await call('config')).local, false)
  await verifyPublicService(origin, (url, init) => service.dispatchFetch(url, init))
  assert.equal((await service.dispatchFetch('https://wrong.example.test/v1/config')).status, 503)
  await call('login', null, { idToken: 'invalid' }, 403)
  await call('login', null, { idToken: provider('unverified') }, 403)
  await call('login', null, { idToken: provider('expired', 400) }, 403)
  await call('login', null, { idToken: provider('foreign', 0, 'other') }, 403)
  const secret = hex() + hex()
  const login = await call('google/start', null, { proof: digest(secret) })
  const url = new URL(login.url)
  assert.equal(url.hostname, 'accounts.google.com')
  const oauthState = url.searchParams.get('state')
  assert.match(login.state, /^[a-f0-9]{64}$/)
  assert.equal(managed ? digest('google.firebase:' + oauthState) : oauthState, login.state)
  assert.ok(!JSON.stringify(login).includes('session-'))
  assert.equal((await call('google/poll', null, { state: login.state, secret })).waiting, true)
  const callbackFor = attempt => origin + '/v1/google/return?' + new URLSearchParams({
    code: 'synthetic', state: new URL(attempt.url).searchParams.get('state'),
  })
  const callback = callbackFor(login)
  if (managed) {
    assert.equal((await service.dispatchFetch(callback + '&state=other')).status, 400)
    assert.equal((await service.dispatchFetch(callback + '&code=other')).status, 400)
    assert.equal((await service.dispatchFetch(origin + '/v1/google/return?code=synthetic&state=' + login.state)).status, 400)
  }
  const landing = await service.dispatchFetch(callback)
  assert.equal(landing.status, 200)
  assert.equal(landing.headers.get('referrer-policy'), 'no-referrer')
  assert.equal(landing.headers.get('cache-control'), 'no-store')
  assert.match(landing.headers.get('content-security-policy'), /frame-ancestors 'none'/)
  const markup = await landing.text()
  assert.ok(markup.includes('window.close()') && !markup.includes(login.state) && !markup.includes('synthetic'))
  assert.equal((await service.dispatchFetch(callback)).status, 400)
  const grant = await call('google/poll', null, { state: login.state, secret })
  await call('google/poll', null, { state: login.state, secret }, 401)
  const aborted = await call('google/start', null, { proof: digest(secret) })
  await call('google/poll', null, { state: aborted.state, secret: hex(), cancel: true }, 401)
  const stop = await call('google/poll', null, { state: aborted.state, secret, cancel: true })
  assert.equal(stop.failure, 'cancelled')
  const late = callbackFor(aborted)
  assert.equal((await service.dispatchFetch(late)).status, 400)
  await call('google/poll', null, { state: aborted.state, secret }, 401)
  const boot = hex()
  const fields = { handle: 'owner', name: 'Río', visibility: 'private', terms: true, boot }
  const ownerToken = grant.idToken
  assert.deepEqual(await call('login', null, { idToken: ownerToken, boot }), { needsProfile: true })
  assert.equal(await db.prepare("SELECT COUNT(*) AS total FROM social_docs WHERE id LIKE 'user:%'").first('total'), 0)
  const a = await call('login', null, { ...fields, idToken: ownerToken })
  const b = await call('login', null, { ...fields, handle: 'viewer', idToken: provider('guest1') })
  assert.equal((await call('me', a)).googleLinked, true)
  assert.equal((await call('me', b)).googleLinked, false)
  assert.equal('googleLinked' in await call('profile', b, { id: a.owner }), false)
  const invite = await call('invite/create', a)
  await call('invite/cancel', a, { type: 'invitation', id: invite.id })
  await call('invite/redeem', b, { id: invite.id }, 404)
  const first = hex() + hex(), second = hex() + hex(), created = Date.now()
  const left = { secret: first, created, id: digest('of-near-1:' + second).slice(0, 32) }
  const right = { secret: second, created, id: digest('of-near-1:' + first).slice(0, 32) }
  assert.equal((await call('invite/mutual', a, left)).pending, true)
  await call('invite/cancel', a, { ...left, type: 'proximity' })
  await call('invite/mutual', a, left, 404)
  assert.equal((await call('invite/mutual', b, right)).pending, true)
  assert.equal((await call('me', a)).moderator, true)
  assert.deepEqual(await call('moderation', a), [])
  assert.equal((await call('me', b)).moderator, false)
  await call('moderation', null, {}, 401)
  // The queue is intentionally indistinguishable from a missing page for non-moderators.
  await call('moderation', b, {}, 404)
  await call('relationship', b, { change: 'follow', id: a.owner })
  assert.equal((await call('people', a, { group: 'incoming' }))[0].id, b.owner)
  const me = await call('me', a)
  await call('profile/update', a, { visibility: 'public', version: me.version }, 409)
  await call('profile/update', a, { visibility: 'public', version: me.version, reviewed: true, requests: { [b.owner]: 'accept' } })
  for (const visitor of [null, b]) {
    const profile = await call('profile', visitor, { id: a.owner })
    assert.equal(profile.handle, 'owner')
    assert.equal('moderator' in profile || 'identities' in profile || 'email' in profile, false)
    assert.ok(!JSON.stringify(profile).includes(operatorUid))
  }
  const rule = { audience: 'followers', selected: [], listed: true, copy: 'members', follow: true }
  const op = hex()
  const publication = { source: fixture.library.playlists[0].id, rule, name: 'Día', songs: fixture.library.songs.slice(0, 2) }
  const list = await call('playlist/publish', a, publication, 200, op)
  assert.equal((await call('playlist/publish', a, publication, 200, op)).id, list.id)
  await call('playlist', null, { id: list.id }, 404)
  const copy = await call('playlist/copy', b, { id: list.id, version: list.version })
  assert.equal(copy.songs.length, 2)
  assert.ok(!JSON.stringify(copy).includes('PERSONAL'))
  await call('relationship', a, { change: 'block', id: b.owner })
  await call('playlist', b, { id: list.id }, 404)
  await call('profile', b, { id: a.owner }, 404)
  const staged = await call('library/prepare', a, { rev: 0, copy: { mode: 'automatic', data: fixture.library } })
  const verified = await call('library/read', a, { candidate: staged.candidate })
  await call('library/commit', a, { candidate: staged.candidate, proof: verified.proof }, 200, hex())
  assert.equal((await call('library/read', a)).rev, 1)
  assert.equal((await call('library/read', b)).rev, 0)
  const another = await call('login', null, { idToken: ownerToken, boot: hex() })
  const status = await call('status', a)
  await call('private', a, { enabled: true, epoch: status.epoch })
  assert.equal((await call('status', another)).mayShowDiscord, false)
  await call('start', a, { boot: hex(), previous: boot })
  assert.equal((await call('status', another)).mayShowDiscord, true)
  failRemoval = true
  const deleted = await call('delete', a, { confirm: 'owner', idToken: ownerToken })
  assert.equal(deleted.pendingIdentities, 1)
  await call('me', another, {}, 401)
  await call('profile', b, { id: a.owner }, 404)
  await call('login', null, { ...fields, idToken: ownerToken }, 409)
  await call('identity/cleanup', null, { confirm: true, idToken: provider('guest1') }, 403)
  failRemoval = false
  const finished = await call('identity/cleanup', null, { confirm: true, idToken: ownerToken })
  assert.equal(finished.pendingIdentities, 0)
  assert.equal(tokens.has(ownerToken), false)
  await call('identity/cleanup', null, { confirm: true, idToken: ownerToken }, 403)
  const saved = await db.prepare('SELECT COUNT(*) AS total FROM social_docs WHERE owner=?').bind(a.owner).first('total')
  assert.equal(saved, 0)
  console.log('D1 local + Worker. ' + count + ' solicitudes verificadas, sin tráfico externo.')
  if (process.env.OPENFY_DEBUG_D1) console.table(Object.fromEntries(measures))
  if (process.argv.includes('--browser')) {
    const { verifyBrowserIdentity } = await import('./social-d1-login.mjs')
    for (const mobile of [false, true]) {
      googleAccount = mobile ? 'browser-google-mobile' : 'browser-google'
      await verifyBrowserIdentity({ service, origin, provider, mobile })
    }
  }
  if (!previous) simulation.envelope = true
  if (!previous) await verifyCompact()
  const live = events && (await import('./social-d1-events.mjs')).createProbe(service, origin)
  if (events && !process.argv.includes('--day')) await live.verify({ simulation, db, provider, fixture, call, hex })
  if (process.argv.includes('--day')) await runDay({ simulation, db, provider, operatorUid, fixture, call, hex, live, previous })
  if (process.argv.includes('--playlists')) {
    const { runPlaylists } = await import('./social-d1-playlists.mjs')
    simulation.envelope = false
    await runPlaylists({ simulation, db, provider, call, hex, legacy: process.argv.includes('--legacy') })
  }
  console.log('Contador de almacenamiento correcto. ' + await verifyUsage(db) + ' bytes.')
} finally {
  await service.dispose()
}
