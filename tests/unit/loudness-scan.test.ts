import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from 'vitest'
import Database from 'better-sqlite3'
import { copyFile, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import { EventEmitter } from 'node:events'
import { eq, inArray } from 'drizzle-orm'
import { closeDatabase, dataPaths, getDatabase, librarySchema } from '../../server/database'
import { imports, tracks } from '../../server/database/schema'
import { importFile } from '../../server/utils/importer'
import {
  LOUDNESS_RETRY_MS, flushMeasured, hasUnscannedLoudness, loudnessRetryDelay, loudnessScanBusy, loudnessTimeout, nextUnscannedLoudness,
  parseEbur128Summary, resetLoudnessScanState, scanDependencies, scanTrackLoudness,
} from '../../server/utils/loudness-scan'
import { desktopEvents } from '../../server/utils/desktop-events'
import { setPlaybackActivity, startWorkers, stopWorkers, wakeWorkers, workerBusy } from '../../server/utils/workers'
import { readLibrary, readTracks } from '../../server/utils/library'
import { resetYouTubeLoudnessCache, youtubeLoudness } from '../../server/utils/youtube-loudness'
import { loudnessField } from '../../server/utils/youtube-music'
import type { ResolvedAudio } from '../../server/utils/youtube-music'
import { generateAudio } from '../helpers/audio'

// Real ffmpeg output: a 440 Hz sine at -32.2 LUFS, and digital silence.
const SINE = 'size=N/A time=00:00:02.90 bitrate=N/A speed= 274x    \r\n[Parsed_ebur128_1 @ 000001446d89dbc0] Summary:\r\n\r\n  Integrated loudness:\r\n    I:         -32.2 LUFS\r\n    Threshold: -42.2 LUFS\r\n\r\n  Loudness range:\r\n    LRA:        20.0 LU\r\n    Threshold: -52.2 LUFS\r\n    LRA low:   -52.2 LUFS\r\n    LRA high:  -32.2 LUFS\r\n\r\n  True peak:\r\n    Peak:      -28.5 dBFS\r\n'
const SILENCE = '[Parsed_ebur128_0 @ 000001aae4dfdb00] Summary:\n\n  Integrated loudness:\n    I:         -70.0 LUFS\n    Threshold:   0.0 LUFS\n\n  Loudness range:\n    LRA:         0.0 LU\n\n  True peak:\n    Peak:       -inf dBFS\n'
const LOUD = '[Parsed_ebur128_0 @ 0x55d] Summary:\n\n  Integrated loudness:\n    I:         -14.2 LUFS\n    Threshold: -24.5 LUFS\n\n  Loudness range:\n    LRA:         6.3 LU\n\n  True peak:\n    Peak:        1.2 dBFS\n'

describe('parseEbur128Summary', () => {
  it('reads integrated loudness and true peak from the final summary', () => {
    expect(parseEbur128Summary(SINE)).toEqual({ integrated: -32.2, truePeak: -28.5 })
    expect(parseEbur128Summary(LOUD)).toEqual({ integrated: -14.2, truePeak: 1.2 })
  })
  it('uses the last summary when several are printed', () => {
    expect(parseEbur128Summary(SINE + LOUD)).toEqual({ integrated: -14.2, truePeak: 1.2 })
  })
  it('treats the -70 LUFS floor and -inf as silence', () => {
    expect(parseEbur128Summary(SILENCE)).toEqual({ integrated: null, truePeak: null })
  })
  it('keeps the loudness when the peak line is missing', () => {
    expect(parseEbur128Summary('Summary:\n\n  Integrated loudness:\n    I:         -9.0 LUFS\n')).toEqual({ integrated: -9, truePeak: null })
  })
  it('returns null without a summary', () => {
    expect(parseEbur128Summary('')).toBeNull()
    expect(parseEbur128Summary('Error opening input file x.mp3.\nInvalid data found when processing input')).toBeNull()
    expect(parseEbur128Summary('Summary:\n nothing useful')).toBeNull()
  })
})

let root: string
beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-loudness-'))
  process.env.OPENFY_DATA_DIR = join(root, 'data')
})
afterAll(async () => { closeDatabase(); delete process.env.OPENFY_DATA_DIR; await rm(root, { recursive: true, force: true }) })

