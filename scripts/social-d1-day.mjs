import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import sharp from 'sharp'

// Synthetic gradient and grain exercise the real JPEG, frame and traffic limits.
async function image(kind, width, height, count) {
  const parts = []
  let v = 1
  for (let frame = 0; frame < count; frame++) {
    const pixels = Buffer.alloc(width * height * 3)
    for (let i = 0; i < pixels.length; i += 3) {
      v = (Math.imul(v, 1664525) + 1013904223) >>> 0
      pixels[i] = (i / 3 % width + frame * 11) / 3
      pixels[i + 1] = Math.floor(i / 3 / width) + (v >>> 26)
      pixels[i + 2] = 120 + (v >>> 26)
    }
    const data = await sharp(pixels, { raw: { width, height, channels: 3 } }).jpeg({ quality: 60 }).toBuffer()
    parts.push(data.toString('base64'))
  }
  return { kind, parts, fps: count > 1 ? 10 : 1 }
}

const catalogModule = async () => {
  const { build } = await import('esbuild')
  const out = await build({ entryPoints: ['social/shared/catalog.ts'], bundle: true, write: false, format: 'esm' })
  return import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].text).toString('base64'))
}

// Simulate a separate cross-origin cache per device and API path, without early eviction.
// The same actor and path always send the same set of request headers in this scenario.
function preflightCache(maxSeconds) {
  const expires = new Map()
  let requests = 0
  return {
    visit(key, now) {
      if ((expires.get(key) ?? 0) > now) return
      expires.set(key, now + maxSeconds * 1000)
      requests++
    },
    get requests() { return requests },
  }
}

