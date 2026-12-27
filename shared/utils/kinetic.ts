import type { LyricsLine } from '../types/lyrics'

/**
 * "Scenes" Big Picture: kinetic word-by-word lyrics over a generative scene that changes per song section.
 * Twin of `Openfy.Core/Kinetic.cs` and Android `Kinetic.kt`, pinned by `tests/fixtures/kinetic-lyrics-contract.json`.
 */

export const BIG_PICTURE_STYLES = ['classic', 'scenes'] as const
export type BigPictureStyle = typeof BIG_PICTURE_STYLES[number]

export const SCENES = ['aurora', 'relief', 'contours'] as const
export type SceneName = typeof SCENES[number]

export const WORD_STYLES = ['plain', 'accent', 'icon', 'box'] as const
export type WordStyle = typeof WORD_STYLES[number]

export const LYRIC_ICONS = [
  'star', 'sparkle', 'heart', 'brokenHeart', 'moon', 'sun', 'fire', 'bolt', 'drop',
  'cloud', 'snow', 'wave', 'leaf', 'flower', 'butterfly', 'planet', 'globe', 'wing',
  'eye', 'lips', 'ghost', 'skull', 'crown', 'diamond', 'infinity', 'hourglass',
  'key', 'lock', 'music', 'vinyl', 'mic', 'wine', 'home',
] as const
export type LyricIcon = typeof LYRIC_ICONS[number]

export const LYRIC_ICON_TERMS: Record<LyricIcon, readonly string[]> = {
  star: ['star', 'stars', 'starlight', 'starry', 'superstar', 'estrella', 'estrellas', 'estelar', 'lucero'],
  sparkle: ['magic', 'shine', 'shining', 'glow', 'sparkle', 'sparkles', 'magia', 'brillar', 'brillo', 'destello', 'destellos'],
  heart: ['heart', 'hearts', 'heartbeat', 'love', 'loves', 'loved', 'lover', 'lovers', 'loving', 'corazon', 'corazones', 'amor', 'amores', 'latido', 'latidos'],
  brokenHeart: ['heartbreak', 'heartbroken', 'heartache', 'desamor'],
  moon: ['moon', 'moonlight', 'moonbeam', 'luna', 'lunar', 'lunita'],
  sun: ['sun', 'sunshine', 'sunlight', 'sunrise', 'sunset', 'sol', 'soleado', 'amanecer', 'atardecer'],
  fire: ['fire', 'fires', 'flame', 'flames', 'burn', 'burning', 'fuego', 'llama', 'llamas', 'ardiendo'],
  bolt: ['lightning', 'thunder', 'electric', 'spark', 'sparks', 'rayo', 'rayos', 'trueno', 'truenos', 'relampago', 'chispa', 'chispas'],
  drop: ['rain', 'raining', 'rainy', 'raindrop', 'raindrops', 'tear', 'tears', 'teardrop', 'lluvia', 'llover', 'gota', 'gotas', 'lagrima', 'lagrimas'],
  cloud: ['cloud', 'clouds', 'cloudy', 'nube', 'nubes', 'nublado'],
  snow: ['snow', 'snowing', 'ice', 'frozen', 'winter', 'nieve', 'hielo', 'congelado', 'invierno'],
  wave: ['wave', 'waves', 'ocean', 'sea', 'tide', 'ola', 'olas', 'oceano', 'mar', 'marea'],
  leaf: ['leaf', 'leaves', 'tree', 'forest', 'autumn', 'hoja', 'hojas', 'arbol', 'bosque', 'otono'],
  flower: ['flower', 'flowers', 'rose', 'roses', 'flor', 'flores', 'rosa', 'rosas'],
  butterfly: ['butterfly', 'butterflies', 'mariposa', 'mariposas'],
  planet: ['planet', 'planets', 'universe', 'galaxy', 'space', 'cosmos', 'orbit', 'planeta', 'planetas', 'universo', 'galaxia', 'espacio', 'orbita'],
  globe: ['world', 'earth', 'globe', 'mundo', 'tierra'],
  wing: ['wing', 'wings', 'angel', 'angels', 'fly', 'flying', 'ala', 'alas', 'angeles', 'volar', 'vuelo'],
  eye: ['eye', 'eyes', 'gaze', 'ojo', 'ojos', 'mirada'],
  lips: ['kiss', 'kisses', 'kissing', 'lips', 'beso', 'besos', 'besar', 'labios'],
  ghost: ['ghost', 'ghosts', 'phantom', 'spirit', 'fantasma', 'fantasmas', 'espectro'],
  skull: ['skull', 'skulls', 'bones', 'calavera', 'huesos'],
  crown: ['crown', 'king', 'queen', 'corona', 'rey', 'reina'],
  diamond: ['diamond', 'diamonds', 'gem', 'diamante', 'diamantes', 'joya'],
  infinity: ['infinity', 'infinite', 'forever', 'endless', 'eternal', 'eternity', 'infinito', 'siempre', 'eterno', 'eternidad'],
  hourglass: ['midnight', 'clock', 'hourglass', 'medianoche', 'reloj'],
  key: ['key', 'keys', 'unlock', 'llave', 'llaves', 'clave'],
  lock: ['lock', 'locked', 'cage', 'chain', 'chains', 'candado', 'jaula', 'cadena', 'cadenas'],
  music: ['music', 'song', 'songs', 'melody', 'sing', 'singing', 'musica', 'cancion', 'canciones', 'melodia', 'cantar', 'ritmo', 'rhythm'],
  vinyl: ['vinyl', 'record', 'stereo', 'radio', 'vinilo', 'disco'],
  mic: ['mic', 'microphone', 'voice', 'scream', 'microfono', 'voz', 'grito', 'gritar'],
  wine: ['wine', 'champagne', 'cheers', 'toast', 'vino', 'copa', 'brindis', 'brindar'],
  home: ['home', 'house', 'casa', 'hogar'],
}

