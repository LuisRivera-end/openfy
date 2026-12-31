import { serveSocial } from './api'
import { cleanup, type Storage } from './storage'

interface Statement {
  bind(...values: unknown[]): Statement
  all<T>(): Promise<{ results: T[] }>
}
interface Environment {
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
    return serveSocial(req, storage(env), {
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
