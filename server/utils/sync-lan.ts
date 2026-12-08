import { createHash, randomUUID, X509Certificate } from 'node:crypto'
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { request as forwardHttpRequest, type IncomingMessage, type ServerResponse } from 'node:http'
import { createServer as createHttpsServer, type Server as HttpsServer } from 'node:https'
import { hostname } from 'node:os'
import { join, resolve } from 'node:path'
import { dataPaths } from '../database'
import { PREFERRED_SYNC_PORT } from '../../shared/utils/lan-sync'
import { generateSelfSignedCert } from './self-signed-cert'

export interface SyncIdentity {
  serviceId: string
  pin: string
  certPem: string
  keyPem: string
}

export interface StandaloneSyncState {
  serviceId: string
  pin: string
  port: number
  name: string
}

const IDENTITY_FILENAME = 'sync-identity.json'
const MAX_HEADER_BYTES = 16 * 1024
const MAX_PAIR_BODY_BYTES = 16 * 1024
const MAX_EXCHANGE_BODY_BYTES = 8 * 1024 * 1024
const READ_TIMEOUT_MS = 15_000

const FORWARDED_REQUEST_HEADERS = ['authorization', 'content-type', 'content-length', 'accept'] as const

let activeServer: HttpsServer | undefined
let activeState: StandaloneSyncState | null = null

export function computeSpkiPin(certPem: string): string {
  const x509 = new X509Certificate(certPem)
  const spkiDer = x509.publicKey.export({ type: 'spki', format: 'der' })
  return createHash('sha256').update(spkiDer).digest('base64')
}

function resolveDataRoot(customDir?: string): string {
  if (customDir) {
    const root = resolve(customDir)
    mkdirSync(root, { recursive: true })
    return root
  }
  return dataPaths().root
}

function isValidIdentity(candidate: unknown): candidate is SyncIdentity {
  if (!candidate || typeof candidate !== 'object') return false
  const record = candidate as Record<string, unknown>
  if (
    typeof record.serviceId !== 'string'
    || typeof record.pin !== 'string'
    || typeof record.certPem !== 'string'
    || typeof record.keyPem !== 'string'
  ) return false
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(record.serviceId)) return false
  try {
    return computeSpkiPin(record.certPem) === record.pin
  } catch {
    return false
  }
}

export async function ensureSyncIdentity(customDir?: string): Promise<SyncIdentity> {
  const root = resolveDataRoot(customDir)
  const filePath = join(root, IDENTITY_FILENAME)
  if (existsSync(filePath)) {
    try {
      const parsed = JSON.parse(readFileSync(filePath, 'utf8'))
      if (isValidIdentity(parsed)) {
        try { chmodSync(filePath, 0o600) } catch { /* Best-effort permission lock on Windows. */ }
        return parsed
      }
    } catch { /* Regenerate corrupted identity file. */ }
  }

  const { certPem, keyPem } = generateSelfSignedCert()
  const pin = computeSpkiPin(certPem)
  const identity: SyncIdentity = { serviceId: randomUUID(), pin, certPem, keyPem }

  writeFileSync(filePath, JSON.stringify(identity, null, 2), { mode: 0o600, encoding: 'utf8' })
  try { chmodSync(filePath, 0o600) } catch { /* Best-effort permission lock on Windows. */ }
  return identity
}

export function readExistingSyncIdentity(customDir?: string): SyncIdentity | null {
  const root = resolveDataRoot(customDir)
  const filePath = join(root, IDENTITY_FILENAME)
  if (!existsSync(filePath)) return null
  try {
    const parsed = JSON.parse(readFileSync(filePath, 'utf8'))
    return isValidIdentity(parsed) ? parsed : null
  } catch {
    return null
  }
}

class HttpRejectError extends Error {
  constructor(public statusCode: number, message: string) { super(message) }
}

