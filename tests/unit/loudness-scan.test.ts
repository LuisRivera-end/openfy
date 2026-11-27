import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import Database from 'better-sqlite3'
import { copyFile, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { randomUUID } from 'node:crypto'
import { eq } from 'drizzle-orm'
import { closeDatabase, dataPaths, getDatabase, librarySchema } from '../../server/database'
import { imports, tracks } from '../../server/database/schema'
import { importFile } from '../../server/utils/importer'
import { parseEbur128Summary, scanTrackLoudness } from '../../server/utils/loudness-scan'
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
    expect(librarySchema()).toBe(7)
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
    expect(librarySchema()).toBe(7)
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
