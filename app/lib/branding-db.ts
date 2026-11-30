import Dexie, { type Table } from 'dexie'
import { sha256 } from '@noble/hashes/sha2.js'
import {
  MAX_CUSTOM_FONTS,
  MAX_CUSTOM_FONT_BYTES,
  MAX_CUSTOM_LOGO_BYTES,
  USER_FONT_PREFIX,
} from '../../shared/utils/branding'
import { parseSfntFont } from '../../shared/utils/font-name'

export type WebFontFormat = 'ttf' | 'otf' | 'woff' | 'woff2'

export interface CustomFontRecord {
  id: string
  family: string
  displayName: string
  fileName: string
  format: WebFontFormat
  size: number
  importedAt: number
  data: ArrayBuffer | Blob
}

export type CustomFontMeta = Omit<CustomFontRecord, 'data'>

export interface CustomLogoRecord {
  id: 'custom'
  png512: ArrayBuffer | Blob
  previewDataUrl: string
  updatedAt: number
}

export const CUSTOM_LOGO_STORAGE_KEY = 'openfy-logo-custom'

class BrandingDatabase extends Dexie {
  fonts!: Table<CustomFontRecord, string>
  logos!: Table<CustomLogoRecord, string>

  constructor() {
    super('openfy-branding')
    this.version(1).stores({
      fonts: 'id,importedAt',
      logos: 'id',
    })
  }
}

let db: BrandingDatabase | undefined
export function brandingDatabase(): BrandingDatabase {
  return (db ||= new BrandingDatabase())
}

const registeredFaces = new Map<string, FontFace>()

export function userFontFamilyName(id: string): string {
  return `openfy-user-${id}`
}

function sha256Hex16(bytes: Uint8Array): string {
  const digest = sha256(bytes)
  return Array.from(digest.slice(0, 8), b => b.toString(16).padStart(2, '0')).join('')
}

async function requestPersistentStorage(): Promise<void> {
  try {
    if (typeof navigator !== 'undefined' && typeof navigator.storage?.persist === 'function') {
      await navigator.storage.persist()
    }
  } catch { /* Best effort across browsers/contexts. */ }
}

function cleanFileStem(fileName: string): string {
  const stem = fileName.replace(/\.[^.]+$/, '').trim()
  return stem || 'Fuente personalizada'
}

function detectFontMetadata(bytes: Uint8Array, fileName: string): { format: WebFontFormat; family: string; displayName: string } {
  if (bytes.byteLength < 12) throw new Error('Archivo de fuente vacío o dañado.')
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const sig = view.getUint32(0, false)
  if (sig === 0x774f4646) { // 'wOFF'
    const stem = cleanFileStem(fileName)
    return { format: 'woff', family: stem, displayName: stem }
  }
  if (sig === 0x774f4632) { // 'wOF2'
    const stem = cleanFileStem(fileName)
    return { format: 'woff2', family: stem, displayName: stem }
  }
  const parsed = parseSfntFont(bytes)
  const hasDistinctSubfamily = parsed.subfamily && !/^(regular|normal|400)$/i.test(parsed.subfamily)
  const displayName = hasDistinctSubfamily ? `${parsed.family} ${parsed.subfamily}` : parsed.family
  return { format: parsed.format, family: parsed.family, displayName }
}

export async function registerUserFontFace(id: string, data: ArrayBuffer | Blob): Promise<void> {
  if (typeof FontFace === 'undefined' || !document.fonts) return
  const existing = registeredFaces.get(id)
  if (existing) {
    document.fonts.delete(existing)
    registeredFaces.delete(id)
  }
  const buffer = data instanceof ArrayBuffer ? data : await data.arrayBuffer()
  const face = new FontFace(userFontFamilyName(id), buffer, { display: 'swap' })
  await face.load()
  document.fonts.add(face)
  registeredFaces.set(id, face)
}

export function unregisterUserFontFace(id: string): void {
  const existing = registeredFaces.get(id)
  if (existing && document.fonts) {
    document.fonts.delete(existing)
    registeredFaces.delete(id)
  }
}

export async function listCustomFonts(): Promise<CustomFontMeta[]> {
  const records = await brandingDatabase().fonts.orderBy('importedAt').toArray()
  return records.map(({ data: _data, ...meta }) => meta)
}

export async function loadSavedCustomFonts(): Promise<{ fonts: CustomFontMeta[]; failedIds: string[] }> {
  const records = await brandingDatabase().fonts.orderBy('importedAt').toArray()
  const fonts: CustomFontMeta[] = []
  const failedIds: string[] = []
  for (const record of records) {
    try {
      await registerUserFontFace(record.id, record.data)
      const { data: _data, ...meta } = record
      fonts.push(meta)
    } catch {
      failedIds.push(record.id)
    }
  }
  return { fonts, failedIds }
}

