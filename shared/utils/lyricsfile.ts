import { isMap, parseDocument } from 'yaml'
import { LYRICS_FORMAT, type LyricsContent, type LyricsLine, type LyricsWord } from '../types/lyrics'
import { checkWordTiming, wordLine } from './lyrics'

export const MAX_LYRICSFILE_LENGTH = 1_000_000

export interface ParsedLyricsfile extends LyricsContent {
  instrumental: boolean
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value)

const validMs = (value: unknown): value is number =>
  typeof value === 'number' && Number.isFinite(value) && value >= 0

/**
 * Parses a Lyricsfile 1.0 YAML document strictly without allowing duplicate keys,
 * custom tags, or YAML alias expansion. Returns null when invalid or unsupported.
 */
export function parseLyricsfile(input: string): ParsedLyricsfile | null {
  const raw = input.replace(/^\uFEFF/, '')
  if (!raw.trim() || raw.length > MAX_LYRICSFILE_LENGTH) return null

  let data: unknown
  try {
    const doc = parseDocument(raw, { schema: 'core', uniqueKeys: true })
    if (doc.errors.length || doc.warnings.length || !isMap(doc.contents)) return null
    data = doc.toJS({ maxAliasCount: 0 })
  } catch {
    return null
  }

  if (!isRecord(data) || data.version !== '1.0' || !isRecord(data.metadata)) return null
  const instrumental = data.metadata.instrumental === true
  if (instrumental) return { lines: [], plainText: '', instrumental: true, format: LYRICS_FORMAT }
  if (data.metadata.instrumental !== undefined && typeof data.metadata.instrumental !== 'boolean') return null

  const lines: LyricsLine[] = []
  if (data.lines !== undefined) {
    if (!Array.isArray(data.lines)) return null
    for (const entry of data.lines) {
      if (!isRecord(entry) || typeof entry.text !== 'string' || !validMs(entry.start_ms)) continue
      const time = entry.start_ms / 1000
      const lineEnd = validMs(entry.end_ms) && entry.end_ms >= entry.start_ms ? entry.end_ms / 1000 : undefined
      const text = entry.text.trim()
      if (!text) {
        lines.push({ time, text: '' })
        continue
      }

      let timed: LyricsLine | null = null
      if (Array.isArray(entry.words) && entry.words.length > 0) {
        const fragments: LyricsWord[] = []
        let validShape = true
        for (const rawWord of entry.words) {
          if (!isRecord(rawWord) || typeof rawWord.text !== 'string' || !validMs(rawWord.start_ms)) {
            validShape = false
            break
          }
          const wordTime = rawWord.start_ms / 1000
          const wordEnd = validMs(rawWord.end_ms) && rawWord.end_ms >= rawWord.start_ms ? rawWord.end_ms / 1000 : undefined
          fragments.push(wordEnd !== undefined ? { time: wordTime, text: rawWord.text, end: wordEnd } : { time: wordTime, text: rawWord.text })
        }
        if (validShape) {
          const candidate = wordLine(fragments, time, lineEnd)
          if (candidate && candidate.text.replace(/\s+/g, ' ') === text.replace(/\s+/g, ' ')) timed = candidate
        }
      }
      lines.push(timed ?? { time, text })
    }
  }

  lines.sort((a, b) => a.time - b.time)
  checkWordTiming(lines, true)

  const plainFromField = typeof data.plain === 'string' ? data.plain.trim() : ''
  const plainText = plainFromField || lines.map(line => line.text).join('\n').trim()
  if (!lines.length && !plainText) return null

  return { lines, plainText, instrumental: false, format: LYRICS_FORMAT }
}
