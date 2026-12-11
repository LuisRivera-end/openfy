import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import { existsSync } from 'node:fs'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { eq } from 'drizzle-orm'
import { closeDatabase, getDatabase } from '../../server/database'
import { playlists, youtubeSongs } from '../../server/database/schema'
import {
  cancelSpotifyImport, createSpotifyImport, nameUuid, resetSpotifyImportMemory, resolveSpotifyReview, runSpotifyImportStep,
  setSpotifyClock, setSpotifySearch, spotifyImportDelay, spotifyImportSummary, spotifyPlaylistId, spotifyReviewItems, startSpotifyImport,
} from '../../server/utils/spotify-import'
import type { YouTubeSong } from '../../shared/types/music'
import type { SpotifyExportLibrary } from '../../shared/types/spotify-import'

let root: string
let now = 1_000_000
const song = (videoId: string, title: string, artist: string, duration = 200): YouTubeSong => ({ videoId, title, artists: [artist], album: null, artwork: null, duration })
const catalog: Record<string, YouTubeSong[]> = {}
const queries: string[] = []
let failing = false

beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-spotify-import-'))
  process.env.OPENFY_DATA_DIR = root
  setSpotifyClock(() => now)
  setSpotifySearch(async (query) => {
    queries.push(query)
    if (failing) throw new Error('offline')
    return Object.entries(catalog).find(([key]) => query.toLowerCase().includes(key))?.[1] ?? []
  })
})
afterAll(async () => {
  setSpotifySearch(); setSpotifyClock(); resetSpotifyImportMemory()
  closeDatabase()
  delete process.env.OPENFY_DATA_DIR
  await rm(root, { recursive: true, force: true })
})
beforeEach(() => { queries.length = 0; failing = false })
afterEach(() => {
  const job = spotifyImportSummary()
  if (job) cancelSpotifyImport(job.id)
  getDatabase().delete(playlists).run()
  getDatabase().delete(youtubeSongs).run()
})

/** Runs steps as the worker would, advancing the fake clock to each due time. */
async function drain(limit = 200) {
  for (let step = 0; step < limit; step++) {
    const delay = spotifyImportDelay()
    if (delay === null) return
    now += delay
    await runSpotifyImportStep()
  }
  throw new Error('did not finish')
}

const library: SpotifyExportLibrary = {
  tracks: [
    { title: 'Alfa', artists: ['Uno'], durationMs: 200_000, saved: true },
    { title: 'Beta', artists: ['Dos'], durationMs: 200_000, saved: false },
    { title: 'Gamma', artists: ['Tres'], saved: false },
    { title: 'Delta', artists: ['Cuatro'], durationMs: 200_000, saved: false },
  ],
  playlists: [
    { name: 'Mi lista', tracks: [0, 1, 2, 3] },
    { name: 'mi LISTA', tracks: [3] },
  ],
}

function setCatalog() {
  for (const key of Object.keys(catalog)) delete catalog[key]
  catalog.alfa = [song('alfaAAAAAAA', 'Alfa', 'Uno')]
  catalog.delta = [song('deltaDDDDDD', 'Delta', 'Cuatro')]
  // Same title and artist but a different length: the matcher proposes it for review.
  catalog.beta = [song('betaBBBBBBB', 'Beta', 'Dos', 260)]
}

