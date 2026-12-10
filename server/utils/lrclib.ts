import { z } from 'zod'
import { normalizeLyricsName, parseLrc } from '../../shared/utils/lyrics'
import { MAX_LYRICSFILE_LENGTH, parseLyricsfile } from '../../shared/utils/lyricsfile'
import { LYRICS_FORMAT, type LyricsContent, type LyricsSignature } from '../../shared/types/lyrics'

export class LyricsProviderError extends Error {
  constructor(message = 'No se pudieron consultar las letras. Vuelve a intentarlo.', public retryAfter = 0) {
    super(message)
    this.name = 'LyricsProviderError'
  }
}

const recordSchema = z.object({
  id: z.number(),
  trackName: z.string(),
  artistName: z.string(),
  albumName: z.string().nullable().optional().transform(value => value ?? ''),
  duration: z.number().finite().nullable().optional().transform(value => value ?? null),
  instrumental: z.boolean().optional().default(false),
  hasWordSync: z.boolean().optional(),
  plainLyrics: z.string().max(200000).nullable().optional().transform(value => value ?? null),
  syncedLyrics: z.string().max(200000).nullable().optional().transform(value => value ?? null),
  lyricsfile: z.string().max(MAX_LYRICSFILE_LENGTH).nullable().optional(),
})
export type LrcRecord = z.infer<typeof recordSchema>
export interface ProviderLyrics extends LyricsContent {
  instrumental: boolean
  source: 'lrclib' | 'youtube'
  attribution: string
  sourceUrl: string
}

const ARTIST_STOPWORDS = new Set(['the', 'el', 'la', 'los', 'las'])
const PLACEHOLDER_ALBUMS = new Set(['', 'null', 'unknown', 'sin album', 'youtube music'])
const BENIGN_DECORATOR_RE = /^(?:official(?:\s+(?:music\s+)?(?:video|audio|lyric(?:s)?(?:\s+video)?|visuali[sz]er|hd(?:\s+video)?|4k(?:\s+video)?|mv))?|lyric(?:s)?(?:\s+video)?|letra|con\s+letra|audio(?:\s+oficial)?|video(?:\s+oficial)?|music\s+video|visuali[sz]er|mv|hd|hq|4k|explicit(?:\s+version)?|album\s+version|single\s+version|original(?:\s+version)?|lp\s+version|topic|m4a(?:\s+\d+k)?|mp3|flac|\d+kbps|(?:\d{4}\s+)?remaster(?:ed)?(?:\s+(?:version|\d{4}))?|from\s+.+)$/
const VERSION_KEYWORD_RE = /\b(?:live|en\s+vivo|ao\s+vivo|directo|concert|unplugged|remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub|acoustic|acustic[ao]|instrumental|karaoke|backing\s+track|off\s+vocal|cover|tribute|sped\s+up|speed\s+up|slowed|reverb|nightcore|8d|chopped|screwed|demo|sessions?|a\s+cappella|acapella|stripped|piano|orchestral|radio\s+edit|extended|club\s+mix|clean|censored|version|spanish|english|japanese|korean|french|italian|portuguese|spanglish)\b/
const ALBUM_EDITION_RE = /\s*(?:\([^()]*\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\s*\d+|disc\s*\d+|bonus\s+track)\b[^()]*\)|\[[^\[\]]*\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\s*\d+|disc\s*\d+|bonus\s+track)\b[^\[\]]*\])\s*/gi

