import { cachePut, readSecure, erase } from './storage'
import { openGif } from './gif'
import { cropRect, centered } from './crop'
import { inspectJpeg } from '../shared/jpeg'
import { base64, decode } from '../shared/vault'
import type { MediaKind, MediaMode } from '../shared/policy'
import type { SocialController } from './controller'

export interface Frames { id: string, parts: string[], fps: number, mode?: MediaMode, still?: boolean, cached?: boolean }
export function dataUrl(bytes: string) { return 'data:image/jpeg;base64,' + bytes }
function mediaKey(client: SocialController, owner: string, id: string) {
  return client.state.origin + '/' + (client.state.me?.id || 'guest') + '/' + owner + '/' + id
}
export async function rememberUpload(client: SocialController, owner: string, file: Frames) {
  const session = client.transport.auth
  if (session?.owner !== owner) return
  const key = mediaKey(client, owner, file.id)
  await cachePut(key, { id: file.id, parts: file.parts, fps: file.fps }).catch(() => undefined)
  if (session !== client.transport.auth) await erase('media:' + key).catch(() => undefined)
}
const loading = new WeakMap<SocialController, Map<string, Promise<Frames | undefined>>>()
export function fetchFrames(client: SocialController, owner: string, id: string, kind: MediaKind, play = false) {
  const key = mediaKey(client, owner, id)
  const slot = [key, client.state.generation, client.transport.auth?.device, kind, play].join(':')
  let requests = loading.get(client)
  if (!requests) { requests = new Map(); loading.set(client, requests) }
  const existing = requests.get(slot)
  if (existing) return existing
  const task = readFrames(client, key, owner, id, kind, play).finally(() => requests.delete(slot))
  requests.set(slot, task)
  return task
}
async function readFrames(client: SocialController, key: string, owner: string, id: string, kind: MediaKind, play: boolean) {
  const session = client.transport.auth
  const origin = client.transport.origin
  const cache = await readSecure<Frames>('media:' + key).catch(() => undefined)
  if (session !== client.transport.auth || origin !== client.transport.origin) return
  const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches ||
    (navigator as Navigator & { connection?: { saveData?: boolean } }).connection?.saveData === true
  const cached = !!cache?.parts?.length && (!cache.still || reduce && !play)
  // A decrypted local copy never grants access by itself. Each visit needs the same image
  // in /me, in a profile just authorized by the service, or in a separate permission check.
  const me = client.state.me
  const own = session?.owner === owner && me?.id === owner && me[kind]?.id === id
  if (cached && cache?.id === id && (own || await client.mayShow(owner, kind, id))) {
    if (session !== client.transport.auth || origin !== client.transport.origin) return
    return reduce && !play ? { ...cache, still: true, parts: cache.parts.slice(0, 1) } : cache
  }
  try {
    const result = await client.request<Frames>('media', { owner, id, kind, cached, poster: reduce && !play, play })
    if (result.id !== id) throw new Error('La versión ha cambiado.')
    if (result.cached && cache) return reduce && !play ? { ...cache, still: true, parts: cache.parts.slice(0, 1) } : cache
    if (!result.parts?.length) return
    await cachePut(key, result).catch(() => undefined)
    if (session !== client.transport.auth || origin !== client.transport.origin) {
      await erase('media:' + key).catch(() => undefined)
      return
    }
    return result
  } catch (err) {
    await erase('media:' + key).catch(() => undefined)
    throw err
  }
}
function waitEvent(node: EventTarget, name: string) {
  return new Promise<void>((resolve, reject) => {
    const timeout = setTimeout(fail, 10000)
    function stop() { clearTimeout(timeout); node.removeEventListener(name, done); node.removeEventListener('error', fail) }
    function done() { stop(); resolve() }
    function fail() { stop(); reject(new Error('No se pudo abrir este archivo. Prueba con otra imagen o vídeo.')) }
    node.addEventListener(name, done)
    node.addEventListener('error', fail)
  })
}
export function validateMedia(file: File) {
  if (!/^image\/(jpeg|png|webp|gif|avif|heic|heif)$|^video\/(mp4|quicktime|webm|ogg)$/.test(file.type) || file.size > 65_000_000)
    throw new Error('Elige una foto, GIF o vídeo compatible de hasta 65 MB.')
}
export async function encodeFile(file: File, kind: MediaKind, crop = centered()) {
  validateMedia(file)
  const video = file.type.startsWith('video/')
  const gif = file.type === 'image/gif' && kind === 'banner' ? await openGif(file) : undefined
  const url = URL.createObjectURL(file)
  const source = gif?.surface ?? (video ? document.createElement('video') : new Image())
  const banner = kind === 'banner'
  try {
    if (source instanceof HTMLVideoElement) {
      source.muted = true
      source.playsInline = true
      source.preload = 'auto'
      const ready = waitEvent(source, 'loadeddata')
      source.src = url
      await ready
    } else if (source instanceof HTMLImageElement) {
      const ready = waitEvent(source, 'load')
      source.src = url
      await ready
    }
    const w = source instanceof HTMLVideoElement ? source.videoWidth : source instanceof HTMLImageElement ? source.naturalWidth : source.width
    const h = source instanceof HTMLVideoElement ? source.videoHeight : source instanceof HTMLImageElement ? source.naturalHeight : source.height
    if (!w || !h || w * h > 50e6) throw new Error('Esta imagen es demasiado grande.')
    const animated = banner && (video || gif?.animated)
    const fps = animated ? 10 : 1
    const length = source instanceof HTMLVideoElement ? Math.min(6, source.duration || 1) : gif ? gif.duration / 1000 : 1
    const count = animated ? Math.max(1, Math.ceil(length * fps)) : 1
    const canvas = document.createElement('canvas')
    const ctx = canvas.getContext('2d', { alpha: false })!
    function frame(size: number, budget: number) {
      canvas.width = size
      canvas.height = banner ? Math.round(size / 3) : size
      const rect = cropRect(w, h, size, canvas.height, crop)
      ctx.drawImage(source, rect.x, rect.y, rect.width, rect.height)
      for (const quality of [.86,.70,.56,.42,.32,.22]) {
        const base = canvas.toDataURL('image/jpeg', quality).split(',')[1]!
        if (base.length * .75 <= budget + 2048) {
          const bytes = decode(base)
          const clean = inspectJpeg(bytes, true)
          if (clean.bytes <= budget) return base64(bytes.subarray(0, clean.bytes))
        }
      }
      throw new Error('Demasiado detalle para este clip. Prueba con un recorte más corto.')
    }
    const poster = banner ? frame(600, 79_000) : undefined
    const parts = []
    for (let i = 0; i < count; i++) {
      if (i && source instanceof HTMLVideoElement) {
        const ready = waitEvent(source, 'seeked')
        source.currentTime = i / fps
        await ready
      } else if (i && gif) await gif.seek(i * 1000 / fps)
      if (animated && document.visibilityState === 'hidden') throw new Error('Vuelve a abrir el editor para preparar el clip.')
      parts.push(frame(animated ? 480 : banner ? 1200 : 256, banner ? Math.min(160_000, Math.floor(895_000 / count)) : 34_000))
    }
    return { kind, parts, poster: poster === parts[0] ? undefined : poster, fps }
  } finally {
    source.removeAttribute('src')
    if (source instanceof HTMLVideoElement) source.load()
    URL.revokeObjectURL(url)
  }
}
