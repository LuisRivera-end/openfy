import Dexie, { type Table } from 'dexie'
import { sha256 } from '@noble/hashes/sha2.js'
import {
  MAX_CUSTOM_FONTS,
  MAX_CUSTOM_FONT_BYTES,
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

class BrandingDatabase extends Dexie {
  fonts!: Table<CustomFontRecord, string>

  constructor() {
    super('openfy-branding')
    this.version(1).stores({
      fonts: 'id,importedAt',
      logos: 'id',
    })
    // Imported logos were removed; the table goes with them.
    this.version(2).stores({ logos: null })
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