/** Folds Latin diacritics while keeping non-Latin scripts and normalizing punctuation into spaces. */
export function foldLyricsText(value: string) {
  return value
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .normalize('NFKC')
    .toLocaleLowerCase('en-US')
    .replace(/[\p{P}\p{S}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

function stripArtistTopic(value: string) {
  return value.replace(/\s+-\s+topic$/i, '').trim()
}

export function splitArtistNames(value: string): string[] {
  const cleaned = stripArtistTopic(value)
  if (!cleaned) return []
  const parts = cleaned
    .split(/\s*(?:,|;|&|\/|•|·|\||×|\s+(?:feat\.?|ft\.?|featuring|with)\s+)\s*/i)
    .map(part => stripArtistTopic(part))
    .filter(Boolean)
  return parts.length ? parts : [cleaned]
}

function artistMatchTokens(artists: readonly string[]) {
  const full = new Set<string>()
  const parts = new Set<string>()
  for (const raw of artists) {
    const cleaned = stripArtistTopic(raw)
    const foldedFull = foldLyricsText(cleaned)
    if (foldedFull) {
      full.add(foldedFull)
      parts.add(foldedFull)
    }
    for (const part of splitArtistNames(cleaned)) {
      const foldedPart = foldLyricsText(part)
      if (foldedPart.length >= 2 && !ARTIST_STOPWORDS.has(foldedPart)) parts.add(foldedPart)
    }
  }
  return { full, parts }
}

function isArtistSegment(segment: string, knownTokens: { full: Set<string>; parts: Set<string> }) {
  const folded = foldLyricsText(segment)
  if (!folded) return false
  if (knownTokens.full.has(folded) || knownTokens.parts.has(folded)) return true
  const segParts = splitArtistNames(segment).map(foldLyricsText).filter(Boolean)
  return segParts.length > 0 && segParts.every(part => knownTokens.full.has(part) || knownTokens.parts.has(part))
}

function canonicalVersionTokens(segment: string): string[] {
  const folded = foldLyricsText(segment)
  if (!folded) return []
  const tokens = new Set<string>()
  if (/\b(?:live|en\s+vivo|ao\s+vivo|directo|concert|unplugged)\b/.test(folded)) tokens.add('live')
  if (/\b(?:acoustic|acustic[ao])\b/.test(folded)) tokens.add('acoustic')
  if (/\b(?:remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub)\b/.test(folded)) tokens.add('remix')
  if (/\b(?:instrumental|karaoke|backing\s+track|off\s+vocal)\b/.test(folded)) tokens.add('instrumental')
  if (/\b(?:sped\s+up|speed\s+up|nightcore)\b/.test(folded)) tokens.add('sped_up')
  if (/\b(?:slowed|chopped|screwed)\b/.test(folded)) tokens.add('slowed')
  if (/\breverb\b/.test(folded)) tokens.add('reverb')
  if (/\b(?:cover|tribute)\b/.test(folded)) tokens.add('cover')
  if (/\bdemo\b/.test(folded)) tokens.add('demo')
  if (/\bsessions?\b/.test(folded)) tokens.add('session')
  if (/\b(?:a\s+cappella|acapella)\b/.test(folded)) tokens.add('acapella')
  if (/\bstripped\b/.test(folded)) tokens.add('stripped')
  if (/\bpiano\b/.test(folded)) tokens.add('piano')
  if (/\borchestral\b/.test(folded)) tokens.add('orchestral')
  if (/\b(?:extended|club\s+mix)\b/.test(folded)) tokens.add('extended')
  if (/\bradio\s+edit\b/.test(folded)) tokens.add('radio_edit')
  if (/\b(?:clean|censored)\b/.test(folded)) tokens.add('clean')
  if (/\b8d\b/.test(folded)) tokens.add('8d')
  for (const lang of ['spanish', 'english', 'japanese', 'korean', 'french', 'italian', 'portuguese', 'spanglish']) {
    if (new RegExp(`\\b${lang}\\b`).test(folded)) tokens.add(`lang:${lang}`)
  }
  if (!tokens.size) {
    const stripped = folded.replace(/\bversion\b/g, '').replace(/\s+/g, ' ').trim()
    tokens.add(`version:${stripped || folded}`)
  }
  return [...tokens].sort()
}

type QualifierKind =
  | { kind: 'decorator' }
  | { kind: 'feat'; feats: string[] }
  | { kind: 'version'; versions: string[] }
  | { kind: 'keep' }

function classifyQualifier(segment: string): QualifierKind {
  const folded = foldLyricsText(segment)
  if (!folded) return { kind: 'decorator' }
  if (BENIGN_DECORATOR_RE.test(folded)) return { kind: 'decorator' }
  const featMatch = segment.trim().match(/^(?:feat\.?|ft\.?|featuring|with|con)\b[:.\s]+(.+)$/i)
  if (featMatch) {
    const feats = splitArtistNames(featMatch[1]!).map(foldLyricsText).filter(Boolean)
    return feats.length ? { kind: 'feat', feats } : { kind: 'decorator' }
  }
  if (/^(?:feat|ft|featuring|with|con)$/.test(folded)) return { kind: 'decorator' }
  if (VERSION_KEYWORD_RE.test(folded)) return { kind: 'version', versions: canonicalVersionTokens(segment) }
  return { kind: 'keep' }
}

export interface ParsedTitleMetadata {
  base: string
  searchTitle: string
  versions: string[]
  feats: string[]
}

/**
 * Extracts a normalized base title, search-friendly clean title, recording version tags,
 * and featured guest credits while keeping version qualifiers like live or remix distinct.
 */
export function parseTitleMetadata(rawTitle: string, knownArtists: readonly string[] = []): ParsedTitleMetadata {
  let working = rawTitle.trim()
  if (!working) return { base: '', searchTitle: '', versions: [], feats: [] }
  const knownTokens = artistMatchTokens(knownArtists)
  const versions = new Set<string>()
  const feats = new Set<string>()
  const preservedVersionSuffixes: string[] = []

  for (let step = 0; step < 8; step++) {
    let changed = false
    const paren = working.match(/^(.*?)\s*([(\[])([^()\[\]]+)([)\]])\s*$/)
    if (paren && foldLyricsText(paren[1]!)) {
      const left = paren[1]!.trim()
      const kind = classifyQualifier(paren[3]!)
      if (kind.kind !== 'keep') {
        if (kind.kind === 'feat') kind.feats.forEach(item => feats.add(item))
        if (kind.kind === 'version') {
          kind.versions.forEach(item => versions.add(item))
          preservedVersionSuffixes.unshift(`${paren[2]}${paren[3]!.trim()}${paren[4]}`)
        }
        working = left
        changed = true
        continue
      }
    }

    const prefixMatch = working.match(/^(.+?)\s+[-–—|:]\s+(.+)$/)
    if (prefixMatch && foldLyricsText(prefixMatch[2]!) && isArtistSegment(prefixMatch[1]!, knownTokens)) {
      working = prefixMatch[2]!.trim()
      changed = true
      continue
    }

    const suffixMatch = working.match(/^(.+?)\s+[-–—|]\s+(.+)$/)
    if (suffixMatch && foldLyricsText(suffixMatch[1]!)) {
      const left = suffixMatch[1]!.trim()
      const right = suffixMatch[2]!.trim()
      if (isArtistSegment(right, knownTokens)) {
        working = left
        changed = true
        continue
      }
      const kind = classifyQualifier(right)
      if (kind.kind !== 'keep') {
        if (kind.kind === 'feat') kind.feats.forEach(item => feats.add(item))
        if (kind.kind === 'version') {
          kind.versions.forEach(item => versions.add(item))
          preservedVersionSuffixes.unshift(`(${right})`)
        }
        working = left
        changed = true
        continue
      }
    }

    const trailingFeat = working.match(/^(.+?)\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$/i)
    if (trailingFeat && foldLyricsText(trailingFeat[1]!)) {
      splitArtistNames(trailingFeat[2]!).map(foldLyricsText).filter(Boolean).forEach(item => feats.add(item))
      working = trailingFeat[1]!.trim()
      changed = true
      continue
    }

    if (!changed) break
  }

  const base = foldLyricsText(working)
  if (!base) {
    return { base: foldLyricsText(rawTitle), searchTitle: rawTitle.trim(), versions: [], feats: [] }
  }
  const searchTitle = preservedVersionSuffixes.length ? `${working} ${preservedVersionSuffixes.join(' ')}` : working
  return {
    base,
    searchTitle,
    versions: [...versions].sort(),
    feats: [...feats].sort(),
  }
}

function sameStringArray(left: readonly string[], right: readonly string[]) {
  return left.length === right.length && left.every((value, index) => value === right[index])
}

function featsCompatible(left: readonly string[], right: readonly string[]) {
  if (!left.length || !right.length) return true
  return left.some(item => right.includes(item))
}

function matchArtists(recordArtistName: string, signatureArtists: readonly string[]) {
  const sig = artistMatchTokens(signatureArtists)
  const rec = artistMatchTokens([recordArtistName])
  const sigJoined = foldLyricsText(signatureArtists.map(stripArtistTopic).join(' '))
  const recSingle = foldLyricsText(stripArtistTopic(recordArtistName))
  const fullExact = Boolean(recSingle && (recSingle === sigJoined || sig.full.has(recSingle)))
  const sigArray = [...sig.parts]
  const recArray = [...rec.parts]
  let overlapCount = 0
  for (const part of sig.parts) {
    if (rec.parts.has(part)) overlapCount++
  }
  if (!fullExact && !overlapCount) {
    // Allow full-set equality when multi-word artists are arranged differently.
    if (!(sigArray.length && recArray.length && sigArray.some(part => recArray.includes(part)))) {
      return { matched: false, fullExact: false, overlapCount: 0 }
    }
  }
  return { matched: true, fullExact, overlapCount: Math.max(overlapCount, fullExact ? 1 : 0) }
}

function cleanAlbumName(value: string) {
  return foldLyricsText(value.replace(ALBUM_EDITION_RE, ' '))
}

function scoreAlbumMatch(recordAlbum: string, signatureAlbum: string | null) {
  const recFolded = foldLyricsText(recordAlbum)
  const sigFolded = foldLyricsText(signatureAlbum || '')
  if (!sigFolded || PLACEHOLDER_ALBUMS.has(sigFolded)) {
    return recFolded && !PLACEHOLDER_ALBUMS.has(recFolded) ? 20 : 0
  }
  if (!recFolded || PLACEHOLDER_ALBUMS.has(recFolded)) return 0
  if (recFolded === sigFolded) return 200
  const recClean = cleanAlbumName(recordAlbum)
  const sigClean = cleanAlbumName(signatureAlbum || '')
  if (recClean && sigClean && recClean === sigClean) return 160
  if (recClean.length >= 4 && sigClean.length >= 4 && (recClean.includes(sigClean) || sigClean.includes(recClean))) return 80
  return 20
}

export function matchesLyrics(record: LrcRecord, signature: LyricsSignature) {
  if (signature.duration !== null && (record.duration === null || Math.abs(record.duration - signature.duration) > 2)) {
    return false
  }
  const artists = matchArtists(record.artistName, signature.artists)
  if (!artists.matched) return false
  const knownArtists = [...signature.artists, record.artistName]
  const recTitle = parseTitleMetadata(record.trackName, knownArtists)
  const sigTitle = parseTitleMetadata(signature.title, knownArtists)
  if (!recTitle.base || !sigTitle.base) return false
  if (recTitle.base !== sigTitle.base) return false
  if (!sameStringArray(recTitle.versions, sigTitle.versions)) return false
  if (!featsCompatible(recTitle.feats, sigTitle.feats)) return false
  return true
}

export type SyncTier = 1 | 2 | 3 | 4

export interface EvaluatedRecord {
  record: LrcRecord
  provider: ProviderLyrics
  tier: SyncTier
  score: number
}

export function parseLrcRecord(record: LrcRecord): { provider: ProviderLyrics; tier: SyncTier } | null {
  const sourceUrl = `https://lrclib.net/api/get/${record.id}`
  if (record.instrumental) {
    return {
      tier: 1,
      provider: { lines: [], plainText: '', instrumental: true, source: 'lrclib', attribution: 'Letras de LRCLIB', sourceUrl, format: LYRICS_FORMAT },
    }
  }
  const parsedYaml = record.lyricsfile && (record.hasWordSync !== false || !record.syncedLyrics)
    ? parseLyricsfile(record.lyricsfile)
    : null
  const yamlLines = parsedYaml?.lines.some(line => line.text) ? parsedYaml.lines : []
  const yamlHasWords = yamlLines.some(line => line.words?.length)
  const lrc = !yamlHasWords && record.syncedLyrics ? parseLrc(record.syncedLyrics) : null
  const lrcLines = lrc?.lines.some(line => line.text) ? lrc.lines : []
  const lrcHasWords = lrcLines.some(line => line.words?.length)
  const lines = yamlHasWords ? yamlLines : lrcHasWords ? lrcLines : lrcLines.length ? lrcLines : yamlLines
  const plainText = record.plainLyrics?.trim() || parsedYaml?.plainText || lrc?.plainText || lines.map(line => line.text).join('\n').trim()
  const instrumental = Boolean(parsedYaml?.instrumental && !lines.length && !plainText)
  if (!instrumental && !plainText && !lines.length) return null
  const tier: SyncTier = instrumental ? 1 : (yamlHasWords || lrcHasWords) ? 4 : lines.length ? 3 : 2
  return {
    tier,
    provider: {
      lines: instrumental ? [] : lines,
      plainText: instrumental ? '' : plainText,
      instrumental,
      source: 'lrclib',
      attribution: 'Letras de LRCLIB',
      sourceUrl,
      format: LYRICS_FORMAT,
    },
  }
}

export function scoreLyricsCandidate(record: LrcRecord, signature: LyricsSignature, tier: SyncTier): number {
  let score = tier * 1000
  if (foldLyricsText(record.trackName) === foldLyricsText(signature.title)) {
    score += 300
    if (normalizeLyricsName(record.trackName) === normalizeLyricsName(signature.title)) score += 20
  } else {
    score += 150
  }
  const artistMatch = matchArtists(record.artistName, signature.artists)
  if (artistMatch.fullExact) score += 250
  else score += 120 + Math.min(60, artistMatch.overlapCount * 30)

  const knownArtists = [...signature.artists, record.artistName]
  const recTitle = parseTitleMetadata(record.trackName, knownArtists)
  const sigTitle = parseTitleMetadata(signature.title, knownArtists)
  if (recTitle.feats.length && sigTitle.feats.length && recTitle.feats.some(feat => sigTitle.feats.includes(feat))) {
    score += 30
  }

  score += scoreAlbumMatch(record.albumName, signature.album)

  if (signature.duration !== null && record.duration !== null) {
    score += Math.max(0, 100 - Math.round(Math.abs(record.duration - signature.duration) * 40))
  } else if (record.duration !== null) {
    score += 20
  }
  return score
}

export function selectBestLrcCandidate(records: readonly LrcRecord[], signature: LyricsSignature): EvaluatedRecord | null {
  let best: EvaluatedRecord | null = null
  for (const record of records) {
    if (!matchesLyrics(record, signature)) continue
    const parsed = parseLrcRecord(record)
    if (!parsed) continue
    const score = scoreLyricsCandidate(record, signature, parsed.tier)
    if (!best || score > best.score) {
      best = { record, provider: parsed.provider, tier: parsed.tier, score }
    }
  }
  return best
}

function searchPrimaryArtist(artists: readonly string[]) {
  const first = stripArtistTopic(artists[0] || '')
  if (!first) return ''
  return first.replace(/\s+(?:feat\.?|ft\.?|featuring|with)\s+.+$/i, '').trim() || first
}

function alternateArtists(artists: readonly string[], primaryUsed: string): string[] {
  const primaryFolded = foldLyricsText(primaryUsed)
  const seen = new Set<string>([primaryFolded])
  const results: string[] = []
  for (const raw of artists) {
    for (const part of [stripArtistTopic(raw), ...splitArtistNames(raw)]) {
      const folded = foldLyricsText(part)
      if (!part || !folded || seen.has(folded) || (folded.length < 2 && artists.length > 1) || ARTIST_STOPWORDS.has(folded)) continue
      seen.add(folded)
      results.push(part)
    }
  }
  return results
}

const LRCLIB_HEADERS = {
  'User-Agent': 'Openfy v0.1.0 (https://github.com/LuisRivera-end/openfy)',
  Accept: 'application/json',
}

/** One queue per process; cooldowns reject locally instead of flooding the provider. */
export class LrcClient {
  private tail: Promise<unknown> = Promise.resolve()
  private lastRequest = 0
  private blockedUntil = 0
  constructor(private fetcher: typeof fetch = fetch, private now = Date.now,
    private delay = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms))) {}

  private async requestJson(url: URL, allowNotFound: boolean): Promise<unknown> {
    const remaining = () => Math.ceil((this.blockedUntil - this.now()) / 1000)
    if (remaining() > 0) throw new LyricsProviderError('El servicio de letras está ocupado. Reintenta en unos momentos.', remaining())
    await this.delay(Math.max(0, this.lastRequest + 300 - this.now()))
    this.lastRequest = this.now()
    let response: Response
    try {
      response = await this.fetcher(url, { headers: LRCLIB_HEADERS, signal: AbortSignal.timeout(12000) })
    } catch { throw new LyricsProviderError() }
    if (allowNotFound && response.status === 404) return null
    if (response.status === 429 || response.status === 503) {
      const header = response.headers.get('retry-after')
      const seconds = header && /^\d+$/.test(header) ? Number(header) : header ? Math.ceil((Date.parse(header) - this.now()) / 1000) : 0
      const wait = Math.max(1, Number.isFinite(seconds) && seconds > 0 ? seconds : 30)
      this.blockedUntil = this.now() + Math.ceil(wait * (1 + Math.random() * .3)) * 1000
      throw new LyricsProviderError('El servicio de letras está ocupado. Reintenta en unos momentos.', remaining())
    }
    if (!response.ok) throw new LyricsProviderError()
    const payload = await response.json().catch(() => undefined)
    if (payload === undefined) throw new LyricsProviderError()
    return payload
  }

  private async fetchGet(signature: LyricsSignature): Promise<LrcRecord | null> {
    const url = new URL('https://lrclib.net/api/get')
    url.searchParams.set('track_name', signature.title)
    url.searchParams.set('artist_name', signature.artists[0]!)
    if (signature.album && !PLACEHOLDER_ALBUMS.has(foldLyricsText(signature.album))) {
      url.searchParams.set('album_name', signature.album)
    }
    if (signature.duration !== null && signature.duration >= 1 && signature.duration <= 3600) {
      url.searchParams.set('duration', String(Math.round(signature.duration)))
    }
    const payload = await this.requestJson(url, true)
    if (payload === null) return null
    const parsed = recordSchema.safeParse(payload)
    if (!parsed.success) throw new LyricsProviderError()
    return parsed.data
  }

  private async fetchSearch(params: { trackName?: string; artistName?: string; q?: string }): Promise<LrcRecord[]> {
    const url = new URL('https://lrclib.net/api/search')
    if (params.q) url.searchParams.set('q', params.q)
    else {
      if (params.trackName) url.searchParams.set('track_name', params.trackName)
      if (params.artistName) url.searchParams.set('artist_name', params.artistName)
    }
    const payload = await this.requestJson(url, true)
    if (payload === null) return []
    if (!Array.isArray(payload)) throw new LyricsProviderError()
    const valid: LrcRecord[] = []
    for (const item of payload) {
      const parsed = recordSchema.safeParse(item)
      if (parsed.success) valid.push(parsed.data)
    }
    return valid
  }

  async get(signature: LyricsSignature): Promise<ProviderLyrics | null> {
    if (!signature.title || !signature.artists.length) return null
    const pending = this.tail.then<ProviderLyrics | null>(async () => {
      const candidates = new Map<number, LrcRecord>()
      const addCandidates = (records: readonly LrcRecord[]) => {
        for (const record of records) {
          if (!candidates.has(record.id)) candidates.set(record.id, record)
        }
        return selectBestLrcCandidate([...candidates.values()], signature)
      }

      const exact = await this.fetchGet(signature)
      let best: EvaluatedRecord | null = exact ? addCandidates([exact]) : null
      if (best?.tier === 4) return best.provider

      const titleInfo = parseTitleMetadata(signature.title, signature.artists)
      const searchTitle = titleInfo.searchTitle || signature.title
      const primaryArtist = searchPrimaryArtist(signature.artists)

      const runSearch = async (current: EvaluatedRecord | null, params: { trackName?: string; artistName?: string; q?: string }) => {
        try {
          const found = await this.fetchSearch(params)
          return found.length ? addCandidates(found) : current
        } catch (error) {
          // Preserve an already-synced match during optional upgrade searches, but never hide outages behind plain/not_found.
          if (!current || current.tier < 3) throw error
          return current
        }
      }

      if (primaryArtist) {
        best = await runSearch(best, { trackName: searchTitle, artistName: primaryArtist })
        if (best?.tier === 4) return best.provider
      }

      if (!best || best.tier < 4) {
        const keywordQuery = `${searchTitle} ${primaryArtist}`.trim()
        if (keywordQuery) {
          best = await runSearch(best, { q: keywordQuery })
          if (best?.tier === 4) return best.provider
        }
      }

      if (!best) {
        for (const altArtist of alternateArtists(signature.artists, primaryArtist)) {
          best = await runSearch(best, { trackName: searchTitle, artistName: altArtist })
          if (best) break
        }
      }

      return best?.provider || null
    })
    this.tail = pending.catch(() => {})
    return pending
  }
}

export const lrcClient = new LrcClient()
