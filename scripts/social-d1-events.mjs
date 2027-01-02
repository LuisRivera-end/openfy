// Runs only against the local Miniflare binding. No real identities or network.
import assert from 'node:assert/strict'
import { randomBytes } from 'node:crypto'
import { setTimeout as delay } from 'node:timers/promises'

export function createProbe(service, origin) {
  const sockets = new Set()
  const metrics = async () => (await service.dispatchFetch(origin + '/test-metrics')).json()
  let sent = 0, received = 0, bytes = 0, upgrades = 0, changes = 0
  async function open(actor) {
    const response = await service.dispatchFetch(origin + '/v1/events', { headers: { Upgrade: 'websocket' } })
    assert.equal(response.status, 101)
    upgrades++
    const ws = response.webSocket
    ws.accept()
    sockets.add(ws)
    const queue = []
    let last = 0, closed = false
    ws.addEventListener('close', () => { closed = true; sockets.delete(ws) })
    ws.addEventListener('message', e => {
      received++
      bytes += Buffer.byteLength(e.data)
      if (e.data === 'pong') return
      const data = JSON.parse(e.data)
      assert.equal(data.seq, ++last)
      assert.doesNotMatch(e.data, /PERSONAL|secret|session|@example/)
      if (data.type === 'change') changes++
      queue.push(data)
    })
    function send(data) {
      const frame = JSON.stringify(data)
      bytes += Buffer.byteLength(frame)
      sent++
      ws.send(frame)
    }
    async function next(type) {
      for (let n = 0; n < 500; n++) {
        const i = queue.findIndex(d => d.type === type)
        if (i >= 0) return queue.splice(i, 1)[0]
        if (closed) throw Error('Socket closed before ' + type)
        await delay(10)
      }
      throw Error('Missing event ' + type)
    }
    send({ type: 'hello', version: 1, session: actor?.session })
    await next('ready')
    return { ws, queue, next, async watch(people, lists = {}, open) {
      send({ type: 'watch', watch: sent, people, lists, open })
      return next('snapshot')
    }, async activity(body) {
      const id = randomBytes(16).toString('hex')
      send({ type: 'activity', id, body })
      const reply = await next('reply')
      assert.equal(reply.id, id)
      if (reply.error) throw Object.assign(Error(reply.message), { code: reply.error })
      return reply.data
    } }
  }
  async function report() {
    const d = await metrics()
    const value = { ...d, upgrades, sent, received, changes, bytes, localHandlerGBs: d.elapsed * .000125 }
    console.log('EVENTS ' + JSON.stringify(value))
    return value
  }
  function close() { for (const ws of sockets) if (ws.readyState === 1) ws.close(1000) }
  async function verify({ provider, fixture, call, hex }) {
    const login = async handle => {
      const boot = hex()
      return { ...await call('login', null, { boot, handle, address: 200, terms: true, idToken: provider(handle), visibility: 'public' }), boot }
    }
    const a = await login('live_owner'), b = await login('live_viewer')
    const owner = await open(a), viewer = await open(b), guest = await open()
    const policy = { audience: 'members', selected: [] }
    const privacy = { online: policy, now: policy, last: policy }
    const me = await call('profile/update', a, { privacy, version: (await call('me', a)).version })
    const watched = { [a.owner]: me.version }
    await viewer.watch(watched)
    await guest.watch(watched)
    const play = { boot: a.boot, epoch: 1, sequence: 1, manual: true, playing: true, events: 1, event: hex(), position: 90, song: fixture.library.songs[0] }
    const state = await call('activity', a, play)
    const change = (await viewer.next('change')).patches[a.owner]
    assert.equal(change.now.videoId, play.song.videoId)
    assert.equal(change.activeUntil - state.now, 104000)
    assert.equal(guest.queue.length, 0)
    await call('activity', a, { ...play, sequence: 2, playing: false })
    assert.equal((await viewer.next('change')).patches[a.owner].now, undefined)
    await call('activity', a, { ...play, sequence: 3, position: 150 })
    assert.ok((await viewer.next('change')).patches[a.owner].now)
    // Simultaneous reads and seeks from one device can complete in any order.
    // A retried conflict must not bring an older sequence back to the screen.
    const burstStart = Date.now()
    const attempts = await Promise.all(Array.from({ length: 20 }, async (_, i) => {
      const body = { ...play, sequence: 4 + i, position: 94 + i }
      for (let attempt = 0; attempt < 20; attempt++) {
        const r = await service.dispatchFetch(origin + '/v1/activity', {
          method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ' + a.session },
          body: JSON.stringify(body),
        })
        if (r.status === 409) { await r.text(); continue }
        assert.equal(r.status, 200)
        const result = await r.json()
        return { attempts: attempt + 1, ignored: !!result.ignored }
      }
      throw Error('Burst did not converge')
    }))
    assert.equal((await call('status', a)).sequence, 23)
    const after = await call('profile', b, { id: a.owner })
    assert.equal(after.now.videoId, play.song.videoId)
    assert.equal(after.last.at, change.last.at)
    assert.equal(guest.queue.length, 0)
    for (const row of viewer.queue.splice(0)) assert.equal(row.patches[a.owner].last.at, change.last.at)
    console.log('BURST ' + JSON.stringify({ count: 20, elapsedMs: Date.now() - burstStart,
      attempts: attempts.reduce((v, a) => v + a.attempts, 0), ignored: attempts.filter(a => a.ignored).length, sequence: 23 }))
    const second = await login('live_owner')
    // A new device also invalidates the owner's session list.
    assert.equal((await owner.next('change')).self, true)
    await call('private', second, { enabled: true, epoch: 1 })
    assert.deepEqual((await viewer.next('change')).patches[a.owner], {})
    assert.equal(guest.queue.length, 0)
    assert.ok((await owner.next('change')).privacy)
    assert.equal((await call('status', a)).mayShowDiscord, false)
    const rule = { ...policy, listed: true, copy: 'members', follow: true }
    const list = await call('playlist/publish', a, { name: 'En vivo', rule, source: fixture.library.playlists[0].id, songs: [play.song] })
    await viewer.watch({}, { [list.id]: list.version })
    viewer.ws.close(1000)
    await delay(80)
    await call('relationship', a, { change: 'block', id: b.owner })
    const back = await open(b)
    const missed = await back.watch({}, { [list.id]: list.version })
    assert.deepEqual(missed.changes, [list.id])
    await call('playlist', b, { id: list.id, ifVersion: 1 }, 404)
    // The open channel accepts the same activity and keeps one order with HTTP.
    const c = await login('live_third'), d = await login('live_fourth')
    const sender = await open(c), reader = await open(d)
    const own = await call('profile/update', c, { privacy, version: (await call('me', c)).version })
    await reader.watch({ [c.owner]: own.version }, {}, [])
    const song = { boot: c.boot, epoch: 1, sequence: 5, manual: true, playing: true, events: 1, event: hex(), position: 0, song: play.song }
    assert.equal((await sender.activity(song)).sequence, 5)
    assert.equal((await reader.next('change')).patches[c.owner].now.videoId, song.song.videoId)
    assert.equal((await sender.activity({ ...song, sequence: 4, playing: false })).ignored, true)
    assert.equal((await call('activity', c, { ...song, sequence: 5, playing: false })).ignored, true)
    assert.equal((await call('status', c)).sequence, 5)
    await assert.rejects(sender.activity({ ...song, sequence: 'x' }), e => e.code === 'invalid')
    assert.equal(reader.queue.length, 0)
    // Only an open profile learns about a list. The friends list keeps its rows.
    const publication = { name: 'Aviso', rule, source: fixture.library.playlists[0].id, songs: [play.song] }
    const shown = await call('playlist/publish', c, publication)
    await delay(50)
    assert.equal(reader.queue.length, 0)
    await reader.watch({ [c.owner]: own.version }, {}, [c.owner])
    await call('playlist/publish', c, { ...publication, ...shown, name: 'Otro', songs: [play.song] })
    const listed = await reader.next('change')
    assert.deepEqual([listed.stale, listed.reset], [[c.owner], []])
    // A relationship between two people does not reset the view of a third one.
    const e = await login('live_fifth')
    await call('relationship', e, { change: 'follow', id: c.owner })
    assert.equal((await sender.next('change')).self, true)
    await delay(50)
    assert.equal(reader.queue.length, 0)
    await call('relationship', c, { change: 'block', id: d.owner })
    assert.deepEqual((await reader.next('change')).reset, [c.owner])
    // A revoked device cannot publish through a channel that was already open.
    await call('logout', c)
    await assert.rejects(sender.activity({ ...song, sequence: 6 }), /closed/)
    await report()
    close()
    console.log('Validación de presencia, permisos, sesión privada y revocación sin conexión correcta.')
  }
  return { open, metrics, report, close, verify }
}
