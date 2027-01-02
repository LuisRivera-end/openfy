import { WebSocketServer } from 'ws'
import { createServer } from 'node:http'
import { resolve } from 'node:path'
import { mkdir } from 'node:fs/promises'
import { build } from 'esbuild'

if (!process.argv.includes('--test')) throw new Error('Solo para cuentas ficticias. Usa --test.')
const port = Number(process.env.OPENFY_SOCIAL_PORT || 4188)
const origin = 'http://127.0.0.1:' + port
await mkdir('output/social', { recursive: true })
await build({ stdin: { contents: "export * from './social/service/live'; export * from './social/service/local'; export * from './social/service/api'; export { cleanup } from './social/service/storage'; export { digest } from './social/service/model'", resolveDir: process.cwd() },
  format: 'esm', platform: 'node', packages: 'external', bundle: true, outfile: 'output/social/loopback.mjs' })
const { LiveHub, fresh, openLocal, serveSocial, localIdentity, cleanup, digest } = await import('../output/social/loopback.mjs')
const { db, storage } = openLocal(process.argv.includes('--memory') ? ':memory:' : resolve('output/social/loopback.sqlite'))
const operator = 'test:' + await digest('moderador@example.test')
const service = createServer(async (req, res) => {
  try {
    if (req.headers.host !== '127.0.0.1:' + port || (!req.url?.startsWith('/v1/') && req.url !== '/open')) { res.writeHead(404).end(); return }
    const site = req.headers.origin
    if (site && !/^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(site) && !['null','file://','https://friends.openfy.invalid','https://social.openfy.invalid'].includes(site)) {
      res.writeHead(403).end()
      return
    }
    const parts = []
    let bytes = 0
    for await (const chunk of req) {
      bytes += chunk.length
      if (bytes > 9_000_000) { res.writeHead(413).end(); return }
      parts.push(chunk)
    }
    const request = new Request(origin + req.url, { method: req.method, headers: req.headers, body: parts.length ? Buffer.concat(parts) : undefined })
    const response = await serveSocial(request, storage, { origin, local: localIdentity, operator, notify: n => hub.notice(n), ip: 'loopback' })
    if (process.env.OPENFY_SOCIAL_TEST_TRACE === '1' && /^\/v1\/[a-z/]+$/.test(req.url)) {
      console.log('social-local', req.method, req.url, response.status)
    }
    res.writeHead(response.status, { ...Object.fromEntries(response.headers), 'Access-Control-Allow-Private-Network': 'true' })
    res.end(Buffer.from(await response.arrayBuffer()))
  } catch { res.writeHead(400).end() }
})
const peers = new Set()
const hub = new LiveHub(storage, () => [...peers])
const ws = new WebSocketServer({ server: service, path: '/v1/events', maxPayload: 48000 })
ws.on('connection', socket => {
  let data = fresh()
  const channel = { async read() { return structuredClone(data) }, async save(p) { data = p },
    send: value => socket.send(value), close: code => socket.close(code) }
  peers.add(channel)
  socket.on('message', msg => {
    if (String(msg) === 'ping') socket.send('pong')
    else void hub.message(channel, String(msg))
  })
  socket.on('error', () => socket.terminate())
  socket.on('close', () => { peers.delete(channel); void hub.disconnect(channel).catch(() => {}) })
})
service.listen(port, '127.0.0.1', () => console.log('Openfy Social · Solo pruebas locales · ' + origin))
const timer = setInterval(() => void cleanup(storage, Date.now()), 60000)
function stop() { clearInterval(timer); service.close(() => db.close()) }
process.on('SIGTERM', stop)
process.on('SIGINT', stop)