// Each row is measured by local D1. No multiplication from a single sample.
// All listeners are simulated under the same UTC clock to model a daily peak.
export async function runDay({ simulation, db, provider, operatorUid, fixture, call, hex, live, previous = true }) {
  const n = 100
  const people = []
  const started = Date.now()
  const before = live ? Date.now() : Date.UTC(2026, 5, 1, 10)
  const hours = Number(process.argv.find(arg => arg.startsWith('--hours='))?.slice(8) ?? '1')
  assert.ok([1, 2, 4].includes(hours), 'Use --hours=1, --hours=2 or --hours=4')
  // Launches, returns to the app, avatars, favorites and follows, on top of the daily peak.
  const extended = process.argv.includes('--extended')
  assert.ok(!extended || live && process.argv.includes('--media'), '--extended needs --events and --media')
  const current = !previous && !!live
  const stress = hours === 4 && !live
  const separate = process.argv.includes('--separate')
  const independent = process.argv.includes('--independent')
  assert.ok(!(separate && independent))
  console.log('Modo de consultas', { separate, independent })
  const transitions = new Map()
  function adjust(a, reply, seconds) {
    const { friendsMs, heartbeatMs, pausedUntil } = reply
    const mode = pausedUntil ? 'paused' : heartbeatMs === 0 ? 'changes' : heartbeatMs === 105_000 ? 'slow' : 'normal'
    if (hours < 4) assert.equal(mode, 'normal')
    assert.deepEqual([heartbeatMs, friendsMs], {
      normal: [90000, 30000], slow: [105000, 60000], changes: [0, 120000], paused: [0, 120000],
    }[mode])
    if (pausedUntil) {
      assert.equal(pausedUntil, Date.UTC(2026, 5, 2))
      assert.equal(reply.ignored, true)
    } else assert.equal(reply.ignored, undefined)
    if (mode !== a.mode) {
      const transition = transitions.get(mode) ?? { firstSecond: seconds, lastSecond: seconds, clients: 0 }
      transition.lastSecond = seconds
      transition.clients++
      transitions.set(mode, transition)
      a.mode = mode
    }
    a.renew = heartbeatMs ? seconds + heartbeatMs / 1000 : Infinity
    a.friends = friendsMs / 1000
  }
  const withMedia = process.argv.includes('--media')
  const media = { reused: 0, avatars: 0, calls: 0, cached: 0, bytes: 0, frames: 0 }
  // Count the serialized application bodies, excluding transport headers,
  // compression, handshakes and CORS. Media is already part of HTTP.
  const traffic = { sent: 0, received: 0, media: 0, socket: 0, probes: 0 }
  simulation.sample = (path, _metrics, sent, received) => {
    traffic.sent += sent
    traffic.received += received
    if (path === 'media' || path === 'media/upload') traffic.media += sent + received
  }
  const stats = new Map()
  let requests = 0, reads = 0, writes = 0, size = 0, maxQueries = 0
  simulation.time = before
  const declared = preflightCache(7200), short = preflightCache(600)
  simulation.collect = (path, values, actor, headers) => {
    assert.ok(actor)
    assert.equal(headers.get('access-control-max-age'), '7200')
    // A plain-text body is a simple request. Only the headers of earlier clients need OPTIONS.
    if (!simulation.envelope) {
      const key = actor + '/' + path
      declared.visit(key, simulation.time)
      short.visit(key, simulation.time)
    }
    const row = stats.get(path) ?? { calls: 0, reads: 0, writes: 0 }
    row.calls++
    row.reads += values.reads
    row.writes += values.writes
    stats.set(path, row)
    requests++
    reads += values.reads
    writes += values.writes
    maxQueries = Math.max(maxQueries, values.queries)
    size = Math.max(size, values.size)
  }
  const one = { audience: 'friends', selected: [] }
  const privacy = { online: one, now: one, last: one }
  const source = fixture.library.playlists[0].id
  const tracks = fixture.library.songs.slice(0, 2)
  const rule = { ...one, listed: true, follow: true, copy: 'members' }
  async function everyone(fn) {
    for (let i = 0; i < people.length; i += 5) await Promise.all(people.slice(i, i + 5).map((p, j) => fn(p, i + j)))
  }
  for (let i = 0; i < n; i++) {
    const boot = hex(), handle = 'user' + i
    const actor = await call('login', null, { boot, handle, name: handle, address: i + 1, terms: true, idToken: provider(handle), visibility: 'public' })
    const me = await call('me', actor)
    await call('profile/update', actor, { privacy, home: true, version: me.version })
    people.push({ ...actor, boot, sequence: 0, event: hex(), change: 0, renew: 0 })
  }
  for (let offset = 1; offset <= 5; offset++) {
    // Create ten friends per person through the normal reciprocal follow endpoint.
    for (let i = 0; i < n; i++) {
      const a = people[i], b = people[(i + offset) % n]
      await call('relationship', a, { change: 'follow', id: b.owner }, 200, hex())
      await call('relationship', b, { change: 'follow', id: a.owner }, 200, hex())
    }
  }
  // The service stores the filtered catalog, so the synthetic client filters it as well.
  const { catalog } = await catalogModule()
  const portable = catalog(fixture.library)
  async function backup(actor, rev, favorites = rev ? [] : portable.favorites) {
    actor.rev = rev + 1
    if (current) {
      const copy = { mode: 'automatic', data: catalog({ ...portable, favorites }) }
      await call('library/save', actor, { rev, copy, proof: createHash('sha256').update(JSON.stringify(copy)).digest('hex') })
      return
    }
    if (extended && rev) await call('library/read', actor)
    const copy = { mode: 'automatic', data: { ...fixture.library, favorites } }
    const { candidate } = await call('library/prepare', actor, { rev, copy })
    const { proof } = await call('library/read', actor, { candidate })
    await call('library/commit', actor, { candidate, proof }, 200, hex())
    if (extended && rev) await call('me', actor)
  }
  await everyone(async (a, i) => {
    await backup(a, 0)
    a.list = await call('playlist/publish', a, { source, rule, songs: tracks, name: 'Prueba ' + i }, 200, hex())
    await call('invite/create', a)
  })
  if (withMedia) {
    const operator = await call('login', null, { handle: 'moderador', boot: hex(), terms: true, idToken: provider(operatorUid) })
    const resource = await image('banner', 480, 160, 30)
    console.log('Banner de ensayo', { frames: resource.parts.length, bytes: Buffer.byteLength(JSON.stringify(resource)) })
    await everyone(async a => {
      a.media = (await call('media/upload', a, resource)).id
      a.cache = new Set()
      if (extended) a.avatar = (await call('media/upload', a, await image('avatar', 256, 256, 1))).id
    })
    // The queue returns up to 100 items at a time.
    for (let page = 0; page < (extended ? 2 : 1); page++) {
      const queue = await call('moderation', operator)
      assert.equal(queue.length, n)
      for (const row of queue) {
        await call('moderation/resolve', operator, { id: row.id, decision: 'approved', reason: 'Imagen sintética' })
      }
    }
    console.log('100 banners aprobados.', { requests, reads, writes, size })
  }
  console.log('100 cuentas, diez amistades por persona y una publicación por cuenta.', { requests, reads, writes, size })
  const connect = async a => {
    a.socket = await live.open(a)
    const state = await call('status', a, { withFriends: true })
    assert.equal(state.friends.length, 10)
    a.watch = Object.fromEntries(state.friends.map(p => [p.id, p.version]))
    const snapshot = await a.socket.watch(a.watch, {}, current ? [] : undefined)
    assert.equal(snapshot.reset.length, 0)
    if (extended) await portraits(a, state.friends)
  }
  // Earlier clients ask again for every cached avatar. The current one reuses those
  // that the friends response or the snapshot has just authorized.
  async function portraits(a, friends) {
    a.friendRows = friends
    for (const p of friends) {
      assert.ok(p.avatar?.id)
      const cached = a.cache.has(p.avatar.id)
      if (cached && current) { media.reused++; continue }
      const item = await call('media', a, { kind: 'avatar', owner: p.id, id: p.avatar.id, cached })
      assert.ok(cached ? item.cached : item.parts.length)
      a.cache.add(p.avatar.id)
      media.avatars++
    }
  }
  async function launch(a) {
    const boot = hex()
    const state = await call('start', a, { boot, previous: a.boot, ...(current && { full: true, withFriends: true }) })
    a.boot = boot
    a.sequence = 0
    if (!current) {
      await call('config', a)
      await call('me', a)
      state.friends = await call('people', a, { group: 'friends' })
      await call('library/read', a)
    }
    assert.equal(state.friends.length, 10)
    await portraits(a, state.friends)
    a.watch = Object.fromEntries(state.friends.map(p => [p.id, p.version]))
    await a.socket.watch(a.watch, {}, current ? [] : undefined)
  }
  // The music keeps playing, so the channel stays open while the app is hidden.
  async function comeBack(a) {
    await a.socket.watch({})
    let friends
    if (current) {
      const snapshot = await a.socket.watch(a.watch, {}, [])
      if (snapshot.reset.length) friends = await call('people', a, { group: 'friends' })
      else assert.equal(Object.keys(snapshot.patches).length, 10)
    } else friends = (await call('status', a, { withFriends: true })).friends
    if (friends) {
      a.watch = Object.fromEntries(friends.map(p => [p.id, p.version]))
      await a.socket.watch(a.watch, {}, current ? [] : undefined)
    }
    await portraits(a, friends ?? a.friendRows)
  }
  // Follow and stop following somebody outside the circle of friends.
  async function follow(a, b, change) {
    const reply = await call('relationship', a, { change, id: b.owner, ...(current && { withMe: true }) }, 200, hex())
    if (current) assert.ok(reply.me && reply.person)
    else {
      await call('me', a)
      await call('people', a, { group: 'friends' })
      await call('profile', a, { id: b.owner })
    }
  }
  if (live) await everyone(connect)
  for (let seconds = 0; seconds < hours * 3600; seconds += 15) {
    if (live && seconds % 180 !== 0) continue
    simulation.time = before + seconds * 1000
    if (live && seconds === 900) {
      for (const a of people.slice(0, 20)) a.socket.ws.close(1000)
      await new Promise(resolve => setTimeout(resolve, 200))
      await everyone(async (a, i) => { if (i < 20) await connect(a) })
    }
    await everyone(async (a, i) => {
      const b = people[(i + 1 + Math.floor(seconds / 360) % 5) % n]
      if (live) {
        const send = body => current ? a.socket.activity(body) : call('activity', a, body)
        const reply = await send({ boot: a.boot, epoch: 1, sequence: ++a.sequence, online: true, manual: true,
          playing: true, events: 1, position: 0, event: hex(), song: tracks[++a.change % tracks.length] })
        assert.equal(reply.ignored, undefined)
      } else {
      const friendsDue = a.lastFriends === undefined || seconds - a.lastFriends >= a.friends
      const withFriends = !separate && friendsDue
      let reply, manualOnly = false
      if (a.mode !== 'paused' && (seconds % 180 === 0 || seconds >= a.renew)) {
        const change = seconds % 180 === 0
        // Model a song selection delivered before the refresh tick as a separate request.
        manualOnly = independent && change
        if (change) { a.change++; a.event = hex() }
        reply = await call('activity', a, { boot: a.boot, epoch: 1, sequence: ++a.sequence, online: true,
          manual: change, playing: true, event: a.event, song: tracks[a.change % tracks.length],
          withFriends: withFriends && !manualOnly || undefined })
        assert.equal(reply.now, simulation.time)
        adjust(a, reply, seconds)
      }
      if (separate) {
        if (!reply && seconds % 45 === 0) await call('status', a)
      } else {
        if ((!reply || manualOnly) && (withFriends || a.poll === undefined || seconds - a.poll >= 45)) {
          reply = await call('status', a, withFriends ? { withFriends } : {})
          manualOnly = false
        }
        if (reply && !manualOnly) a.poll = seconds
      }
      if (separate ? a.lastFriends === undefined || seconds - a.lastFriends >= a.friends : friendsDue) {
        a.lastFriends = seconds
        const friends = separate ? await call('people', a, { group: 'friends' }) : reply.friends
        assert.equal(friends.length, 10)
        if (seconds >= 30) {
          assert.ok(friends.every(f => f.last))
          // Once renewals stop, the live presence may expire between two tracks.
          if (!transitions.has('changes')) assert.ok(friends.every(f => f.now))
        }
      }
      }
      if (seconds % 360 === 0) {
        const profile = await call('profile', a, { id: b.owner })
        if (withMedia) {
          assert.equal(profile.banner?.id, b.media)
          const cached = a.cache.has(b.media)
          if (cached && current) { media.calls++; media.cached++; media.reused++ }
          else {
          const item = await call('media', a, { kind: 'banner', owner: b.owner, id: b.media, cached })
          media.calls++
          if (cached) {
            media.cached++
            assert.equal(item.cached, true)
            assert.equal(item.parts, undefined)
          } else {
            assert.ok(item.parts.length > 1)
            a.cache.add(b.media)
            media.frames += item.parts.length
          }
          media.bytes += Buffer.byteLength(JSON.stringify(item))
          }
        }
        if (live) {
          a.cached ??= new Set()
          const list = await call('playlist', a, { id: b.list.id, ifVersion: a.cached.has(b.list.id) ? b.list.version : undefined })
          if (a.cached.has(b.list.id)) assert.equal(list.unchanged, true)
          a.cached.add(b.list.id)
          await a.socket.watch(a.watch, { [b.list.id]: list.version }, current ? [] : undefined)
          await a.socket.watch(a.watch, {}, current ? [] : undefined)
        } else await call('playlist', a, { id: b.list.id })
      }
      if (seconds === 1800) await backup(a, a.rev)
      if (extended) {
        const at = seconds % 3600
        if (at === 0) await launch(a)
        if (at === 720 || at === 1620 || at === 2520) await comeBack(a)
        // Two groups of three favorites, half a minute apart. Earlier clients save each one.
        if (at === 1080 || at === 2880) for (let edit = current ? 2 : 0; edit < 3; edit++) await backup(a, a.rev, portable.favorites.slice(0, (a.rev + edit) % 2))
        if (at === 2160) await follow(a, people[(i + 50) % n], 'follow')
        if (at === 2340) await follow(a, people[(i + 50) % n], 'unfollow')
      }
    })
    if ((seconds + 15) % 900 === 0) console.log((seconds + 15) / 60 + ' min', { requests, reads, writes })
  }
  if (live) {
    const events = await live.report()
    assert.equal(events.upgrades, 120)
    // People who are hiding or opening the app miss a few notices on purpose.
    assert.ok(events.changes >= 100 * 10 * hours * (extended ? 18 : 20))
    const transportChecks = n * Math.floor(hours * 3600 / 50)
    traffic.socket = events.bytes
    traffic.probes = transportChecks * Buffer.byteLength('pingpong')
    console.log('TOTAL ' + JSON.stringify({ hours, http: requests + events.upgrades, estimatedWithOptions: requests + events.upgrades + short.requests,
      reads: reads + events.reads, writes: writes + events.writes, transportChecks,
      estimatedDO: events.requests + Math.ceil((events.messages + transportChecks) / 20) }))
    live.close()
  }
  simulation.sample = null
  console.log('TRAFFIC ' + JSON.stringify({ ...traffic, hours, requests, reads, writes,
    total: traffic.sent + traffic.received + traffic.socket + traffic.probes }))
  simulation.collect = null
  simulation.time = 0
  const accounts = await db.prepare("SELECT count(*) AS n FROM social_docs WHERE id >= 'user:' AND id < 'user;'").first('n')
  assert.ok(accounts >= n)
  console.table(Object.fromEntries(stats))
  if (withMedia) {
    assert.equal(media.calls, hours * 1000)
    assert.equal(media.cached, media.calls - 500)
    console.log('Visitas con comprobación de permisos', media)
  }
  const withPreflight = requests + declared.requests, shortCache = requests + short.requests
  assert.ok(current ? withPreflight === requests : shortCache >= withPreflight && withPreflight > requests)
  console.log('D1 local', { hours, requests, withPreflight, shortCache, reads, writes, size, maxQueries, elapsedMs: Date.now() - started })
  if (shortCache >= 100000) console.warn('Con caché de 10 minutos se superaría el cupo diario de solicitudes.')
  console.table(Object.fromEntries(transitions))
  assert.deepEqual([...transitions.keys()], live ? [] : stress ? ['normal', 'slow', 'changes', 'paused'] : ['normal'])
  for (const transition of transitions.values()) assert.equal(transition.clients, n)
  if (stress) {
    // Keep these checks outside the timed simulation and its request totals.
    const first = people[0], viewer = people[1]
    simulation.time = before + hours * 3600000
    const hidden = await call('private', first, { epoch: 1, enabled: true })
    assert.equal(hidden.mayShowDiscord, false)
    const profile = await call('profile', viewer, { id: first.owner })
    assert.ok(!profile.now && !profile.last && !profile.online)
    await call('private', first, { epoch: hidden.epoch, enabled: false })
    simulation.time = Date.UTC(2026, 5, 2)
    const afterReset = await call('activity', first, { boot: first.boot, epoch: 3, sequence: ++first.sequence, online: true,
      manual: true, playing: true, event: hex(), song: tracks[0] })
    assert.equal(afterReset.ignored, undefined)
    assert.equal(afterReset.friendsMs, 30000)
    assert.equal(afterReset.heartbeatMs, 90000)
    assert.equal(afterReset.pausedUntil, undefined)
    simulation.time = 0
    console.log('Privacidad al agotar el presupuesto y reanudación del día siguiente verificadas.')
  }
  assert.ok(withPreflight < (stress ? 100000 : 80000))
  if (!separate) assert.ok(shortCache < 90000)
  assert.ok(reads < 4000000)
  assert.ok(writes < 80000)
  assert.ok(size < 400000000)
}