const LYRIC_ICON_BY_TERM = new Map<string, LyricIcon>()
for (const icon of LYRIC_ICONS) {
  for (const term of LYRIC_ICON_TERMS[icon]) LYRIC_ICON_BY_TERM.set(term, icon)
}

const OUTER_PUNCT = /^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$/gu
const COMBINING_MARKS = /\p{Mn}+/gu
const POSSESSIVE_S = /['’]s$/
const STYLE_WEIGHTS = [0, 0, 0, 0, 0, 1, 1, 1, 3, 3] as const

/** Strips diacritics, outer punctuation, and English possessive 's for bilingual icon matching. */
export function normalizeLyricToken(raw: string): string {
  const stripped = raw
    .normalize('NFD')
    .replace(COMBINING_MARKS, '')
    .toLowerCase()
    .replace(OUTER_PUNCT, '')
  return stripped.replace(POSSESSIVE_S, '').replace(OUTER_PUNCT, '')
}

/** Semantic icon matching one lyric token, or null when the word should use plain/accent/box. */
export function lyricIcon(raw: string): LyricIcon | null {
  const token = normalizeLyricToken(raw)
  return token ? (LYRIC_ICON_BY_TERM.get(token) ?? null) : null
}

export const BIG_PICTURE_SCENES = {
  /** Word entrance animation. */
  wordInMs: 180,
  /** Cross-fade between two scenes. */
  sceneFadeMs: 1200,
  /** A silence this long (seconds) splits the stack and starts a new section. */
  gap: 3.5,
  /** The last sung word stays on screen this long after it ends. */
  linger: 1.5,
  /** The next word is announced this long before it is sung when nothing is on screen. */
  lead: 1,
  /** A section also ends after this many lines. */
  sectionLines: 8,
  /** Interpolated words last at least this long. */
  minWord: .12,
  /** Interpolated lines are capped to this much time per word. */
  maxWordPerToken: .9,
  /** Interpolated lines without an end or next line use this much time per word. */
  defaultWordPerToken: .4,
} as const

/** Unknown or missing stored values fall back to the classic layout (old state files). */
export function bigPictureStyle(value: unknown): BigPictureStyle {
  return value === 'scenes' ? 'scenes' : 'classic'
}

/** 32-bit FNV-1a over the UTF-8 bytes; identical in C# and Kotlin. */
export function fnv1a(value: string): number {
  let hash = 0x811c9dc5
  for (const byte of new TextEncoder().encode(value)) {
    hash ^= byte
    hash = Math.imul(hash, 0x01000193) >>> 0
  }
  return hash >>> 0
}

const round = (value: number) => Math.round(value * 1000) / 1000
const weight = (token: string) => Math.max(1, token.match(/[\p{L}\p{N}]/gu)?.length ?? 0)

export interface KineticWord {
  text: string
  time: number
  end: number
  line: number
  word: number
  style: WordStyle
  icon?: LyricIcon
}

/**
 * Words of one line with start and end. Real word timing is kept (ends follow `activeLyricsWord`);
 * otherwise the line's span is split across whitespace tokens: each gets `minWord`, the rest by letter count.
 */
export function interpolateWords(line: LyricsLine, nextTime: number | null | undefined): { text: string; time: number; end: number }[] {
  if (line.words?.length) {
    const words = line.words
    return words.map((word, i) => {
      const nextStart = words[i + 1]?.time
      const end = word.end !== undefined
        ? (nextStart !== undefined ? Math.min(word.end, nextStart) : word.end)
        : (nextStart ?? line.end ?? nextTime ?? word.time + 1)
      return { text: word.text.trim(), time: round(word.time), end: round(Math.max(word.time, end)) }
    }).filter(word => word.text)
  }
  const tokens = line.text.split(/\s+/).filter(Boolean)
  if (!tokens.length) return []
  const n = tokens.length
  const { minWord, maxWordPerToken, defaultWordPerToken } = BIG_PICTURE_SCENES
  const upper = line.end ?? nextTime ?? line.time + defaultWordPerToken * n
  const span = Math.min(maxWordPerToken * n, Math.max(minWord * n, upper - line.time))
  const weights = tokens.map(weight)
  const total = weights.reduce((sum, value) => sum + value, 0)
  const spare = span - minWord * n
  let cursor = line.time
  return tokens.map((text, i) => {
    const time = cursor
    cursor += minWord + spare * weights[i]! / total
    return { text, time: round(time), end: round(i === n - 1 ? line.time + span : cursor) }
  })
}

/** Every word of the song in order, with its deterministic/semantic style. Empty lines (instrumental markers) have none. */
export function kineticWords(lines: LyricsLine[], trackId: string): KineticWord[] {
  const result: KineticWord[] = []
  lines.forEach((line, lineIndex) => {
    const nextTime = lines.slice(lineIndex + 1).find(candidate => candidate.time > line.time)?.time
    interpolateWords(line, nextTime).forEach((word, wordIndex) => {
      const prev = result[result.length - 1]
      const matched = lyricIcon(word.text)
      if (matched) {
        if (prev?.style === 'icon') {
          result.push({ ...word, line: lineIndex, word: wordIndex, style: 'accent' })
        } else {
          result.push({ ...word, line: lineIndex, word: wordIndex, style: 'icon', icon: matched })
        }
        return
      }
      let style = WORD_STYLES[STYLE_WEIGHTS[fnv1a(`${trackId}:${lineIndex}:${wordIndex}`) % 10]!]!
      if (style === 'box' && prev?.style === 'box') style = 'accent'
      result.push({ ...word, line: lineIndex, word: wordIndex, style })
    })
  })
  return result
}

export interface KineticStack {
  prev: KineticWord | null
  current: KineticWord | null
  next: KineticWord | null
  /** 0..1 across the current word. */
  progress: number
}

/**
 * The three words on screen: the sung one, and its neighbours unless a `gap` silence separates them.
 * The sung word lingers after its end; with nothing on screen the next word is announced `lead` seconds early.
 */
export function kineticStack(words: KineticWord[], position: number): KineticStack {
  const { gap, linger, lead } = BIG_PICTURE_SCENES
  let low = 0, high = words.length - 1, found = -1
  while (low <= high) {
    const middle = (low + high) >>> 1
    if (words[middle]!.time <= position) { found = middle; low = middle + 1 }
    else high = middle - 1
  }
  const current = found >= 0 && position - words[found]!.end <= linger ? words[found]! : null
  if (!current) {
    const upcoming = words[found + 1]
    return { prev: null, current: null, next: upcoming && upcoming.time - position <= lead ? upcoming : null, progress: 0 }
  }
  const before = words[found - 1]
  const after = words[found + 1]
  const duration = current.end - current.time
  return {
    prev: before && current.time - before.end < gap ? before : null,
    current,
    next: after && after.time - current.end < gap ? after : null,
    progress: duration <= 0 ? 1 : Math.min(1, Math.max(0, (position - current.time) / duration)),
  }
}

export interface SceneSection { index: number; start: number; scene: SceneName }

/**
 * Song sections: a new one starts after a `gap` silence between lines or every `sectionLines` lines.
 * Scenes rotate from an offset derived from the track id; without lines the whole song is section 0.
 */
export function sceneSections(words: KineticWord[], trackId: string): SceneSection[] {
  const offset = fnv1a(trackId) % SCENES.length
  const scene = (index: number) => SCENES[(offset + index) % SCENES.length]!
  const sections: SceneSection[] = [{ index: 0, start: 0, scene: scene(0) }]
  let lines = 0, lastLine = -1, lastEnd = -Infinity
  for (const word of words) {
    if (word.line === lastLine) { lastEnd = word.end; continue }
    if (lastLine >= 0 && (word.time - lastEnd >= BIG_PICTURE_SCENES.gap || lines >= BIG_PICTURE_SCENES.sectionLines)) {
      sections.push({ index: sections.length, start: word.time, scene: scene(sections.length) })
      lines = 0
    }
    lines++
    lastLine = word.line
    lastEnd = word.end
  }
  return sections
}

/** The section playing at `position`. */
export function sceneAt(sections: SceneSection[], position: number): SceneSection {
  let found = sections[0]!
  for (const section of sections) if (section.start <= position) found = section
  return found
}
