/** Isolated integration fixture. Never starts against the personal library. */
import { createServer } from 'node:https'
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { randomBytes, randomUUID, timingSafeEqual } from 'node:crypto'
import { z } from 'zod'
import {
  authenticateBearerToken,
  capturePlaylist,
  createPairing,
  exchangeSync,
  pairDevice,
  revokeSyncDevice,
  SyncError,
} from '../server/utils/device-sync'
import { ensureSyncIdentity } from '../server/utils/sync-lan'
import { subscribeSyncEvents } from '../server/utils/sync-events'
import { closeDatabase, libraryConnection } from '../server/database'
import { saveYouTubeSong } from '../server/utils/saved-music'

const root = resolve(process.argv[2] || 'output/android-sync/state')
const port = Number(process.env.OPENFY_SYNC_TEST_PORT || 4438)
mkdirSync(root, { recursive: true })
process.env.OPENFY_DATA_DIR = root

const testSecret = randomBytes(24).toString('hex')
const secretFile = resolve('output/android-sync/secret.txt')
mkdirSync(dirname(secretFile), { recursive: true })
writeFileSync(secretFile, testSecret, 'utf8')

function hasValidTestSecret(headerValue: string | string[] | undefined): boolean {
  if (typeof headerValue !== 'string' || headerValue.length === 0) return false
  const provided = Buffer.from(headerValue, 'utf8')
  const expected = Buffer.from(testSecret, 'utf8')
  return provided.length === expected.length && timingSafeEqual(provided, expected)
}

const identity = await ensureSyncIdentity(root)
process.env.OPENFY_SYNC_LAN = 'desktop'
process.env.OPENFY_SYNC_SERVICE_ID = identity.serviceId
process.env.OPENFY_SYNC_PIN = identity.pin
process.env.OPENFY_SYNC_PORT = String(port)
process.env.OPENFY_SYNC_NAME = 'Openfy Test Host'

const db = libraryConnection()
const a = { videoId: 'abcdefghijk', title: 'Sincronización A', artists: ['Openfy'], album: null, artwork: null, duration: 120 }
const b = { ...a, videoId: '12345678901', title: 'Sincronización B' }
saveYouTubeSong({ song: a, favorite: true })
saveYouTubeSong({ song: b })
const playlistId = randomUUID(), localA = randomUUID(), localB = randomUUID()
db.prepare('INSERT INTO playlists(id,name,track_ids,revision,updated_at) VALUES(?,?,?,1,?)').run(
  playlistId,
  'Mixta del PC',
  JSON.stringify([localA, `youtube:${a.videoId}`, localB]),
  Date.now(),
)
capturePlaylist(playlistId)

let drop = false
const sessionsSchema = z.array(z.unknown()).max(100)

