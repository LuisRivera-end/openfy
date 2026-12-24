// Test-only HTTP front door. WebKit's native media stack bypasses Playwright
// routing, so synthetic YouTube audio must be served over a real socket.
import { createServer, request as forwardRequest } from 'node:http'
import { spawn, spawnSync } from 'node:child_process'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import Database from 'better-sqlite3'
import ffmpeg from 'ffmpeg-static'
const entry = resolve(process.env.OPENFY_TEST_SERVER || '.output/server/index.mjs')
let workerRevision = 0

const reservation = createServer()
await new Promise(resolve => reservation.listen(0, '127.0.0.1', resolve))
const upstreamPort = reservation.address().port
await new Promise(resolve => reservation.close(resolve))
/**
 * Runs inside the server child (node --import). Only when a spec registered a catalog (POST
 * /__test/music-catalog), YouTube Music search requests are answered from that catalog, so Spotify
 * matching is deterministic. Without a catalog the helper answers 404 and the request goes to the real
 * network, exactly as before. Bootstrap, config, player and every other request are never touched.
 * Self-contained: it is serialized into a data: URL.
 */
function installYouTubeSearchFixture() {
  const origin = process.env.OPENFY_TEST_FIXTURE_ORIGIN
  const realFetch = globalThis.fetch
  const json = body => new Response(JSON.stringify(body), { headers: { 'content-type': 'application/json' } })
  const watch = videoId => ({ watchEndpoint: { videoId, watchEndpointMusicSupportedConfigs: { watchEndpointMusicConfig: { musicVideoType: 'MUSIC_VIDEO_TYPE_ATV' } } } })
  const artistRuns = artists => artists.flatMap((name, index) => [
    ...(index ? [{ text: ', ' }] : []),
    { text: name, navigationEndpoint: { browseEndpoint: { browseId: `UC${name.replace(/\W/g, '').padEnd(22, 'x').slice(0, 22)}` } } },
  ])
  const item = song => ({ musicResponsiveListItemRenderer: {
    playlistItemData: { videoId: song.videoId },
    overlay: { musicItemThumbnailOverlayRenderer: { content: { musicPlayButtonRenderer: { playIcon: { iconType: 'PLAY' }, pauseIcon: { iconType: 'PAUSE' }, playNavigationEndpoint: watch(song.videoId) } } } },
    thumbnail: { musicThumbnailRenderer: { thumbnail: { thumbnails: [{ url: `https://i.ytimg.com/vi/${song.videoId}/hqdefault.jpg`, width: 120, height: 90 }] } } },
    flexColumns: [
      { musicResponsiveListItemFlexColumnRenderer: { text: { runs: [{ text: song.title, navigationEndpoint: watch(song.videoId) }] } } },
      { musicResponsiveListItemFlexColumnRenderer: { text: { runs: artistRuns(song.artists) } } },
    ],
    ...(song.duration ? { fixedColumns: [{ musicResponsiveListItemFixedColumnRenderer: { text: { simpleText: `${Math.floor(song.duration / 60)}:${String(song.duration % 60).padStart(2, '0')}` } } }] } : {}),
  } })
  const shelf = songs => ({ contents: { tabbedSearchResultsRenderer: { tabs: [{ tabRenderer: { selected: true, content: { sectionListRenderer: { contents: [
    { musicShelfRenderer: { title: { runs: [{ text: 'Canciones' }] }, contents: songs.map(item) } },
  ] } } } }] } } })
  globalThis.fetch = async (input, init) => {
    const url = new URL(typeof input === 'string' ? input : input instanceof URL ? input.href : input.url)
    if (!origin || !url.hostname.endsWith('youtube.com') || url.pathname !== '/youtubei/v1/search') return realFetch(input, init)
    // Read the body from a clone of the request, so a passthrough can still send it.
    const request = new Request(input, init)
    const body = await request.text()
    let query
    try { query = JSON.parse(body).query } catch { return realFetch(input, init) }
    const catalog = await realFetch(`${origin}/__test/music-catalog?query=${encodeURIComponent(query)}`)
    if (catalog.status === 404) return realFetch(request.url, { method: request.method, headers: request.headers, body })
    return json(shelf(await catalog.json()))
  }
}
const youtubeSearchFixture = `data:text/javascript,${encodeURIComponent(`(${installYouTubeSearchFixture})()`)}`
const child = spawn(process.execPath, ['--import', youtubeSearchFixture, process.env.OPENFY_TEST_SERVER || '.output/server/index.mjs'], {
  env: { ...process.env, NITRO_PORT: String(upstreamPort), OPENFY_SYNC_LAN: 'off', OPENFY_TEST_FIXTURE_ORIGIN: `http://127.0.0.1:${process.env.NITRO_PORT || 4175}` }, stdio: 'inherit', windowsHide: true,
})
const videoDirectory = await mkdtemp(join(tmpdir(), 'openfy-video-fixture-'))
const videoPath = join(videoDirectory, 'music-video.mp4')
const madeVideo = spawnSync(ffmpeg, ['-hide_banner', '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc=size=160x90:rate=30', '-t', '30', '-pix_fmt', 'yuv420p', '-c:v', 'libx264', '-movflags', '+faststart', '-an', videoPath], { windowsHide: true })
if (madeVideo.status !== 0) throw new Error(madeVideo.stderr.toString())
const video = await readFile(videoPath)
let audio = Buffer.alloc(0)
let audioContentType = 'audio/mp4'
let audioStatus = 200
let requests = 0
const downloadFixtures = new Map(), downloadIntents = []
const unavailableAssets = new Set(), playbackRequests = []
const searchFixtures = new Map()
let catalog = null
const videoMatches = new Map(), videoFailures = new Set(), videoFixtures = new Set(), videoFailCounts = new Map()
const mediaStartDelays = new Map(), streamFailures = new Map()
const fixturePaths = new Set(['/api/music/youtube/abcdefghijk/stream', '/api/music/youtube/12345678901/stream', '/api/music/youtube/Te1emetry01/stream', '/api/music/youtube/RecentCtx01/stream', '/api/music/youtube/saved000000/stream'])
const server = createServer(async (req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1')
  let bufferedBody
  if (url.pathname === '/__test/local-playback') {
    if (req.method === 'POST') {
      const chunks = []; for await (const chunk of req) chunks.push(chunk)
      const { assetId, available = true } = JSON.parse(Buffer.concat(chunks).toString())
      if (assetId) { if (available) unavailableAssets.delete(assetId); else unavailableAssets.add(assetId) }
      playbackRequests.length = 0
    }
    res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify(playbackRequests)); return
  }
  if (/^\/api\/music\/youtube\/[^/]+\/stream$/.test(url.pathname)) playbackRequests.push(url.pathname)
  if (unavailableAssets.has(url.pathname.replace('/api/assets/', ''))) { res.statusCode = 404; res.end(); return }
  if (url.pathname === '/__test/music-catalog') {
    if (req.method === 'POST') {
      // { songs: [...] } activates the catalog; { songs: null } deactivates it.
      const chunks = []; for await (const chunk of req) chunks.push(chunk)
      const { songs } = JSON.parse(Buffer.concat(chunks).toString())
      catalog = Array.isArray(songs) ? songs : null
      res.end('{"ok":true}'); return
    }
    // Inactive catalogs answer 404 so the child keeps using the real YouTube Music search.
    if (!catalog) { res.statusCode = 404; res.end(); return }
    // Like a catalog search: songs whose title appears in the query.
    const query = (url.searchParams.get('query') || '').toLowerCase()
    res.setHeader('Content-Type', 'application/json')
    res.end(JSON.stringify(catalog.filter(song => query.includes(song.title.toLowerCase())))); return
  }
  if (url.pathname === '/__test/music-search' && req.method === 'POST') {
    const chunks = []; for await (const chunk of req) chunks.push(chunk)
    const { query, songs = [], videos = [] } = JSON.parse(Buffer.concat(chunks).toString())
    searchFixtures.set(query, { songs, videos }); res.end('{"ok":true}'); return
  }
  if (url.pathname === '/api/music/search' && searchFixtures.has(url.searchParams.get('q'))) {
    const type = url.searchParams.get('type')
    const fixture = searchFixtures.get(url.searchParams.get('q'))
    res.setHeader('Content-Type', 'application/json')
    res.end(JSON.stringify(type === 'video' ? { videos: fixture.videos, nextCursor: null } : type === 'artist' ? { artists: [], nextCursor: null } : type === 'album' ? { albums: [], nextCursor: null } : { songs: fixture.songs, nextCursor: null })); return
  }
  if (url.pathname === '/__test/music-video' && req.method === 'POST') {
    const chunks = []; for await (const chunk of req) chunks.push(chunk)
    const fixture = JSON.parse(Buffer.concat(chunks).toString())
    if (fixture.songVideoId) {
      videoMatches.set(fixture.songVideoId, fixture.result)
      if (fixture.result?.videoId) {
        videoFixtures.add(fixture.result.videoId)
        fixturePaths.add(`/api/music/youtube/${fixture.result.videoId}/stream`)
      }
    }
    if (fixture.videoId) {
      videoFixtures.add(fixture.videoId)
      if (fixture.delayTrack) mediaStartDelays.set(`/api/music/youtube/${fixture.videoId}/${fixture.delayTrack}`, 350)
      if (fixture.fail) videoFailures.add(fixture.videoId)
      else videoFailures.delete(fixture.videoId)
      // failTimes: the first N picture requests answer 503, like a transient YouTube failure.
      if (fixture.failTimes) videoFailCounts.set(fixture.videoId, fixture.failTimes)
      else videoFailCounts.delete(fixture.videoId)
      fixturePaths.add(`/api/music/youtube/${fixture.videoId}/stream`)
    }
    res.end('{"ok":true}'); return
  }
  if (url.pathname === '/api/music/video/resolve' && req.method === 'POST') {
    const chunks = []; for await (const chunk of req) chunks.push(chunk)
    bufferedBody = Buffer.concat(chunks)
    const { song } = JSON.parse(bufferedBody.toString())
    if (videoMatches.has(song?.videoId)) {
      res.setHeader('Content-Type', 'application/json')
      res.end(JSON.stringify(videoMatches.get(song.videoId))); return
    }
  }
  // Delay just the first request, including WebKit's native range probes.
  const delay = mediaStartDelays.get(url.pathname)
  if (delay) {
    mediaStartDelays.delete(url.pathname)
    await new Promise(resolve => setTimeout(resolve, delay))
  }
  const videoId = url.pathname.match(/^\/api\/music\/youtube\/([^/]+)\/video$/)?.[1]
  if (videoId && videoFixtures.has(videoId) && ['GET', 'HEAD'].includes(req.method)) {
    const failuresLeft = req.method === 'GET' ? videoFailCounts.get(videoId) ?? 0 : 0
    if (failuresLeft > 0) videoFailCounts.set(videoId, failuresLeft - 1)
    if (videoFailures.has(videoId) || failuresLeft > 0) { res.statusCode = 503; res.setHeader('Cache-Control', 'no-store'); res.end(); return }
    res.setHeader('Cache-Control', 'no-store')
    res.setHeader('Content-Type', 'video/mp4')
    res.setHeader('Accept-Ranges', 'bytes')
    const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/)
    const start = Number(range?.[1] || 0)
    const end = range?.[2] ? Math.min(Number(range[2]), video.length - 1) : video.length - 1
    if (start > end || start >= video.length) { res.statusCode = 416; res.setHeader('Content-Range', `bytes */${video.length}`); res.end(); return }
    res.statusCode = range ? 206 : 200
    if (range) res.setHeader('Content-Range', `bytes ${start}-${end}/${video.length}`)
    res.setHeader('Content-Length', end - start + 1)
    res.end(req.method === 'HEAD' ? undefined : video.subarray(start, end + 1)); return
  }
  if (url.pathname === '/__test/download-requests') {
    if (req.method === 'POST') {
      const chunks = []; for await (const chunk of req) chunks.push(chunk)
      const job = JSON.parse(Buffer.concat(chunks).toString())
      downloadFixtures.set(job.videoId, job); downloadIntents.length = 0
    }
    res.setHeader('Content-Type', 'application/json'); res.end(JSON.stringify({ intents: downloadIntents })); return
  }
  if (url.pathname === '/api/music/downloads' && req.method === 'POST' && downloadFixtures.size) {
    const chunks = []; for await (const chunk of req) chunks.push(chunk)
    bufferedBody = Buffer.concat(chunks)
    const body = JSON.parse(bufferedBody.toString())
    if (body.songs.every(song => downloadFixtures.has(song.videoId))) {
      downloadIntents.push(body.intent)
      res.statusCode = 202; res.setHeader('Content-Type', 'application/json')
      res.end(JSON.stringify(body.songs.map(song => downloadFixtures.get(song.videoId)))); return
    }
  }
  if (url.pathname === '/__test/youtube-local' && req.method === 'POST') {
    const chunks = []; for await (const chunk of req) chunks.push(chunk)
    const { videoId, assetId, duration, artwork = null, lyrics } = JSON.parse(Buffer.concat(chunks).toString())
    const db = new Database(resolve(process.env.OPENFY_DATA_DIR, 'openfy.sqlite'))
    try {
      if (!db.prepare('SELECT id FROM assets WHERE id = ?').get(assetId)) throw Error('Unknown fixture asset')
      db.prepare('INSERT OR REPLACE INTO youtube_audio(video_id,asset_id,duration,artwork,palette,downloaded_at) VALUES(?,?,?,?,?,?)')
        .run(videoId, assetId, duration, artwork, JSON.stringify(['#111111','#222222','#333333']), Date.now())
      if (lyrics) db.prepare('INSERT OR REPLACE INTO lyrics(key,result) VALUES(?,?)').run(`youtube:${videoId}`, JSON.stringify(lyrics))
      res.setHeader('Content-Type', 'application/json'); res.end('{"ok":true}')
    } finally { db.close() }
    return
  }
  if (url.pathname === '/__test/update' && req.method === 'POST') {
    workerRevision++; res.end('ok'); return
  }
  if (url.pathname === '/sw.js' && workerRevision > 0) {
    res.setHeader('Content-Type','text/javascript'); res.setHeader('Cache-Control','no-store')
    res.end(await readFile(resolve(dirname(entry), '../public/sw.js'), 'utf8') + '\n// QA revision ' + workerRevision); return
  }
  if (url.pathname === '/__test/youtube-failure' && req.method === 'POST') {
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const { videoId, status, data } = JSON.parse(Buffer.concat(chunks).toString())
    streamFailures.set(`/api/music/youtube/${videoId}/stream`, { status, data })
    res.end('ok'); return
  }
  if (streamFailures.has(url.pathname)) {
    const { status, data } = streamFailures.get(url.pathname)
    res.statusCode = status; res.setHeader('Content-Type', 'application/json'); res.setHeader('Cache-Control', 'no-store')
    res.end(JSON.stringify({ statusCode: status, message: 'Prueba', data })); return
  }
  if (url.pathname === '/__test/youtube-audio') {
    if (url.searchParams.has('videoId')) fixturePaths.add(`/api/music/youtube/${url.searchParams.get('videoId')}/stream`)
    audioContentType = /^audio\/[a-z0-9.+-]+$/i.test(url.searchParams.get('contentType') || '') ? url.searchParams.get('contentType') : 'audio/mp4'
    if (req.method === 'POST') {
      const chunks = []
      for await (const chunk of req) chunks.push(chunk)
      audio = Buffer.concat(chunks)
    }
    if (req.method === 'PUT' || req.method === 'POST') {
      audioStatus = Number(url.searchParams.get('status')) || 200
      requests = 0
    }
    res.setHeader('Content-Type', 'application/json')
    res.end(JSON.stringify({ requests, bytes: audio.length }))
    return
  }
  if (fixturePaths.has(url.pathname) && ['GET', 'HEAD'].includes(req.method)) {
    requests++
    res.setHeader('Cache-Control', 'no-store')
    if (audioStatus !== 200) { res.statusCode = audioStatus; res.end(); return }
    const range = req.headers.range?.match(/^bytes=(\d+)-(\d*)$/)
    const start = Number(range?.[1] || 0)
    const end = range?.[2] ? Math.min(Number(range[2]), audio.length - 1) : audio.length - 1
    res.setHeader('Content-Type', audioContentType)
    res.setHeader('Accept-Ranges', 'bytes')
    if (start > end || start >= audio.length) {
      res.statusCode = 416; res.setHeader('Content-Range', `bytes */${audio.length}`); res.end(); return
    }
    res.statusCode = range ? 206 : 200
    if (range) res.setHeader('Content-Range', `bytes ${start}-${end}/${audio.length}`)
    res.setHeader('Content-Length', end - start + 1)
    res.end(req.method === 'HEAD' ? undefined : audio.subarray(start, end + 1))
    return
  }
  const upstream = forwardRequest({ hostname: '127.0.0.1', port: upstreamPort, path: req.url, method: req.method, headers: req.headers }, response => {
    res.writeHead(response.statusCode, response.headers)
    response.pipe(res)
  })
  upstream.on('error', () => { if (!res.headersSent) res.statusCode = 503; res.end() })
  res.on('close', () => upstream.destroy())
  if (bufferedBody) upstream.end(bufferedBody)
  else req.pipe(upstream)
})
server.listen(Number(process.env.NITRO_PORT || 4175), '127.0.0.1')
let stopping = false
function stop() {
  if (stopping) return
  stopping = true
  child.kill()
  server.close()
  server.closeAllConnections()
  void rm(videoDirectory, { recursive: true, force: true })
  const exitTimer = setTimeout(() => process.exit(0), 250)
  exitTimer.unref()
}
process.on('SIGTERM', stop)
process.on('SIGINT', stop)
process.on('exit', () => child.kill())
child.on('exit', code => { server.close(); server.closeAllConnections(); process.exitCode = code || 0 })
