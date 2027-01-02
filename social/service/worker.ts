import { serveSocial } from './api'
import { cleanup, type Storage } from './storage'

interface Statement {
  bind(...values: unknown[]): Statement
  all<T>(): Promise<{ results: T[] }>
}
import { LiveHub, fresh, type Channel, type Peer } from './live'
interface Environment {
  LIVE?: { idFromName(name: string): unknown, get(id: unknown): { fetch(req: Request): Promise<Response> } }
  SOCIAL: { prepare(sql: string): Statement, batch(statements: Statement[]): Promise<unknown> }
  SOCIAL_ORIGIN: string
  FIREBASE_API_KEY: string
  FIREBASE_PROJECT_ID: string
  GOOGLE_CLIENT_ID?: string
  GOOGLE_CLIENT_SECRET?: string
  GOOGLE_AUTH_MODE?: string
  MODERATOR_FIREBASE_UID?: string
  SOCIAL_DISABLE?: string
  SOCIAL_TRANSFER_BYTES?: string
  SOCIAL_STORAGE_BYTES?: string
}
function storage(env: Environment): Storage {
  return {
    async query<T>(sql: string, ...args: unknown[]) {
      return (await env.SOCIAL.prepare(sql).bind(...args).all<T>()).results
    },
    async batch(items) {
      await env.SOCIAL.batch(items.map(([sql, ...args]) => args.length ? env.SOCIAL.prepare(sql).bind(...args) : env.SOCIAL.prepare(sql)))
    },
  }
}
export default {
  async fetch(req: Request, env: Environment) {
    if (!env.SOCIAL_ORIGIN || !env.SOCIAL_ORIGIN.startsWith('https://') || new URL(req.url).origin !== env.SOCIAL_ORIGIN ||
      !env.SOCIAL || !env.FIREBASE_API_KEY || !env.FIREBASE_PROJECT_ID) return new Response(null, { status: 503 })
    const hub = env.LIVE?.get(env.LIVE.idFromName('openfy-v1'))
    if (new URL(req.url).pathname === '/v1/events') {
      if (!hub || req.method !== 'GET' || req.headers.get('Upgrade')?.toLowerCase() !== 'websocket' || new URL(req.url).search)
        return new Response(null, { status: 404 })
      return hub.fetch(req)
    }
    return serveSocial(req, storage(env), {
      notify: hub ? async event => {
        const response = await hub.fetch(new Request('https://internal/notify', { method: 'POST', body: JSON.stringify(event) }))
        if (!response.ok) throw Error('Event service unavailable')
      } : undefined,
      origin: env.SOCIAL_ORIGIN, firebaseKey: env.FIREBASE_API_KEY, firebaseProject: env.FIREBASE_PROJECT_ID, googleId: env.GOOGLE_CLIENT_ID,
      googleSecret: env.GOOGLE_CLIENT_SECRET, googleManaged: env.GOOGLE_AUTH_MODE === 'firebase',
      operator: env.MODERATOR_FIREBASE_UID ? 'firebase:' + env.MODERATOR_FIREBASE_UID : undefined,
      disable: env.SOCIAL_DISABLE?.split(','), ip: req.headers.get('CF-Connecting-IP') || '',
      transferBytes: Number(env.SOCIAL_TRANSFER_BYTES) || undefined,
      storageBytes: Number(env.SOCIAL_STORAGE_BYTES) || undefined,
    })
  },
  async scheduled(_event: unknown, env: Environment) { await cleanup(storage(env), Date.now()) },
}

interface Socket extends WebSocket {
  serializeAttachment(data: unknown): void
  deserializeAttachment(): Peer | { key: string }
}
interface State {
  acceptWebSocket(ws: Socket): void
  getWebSockets(): Socket[]
  setWebSocketAutoResponse(pair: unknown): void
  storage: { put(key: string, value: Peer): Promise<void>, get(key: string): Promise<Peer | undefined>, delete(key: string): Promise<unknown> }
}
declare const WebSocketPair: new () => { 0: Socket, 1: Socket }
declare const WebSocketRequestResponsePair: new (request: string, response: string) => unknown
export class SocialLive {
  private hub: LiveHub
  constructor(private ctx: State, env: Environment) {
    this.hub = new LiveHub(storage(env), () => ctx.getWebSockets().filter(ws => ws.readyState === 1).map(ws => this.channel(ws)), env.SOCIAL_DISABLE?.split(','))
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'))
  }
  private channel(ws: Socket): Channel {
    const store = this.ctx.storage
    return {
      async read() {
        const value = ws.deserializeAttachment()
        if ('seq' in value) return value
        const peer = await store.get(value.key)
        if (!peer) throw Error()
        return peer
      },
      async save(p) {
        // Attachments hold up to 16,384 bytes. Spill larger interest sets only, or
        // all those an older runtime refuses, because each spill is a billed write.
        const spilled = !('seq' in ws.deserializeAttachment())
        let attached = JSON.stringify(p).length <= 15_000
        if (attached) try { ws.serializeAttachment(p) } catch { attached = false }
        if (!attached) {
          await store.put(p.key, p)
          ws.serializeAttachment({ key: p.key })
        } else if (spilled) await store.delete(p.key)
      },
      send: data => ws.send(data),
      close(code) { if (ws.readyState === 1) ws.close(code) },
    }
  }
  async fetch(req: Request) {
    if (req.method === 'POST' && req.url === 'https://internal/notify') {
      try { await this.hub.notice(await req.json()); return new Response(null, { status: 204 }) }
      catch {
        for (const ws of this.ctx.getWebSockets()) this.channel(ws).close(4010)
        return new Response(null, { status: 503 })
      }
    }
    if (this.ctx.getWebSockets().length >= 500) return new Response(null, { status: 503 })
    const pair = new WebSocketPair()
    this.ctx.acceptWebSocket(pair[1])
    pair[1].serializeAttachment(fresh())
    return new Response(null, { status: 101, webSocket: pair[0] } as ResponseInit)
  }
  webSocketMessage(ws: Socket, msg: string | ArrayBuffer) { return this.hub.message(this.channel(ws), msg) }
  async webSocketClose(ws: Socket, code: number) {
    const value = ws.deserializeAttachment()
    try { await this.hub.disconnect(this.channel(ws)) }
    finally {
      // Hibernatable sockets still need an explicit reply in CLOSING.
      // An abnormal disconnect (1006) has no incoming close frame.
      if (code !== 1006 && ws.readyState !== 3) ws.close(1000)
      if (!('seq' in value)) await this.ctx.storage.delete(value.key)
    }
  }
  webSocketError(ws: Socket) { return this.webSocketClose(ws, 1011) }
}