async function importTone(name: string, frequency: number) {
  const source = join(root, name)
  generateAudio(source, { tags: true, frequency })
  const id = randomUUID()
  const stagingPath = join(dataPaths().staging, id + name)
  await copyFile(source, stagingPath)
  getDatabase().insert(imports).values({ id, filename: name, stagingPath, state: 'processing', createdAt: Date.now() }).run()
  await importFile(id)
  return getDatabase().select().from(imports).where(eq(imports.id, id)).get()!.trackId!
}

describe('loudness persistence', () => {
  it('measures a real file, exposes it in the library and starts pending', async () => {
    const id = await importTone('tono.mp3', 330)
    const row = () => getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()!
    expect(row().loudnessScanned).toBe(0)
    expect(readLibrary().tracks.find(track => track.id === id)!.loudness).toBeUndefined()
    await scanTrackLoudness(id)
    expect(row().loudnessScanned).toBe(1)
    expect(row().loudnessLufs).toBeLessThan(-20)
    expect(row().truePeakDb).toBeLessThan(0)
    const fromLibrary = readLibrary().tracks.find(track => track.id === id)!
    expect(fromLibrary.loudness).toEqual({ integrated: row().loudnessLufs, truePeak: row().truePeakDb })
    expect(readTracks([id])[0]!.loudness).toEqual(fromLibrary.loudness)
    expect(JSON.stringify(fromLibrary)).not.toContain('loudnessScanned')
  })
  it('marks an unreadable original as unmeasurable so it is not retried, exposing no loudness', async () => {
    const id = await importTone('perdido.mp3', 450)
    const db = getDatabase()
    db.update(tracks).set({ originalId: 'no-such-asset' }).where(eq(tracks.id, id)).run()
    await scanTrackLoudness(id)
    expect(db.select().from(tracks).where(eq(tracks.id, id)).get()).toMatchObject({ loudnessScanned: 2, loudnessLufs: null, truePeakDb: null })
    await scanTrackLoudness(id) // Already settled: a no-op.
    expect(db.select().from(tracks).where(eq(tracks.id, id)).get()!.loudnessScanned).toBe(2)
  })
})

describe('migration 7', () => {
  it('adds the columns to a version 6 library idempotently and keeps rows', () => {
    const before = readLibrary().tracks.map(track => track.id).sort()
    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const previous = new Database(filename)
    previous.exec('ALTER TABLE tracks DROP COLUMN loudness_lufs; ALTER TABLE tracks DROP COLUMN true_peak_db; ALTER TABLE tracks DROP COLUMN loudness_scanned; PRAGMA user_version = 6;')
    previous.close()
    expect(librarySchema()).toBe(10)
    closeDatabase()
    const inspect = new Database(filename, { readonly: true })
    const columns = inspect.pragma('table_info(tracks)') as { name: string; dflt_value: string | null }[]
    inspect.close()
    expect(columns.find(column => column.name === 'loudness_scanned')?.dflt_value).toBe('0')
    expect(columns.map(column => column.name)).toEqual(expect.arrayContaining(['loudness_lufs', 'true_peak_db']))
    expect(readLibrary().tracks.map(track => track.id).sort()).toEqual(before)
    expect(getDatabase().select().from(tracks).all().every(row => row.loudnessScanned === 0)).toBe(true)
    // A half-applied migration (columns present, version 6) must not fail.
    closeDatabase()
    const half = new Database(filename)
    half.pragma('user_version = 6')
    half.close()
    expect(librarySchema()).toBe(10)
  })
})

