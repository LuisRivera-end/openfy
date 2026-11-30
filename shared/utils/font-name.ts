export interface ParsedSfntInfo {
  format: 'ttf' | 'otf'
  family: string
  legacyFamily: string
  subfamily?: string
  weight?: number
}

const SFNT_TTF_1 = 0x00010000
const SFNT_TTF_TRUE = 0x74727565 // 'true'
const SFNT_OTF = 0x4F54544F // 'OTTO'
const SFNT_TTC = 0x74746366 // 'ttcf'

function decodeUtf16Be(bytes: Uint8Array): string {
  let out = ''
  for (let i = 0; i + 1 < bytes.length; i += 2) {
    out += String.fromCharCode((bytes[i]! << 8) | bytes[i + 1]!)
  }
  return out
}

function decodeMacRoman(bytes: Uint8Array): string {
  let out = ''
  for (let i = 0; i < bytes.length; i++) {
    out += String.fromCharCode(bytes[i]!)
  }
  return out
}

/**
 * Minimal sfnt `name` + `OS/2` parser for TTF and OTF files.
 * Rejects font collections (.ttc) and malformed tables so callers can show a clear validation error.
 */
export function parseSfntFont(buffer: ArrayBuffer | Uint8Array): ParsedSfntInfo {
  const view = buffer instanceof Uint8Array
    ? new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength)
    : new DataView(buffer)
  if (view.byteLength < 12) throw new Error('Font file is too small.')

  const sfntVersion = view.getUint32(0, false)
  if (sfntVersion === SFNT_TTC) throw new Error('Font collections (.ttc/.otc) are not supported.')
  let format: 'ttf' | 'otf'
  if (sfntVersion === SFNT_TTF_1 || sfntVersion === SFNT_TTF_TRUE) format = 'ttf'
  else if (sfntVersion === SFNT_OTF) format = 'otf'
  else throw new Error('Unsupported font header.')

  const numTables = view.getUint16(4, false)
  if (numTables === 0 || 12 + numTables * 16 > view.byteLength) throw new Error('Invalid sfnt table directory.')

  let nameOffset = 0
  let nameLength = 0
  let os2Offset = 0
  let os2Length = 0
  for (let i = 0; i < numTables; i++) {
    const entry = 12 + i * 16
    const tag = String.fromCharCode(
      view.getUint8(entry),
      view.getUint8(entry + 1),
      view.getUint8(entry + 2),
      view.getUint8(entry + 3),
    )
    const offset = view.getUint32(entry + 8, false)
    const length = view.getUint32(entry + 12, false)
    if (offset + length > view.byteLength) throw new Error(`Invalid table bounds for ${tag}.`)
    if (tag === 'name') { nameOffset = offset; nameLength = length }
    else if (tag === 'OS/2') { os2Offset = offset; os2Length = length }
  }
  if (!nameOffset || nameLength < 6) throw new Error('Missing sfnt name table.')

  const count = view.getUint16(nameOffset + 2, false)
  const stringOffset = nameOffset + view.getUint16(nameOffset + 4, false)
  if (6 + count * 12 > nameLength || stringOffset > nameOffset + nameLength) throw new Error('Invalid sfnt name records.')

  const byteBase = new Uint8Array(view.buffer, view.byteOffset, view.byteLength)
  const best = new Map<number, { score: number; value: string }>()

  for (let i = 0; i < count; i++) {
    const rec = nameOffset + 6 + i * 12
    const platformId = view.getUint16(rec, false)
    const encodingId = view.getUint16(rec + 2, false)
    const languageId = view.getUint16(rec + 4, false)
    const nameId = view.getUint16(rec + 6, false)
    if (nameId !== 1 && nameId !== 2 && nameId !== 16 && nameId !== 17) continue
    const len = view.getUint16(rec + 8, false)
    const off = view.getUint16(rec + 10, false)
    const start = stringOffset + off
    if (len === 0 || start + len > nameOffset + nameLength) continue

    let value = ''
    let score = 0
    if (platformId === 3 && (encodingId === 1 || encodingId === 10)) {
      value = decodeUtf16Be(byteBase.subarray(start, start + len)).trim()
      score = languageId === 0x0409 ? 100 : 80
    } else if (platformId === 0) {
      value = decodeUtf16Be(byteBase.subarray(start, start + len)).trim()
      score = 60
    } else if (platformId === 1 && encodingId === 0) {
      value = decodeMacRoman(byteBase.subarray(start, start + len)).trim()
      score = languageId === 0 ? 40 : 20
    }
    if (!value) continue
    const prev = best.get(nameId)
    if (!prev || score > prev.score) best.set(nameId, { score, value })
  }

  // Typographic family (nameID 16) groups weight cuts cleanly; legacy GDI family (nameID 1) is preserved for WinUI/GDI compatibility.
  const legacyFamily = best.get(1)?.value ?? best.get(16)?.value
  const family = best.get(16)?.value ?? best.get(1)?.value
  if (!family || !legacyFamily) throw new Error('Font does not declare a family name.')

  let weight: number | undefined
  if (os2Offset && os2Length >= 6) {
    weight = view.getUint16(os2Offset + 4, false)
  }
  const subfamily = best.get(2)?.value ?? best.get(17)?.value
  return { format, family, legacyFamily, subfamily, weight }
}
