import { createHash, randomUUID } from 'node:crypto'
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { eq } from 'drizzle-orm'
import { dataPaths, getDatabase } from '../database'
import { playlists, youtubeSongs } from '../database/schema'
import type { YouTubeSong } from '../../shared/types/music'
import { SPOTIFY_IMPORT_LIMITS, type SpotifyExportLibrary, type SpotifyImportJob, type SpotifyReviewItem, type SpotifyTrackResult } from '../../shared/types/spotify-import'
import { matchSpotifyTrack } from './music-spotify-match'
import { saveYouTubeSong, setYouTubeFavorite } from './saved-music'
import { youtubeSongSchema } from './youtube-schemas'
import { capturePlaylist } from './device-sync'
import { notifyDesktop } from './desktop-events'
import { reconcileOfflineCollections } from './audio-downloads'
import { searchYouTubeMusic } from './youtube-music'

/**
 * Server port of Android's SpotifyImportWorker/SpotifyImportStore. One job at a time, stored as
 * JSON under <data>/spotify-import: plan.json (the immutable export, written once), state.json (the
 * small mutable run state) and one atomic checkpoint per track in <id>/<index>.json. No SQLite schema change.
 */
interface StoredPlan {
  id: string
  createdAt: string
  /** Persisted phase; `paused` is derived from playback and `cancelled` is never stored. */
  phase: 'preview' | 'running' | 'failed' | 'complete'
  /** Consecutive failed searches; any successful search resets it. */
  attempts: number
  retryAt: number
  error?: string
  library: SpotifyExportLibrary
}

const VIDEO_ID = /^[A-Za-z0-9_-]{11}$/
const SEARCH_FAILED = 'No se pudo consultar YouTube Music varias veces seguidas. Reanuda la importación más tarde.'
const SAVE_FAILED = 'No se pudo guardar una canción en la biblioteca. Reanuda la importación para reintentarlo.'
const CHANGE_INTERVAL = 5_000

export class SpotifyImportError extends Error {
  constructor(readonly statusCode: number, message: string) { super(message) }
}

let search: (query: string) => Promise<YouTubeSong[]> = async query => (await searchYouTubeMusic(query)).songs
/** Tests inject a fake catalog search. */
export function setSpotifySearch(next?: (query: string) => Promise<YouTubeSong[]>) {
  search = next ?? (async query => (await searchYouTubeMusic(query)).songs)
}

let clock = () => Date.now()
/** Tests drive time explicitly. */
export function setSpotifyClock(next?: () => number) { clock = next ?? (() => Date.now()) }

let cache: { root: string; plan: StoredPlan | null; results: Map<number, SpotifyTrackResult> } | undefined
/** Per-process run state (Android's `searched` flag and WorkManager's backoff). */
let lastSearchAt: number | undefined
let stepping = false
let lastChange = 0

type RunState = Pick<StoredPlan, 'phase' | 'attempts' | 'retryAt' | 'error'>

const root = () => join(dataPaths().root, 'spotify-import')
const planDirectory = (id: string) => join(root(), id)

function writeAtomic(path: string, value: unknown) {
  const temporary = `${path}.${randomUUID()}.tmp`
  writeFileSync(temporary, JSON.stringify(value))
  renameSync(temporary, path)
}

function state() {
  const directory = root()
  if (cache?.root === directory) return cache
  let plan: StoredPlan | null = null
  const results = new Map<number, SpotifyTrackResult>()
  try {
    const path = join(directory, 'plan.json')
    if (existsSync(path)) plan = JSON.parse(readFileSync(path, 'utf8')) as StoredPlan
    if (plan) {
      const statePath = join(directory, 'state.json')
      if (existsSync(statePath)) Object.assign(plan, JSON.parse(readFileSync(statePath, 'utf8')) as RunState)
      const folder = planDirectory(plan.id)
      for (const name of existsSync(folder) ? readdirSync(folder) : []) {
        const match = /^(\d+)\.json$/.exec(name)
        const index = match ? Number(match[1]) : -1
        if (index >= 0 && index < plan.library.tracks.length) results.set(index, JSON.parse(readFileSync(join(folder, name), 'utf8')) as SpotifyTrackResult)
      }
    }
  } catch {
    // Never log the export: a damaged state only drops the job.
    console.error('[Openfy] Spotify import state could not be read')
    plan = null
    results.clear()
  }
  cache = { root: directory, plan, results }
  lastSearchAt = undefined
  return cache
}