function sendJsonError(res: ServerResponse, statusCode: number, message: string) {
  if (res.headersSent || res.destroyed) return
  res.writeHead(statusCode, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' })
  res.end(JSON.stringify({ message }))
}

function readBufferedBody(req: IncomingMessage, maxBytes: number): Promise<Buffer> {
  return new Promise((resolveBody, rejectBody) => {
    const transferEncoding = req.headers['transfer-encoding']
    if (transferEncoding && /chunked/i.test(String(transferEncoding))) {
      rejectBody(new HttpRejectError(411, 'Se requiere Content-Length.'))
      return
    }
    const contentLengthHeader = req.headers['content-length']
    if (typeof contentLengthHeader !== 'string' || !/^\d+$/.test(contentLengthHeader.trim())) {
      rejectBody(new HttpRejectError(411, 'Se requiere Content-Length.'))
      return
    }
    const declaredLength = Number(contentLengthHeader.trim())
    if (!Number.isSafeInteger(declaredLength) || declaredLength > maxBytes) {
      rejectBody(new HttpRejectError(413, 'El cuerpo excede el límite permitido.'))
      return
    }
    if (declaredLength === 0) {
      resolveBody(Buffer.alloc(0))
      return
    }

    const chunks: Buffer[] = []
    let total = 0
    let done = false

    const timer = setTimeout(() => {
      if (done) return
      done = true
      req.destroy()
      rejectBody(new HttpRejectError(408, 'Tiempo de lectura agotado.'))
    }, READ_TIMEOUT_MS)

    const finish = (fn: () => void) => {
      if (done) return
      done = true
      clearTimeout(timer)
      fn()
    }

    req.on('data', (chunk: Buffer) => {
      if (done) return
      total += chunk.length
      if (total > maxBytes) {
        finish(() => {
          req.destroy()
          rejectBody(new HttpRejectError(413, 'El cuerpo excede el límite permitido.'))
        })
        return
      }
      chunks.push(chunk)
    })
    req.on('end', () => finish(() => resolveBody(Buffer.concat(chunks))))
    req.on('error', (error: unknown) => finish(() => rejectBody(error)))
    req.on('aborted', () => finish(() => rejectBody(new HttpRejectError(400, 'Petición interrumpida.'))))
  })
}

function buildForwardHeaders(req: IncomingMessage, upstreamHost: string, upstreamPort: number, contentLength?: number) {
  const headers: Record<string, string> = {
    host: `${upstreamHost}:${upstreamPort}`,
  }
  for (const key of FORWARDED_REQUEST_HEADERS) {
    const value = req.headers[key]
    if (typeof value === 'string' && value.length > 0) headers[key] = value
  }
  if (contentLength !== undefined) headers['content-length'] = String(contentLength)
  return headers
}

async function handleSyncLanRequest(
  req: IncomingMessage,
  res: ServerResponse,
  upstreamHost: string,
  upstreamPort: number,
) {
  const pathname = (req.url || '/').split('?')[0] || '/'
  const method = (req.method || 'GET').toUpperCase()

  const isPair = method === 'POST' && pathname === '/api/sync/v1/pair'
  const isExchange = method === 'POST' && pathname === '/api/sync/v1/exchange'
  const isEvents = method === 'GET' && pathname === '/api/sync/v1/events'

  if (!isPair && !isExchange && !isEvents) {
    sendJsonError(res, 404, 'Ruta no disponible.')
    return
  }

  const transferEncoding = req.headers['transfer-encoding']
  if (transferEncoding && /chunked/i.test(String(transferEncoding))) {
    sendJsonError(res, 411, 'Se requiere Content-Length.')
    return
  }

  if (isEvents) {
    const upstreamReq = forwardHttpRequest(
      {
        hostname: upstreamHost,
        port: upstreamPort,
        path: pathname,
        method: 'GET',
        headers: buildForwardHeaders(req, upstreamHost, upstreamPort),
      },
      upstreamRes => {
        // SSE connections remain open indefinitely; clear read/idle timeouts once upstream responds.
        req.setTimeout(0)
        res.setTimeout(0)
        res.writeHead(upstreamRes.statusCode || 502, upstreamRes.headers)
        upstreamRes.pipe(res)
      },
    )
    const cleanup = () => {
      if (!upstreamReq.destroyed) upstreamReq.destroy()
    }
    req.on('close', cleanup)
    res.on('close', cleanup)
    upstreamReq.on('error', () => {
      sendJsonError(res, 503, 'El servidor de Openfy no está disponible.')
    })
    upstreamReq.end()
    return
  }

  let body: Buffer
  try {
    body = await readBufferedBody(req, isPair ? MAX_PAIR_BODY_BYTES : MAX_EXCHANGE_BODY_BYTES)
  } catch (error) {
    if (error instanceof HttpRejectError) {
      sendJsonError(res, error.statusCode, error.message)
      return
    }
    sendJsonError(res, 400, 'Petición no válida.')
    return
  }

  await new Promise<void>((resolveRequest) => {
    const upstreamReq = forwardHttpRequest(
      {
        hostname: upstreamHost,
        port: upstreamPort,
        path: pathname,
        method: 'POST',
        headers: buildForwardHeaders(req, upstreamHost, upstreamPort, body.length),
      },
      upstreamRes => {
        res.writeHead(upstreamRes.statusCode || 502, upstreamRes.headers)
        upstreamRes.pipe(res)
        upstreamRes.on('end', () => resolveRequest())
        upstreamRes.on('error', () => resolveRequest())
      },
    )
    upstreamReq.setTimeout(READ_TIMEOUT_MS, () => {
      upstreamReq.destroy(new Error('Upstream timeout'))
    })
    upstreamReq.on('error', () => {
      sendJsonError(res, 503, 'El servidor de Openfy no está disponible.')
      resolveRequest()
    })
    req.on('close', () => {
      if (!res.writableEnded && !upstreamReq.destroyed) upstreamReq.destroy()
    })
    upstreamReq.end(body)
  })
}

function listenHttps(server: HttpsServer, port: number): Promise<number> {
  return new Promise((resolvePort, rejectListen) => {
    const onError = (error: NodeJS.ErrnoException) => {
      server.off('listening', onListening)
      rejectListen(error)
    }
    const onListening = () => {
      server.off('error', onError)
      const address = server.address()
      if (!address || typeof address === 'string') {
        rejectListen(new Error('No se pudo obtener el puerto del servidor LAN.'))
        return
      }
      resolvePort(address.port)
    }
    server.once('error', onError)
    server.once('listening', onListening)
    server.listen(port, '0.0.0.0')
  })
}

export function resolveNitroUpstreamPort(env: NodeJS.ProcessEnv = process.env): number {
  const raw = env.NITRO_PORT || env.PORT
  if (!raw) return 3000
  const parsed = Number(raw)
  return Number.isInteger(parsed) && parsed >= 1 && parsed <= 65535 ? parsed : 3000
}

export async function startStandaloneSyncLan(options: {
  port?: number
  upstreamHost?: string
  upstreamPort?: number
  dataDir?: string
} = {}): Promise<StandaloneSyncState> {
  if (activeServer && activeState) return activeState

  const identity = await ensureSyncIdentity(options.dataDir)
  const upstreamHost = options.upstreamHost || '127.0.0.1'
  const upstreamPort = options.upstreamPort ?? resolveNitroUpstreamPort()

  const server = createHttpsServer(
    {
      cert: identity.certPem,
      key: identity.keyPem,
      minVersion: 'TLSv1.2',
      maxHeaderSize: MAX_HEADER_BYTES,
    },
    (req, res) => {
      void handleSyncLanRequest(req, res, upstreamHost, upstreamPort)
    },
  )
  server.requestTimeout = READ_TIMEOUT_MS
  server.headersTimeout = READ_TIMEOUT_MS

  const preferredPort = options.port ?? PREFERRED_SYNC_PORT
  let boundPort: number
  try {
    boundPort = await listenHttps(server, preferredPort)
  } catch (error) {
    const code = (error as NodeJS.ErrnoException)?.code
    if (code === 'EADDRINUSE' && preferredPort !== 0) {
      boundPort = await listenHttps(server, 0)
    } else {
      server.close()
      throw error
    }
  }

  activeServer = server
  activeState = {
    serviceId: identity.serviceId,
    pin: identity.pin,
    port: boundPort,
    name: hostname(),
  }
  return activeState
}

export function getStandaloneSyncState(): StandaloneSyncState | null {
  return activeState
}

export async function stopStandaloneSyncLan(): Promise<void> {
  const server = activeServer
  activeServer = undefined
  activeState = null
  if (!server) return
  server.closeAllConnections?.()
  await new Promise<void>(resolveClose => server.close(() => resolveClose()))
}
