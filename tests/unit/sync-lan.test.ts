import { afterEach, describe, expect, it, vi } from 'vitest'
import { spawn } from 'node:child_process'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { createServer, type IncomingMessage } from 'node:http'
import { connect as tlsConnect } from 'node:tls'
import { createHash, createPrivateKey, randomUUID, X509Certificate } from 'node:crypto'
import { createServer as createHttpsServer, request as makeHttpsRequest } from 'node:https'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import {
  getStandaloneSyncState,
  readExistingSyncIdentity,
  resolveNitroUpstreamPort,
  startStandaloneSyncLan,
  stopStandaloneSyncLan,
} from '../../server/utils/sync-lan'
import { generateSelfSignedCert } from '../../server/utils/self-signed-cert'

const cleanupDirs: string[] = []

afterEach(async () => {
  await stopStandaloneSyncLan()
  while (cleanupDirs.length) {
    const dir = cleanupDirs.pop()!
    await rm(dir, { recursive: true, force: true })
  }
})

function sendRawHttps(port: number, options: {
  method: string
  path: string
  headers?: Record<string, string>
  body?: string
}): Promise<{ status: number; body: string }> {
  return new Promise((resolve, reject) => {
    const req = makeHttpsRequest(
      {
        hostname: '127.0.0.1',
        port,
        path: options.path,
        method: options.method,
        headers: options.headers,
        rejectUnauthorized: false,
      },
      res => {
        const chunks: Buffer[] = []
        res.on('data', c => chunks.push(c))
        res.on('end', () => resolve({ status: res.statusCode || 0, body: Buffer.concat(chunks).toString('utf8') }))
      },
    )
    req.on('error', reject)
    if (options.body !== undefined) req.write(options.body)
    req.end()
  })
}