export async function importCustomFont(file: File): Promise<CustomFontMeta> {
  if (file.size <= 0 || file.size > MAX_CUSTOM_FONT_BYTES) {
    throw new Error('FONT_TOO_LARGE')
  }
  const existing = await brandingDatabase().fonts.toArray()
  const bytes = new Uint8Array(await file.arrayBuffer())
  const id = sha256Hex16(bytes)
  const alreadyPresent = existing.some(item => item.id === id)
  if (!alreadyPresent && existing.length >= MAX_CUSTOM_FONTS) {
    throw new Error('FONT_LIMIT')
  }

  const meta = detectFontMetadata(bytes, file.name)
  const storedBuffer = bytes.slice().buffer
  await registerUserFontFace(id, storedBuffer)

  const record: CustomFontRecord = {
    id,
    family: meta.family,
    displayName: meta.displayName,
    fileName: file.name,
    format: meta.format,
    size: bytes.byteLength,
    importedAt: Date.now(),
    data: storedBuffer,
  }
  await requestPersistentStorage()
  await brandingDatabase().fonts.put(record)
  const { data: _data, ...result } = record
  return result
}

export async function deleteCustomFont(id: string): Promise<void> {
  unregisterUserFontFace(id)
  await brandingDatabase().fonts.delete(id)
}

export function fontChoiceFromUserId(id: string): string {
  return `${USER_FONT_PREFIX}${id}`
}

function loadImageElement(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.onload = () => resolve(img)
    img.onerror = () => reject(new Error('No se pudo decodificar la imagen.'))
    img.src = src
  })
}

function renderSquareCanvas(img: HTMLImageElement, size: number): HTMLCanvasElement {
  const canvas = document.createElement('canvas')
  canvas.width = size
  canvas.height = size
  const ctx = canvas.getContext('2d')
  if (!ctx) throw new Error('Canvas no disponible.')
  const w = img.naturalWidth || img.width || size
  const h = img.naturalHeight || img.height || size
  const side = Math.min(w, h)
  const sx = Math.max(0, (w - side) / 2)
  const sy = Math.max(0, (h - side) / 2)
  ctx.drawImage(img, sx, sy, side, side, 0, 0, size, size)
  return canvas
}

function canvasToPngBlob(canvas: HTMLCanvasElement): Promise<Blob> {
  return new Promise((resolve, reject) => {
    canvas.toBlob(blob => {
      if (blob) resolve(blob)
      else reject(new Error('No se pudo generar el PNG.'))
    }, 'image/png')
  })
}

export async function importCustomLogo(file: File): Promise<string> {
  if (file.size <= 0 || file.size > MAX_CUSTOM_LOGO_BYTES) {
    throw new Error('LOGO_INVALID')
  }
  const allowed = ['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml']
  if (file.type && !allowed.includes(file.type)) {
    throw new Error('LOGO_INVALID')
  }
  const objectUrl = URL.createObjectURL(file)
  try {
    const img = await loadImageElement(objectUrl)
    const canvas512 = renderSquareCanvas(img, 512)
    const png512 = await (await canvasToPngBlob(canvas512)).arrayBuffer()

    // Compact preview (< 95 KB) cached in localStorage so startup/favicon render before Vue/IndexedDB.
    let previewDataUrl = renderSquareCanvas(img, 192).toDataURL('image/png')
    if (previewDataUrl.length > 95_000) {
      previewDataUrl = renderSquareCanvas(img, 192).toDataURL('image/webp', 0.85)
    }
    if (previewDataUrl.length > 95_000) {
      previewDataUrl = renderSquareCanvas(img, 128).toDataURL('image/png')
    }

    await requestPersistentStorage()
    await brandingDatabase().logos.put({
      id: 'custom',
      png512,
      previewDataUrl,
      updatedAt: Date.now(),
    })
    try { localStorage.setItem(CUSTOM_LOGO_STORAGE_KEY, previewDataUrl) } catch {}
    return previewDataUrl
  } finally {
    URL.revokeObjectURL(objectUrl)
  }
}

export async function getCustomLogoPreview(): Promise<string | null> {
  const row = await brandingDatabase().logos.get('custom')
  return row?.previewDataUrl ?? null
}

export async function clearCustomLogo(): Promise<void> {
  await brandingDatabase().logos.delete('custom')
  try { localStorage.removeItem(CUSTOM_LOGO_STORAGE_KEY) } catch {}
}

/** Measures rendered width vs generic fallback to detect whether the first family in a CSS stack is installed. */
export function isWebFontAvailable(stack: string): boolean {
  if (typeof document === 'undefined') return true
  const firstFamily = stack.split(',')[0]?.trim().replace(/^["']|["']$/g, '')
  if (!firstFamily || firstFamily === 'system-ui') return true
  const canvas = document.createElement('canvas')
  const ctx = canvas.getContext('2d')
  if (!ctx) return true
  const sample = 'mmmmmmmmmmlli1234567890WWWWWWWWWW'
  const measure = (family: string) => {
    ctx.font = `72px ${family}`
    return ctx.measureText(sample).width
  }
  const target = measure(`"${firstFamily}", monospace`)
  const targetSerif = measure(`"${firstFamily}", serif`)
  return target !== measure('monospace') || targetSerif !== measure('serif')
}