const server = createServer({ cert: identity.certPem, key: identity.keyPem, minVersion: 'TLSv1.2' }, async (req, res) => {
  const pathname = (req.url || '/').split('?')[0] || '/'
  if (req.method === 'GET' && pathname === '/api/sync/v1/events') {
    const token = String(req.headers.authorization || '').match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1]
    if (!token) {
      res.writeHead(401, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ error: 'Vincula este dispositivo desde Ajustes.' }))
      return
    }
    let deviceId: string
    try {
      deviceId = authenticateBearerToken(token)
    } catch (error) {
      res.writeHead(error instanceof SyncError ? error.statusCode : 401, { 'Content-Type': 'application/json' })
      res.end(JSON.stringify({ error: error instanceof Error ? error.message : 'No autorizado.' }))
      return
    }
    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-store',
      Connection: 'keep-alive',
    })
    res.flushHeaders?.()
    let closed = false
    const unsubscribe = subscribeSyncEvents(
      payload => {
        if (!closed && !res.destroyed && !res.writableEnded) {
          res.write(`event: syncAvailable\ndata: ${JSON.stringify(payload)}\n\n`)
        }
      },
      { deviceId, onClose: () => cleanup() },
    )
    const ping = setInterval(() => {
      if (!closed && !res.destroyed && !res.writableEnded) res.write(': ping\n\n')
    }, 25_000)
    ping.unref?.()
    const cleanup = () => {
      if (closed) return
      closed = true
      clearInterval(ping)
      unsubscribe()
      req.off('close', cleanup)
      res.off('close', cleanup)
      res.off('error', cleanup)
      if (!res.writableEnded && !res.destroyed) res.end()
    }
    req.on('close', cleanup)
    res.on('close', cleanup)
    return
  }

  try {
    if (pathname.startsWith('/test/') && !hasValidTestSecret(req.headers['x-openfy-test-secret'])) {
      throw new SyncError('No autorizado.', 401)
    }
    let exchangeToken = ''
    if (pathname === '/api/sync/v1/exchange') {
      const token = String(req.headers.authorization || '').match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1]
      if (!token) throw new SyncError('Vincula este dispositivo desde Ajustes.', 401)
      authenticateBearerToken(token)
      exchangeToken = token
    }
    const raw: Buffer[] = []
    let size = 0
    for await (const chunk of req) {
      size += chunk.length
      if (size > 8 * 1024 * 1024) throw new SyncError('Body too large', 413)
      raw.push(chunk)
    }
    const body = raw.length ? JSON.parse(Buffer.concat(raw).toString()) : {}
    let response: unknown
    switch (pathname) {
      case '/test/bootstrap': {
        saveYouTubeSong({ song: a, favorite: true })
        db.prepare('UPDATE playlists SET name=?,track_ids=?,revision=revision+1,updated_at=? WHERE id=?').run(
          'Mixta del PC',
          JSON.stringify([localA, `youtube:${a.videoId}`, localB]),
          Date.now(),
          playlistId,
        )
        capturePlaylist(playlistId)
        response = {
          ...createPairing(),
          pin: identity.pin,
          serviceId: identity.serviceId,
          port,
          playlistId,
          localA,
          localB,
          a,
          b,
        }
        break
      }
      case '/test/drop-next':
        drop = true
        response = { ok: true }
        break
      case '/test/state':
        response = {
          playlist: db.prepare('SELECT id,name,track_ids FROM playlists WHERE id=?').get(playlistId),
          favorite: db.prepare('SELECT favorite FROM youtube_songs WHERE video_id=?').get(a.videoId),
          operations: db.prepare('SELECT COUNT(*) AS count FROM sync_operations').get(),
          dropPending: drop,
        }
        break
      case '/test/revoke':
        revokeSyncDevice(body.deviceId)
        response = { ok: true }
        break
      case '/api/sync/v1/pair':
        response = pairDevice(body.code, body.deviceId, body.name)
        break
      case '/api/sync/v1/exchange': {
        const operations = body.operations || []
        for (const op of operations) {
          if (op.kind === 'favorite' && !op.entityId.startsWith('youtube:')) throw new SyncError('Local favorite leaked')
          if (op.kind === 'playlist' && op.payload.trackIds.some((id: string) => !id.startsWith('youtube:'))) {
            throw new SyncError('Local playlist reference leaked')
          }
        }
        const sessions = body.sessions === undefined ? undefined : sessionsSchema.parse(body.sessions)
        response = exchangeSync(
          body.deviceId,
          exchangeToken,
          body.cursor ?? 0,
          operations,
          {
            listeningDeviceId: body.listeningDeviceId,
            preferences: body.preferences,
            telemetryCursor: body.telemetryCursor,
            sessions,
          },
        )
        if (drop) {
          drop = false
          req.socket.destroy()
          return
        }
        break
      }
      default:
        throw new SyncError('Not found', 404)
    }
    res.writeHead(200, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify(response))
  } catch (error) {
    res.writeHead(error instanceof SyncError ? error.statusCode : 500, { 'Content-Type': 'application/json' })
    res.end(JSON.stringify({ error: error instanceof Error ? error.message : 'Error' }))
  }
})

server.listen(port, '0.0.0.0', () => {
  console.log(`ANDROID_SYNC_HOST_READY port=${port} serviceId=${identity.serviceId} pin=${identity.pin} secret=${testSecret}`)
})
process.on('SIGINT', () => server.close(() => { closeDatabase(); process.exit(0) }))
