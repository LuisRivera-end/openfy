import { DatabaseSync } from 'node:sqlite'
import { readFileSync } from 'node:fs'
import { randomBytes, scrypt, timingSafeEqual } from 'node:crypto'
import { promisify } from 'node:util'
import { requireThat, type Storage } from './storage'
import { digest, type Provider } from './model'

const derive = promisify(scrypt)
export function openLocal(dbPath = ':memory:', schema = 'social/service/schema.sql') {
  const db = new DatabaseSync(dbPath)
  db.exec('PRAGMA journal_mode = WAL')
  db.exec(readFileSync(schema, 'utf8'))
  const storage: Storage = {
    async query<T>(sql: string, ...args: (number|string|null)[]) {
      return db.prepare(sql).all(...args) as T[]
    },
    async batch(items) {
      db.exec('BEGIN IMMEDIATE')
      try {
        for (const [sql, ...values] of items) db.prepare(sql).all(...values)
        db.exec('COMMIT')
      } catch (error) {
        db.exec('ROLLBACK')
        throw error
      }
    },
  }
  return { db, storage }
}
// Test identities exist only in the loopback runner. This module is never bundled into the Worker.
export const localIdentity: Provider = {
  async authenticate(body, tx) {
    const email = String(body.email || '').toLowerCase().trim()
    const password = String(body.password || '')
    requireThat(/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) && email.length <= 240 && password.length >= 8 && password.length <= 256,
      'credentials', 'Escribe un correo válido y una contraseña de al menos ocho caracteres.')
    const uid = 'test:' + await digest(email)
    const key = 'local:' + uid
    const old = await tx.get<{salt: string, hash: string}>(key)
    const salt = old?.salt ?? randomBytes(16).toString('base64')
    const hash = await derive(password, salt, 64) as Buffer
    if (old) {
      requireThat(timingSafeEqual(hash, Buffer.from(old.hash, 'base64')), 'credentials', 'No se pudo iniciar sesión.', 403)
      requireThat(!body.register, 'registered', 'Esta cuenta ya existe.', 409)
    } else {
      requireThat(body.register === true && body.handle, 'credentials', 'No se pudo iniciar sesión.', 403)
      tx.put(key, { salt, hash: hash.toString('base64') })
    }
    return { uid, verified: true }
  },
}