/** Writes the run state only; the export itself is written once by createSpotifyImport. */
function savePlan(plan: StoredPlan) {
  mkdirSync(root(), { recursive: true })
  const { phase, attempts, retryAt, error } = plan
  writeAtomic(join(root(), 'state.json'), { phase, attempts, retryAt, ...(error ? { error } : {}) })
}

function setResult(plan: StoredPlan, index: number, result: SpotifyTrackResult) {
  const folder = planDirectory(plan.id)
  mkdirSync(folder, { recursive: true })
  writeAtomic(join(folder, `${index}.json`), result)
  state().results.set(index, result)
}

function changed(force = false, now = Date.now()) {
  // Thousands of songs: clients refetch the library at most every few seconds while matching.
  if (!force && now - lastChange < CHANGE_INTERVAL) return
  lastChange = now
  notifyDesktop('libraryChanged')
}

/** `UUID.nameUUIDFromBytes` (version 3, MD5), so ids match Android's for the same plan and index. */
export function nameUuid(value: string) {
  const bytes = createHash('md5').update(value, 'utf8').digest()
  bytes[6] = (bytes[6]! & 0x0f) | 0x30
  bytes[8] = (bytes[8]! & 0x3f) | 0x80
  const hex = bytes.toString('hex')
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`
}
export const spotifyPlaylistId = (planId: string, index: number) => nameUuid(`spotify-import:${planId}:${index}`)

export function spotifyImportSummary(paused = false): SpotifyImportJob | null {
  const { plan, results } = state()
  return plan ? summarize(plan, results, paused) : null
}

function summarize(plan: StoredPlan, results: Map<number, SpotifyTrackResult>, paused: boolean, phase?: SpotifyImportJob['phase']): SpotifyImportJob {
  const progress = { processed: 0, matched: 0, review: 0, missing: 0, omitted: 0 }
  for (const result of results.values()) {
    if (result.status === 'accepted') continue
    progress.processed++
    progress[result.status]++
  }
  return {
    id: plan.id,
    phase: phase ?? (plan.phase === 'running' && paused ? 'paused' : plan.phase),
    createdAt: plan.createdAt,
    totals: { tracks: plan.library.tracks.length, saved: plan.library.tracks.filter(track => track.saved).length, playlists: plan.library.playlists.length },
    progress,
    ...(plan.phase === 'failed' && plan.error ? { error: plan.error } : {}),
  }
}

function requirePlan(id: string) {
  const { plan } = state()
  if (!plan || plan.id !== id) throw new SpotifyImportError(404, 'No hay ninguna importación de Spotify con ese identificador.')
  return plan
}

/** Replaces any finished or unstarted job with a new preview; a running job must be cancelled first. */
export function createSpotifyImport(library: SpotifyExportLibrary, now = clock()) {
  const current = state()
  if (current.plan?.phase === 'running') throw new SpotifyImportError(409, 'Ya hay una importación de Spotify en curso. Espera a que termine o cancélala.')
  const plan: StoredPlan = { id: randomUUID(), createdAt: new Date(now).toISOString(), phase: 'preview', attempts: 0, retryAt: 0, library }
  mkdirSync(root(), { recursive: true })
  // Everything else goes, including orphans left by a damaged plan.json.
  for (const name of readdirSync(root())) rmSync(join(root(), name), { recursive: true, force: true })
  writeAtomic(join(root(), 'plan.json'), { id: plan.id, createdAt: plan.createdAt, library })
  savePlan(plan)
  cache = { root: root(), plan, results: new Map() }
  lastSearchAt = undefined
  return summarize(plan, cache.results, false)
}

/** Starts a preview or resumes a failed job (a new run gets a new attempt budget, as Android's resume()). */
export function startSpotifyImport(id: string, paused = false) {
  const plan = requirePlan(id)
  if (plan.phase === 'complete') throw new SpotifyImportError(409, 'Esta importación de Spotify ya terminó.')
  if (plan.phase !== 'running') {
    Object.assign(plan, { phase: 'running', attempts: 0, retryAt: 0 })
    delete plan.error
    savePlan(plan)
    lastSearchAt = undefined
  }
  return summarize(plan, state().results, paused)
}

/** Cancels and discards the job. Songs and playlists already saved stay in the library. */
export function cancelSpotifyImport(id: string) {
  const plan = requirePlan(id)
  const summary = summarize(plan, state().results, false, 'cancelled')
  rmSync(join(root(), 'plan.json'), { force: true })
  rmSync(join(root(), 'state.json'), { force: true })
  rmSync(planDirectory(plan.id), { recursive: true, force: true })
  cache = { root: root(), plan: null, results: new Map() }
  lastSearchAt = undefined
  return summary
}

/** Milliseconds until the next step is due, or null when there is nothing to run. */
export function spotifyImportDelay(now = clock()) {
  const { plan, results } = state()
  if (!plan || plan.phase !== 'running' || stepping) return null
  const next = nextIndex(plan, results)
  // Finishing (residual accepted songs, playlists) needs no search and is never spaced.
  if (next === undefined || results.get(next)?.status === 'accepted') return 0
  const due = Math.max(plan.retryAt, lastSearchAt === undefined ? 0 : lastSearchAt + SPOTIFY_IMPORT_LIMITS.searchSpacingMs)
  return Math.max(0, due - now)
}

function nextIndex(plan: StoredPlan, results: Map<number, SpotifyTrackResult>) {
  for (let index = 0; index < plan.library.tracks.length; index++) {
    const status = results.get(index)?.status
    if (!status || status === 'accepted') return index
  }
  return undefined
}

function persistSong(plan: StoredPlan, index: number, candidate: YouTubeSong) {
  const track = plan.library.tracks[index]!
  if (!VIDEO_ID.test(candidate.videoId)) throw new Error('invalid candidate')
  const existing = getDatabase().select({ favorite: youtubeSongs.favorite }).from(youtubeSongs).where(eq(youtubeSongs.videoId, candidate.videoId)).get()
  // As on Android: an existing song keeps its metadata; only YourLibrary songs become favorites.
  if (!existing) saveYouTubeSong({ song: youtubeSongSchema.parse(candidate), ...(track.saved ? { favorite: true } : {}) })
  else if (track.saved && !existing.favorite) setYouTubeFavorite(candidate.videoId, true)
  return `youtube:${candidate.videoId}`
}

const portable = (ids: string[]) => [...new Set(ids.filter(id => /^youtube:[A-Za-z0-9_-]{11}$/.test(id)))]

function createPlaylist(plan: StoredPlan, index: number) {
  const db = getDatabase(), playlist = plan.library.playlists[index]!, id = spotifyPlaylistId(plan.id, index)
  if (db.select({ id: playlists.id }).from(playlists).where(eq(playlists.id, id)).get()) return
  const names = new Set(db.select({ name: playlists.name }).from(playlists).all().map(row => row.name.toLowerCase()))
  let name = playlist.name, duplicate = 0
  while (names.has(name.toLowerCase())) {
    const suffix = ++duplicate === 1 ? ' (Spotify)' : ` (Spotify ${duplicate})`
    name = playlist.name.slice(0, 100 - suffix.length).trimEnd() + suffix
  }
  const results = state().results
  const trackIds = portable(playlist.tracks.flatMap(track => results.get(track)?.songId ?? []))
  db.insert(playlists).values({ id, name, trackIds, revision: 1, updatedAt: Date.now() }).run()
  capturePlaylist(id)
}

function insertReviewedSong(plan: StoredPlan, index: number, position: number, songId: string) {
  const db = getDatabase(), id = spotifyPlaylistId(plan.id, index)
  const row = db.select().from(playlists).where(eq(playlists.id, id)).get()
  if (!row || row.trackIds.includes(songId)) return
  const results = state().results, entries = [...row.trackIds]
  let at = entries.length
  for (const track of plan.library.playlists[index]!.tracks.slice(position + 1)) {
    const following = results.get(track)?.songId
    const found = following ? entries.indexOf(following) : -1
    if (found >= 0) { at = found; break }
  }
  entries.splice(at, 0, songId)
  db.update(playlists).set({ trackIds: entries, revision: row.revision + 1, updatedAt: Date.now() }).where(eq(playlists.id, id)).run()
  capturePlaylist(id)
}

/** A song the library refuses ends as missing instead of failing the whole job. */
function persistOrMissing(plan: StoredPlan, index: number, candidate: YouTubeSong): string | undefined {
  try { return persistSong(plan, index, candidate) }
  catch {
    console.error('[Openfy] Spotify import could not save a song')
    setResult(plan, index, { status: 'missing', candidates: [] })
    return undefined
  }
}

function finishReview(plan: StoredPlan, index: number, decision: SpotifyTrackResult): SpotifyTrackResult {
  const songId = persistOrMissing(plan, index, decision.candidates[0]!)
  if (!songId) return state().results.get(index)!
  plan.library.playlists.forEach((playlist, playlistIndex) => {
    const position = playlist.tracks.indexOf(index)
    if (position >= 0) insertReviewedSong(plan, playlistIndex, position, songId)
  })
  const result: SpotifyTrackResult = { status: 'matched', candidates: [], songId }
  setResult(plan, index, result)
  return result
}

/** Android's search(): null means "retry later" (bad answer or provider failure). */
async function searchTrack(plan: StoredPlan, index: number): Promise<SpotifyTrackResult | null> {
  const { title, artists, album, durationMs, isrc } = plan.library.tracks[index]!
  try {
    const match = await matchSpotifyTrack({ title, artists, ...(album !== undefined ? { album } : {}), ...(durationMs !== undefined ? { durationMs } : {}), ...(isrc !== undefined ? { isrc } : {}) }, search)
    // Only songs the library accepts may be proposed; otherwise one bad answer would block the job.
    const valid = (song: YouTubeSong | undefined): YouTubeSong[] => {
      const parsed = song && VIDEO_ID.test(String(song.videoId)) ? youtubeSongSchema.safeParse(song) : undefined
      return parsed?.success ? [parsed.data as YouTubeSong] : []
    }
    const candidates = (match.candidates || []).flatMap(valid).slice(0, 3)
    if (match.status === 'matched') {
      const [song] = valid(match.song)
      if (song) return { status: 'accepted', candidates: [song] }
    }
    if (match.status === 'matched' || match.status === 'review') return candidates.length ? { status: 'review', candidates } : { status: 'missing', candidates: [] }
    if (match.status === 'missing') return { status: 'missing', candidates: [] }
    return null
  } catch { return null }
}

function fail(plan: StoredPlan, message: string) {
  plan.phase = 'failed'
  plan.error = message
  savePlan(plan)
}

/**
 * One unit of work: finishes residual accepted songs without searching, then performs at most one
 * search, or creates the playlists and completes the job once every track has a result.
 */
export async function runSpotifyImportStep() {
  const now = clock()
  if (stepping) return
  const current = state()
  const plan = current.plan
  if (!plan || plan.phase !== 'running') return
  stepping = true
  try {
    for (;;) {
      const index = nextIndex(plan, current.results)
      if (index === undefined) {
        plan.library.playlists.forEach((_, playlistIndex) => createPlaylist(plan, playlistIndex))
        plan.phase = 'complete'
        savePlan(plan)
        reconcileOfflineCollections()
        changed(true, now)
        return
      }
      const existing = current.results.get(index)
      if (existing?.status === 'accepted') {
        const songId = persistOrMissing(plan, index, existing.candidates[0]!)
        if (songId) setResult(plan, index, { status: 'matched', candidates: [], songId })
        changed(false, now)
        continue
      }
      const due = Math.max(plan.retryAt, lastSearchAt === undefined ? 0 : lastSearchAt + SPOTIFY_IMPORT_LIMITS.searchSpacingMs)
      if (due > now) return
      const decision = await searchTrack(plan, index)
      // Android waits 700 ms after the previous search returned, before the next one.
      lastSearchAt = clock()
      // Cancelled or replaced while the search was in flight: drop the answer.
      if (state().plan !== plan || plan.phase !== 'running') return
      if (!decision) {
        plan.attempts++
        if (plan.attempts < SPOTIFY_IMPORT_LIMITS.maxAttempts) {
          plan.retryAt = clock() + SPOTIFY_IMPORT_LIMITS.backoffBaseMs * 2 ** (plan.attempts - 1)
          // WorkManager starts a fresh run after the backoff: its first search is not spaced.
          lastSearchAt = undefined
          savePlan(plan)
        } else fail(plan, SEARCH_FAILED)
        return
      }
      if (plan.attempts) { plan.attempts = 0; savePlan(plan) }
      setResult(plan, index, decision)
      if (decision.status === 'accepted') {
        const songId = persistOrMissing(plan, index, decision.candidates[0]!)
        if (songId) setResult(plan, index, { status: 'matched', candidates: [], songId })
        changed(false, now)
      }
      return
    }
  } catch {
    console.error('[Openfy] Spotify import step failed')
    if (state().plan === plan) fail(plan, SAVE_FAILED)
  } finally { stepping = false }
}

function requireComplete(id: string) {
  const plan = requirePlan(id)
  if (plan.phase !== 'complete') throw new SpotifyImportError(409, 'La revisión estará disponible cuando termine la importación.')
  return plan
}

/** Android's report(): finishes residual accepted songs, then lists what needs a decision. */
export function spotifyReviewItems(id: string): SpotifyReviewItem[] {
  const plan = requireComplete(id)
  const results = state().results
  let finished = false
  for (const [index, result] of [...results]) {
    if (result.status === 'accepted') { finishReview(plan, index, result); finished = true }
  }
  if (finished) { reconcileOfflineCollections(); changed(true) }
  const items: SpotifyReviewItem[] = []
  for (const [index, result] of [...results].sort((a, b) => a[0] - b[0])) {
    if (result.status !== 'review' && result.status !== 'missing') continue
    const { title, artists, album, durationMs } = plan.library.tracks[index]!
    items.push({ index, track: { title, artists, ...(album !== undefined ? { album } : {}), ...(durationMs !== undefined ? { durationMs } : {}) }, status: result.status, candidates: result.candidates })
  }
  return items
}

/** Android's review(): `null` omits; a candidate must be one of the stored ones. */
export function resolveSpotifyReview(id: string, index: number, videoId: string | null): SpotifyTrackResult {
  const plan = requireComplete(id)
  const current = state().results.get(index)
  if (!current) throw new SpotifyImportError(404, 'Esa canción no forma parte de la importación.')
  let result: SpotifyTrackResult
  if (current.status === 'accepted') result = finishReview(plan, index, current)
  else if (current.status !== 'review') return current
  else if (videoId === null) {
    result = { status: 'omitted', candidates: [] }
    setResult(plan, index, result)
    return result
  } else {
    const candidate = current.candidates.find(song => song.videoId === videoId)
    if (!candidate) throw new SpotifyImportError(400, 'Elige una de las coincidencias propuestas.')
    const decision: SpotifyTrackResult = { status: 'accepted', candidates: [candidate] }
    setResult(plan, index, decision)
    result = finishReview(plan, index, decision)
  }
  reconcileOfflineCollections()
  changed(true)
  return result
}

/** Test hook: forget the in-memory state as a server restart would. */
export function resetSpotifyImportMemory() {
  cache = undefined
  lastSearchAt = undefined
  stepping = false
  lastChange = 0
}
