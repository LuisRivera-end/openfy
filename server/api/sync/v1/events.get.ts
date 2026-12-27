import { authenticateBearerToken, SyncError } from '../../../utils/device-sync'
import { subscribeSyncEvents } from '../../../utils/sync-events'

const PING_INTERVAL_MS = 25_000

export default defineEventHandler(event => {
  const token = getHeader(event, 'authorization')?.match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1]
  if (!token) throw createError({ statusCode: 401, message: 'Vincula este dispositivo desde Ajustes.' })
  let deviceId: string
  try {
    deviceId = authenticateBearerToken(token)
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }

  const res = event.node.res
  const req = event.node.req
  res.writeHead(200, {
    'Content-Type': 'text/event-stream; charset=utf-8',
    'Cache-Control': 'no-cache, no-store',
    Connection: 'keep-alive',
    'X-Accel-Buffering': 'no',
  })
  // URLSession may hold the response until the first body byte: do not make it wait for the 25 s ping.
  res.write(': ping\n\n')

  return new Promise<void>((resolve) => {
    let closed = false

    const unsubscribe = subscribeSyncEvents(
      payload => {
        if (closed || res.destroyed || res.writableEnded) return
        res.write(`event: syncAvailable\ndata: ${JSON.stringify(payload)}\n\n`)
      },
      { deviceId, onClose: () => cleanup() },
    )

    const pingTimer = setInterval(() => {
      if (closed || res.destroyed || res.writableEnded) return
      res.write(': ping\n\n')
    }, PING_INTERVAL_MS)
    pingTimer.unref?.()

    const cleanup = () => {
      if (closed) return
      closed = true
      clearInterval(pingTimer)
      unsubscribe()
      req.off('close', cleanup)
      res.off('close', cleanup)
      res.off('error', cleanup)
      if (!res.writableEnded && !res.destroyed) res.end()
      resolve()
    }

    req.on('close', cleanup)
    res.on('close', cleanup)
    res.on('error', cleanup)
  })
})