describe('Spotify import job', () => {
  it('matches deterministic ids with Android', () => {
    // Java: UUID.nameUUIDFromBytes("spotify-import:p:0".getBytes())
    expect(nameUuid('spotify-import:p:0')).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-3[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
    expect(nameUuid('hello')).toBe('5d41402a-bc4b-3a76-b971-9d911017c592')
  })

  it('previews without searching, then matches, favorites saved songs and creates playlists with suffixes', async () => {
    setCatalog()
    getDatabase().insert(playlists).values({ id: '00000000-0000-4000-8000-000000000001', name: 'MI LISTA', trackIds: [], revision: 1, updatedAt: 1 }).run()
    const preview = createSpotifyImport(library)
    expect(preview).toMatchObject({ phase: 'preview', totals: { tracks: 4, saved: 1, playlists: 2 }, progress: { processed: 0 } })
    expect(spotifyImportDelay()).toBeNull()
    expect(startSpotifyImport(preview.id).phase).toBe('running')
    expect(startSpotifyImport(preview.id, true).phase).toBe('paused')

    const start = now
    await drain()
    const job = spotifyImportSummary()!
    expect(job.phase).toBe('complete')
    expect(job.progress).toMatchObject({ processed: 4, matched: 2, missing: 1, review: 1 })
    // Four searches, each later one spaced by at least 700 ms after the previous answer.
    expect(now - start).toBeGreaterThanOrEqual(3 * 700)

    const saved = getDatabase().select().from(youtubeSongs).all()
    expect(saved.map(row => [row.videoId, row.favorite]).sort()).toEqual([['alfaAAAAAAA', true], ['deltaDDDDDD', false]])

    const first = getDatabase().select().from(playlists).where(eq(playlists.id, spotifyPlaylistId(preview.id, 0))).get()!
    const second = getDatabase().select().from(playlists).where(eq(playlists.id, spotifyPlaylistId(preview.id, 1))).get()!
    expect(first).toMatchObject({ name: 'Mi lista (Spotify)', trackIds: ['youtube:alfaAAAAAAA', 'youtube:deltaDDDDDD'] })
    expect(second).toMatchObject({ name: 'mi LISTA (Spotify 2)', trackIds: ['youtube:deltaDDDDDD'] })

    const review = spotifyReviewItems(preview.id)
    expect(review.map(item => [item.index, item.status])).toEqual([[1, 'review'], [2, 'missing']])
    expect(review[0]!.track).toEqual({ title: 'Beta', artists: ['Dos'], durationMs: 200_000 })

    expect(() => resolveSpotifyReview(preview.id, 1, 'zzzzzzzzzzz')).toThrow(/coincidencias propuestas/)
    const chosen = resolveSpotifyReview(preview.id, 1, review[0]!.candidates[0]!.videoId)
    expect(chosen).toEqual({ status: 'matched', candidates: [], songId: `youtube:${review[0]!.candidates[0]!.videoId}` })
    // Inserted before the next playlist track that is already present.
    expect(getDatabase().select().from(playlists).where(eq(playlists.id, first.id)).get()!.trackIds)
      .toEqual(['youtube:alfaAAAAAAA', chosen.songId, 'youtube:deltaDDDDDD'])
    // Missing stays as is; a second decision returns the current result.
    expect(resolveSpotifyReview(preview.id, 2, null).status).toBe('missing')
    expect(resolveSpotifyReview(preview.id, 1, null).status).toBe('matched')
    expect(spotifyReviewItems(preview.id).map(item => item.index)).toEqual([2])
  })

  it('omits a review candidate on null', async () => {
    setCatalog()
    const { id } = createSpotifyImport({ tracks: [library.tracks[1]!], playlists: [] })
    startSpotifyImport(id)
    await drain()
    expect(resolveSpotifyReview(id, 0, null)).toEqual({ status: 'omitted', candidates: [] })
    expect(spotifyImportSummary()!.progress).toMatchObject({ omitted: 1, review: 0 })
  })

  it('retries with exponential backoff from 10 s and fails after five attempts', async () => {
    setCatalog()
    const { id } = createSpotifyImport(library)
    startSpotifyImport(id)
    failing = true
    const delays: number[] = []
    for (let attempt = 0; attempt < 5; attempt++) {
      const delay = spotifyImportDelay()!
      delays.push(delay)
      now += delay
      await runSpotifyImportStep()
    }
    expect(delays).toEqual([0, 10_000, 20_000, 40_000, 80_000])
    expect(spotifyImportSummary()).toMatchObject({ phase: 'failed', error: expect.stringContaining('YouTube Music') })
    expect(spotifyImportDelay()).toBeNull()
    // Resuming starts a new attempt budget and keeps going.
    failing = false
    expect(startSpotifyImport(id).phase).toBe('running')
    await drain()
    expect(spotifyImportSummary()!.phase).toBe('complete')
  })

  it('counts only consecutive failed searches', async () => {
    setCatalog()
    const { id } = createSpotifyImport(library)
    startSpotifyImport(id)
    const step = async () => { now += spotifyImportDelay()!; await runSpotifyImportStep() }
    // Four failures, one success, four more failures: never five in a row.
    failing = true
    for (let attempt = 0; attempt < 4; attempt++) await step()
    failing = false
    await step()
    failing = true
    const delays: number[] = []
    for (let attempt = 0; attempt < 4; attempt++) { delays.push(spotifyImportDelay()!); await step() }
    expect(delays[1]).toBe(10_000)
    expect(spotifyImportSummary()).toMatchObject({ phase: 'running', progress: { processed: 1 } })
    await step()
    expect(spotifyImportSummary()!.phase).toBe('failed')
  })

  it('resumes from disk after a restart without searching resolved tracks again', async () => {
    setCatalog()
    const { id } = createSpotifyImport(library)
    startSpotifyImport(id)
    await runSpotifyImportStep()
    now += 700
    await runSpotifyImportStep()
    expect(spotifyImportSummary()!.progress.processed).toBe(2)
    resetSpotifyImportMemory()
    queries.length = 0
    expect(spotifyImportSummary()).toMatchObject({ id, phase: 'running', progress: { processed: 2 } })
    // The first search of a new run is not spaced.
    expect(spotifyImportDelay()).toBe(0)
    await drain()
    expect(queries.some(query => /alfa|beta/i.test(query))).toBe(false)
    expect(spotifyImportSummary()!.phase).toBe('complete')
  })

  it('refuses a second upload while running, and cancelling keeps saved songs', async () => {
    setCatalog()
    const { id } = createSpotifyImport(library)
    startSpotifyImport(id)
    await runSpotifyImportStep()
    expect(() => createSpotifyImport(library)).toThrow(/en curso/)
    expect(cancelSpotifyImport(id).phase).toBe('cancelled')
    expect(spotifyImportSummary()).toBeNull()
    expect(existsSync(join(root, 'spotify-import', id))).toBe(false)
    expect(getDatabase().select().from(youtubeSongs).all()).toHaveLength(1)
    expect(() => startSpotifyImport(id)).toThrow(/identificador/)
  })

  it('drops a search answer when the job is cancelled meanwhile', async () => {
    setCatalog()
    const { id } = createSpotifyImport(library)
    startSpotifyImport(id)
    let release!: () => void
    setSpotifySearch(() => new Promise(resolve => { release = () => resolve(catalog.alfa!) }))
    const step = runSpotifyImportStep()
    await vi.waitFor(() => expect(release).toBeTypeOf('function'))
    cancelSpotifyImport(id)
    release()
    await step
    expect(getDatabase().select().from(youtubeSongs).all()).toHaveLength(0)
    setSpotifySearch(async (query) => { queries.push(query); return Object.entries(catalog).find(([key]) => query.toLowerCase().includes(key))?.[1] ?? [] })
  })
})

describe('Spotify import resilience', () => {
  afterEach(() => {
    const job = spotifyImportSummary()
    if (job) cancelSpotifyImport(job.id)
  })
  it('never proposes candidates the library rejects, and keeps the run state out of plan.json', async () => {
    for (const key of Object.keys(catalog)) delete catalog[key]
    catalog.alfa = [{ ...song('alfaAAAAAAA', 'Alfa', 'Uno'), artwork: 'http://example.com/x.jpg' }]
    const { id } = createSpotifyImport({ tracks: [library.tracks[0]!], playlists: [] })
    startSpotifyImport(id)
    const planFile = join(root, 'spotify-import', 'plan.json')
    const before = (await import('node:fs')).statSync(planFile).mtimeMs
    await drain()
    expect(spotifyImportSummary()).toMatchObject({ phase: 'complete', progress: { missing: 1 } })
    const { readFileSync, statSync } = await import('node:fs')
    expect(statSync(planFile).mtimeMs).toBe(before)
    expect(JSON.parse(readFileSync(join(root, 'spotify-import', 'state.json'), 'utf8'))).toMatchObject({ phase: 'complete' })
    expect(JSON.parse(readFileSync(planFile, 'utf8')).phase).toBeUndefined()
  })
  it('removes orphans when a new plan is created', async () => {
    const { mkdirSync, readdirSync } = await import('node:fs')
    mkdirSync(join(root, 'spotify-import', 'huerfano'), { recursive: true })
    const { id } = createSpotifyImport(library)
    expect(readdirSync(join(root, 'spotify-import')).sort()).toEqual(['plan.json', 'state.json'])
    expect(id).toBeTruthy()
  })
})
