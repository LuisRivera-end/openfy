import { catalog, record, type Catalog } from './catalog'
import type { Protection } from './policy'

export type Sealed = { v: 1, iv: string, data: string, authorization: string }
export type LibraryCopy = { mode: 'automatic', data: Catalog } | { mode: 'advanced', data: Sealed }
export type Revision = { rev: number, mode: Protection, copy?: LibraryCopy }
export function hex(bytes: Uint8Array) { return Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('') }
export const randomId = () => hex(crypto.getRandomValues(new Uint8Array(16)))
export function playlistId() {
  const id = randomId()
  return [id.slice(0, 8), id.slice(8, 12), '4' + id.slice(13, 16), '8' + id.slice(17, 20), id.slice(20)].join('-')
}
export async function checksum(value: string) {
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))))
}
export function base64(bytes: Uint8Array) {
  let str = ''
  for (let i = 0; i < bytes.length; i += 16384) str += String.fromCharCode(...bytes.subarray(i, i + 16384))
  return btoa(str)
}
export function decode(value: string) { return Uint8Array.from(atob(value), c => c.charCodeAt(0)) }
export function recoveryCode() {
  return hex(crypto.getRandomValues(new Uint8Array(32))).match(/.{8}/g)!.join('-')
}
export function validRecovery(value: string) { return /^[a-f0-9]{64}$/i.test(value.replace(/[\s-]/g, '')) }
async function keyOf(code: string) {
  if (!validRecovery(code)) throw new Error('Revisa tu código de recuperación.')
  const raw = Uint8Array.from(code.replace(/[\s-]/g, '').match(/../g)!, s => parseInt(s, 16))
  return crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt'])
}
const context = (owner: string, revision: number) => new TextEncoder().encode('openfy-library-v1/' + owner + '/' + revision)
export async function seal(owner: string, revision: number, code: string, value: Catalog): Promise<Sealed> {
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const secret = randomId() + randomId()
  const plain = new TextEncoder().encode(JSON.stringify({ secret, library: catalog(value) }))
  const encrypted = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: context(owner, revision) }, await keyOf(code), plain)
  // Keep the field order of the service. Both sides hash this exact text.
  return { v: 1, iv: base64(iv), data: base64(new Uint8Array(encrypted)), authorization: await checksum(secret) }
}
export async function unlock(owner: string, revision: number, code: string, value: Sealed) {
  try {
    const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: decode(value.iv), additionalData: context(owner, revision) },
      await keyOf(code), decode(value.data))
    const data = record(JSON.parse(new TextDecoder().decode(plain)))
    if (typeof data.secret !== 'string' || value.authorization !== await checksum(data.secret)) throw new Error()
    return { secret: data.secret, value: catalog(data.library) }
  } catch { throw new Error('No se pudo abrir la copia. Comprueba el código en tu otro dispositivo.') }
}
