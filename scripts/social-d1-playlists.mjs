// Same ten-minute reader, ordered catalog and permission edits on both builds.
// The Worker and database are local. Every row count comes from D1's statement metadata.
import assert from 'node:assert/strict'

export async function runPlaylists({ simulation, db, provider, call, hex, legacy }) {
  const report = {}
  let phase = 'prepare'
  simulation.sample = (path, metrics, sent, received) => {
    const row = report[phase] ??= { requests: 0, sent: 0, received: 0, reads: 0, writes: 0 }
    row.requests++
    row.sent += sent
    row.received += received
    row.reads += metrics.reads
    row.writes += metrics.writes
  }
  const login = handle => call('login', null, { handle, name: handle, visibility: 'public', terms: true, boot: hex(), idToken: provider(handle) })
  const author = await login('djplaylist')
  const other = await login('djournal')
  const viewer = await login('musicfan')
  const rule = { audience: 'everyone', follow: true, copy: 'members', listed: true, selected: [] }
  const song = i => ({ videoId: 'demo' + String(i).padStart(7, '0'), title: 'Prueba de metadatos ' + i,
    artists: ['Grupo de prueba', 'Invitada'], album: 'Colección compartida', duration: 175,
    artwork: 'https://i.ytimg.com/vi/demo' + String(i).padStart(7, '0') + '/hqdefault.jpg' })
  const songs = Array.from({ length: 80 }, (_, i) => song(i))
  const refs = songs.map(s => s.videoId)
  const source = n => '920a1012-7311-4860-9a6a-' + String(n).padStart(12, '0')
  const publish = (actor, n) => call('playlist/publish', actor, { name: 'Colección ' + n, source: source(n), rule, songs }, 200, hex())
  const bytes = async () => Number(await db.prepare(`SELECT COALESCE(SUM(length(CAST(data AS BLOB)) + length(id)), 0) AS n FROM social_docs
    WHERE id LIKE 'list:%' OR id LIKE 'part:directory:%' OR id LIKE 'part:catalog:%'`).first('n'))
  const start = await bytes()
  phase = 'firstPublication'
  let list = await publish(author, 0)
  const one = await bytes() - start
  phase = 'nineMorePublications'
  const others = []
  for (let i = 1; i < 10; i++) others.push(await publish(other, i))
  const ten = await bytes() - start
  phase = 'partialOverlap'
  const mixed = [...songs.slice(40), ...Array.from({ length: 40 }, (_, i) => song(i + 100))]
  const partial = await call('playlist/publish', other, { name: 'Practicar', source: source(10), rule, songs: mixed }, 200, hex())
  const addition = await bytes() - start - ten
  assert.deepEqual((await call('playlist', viewer, { id: partial.id })).songs, mixed)
  await call('playlist/withdraw', other, { id: partial.id, version: partial.version }, 200, hex())
  assert.equal(await bytes() - start, ten)
  phase = 'cold'
  const read = (version, withStatus = false) => call('playlist', viewer, { id: list.id,
    ...(!legacy && version && { ifVersion: version }), ...(!legacy && withStatus && { withStatus: true }) })
  const initial = await read()
  assert.deepEqual(initial.songs, songs)
  const id = list.id
  phase = 'visible'
  const actions = [48, 149, 238, 390, 531]
  let last = 0, status = 0
  for (let second = 1; second <= 600; second++) {
    if (legacy && second % 45 === 0) await call('status', viewer)
    const due = legacy ? second % 20 === 0 : process.argv.includes('--poll') && second - last >= 20
    if (!due && !actions.includes(second)) continue
    const withStatus = !legacy && process.argv.includes('--poll') && second - status >= 25
    const row = await read(list.version, withStatus)
    if (!legacy) {
      assert.equal(row.unchanged, true)
      assert.equal(row.songs, undefined)
      if (withStatus) { assert.ok(row.status?.renewBy); status = second }
    }
    last = second
  }
  phase = 'copy'
  const copied = await call('playlist/copy', viewer, { id, version: list.version, ...(!legacy && { ifVersion: list.version }) })
  if (!legacy) assert.equal(copied.unchanged, true)
  phase = 'permission'
  const edit = (name, items) => call('playlist/publish', author, { id, version: list.version, source: source(0), rule: { ...rule, copy: 'none' }, name, songs: items }, 200, hex())
  list = await edit('Colección 0', legacy ? songs : refs)
  const permission = await read(initial.version)
  assert.equal(permission.canCopy, false)
  if (!legacy) assert.equal(!!permission.songs?.length, false)
  phase = 'addAndReorder'
  const ordered = [song(80), ...songs.slice().reverse()]
  list = await edit('Otra secuencia', legacy ? ordered : [song(80), ...refs.slice().reverse()])
  const update = await read(permission.version)
  if (!legacy) {
    assert.deepEqual(update.order, ordered.map(s => s.videoId))
    assert.deepEqual(update.songs, [song(80)])
  }
  phase = 'revoke'
  await call('playlist/withdraw', author, { id, version: list.version }, 200, hex())
  await call('playlist', viewer, { id, ...(!legacy && { ifVersion: list.version }) }, 404)
  phase = 'cleanup'
  assert.deepEqual((await call('playlist', viewer, { id: others[0].id })).songs, songs)
  for (const row of others) await call('playlist/withdraw', other, { id: row.id, version: row.version }, 200, hex())
  assert.equal(await bytes(), start)
  simulation.sample = null
  const total = Object.fromEntries(Object.keys(report.cold).map(k => [k, report.cold[k] + report.visible[k] + report.copy[k]]))
  console.log(JSON.stringify({ scenario: 'playlists', legacy, one, ten, halfShared: addition, reader: total, report }))
}