describe('YouTube loudness', () => {
  const audio = (loudnessDb?: number): ResolvedAudio => ({ url: 'https://rr1.googlevideo.com/videoplayback?sig=secret', mime: 'audio/mp4', bytes: 10, expires: Date.now() + 60_000, ...(loudnessDb === undefined ? {} : { loudnessDb }) })
  it('prefers the format value, falls back to the player config and ignores non-finite numbers', () => {
    expect(loudnessField(-3.5, -1)).toEqual({ loudnessDb: -3.5 })
    expect(loudnessField(undefined, 2.25)).toEqual({ loudnessDb: 2.25 })
    expect(loudnessField(Number.NaN, undefined, '4')).toEqual({})
  })
  it('validates the id, caches per video and shares in-flight lookups', async () => {
    resetYouTubeLoudnessCache()
    const resolve = vi.fn(async () => audio(-2.5))
    await expect(youtubeLoudness('../etc', resolve)).rejects.toMatchObject({ statusCode: 400 })
    expect(resolve).not.toHaveBeenCalled()
    const [first, second] = await Promise.all([youtubeLoudness('abcdefghijk', resolve), youtubeLoudness('abcdefghijk', resolve)])
    expect([first, second]).toEqual([-2.5, -2.5])
    expect(await youtubeLoudness('abcdefghijk', resolve)).toBe(-2.5)
    expect(resolve).toHaveBeenCalledTimes(1)
  })
  it('caches a missing value as null and expires after six hours', async () => {
    resetYouTubeLoudnessCache()
    const resolve = vi.fn(async () => audio())
    const start = 1_000_000
    expect(await youtubeLoudness('abcdefghijk', resolve, start)).toBeNull()
    expect(await youtubeLoudness('abcdefghijk', resolve, start + 5 * 3_600_000)).toBeNull()
    expect(resolve).toHaveBeenCalledTimes(1)
    await youtubeLoudness('abcdefghijk', resolve, start + 6 * 3_600_000 + 1)
    expect(resolve).toHaveBeenCalledTimes(2)
  })
  it('does not cache failures and evicts the oldest entry beyond 500', async () => {
    resetYouTubeLoudnessCache()
    const failing = vi.fn(async (): Promise<ResolvedAudio> => { throw new Error('boom') })
    await expect(youtubeLoudness('abcdefghijk', failing)).rejects.toThrow('boom')
    await expect(youtubeLoudness('abcdefghijk', failing)).rejects.toThrow('boom')
    expect(failing).toHaveBeenCalledTimes(2)
    const resolve = vi.fn(async () => audio(1))
    const ids = Array.from({ length: 501 }, (_, index) => String(index).padStart(11, 'a'))
    for (const id of ids) await youtubeLoudness(id, resolve)
    await youtubeLoudness(ids[0]!, resolve)
    expect(resolve).toHaveBeenCalledTimes(502)
    await youtubeLoudness(ids[500]!, resolve)
    expect(resolve).toHaveBeenCalledTimes(502)
  })
})

/** A stand-in for ffmpeg: tests decide when and how it ends. */
function fakeChild(onStart?: (child: EventEmitter) => void) {
  const child = new EventEmitter() as EventEmitter & { stderr: EventEmitter, kill: ReturnType<typeof vi.fn>, start?: () => void }
  child.stderr = new EventEmitter()
  child.kill = vi.fn(() => { queueMicrotask(() => child.emit('close', null)); return true })
  // Runs once the code under test has the child and its listeners.
  if (onStart) child.start = () => onStart(child)
  return child
}
const finishWith = (child: ReturnType<typeof fakeChild>, stderr: string, code = 0) => { child.stderr.emit('data', Buffer.from(stderr)); child.emit('close', code) }
/**
 * Waits on a real-time deadline, not a number of event-loop turns: with the full suite running in parallel,
 * the worker's file lookups and SQLite writes can need far more than a few hundred turns.
 */
async function until(condition: () => boolean, timeoutMs = 10_000) {
  const deadline = performance.now() + timeoutMs
  while (!condition() && performance.now() < deadline) await new Promise(resolve => setImmediate(resolve))
  expect(condition()).toBe(true)
}