describe('standalone LAN TLS listener', () => {
  it('starts on a free port, persists identity whose cert SPKI pin matches, enforces route/body/transfer rules and forwards strictly', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'openfy-sync-lan-'))
    cleanupDirs.push(dataDir)

    const seenRequests: { url: string; method: string; headers: IncomingMessage['headers']; body: string }[] = []
    const upstream = createServer(async (req, res) => {
      if (req.url === '/api/sync/v1/events') {
        res.writeHead(200, { 'Content-Type': 'text/event-stream' })
        res.write('event: syncAvailable\ndata: {"type":"syncAvailable","revision":1}\n\n')
        res.end()
        return
      }
      const chunks: Buffer[] = []
      for await (const chunk of req) chunks.push(chunk)
      seenRequests.push({
        url: req.url || '',
        method: req.method || '',
        headers: req.headers,
        body: Buffer.concat(chunks).toString('utf8'),
      })
      res.writeHead(200, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ ok: true }))
    })
    await new Promise<void>(resolve => upstream.listen(0, '127.0.0.1', resolve))
    const upstreamPort = (upstream.address() as { port: number }).port

    try {
      const state = await startStandaloneSyncLan({ port: 0, upstreamPort, dataDir })
      expect(state.port).toBeGreaterThan(0)
      expect(getStandaloneSyncState()).toEqual(state)

      const identity = readExistingSyncIdentity(dataDir)
      expect(identity).not.toBeNull()
      expect(identity!.pin).toBe(state.pin)
      expect(identity!.serviceId).toBe(state.serviceId)

      // Verify TLS certificate SPKI pin presented by socket equals saved pin.
      const socketPin = await new Promise<string>((resolve, reject) => {
        const socket = tlsConnect({ host: '127.0.0.1', port: state.port, rejectUnauthorized: false }, () => {
          const cert = socket.getPeerCertificate(true)
          const spkiDer = new X509Certificate(cert.raw).publicKey.export({ type: 'spki', format: 'der' })
          const pin = createHash('sha256').update(spkiDer).digest('base64')
          socket.end()
          resolve(pin)
        })
        socket.on('error', reject)
      })
      expect(socketPin).toBe(identity!.pin)

      // 404 outside the 3 allowed routes.
      expect((await sendRawHttps(state.port, { method: 'GET', path: '/api/library' })).status).toBe(404)
      expect((await sendRawHttps(state.port, { method: 'GET', path: '/api/sync/v1/pair' })).status).toBe(404)
      expect((await sendRawHttps(state.port, { method: 'POST', path: '/api/sync/devices' })).status).toBe(404)

      // 411 on chunked Transfer-Encoding or missing Content-Length on POST.
      expect((await sendRawHttps(state.port, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: { 'Transfer-Encoding': 'chunked', 'Content-Type': 'application/json' },
        body: '{}',
      })).status).toBe(411)

      // 413 when pair body exceeds 16 KB.
      const huge = JSON.stringify({ code: 'ABCD-EFGH', pad: 'x'.repeat(17 * 1024) })
      expect((await sendRawHttps(state.port, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(huge)) },
        body: huge,
      })).status).toBe(413)

      // Valid forwarded request copies only allowed headers and never X-Forwarded-*.
      const validBody = JSON.stringify({ code: 'ABCD-EFGH' })
      const forwarded = await sendRawHttps(state.port, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: {
          'Authorization': 'Bearer abc',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-Forwarded-For': '1.2.3.4',
          'X-Custom-Secret': 'should-be-stripped',
          'Content-Length': String(Buffer.byteLength(validBody)),
        },
        body: validBody,
      })
      expect(forwarded.status).toBe(200)
      expect(seenRequests).toHaveLength(1)
      expect(seenRequests[0]!.headers.authorization).toBe('Bearer abc')
      expect(seenRequests[0]!.headers['x-forwarded-for']).toBeUndefined()
      expect(seenRequests[0]!.headers['x-custom-secret']).toBeUndefined()

      // Streams /api/sync/v1/events.
      const sseRes = await sendRawHttps(state.port, { method: 'GET', path: '/api/sync/v1/events' })
      expect(sseRes.status).toBe(200)
      expect(sseRes.body).toContain('event: syncAvailable')

      // Returns 503 when upstream is closed.
      await new Promise<void>(resolve => upstream.close(() => resolve()))
      const down = await sendRawHttps(state.port, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: { 'Content-Type': 'application/json', 'Content-Length': String(Buffer.byteLength(validBody)) },
        body: validBody,
      })
      expect(down.status).toBe(503)
    } finally {
      await new Promise<void>(resolve => (upstream.listening ? upstream.close(() => resolve()) : resolve()))
    }
  })

  it('generates a self-signed P-256 certificate Node parses, verifies and serves over TLS', async () => {
    const { certPem, keyPem } = generateSelfSignedCert()
    const x509 = new X509Certificate(certPem)
    const privateKey = createPrivateKey(keyPem)
    expect(x509.checkPrivateKey(privateKey)).toBe(true)
    expect(x509.verify(x509.publicKey)).toBe(true)
    expect(x509.subject).toBe('CN=Openfy')
    expect(x509.issuer).toBe('CN=Openfy')
    expect(x509.ca).toBe(false)

    const spki = x509.publicKey.export({ type: 'spki', format: 'der' })
    const pin = createHash('sha256').update(spki).digest('base64')

    const server = createHttpsServer({ cert: certPem, key: keyPem }, (_req, res) => { res.end('ok') })
    await new Promise<void>(r => server.listen(0, '127.0.0.1', r))
    try {
      const port = (server.address() as { port: number }).port
      const seen = await new Promise<X509Certificate>((resolveCert, reject) => {
        const socket = tlsConnect({ host: '127.0.0.1', port, rejectUnauthorized: false }, () => {
          const peer = socket.getPeerX509Certificate()
          socket.end()
          if (peer) resolveCert(peer)
          else reject(new Error('no peer certificate'))
        })
        socket.on('error', reject)
      })
      expect(seen.raw.equals(x509.raw)).toBe(true)
      expect(createHash('sha256').update(seen.publicKey.export({ type: 'spki', format: 'der' })).digest('base64')).toBe(pin)
      const body = await sendRawHttps(port, { method: 'GET', path: '/' })
      expect(body.status).toBe(200)
    } finally {
      server.closeAllConnections?.()
      await new Promise<void>(r => server.close(() => r()))
    }
  })

  it('falls back to a free port when the preferred port is occupied', async () => {
    const dataDir = await mkdtemp(join(tmpdir(), 'openfy-sync-fallback-'))
    cleanupDirs.push(dataDir)

    const blocker = createServer()
    await new Promise<void>(resolve => blocker.listen(0, '0.0.0.0', resolve))
    const occupiedPort = (blocker.address() as { port: number }).port

    try {
      const state = await startStandaloneSyncLan({ port: occupiedPort, upstreamPort: 3000, dataDir })
      expect(state.port).not.toBe(occupiedPort)
      expect(state.port).toBeGreaterThan(0)
    } finally {
      await new Promise<void>(resolve => blocker.close(() => resolve()))
    }
  })

  it('uses PORT as fallback for NITRO_PORT and skips dev plugin startup unless OPENFY_SYNC_LAN=on', async () => {
    expect(resolveNitroUpstreamPort({ PORT: '4321' })).toBe(4321)
    expect(resolveNitroUpstreamPort({ NITRO_PORT: '4555', PORT: '4321' })).toBe(4555)
    expect(resolveNitroUpstreamPort({})).toBe(3000)

    const dataDir = await mkdtemp(join(tmpdir(), 'openfy-sync-port-'))
    cleanupDirs.push(dataDir)

    const upstream = createServer((_req, res) => {
      res.writeHead(200, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ viaPortEnv: true }))
    })
    await new Promise<void>(resolve => upstream.listen(0, '127.0.0.1', resolve))
    const upstreamPort = (upstream.address() as { port: number }).port

    const prevNitroPort = process.env.NITRO_PORT
    const prevPort = process.env.PORT
    const prevLan = process.env.OPENFY_SYNC_LAN
    const prevPipe = process.env.OPENFY_DESKTOP_PIPE
    const prevNodeEnv = process.env.NODE_ENV
    try {
      delete process.env.NITRO_PORT
      process.env.PORT = String(upstreamPort)
      const state = await startStandaloneSyncLan({ port: 0, dataDir })
      const res = await sendRawHttps(state.port, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: { 'Content-Type': 'application/json', 'Content-Length': '2' },
        body: '{}',
      })
      expect(res.status).toBe(200)
      expect(JSON.parse(res.body)).toEqual({ viaPortEnv: true })
      await stopStandaloneSyncLan()

      // Verify plugin does not start in dev/non-production unless OPENFY_SYNC_LAN=on.
      delete process.env.OPENFY_DESKTOP_PIPE
      delete process.env.OPENFY_SYNC_LAN
      process.env.NODE_ENV = 'development'
      vi.stubGlobal('defineNitroPlugin', (fn: (nitro: { hooks: { hook: (name: string, cb: () => void) => void } }) => unknown) => fn)
      const plugin = (await import('../../server/plugins/sync-lan')).default as unknown as (nitro: { hooks: { hook: (name: string, cb: () => void) => void } }) => Promise<void>
      await plugin({ hooks: { hook: () => {} } })
      expect(getStandaloneSyncState()).toBeNull()
    } finally {
      vi.unstubAllGlobals()
      if (prevNitroPort === undefined) delete process.env.NITRO_PORT
      else process.env.NITRO_PORT = prevNitroPort
      if (prevPort === undefined) delete process.env.PORT
      else process.env.PORT = prevPort
      if (prevLan === undefined) delete process.env.OPENFY_SYNC_LAN
      else process.env.OPENFY_SYNC_LAN = prevLan
      if (prevPipe === undefined) delete process.env.OPENFY_DESKTOP_PIPE
      else process.env.OPENFY_DESKTOP_PIPE = prevPipe
      if (prevNodeEnv === undefined) delete process.env.NODE_ENV
      else process.env.NODE_ENV = prevNodeEnv
      await new Promise<void>(resolve => upstream.close(() => resolve()))
    }
  })

  it('requires X-Openfy-Test-Secret on /test/* routes in android-sync-host while keeping /api/sync/v1/* open', async () => {
    const workDir = await mkdtemp(join(tmpdir(), 'openfy-android-host-'))
    cleanupDirs.push(workDir)

    const blocker = createServer()
    await new Promise<void>(resolveListen => blocker.listen(0, '127.0.0.1', resolveListen))
    const hostPort = (blocker.address() as { port: number }).port
    await new Promise<void>(resolveClose => blocker.close(() => resolveClose()))

    const jitiEntry = resolve('node_modules/jiti/lib/jiti-cli.mjs')
    const hostScript = resolve('scripts/android-sync-host.ts')
    const stateDir = join(workDir, 'state')
    const child = spawn(process.execPath, [jitiEntry, hostScript, stateDir], {
      cwd: workDir,
      env: { ...process.env, OPENFY_SYNC_TEST_PORT: String(hostPort) },
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    })

    try {
      const readyLine = await new Promise<string>((resolveReady, rejectReady) => {
        let stdout = ''
        let stderr = ''
        const timer = setTimeout(() => rejectReady(new Error(`Timed out waiting for host: ${stdout}\n${stderr}`)), 10_000)
        child.stdout?.on('data', chunk => {
          stdout += chunk.toString('utf8')
          const match = /ANDROID_SYNC_HOST_READY[^\r\n]+/.exec(stdout)
          if (match) {
            clearTimeout(timer)
            resolveReady(match[0])
          }
        })
        child.stderr?.on('data', chunk => {
          stderr += chunk.toString('utf8')
        })
        child.once('exit', code => {
          clearTimeout(timer)
          rejectReady(new Error(`Host exited early (${code}): ${stdout}\n${stderr}`))
        })
      })

      const secretMatch = /secret=([0-9a-f]+)/.exec(readyLine)
      expect(secretMatch).not.toBeNull()
      const printedSecret = secretMatch![1]!
      const fileSecret = (await readFile(join(workDir, 'output/android-sync/secret.txt'), 'utf8')).trim()
      expect(fileSecret).toBe(printedSecret)

      // /test/bootstrap without secret or with wrong secret -> 401.
      const unauth = await sendRawHttps(hostPort, { method: 'POST', path: '/test/bootstrap', body: '{}' })
      expect(unauth.status).toBe(401)
      const wrong = await sendRawHttps(hostPort, {
        method: 'POST',
        path: '/test/bootstrap',
        headers: { 'X-Openfy-Test-Secret': 'wrong-secret' },
        body: '{}',
      })
      expect(wrong.status).toBe(401)

      // /test/bootstrap with valid secret -> 200.
      const authed = await sendRawHttps(hostPort, {
        method: 'POST',
        path: '/test/bootstrap',
        headers: { 'X-Openfy-Test-Secret': printedSecret },
        body: '{}',
      })
      expect(authed.status).toBe(200)
      const bootstrap = JSON.parse(authed.body) as { code: string }

      // /api/sync/v1/pair still works without X-Openfy-Test-Secret.
      const paired = await sendRawHttps(hostPort, {
        method: 'POST',
        path: '/api/sync/v1/pair',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ code: bootstrap.code, deviceId: randomUUID(), name: 'Test Android' }),
      })
      expect(paired.status).toBe(200)
    } finally {
      child.kill('SIGINT')
      await new Promise<void>(resolveExit => {
        if (child.exitCode !== null) {
          resolveExit()
          return
        }
        const timer = setTimeout(() => {
          child.kill()
          resolveExit()
        }, 2000)
        child.once('exit', () => {
          clearTimeout(timer)
          resolveExit()
        })
      })
    }
  })
})
