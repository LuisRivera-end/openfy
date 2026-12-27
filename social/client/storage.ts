import { base64, decode } from '../shared/vault'
const storeName = 'items'
let opened: Promise<IDBDatabase> | undefined
function database() {
  return opened ??= new Promise((resolve, reject) => {
    const request = indexedDB.open('openfy-social-v1', 1)
    request.onupgradeneeded = () => request.result.createObjectStore(storeName)
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(new Error('No se puede abrir el almacenamiento protegido de este dispositivo.'))
  })
}
async function request<T>(f: (s: IDBObjectStore) => IDBRequest, write = false) {
  const db = await database()
  return new Promise<T>((resolve, reject) => {
    const tx = db.transaction(storeName, write ? 'readwrite' : 'readonly')
    const q = f(tx.objectStore(storeName))
    tx.oncomplete = () => resolve(q.result as T)
    tx.onabort = () => reject(tx.error)
    tx.onerror = () => reject(tx.error)
  })
}
const get = <T>(k: string) => request<T | undefined>(s => s.get(k))
const set = (k: string, v: unknown) => request(s => s.put(v, k), true)
export const erase = (k: string) => request(s => s.delete(k), true)
export async function purge(prefix: string) {
  const keys = await request<IDBValidKey[]>(s => s.getAllKeys())
  await Promise.all(keys.filter(k => typeof k === 'string' && k.startsWith(prefix)).map(k => erase(String(k))))
}
let loadingKey: Promise<CryptoKey> | undefined
let localKey: (() => Promise<string>) | undefined
// A file-backed WKWebView cannot reliably persist CryptoKey objects using structured clone.
// Only the bundled iPhone entry point supplies this function, before reading any account.
export function useInstallationKey(reader: () => Promise<string>) {
  if (localKey || loadingKey) throw new Error('La protección local ya se inició.')
  localKey = reader
}
async function deviceKey() {
  if (localKey) {
    const bytes = decode(await localKey())
    try {
      if (bytes.byteLength !== 32) throw new Error('La clave de este dispositivo no es válida.')
      return await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt'])
    } finally { bytes.fill(0) }
  }
  const key = await get<CryptoKey>('installation')
  if (key) return key
  const created = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt','decrypt'])
  // A simultaneous first launch in a second tab must not replace the first key.
  await request(s => s.add(created, 'installation'), true).catch(() => undefined)
  const result = await get<CryptoKey>('installation')
  if (!result) throw new Error('Activa el almacenamiento seguro para iniciar sesión.')
  return result
}
const key = () => loadingKey ??= deviceKey().catch(error => { loadingKey = undefined; throw error })
export async function writeSecure(name: string, value: unknown) {
  const iv = crypto.getRandomValues(new Uint8Array(12))
  const data = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: new TextEncoder().encode(name) },
    await key(), new TextEncoder().encode(JSON.stringify(value)))
  await set(name, { iv: base64(iv), data: base64(new Uint8Array(data)) })
}
export async function readSecure<T>(name: string): Promise<T | undefined> {
  const row = await get<{ iv: string, data: string }>(name)
  if (!row) return
  const data = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: decode(row.iv), additionalData: new TextEncoder().encode(name) },
    await key(), decode(row.data))
  return JSON.parse(new TextDecoder().decode(data)) as T
}
export async function cachePut(id: string, value: unknown) {
  await writeSecure('media:' + id, value)
  const keys = await request<IDBValidKey[]>(s => s.getAllKeys(IDBKeyRange.bound('media:', 'media:\uffff')))
  if (keys.length > 70) await Promise.all(keys.filter(k => k !== 'media:' + id).slice(0, keys.length - 70).map(k => erase(String(k))))
}