describe('worker-level loudness scan', () => {
  const realSpawn = scanDependencies.spawn
  let first = '', second = ''
  const row = (id: string) => getDatabase().select().from(tracks).where(eq(tracks.id, id)).get()!
  const spawnWith = (...children: ReturnType<typeof fakeChild>[]) => {
    const queue = [...children]
    const spawnMock = vi.fn(() => {
      const child = queue.shift()!
      queueMicrotask(() => (child as { start?: () => void }).start?.())
      return child as never
    })
    scanDependencies.spawn = spawnMock as unknown as typeof scanDependencies.spawn
    return spawnMock
  }
  beforeAll(async () => {
    getDatabase().update(tracks).set({ loudnessScanned: 1 }).run()
    const ids = [await importTone('uno.mp3', 520), await importTone('dos.mp3', 610)].sort()
    first = ids[0]!; second = ids[1]!
  })
  beforeEach(() => {
    getDatabase().update(tracks).set({ loudnessScanned: 1 }).run()
    getDatabase().update(tracks).set({ loudnessScanned: 0, loudnessLufs: null, truePeakDb: null }).where(inArray(tracks.id, [first, second])).run()
    resetLoudnessScanState(); flushMeasured()
  })
  afterEach(() => {
    scanDependencies.spawn = realSpawn
    setPlaybackActivity('phone', false)
    vi.useRealTimers(); vi.restoreAllMocks()
  })

  it('leaves an interrupted track pending, tries another one next and finishes both on retry', async () => {
    const interruptedChild = fakeChild()
    const spawnMock = spawnWith(interruptedChild)
    const run = scanTrackLoudness(first)
    await until(() => spawnMock.mock.calls.length === 1)
    setPlaybackActivity('phone', true)
    await run
    expect(interruptedChild.kill).toHaveBeenCalled()
    expect(row(first).loudnessScanned).toBe(0)
    expect(loudnessRetryDelay()).toBe(0)
    expect(nextUnscannedLoudness()?.id).toBe(second)

    setPlaybackActivity('phone', false)
    const done = [fakeChild(), fakeChild()]
    const retry = spawnWith(...done)
    const secondRun = scanTrackLoudness(second)
    await until(() => retry.mock.calls.length === 1)
    finishWith(done[0]!, LOUD)
    await secondRun
    expect(nextUnscannedLoudness()?.id).toBe(first)
    const firstRun = scanTrackLoudness(first)
    await until(() => retry.mock.calls.length === 2)
    finishWith(done[1]!, SINE)
    await firstRun
    expect(row(first)).toMatchObject({ loudnessScanned: 1, loudnessLufs: -32.2, truePeakDb: -28.5 })
    expect(row(second)).toMatchObject({ loudnessScanned: 1, loudnessLufs: -14.2, truePeakDb: 1.2 })
  })

  it('does not start when playback began while the file was being looked up', async () => {
    const spawnMock = spawnWith()
    await scanTrackLoudness(first, () => false)
    expect(spawnMock).not.toHaveBeenCalled()
    expect(row(first).loudnessScanned).toBe(0)
  })

  it('keeps the row pending and backs the pass off when the binary is missing, logging no path', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    spawnWith(fakeChild(child => { child.emit('error', Object.assign(new Error(`spawn ${root} ENOENT`), { code: 'ENOENT' })); child.emit('close', -2) }))
    await scanTrackLoudness(first)
    expect(row(first).loudnessScanned).toBe(0)
    expect(loudnessRetryDelay()).toBeGreaterThan(LOUDNESS_RETRY_MS - 5_000)
    expect(nextUnscannedLoudness()).toBeUndefined()
    expect(hasUnscannedLoudness()).toBe(true)
    expect(warn).toHaveBeenCalledTimes(1)
    const line = warn.mock.calls[0]!.join(' ')
    expect(line).toContain('ENOENT')
    expect(line).not.toContain(root)
    expect(nextUnscannedLoudness(Date.now() + LOUDNESS_RETRY_MS + 1)).toBeTruthy()
  })

  it('treats an unexpected exit code and a missing summary as failures, not as unmeasurable', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => {})
    spawnWith(fakeChild(child => finishWith(child, 'Invalid data found when processing input', 1)))
    await scanTrackLoudness(first)
    expect(row(first).loudnessScanned).toBe(0)
    expect(loudnessRetryDelay()).toBeGreaterThan(0)
    resetLoudnessScanState()
    spawnWith(fakeChild(child => finishWith(child, 'no summary here', 0)))
    await scanTrackLoudness(first)
    expect(row(first).loudnessScanned).toBe(0)
    expect(loudnessRetryDelay()).toBeGreaterThan(0)
  })

  it('marks digital silence as unmeasurable only after a clean exit', async () => {
    spawnWith(fakeChild(child => finishWith(child, SILENCE, 0)))
    await scanTrackLoudness(first)
    expect(row(first)).toMatchObject({ loudnessScanned: 2, loudnessLufs: null, truePeakDb: null })
    expect(loudnessRetryDelay()).toBe(0)
  })

  it('scales the timeout with the duration and kills a stuck measurement at that moment', async () => {
    expect(loudnessTimeout(0)).toBe(600_000)
    expect(loudnessTimeout(Number.NaN)).toBe(600_000)
    expect(loudnessTimeout(1_200)).toBe(600_000)
    expect(loudnessTimeout(7_200)).toBe(3_600_000)
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {})
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] })
    const stuck = fakeChild()
    const spawnMock = spawnWith(stuck)
    const run = scanTrackLoudness(first)
    await until(() => spawnMock.mock.calls.length === 1)
    vi.advanceTimersByTime(599_999)
    expect(stuck.kill).not.toHaveBeenCalled()
    vi.advanceTimersByTime(1)
    expect(stuck.kill).toHaveBeenCalledTimes(1)
    await run
    expect(row(first).loudnessScanned).toBe(0)
    expect(warn.mock.calls[0]!.join(' ')).toContain('TIMEOUT')
  })

  it('flushes measured ids when playback starts instead of keeping them in memory', async () => {
    const events: unknown[] = []
    const listener = (event: { type: string, payload: unknown }) => { if (event.type === 'libraryChanged') events.push(event.payload) }
    desktopEvents.on('change', listener)
    try {
      const child = fakeChild()
      const spawnMock = spawnWith(child)
      const run = scanTrackLoudness(first)
      await until(() => spawnMock.mock.calls.length === 1)
      finishWith(child, LOUD)
      await run
      expect(row(first).loudnessScanned).toBe(1)
      expect(events).toEqual([]) // Another track is still pending: the batch stays open.
      setPlaybackActivity('phone', true)
      expect(events).toEqual([{ trackIds: [first] }])
    } finally { desktopEvents.off('change', listener) }
  })

  it('interrupts a running measurement when an import arrives, imports first and measures again later', async () => {
    getDatabase().update(tracks).set({ loudnessScanned: 1 }).where(eq(tracks.id, second)).run()
    const running = fakeChild()
    // Later measurements (the interrupted track and the new import) finish at once.
    const later = Array.from({ length: 6 }, () => fakeChild(child => finishWith(child as ReturnType<typeof fakeChild>, LOUD)))
    const spawnMock = spawnWith(running, ...later)
    try {
      startWorkers()
      await until(() => spawnMock.mock.calls.length === 1)
      const source = join(root, 'tres.mp3')
      generateAudio(source, { tags: true, frequency: 700 })
      const id = randomUUID(), stagingPath = join(dataPaths().staging, id + 'tres.mp3')
      await copyFile(source, stagingPath)
      getDatabase().insert(imports).values({ id, filename: 'tres.mp3', stagingPath, state: 'processing', createdAt: Date.now() }).run()
      wakeWorkers()
      expect(running.kill).toHaveBeenCalled()
      await until(() => getDatabase().select().from(imports).where(eq(imports.id, id)).get()?.state !== 'processing')
      await until(() => row(first).loudnessScanned === 1)
      expect(getDatabase().select().from(imports).where(eq(imports.id, id)).get()?.trackId).toBeTruthy()
    } finally { await stopWorkers() }
  })

  it('does not count the scan as busy work for updates and flushes when the loop runs dry', async () => {
    getDatabase().update(tracks).set({ loudnessScanned: 1 }).where(eq(tracks.id, second)).run()
    const events: unknown[] = []
    const listener = (event: { type: string, payload: unknown }) => { if (event.type === 'libraryChanged') events.push(event.payload) }
    desktopEvents.on('change', listener)
    const child = fakeChild()
    const spawnMock = spawnWith(child)
    try {
      startWorkers()
      await until(() => spawnMock.mock.calls.length === 1)
      expect(loudnessScanBusy()).toBe(true)
      expect(workerBusy()).toBe(false)
      finishWith(child, LOUD)
      await until(() => row(first).loudnessScanned === 1)
      await stopWorkers()
      expect(workerBusy()).toBe(false)
      expect(events).toContainEqual({ trackIds: [first] })
    } finally { await stopWorkers(); desktopEvents.off('change', listener) }
  })
})
