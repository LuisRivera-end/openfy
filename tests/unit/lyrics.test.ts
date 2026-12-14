import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { mkdtemp, copyFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve, sep } from 'node:path'
import { randomUUID } from 'node:crypto'
import Database from 'better-sqlite3'
import { eq } from 'drizzle-orm'
import { LyricsContentType, TimestampFormat } from 'music-metadata'
import { activeLyricsTime, activeLyricsWord, lyricsSignature, parseLrc, sameLyricsSignature } from '../../shared/utils/lyrics'
import { MAX_LYRICSFILE_LENGTH, parseLyricsfile } from '../../shared/utils/lyricsfile'
import { LYRICS_FORMAT, type LyricsLine, type LyricsSignature } from '../../shared/types/lyrics'
import contract from '../fixtures/lyrics-contract.json'
import { embeddedLyrics } from '../../server/utils/embedded-lyrics'
import { LrcClient, LyricsProviderError, matchesLyrics, parseTitleMetadata, scoreLyricsCandidate, type LrcRecord, type ProviderLyrics } from '../../server/utils/lrclib'
import { missingYouTubeLyrics, resolveLyrics } from '../../server/utils/lyrics'
import { Utils } from 'youtubei.js'
import { closeDatabase, dataPaths, getDatabase } from '../../server/database'
import { imports, lyrics, tracks, youtubeAudio, youtubeSongs } from '../../server/database/schema'
import { importFile } from '../../server/utils/importer'
import { readLibrary } from '../../server/utils/library'
import { generateAudio } from '../helpers/audio'
import type { PlaybackEntry } from '../../shared/types/music'

const signature: LyricsSignature = { title: 'Horizonte', artists: ['Openfy'], album: 'Pruebas de audio', duration: 35 }
const record: LrcRecord = { id: 7, trackName: 'Horizonte', artistName: 'Openfy', albumName: 'Pruebas de audio', duration: 35,
  instrumental: false, plainLyrics: 'Primera línea\nSegunda línea', syncedLyrics: '[00:01.00]Primera línea\n[00:10.00]Segunda línea' }
const provider: ProviderLyrics = { ...parseLrc(record.syncedLyrics!), instrumental: false, source: 'lrclib', attribution: 'Letras de LRCLIB', sourceUrl: 'https://lrclib.net/api/get/7' }
const youtubeEntry: PlaybackEntry = { source: 'youtube', song: { videoId: 'abcdefghijk', title: 'Horizonte', artists: ['Openfy'], album: 'Pruebas de audio', duration: 35, artwork: null } }
let root: string

beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-lyrics-'))
  process.env.OPENFY_DATA_DIR = join(root, 'data')
})
afterAll(async () => {
  closeDatabase(); delete process.env.OPENFY_DATA_DIR
  expect(resolve(root).startsWith(resolve(tmpdir()) + sep)).toBe(true)
  await rm(root, { recursive: true, force: true })
})

describe('lyrics timeline', () => {
  it('handles BOM, CRLF, metadata, offsets, multiple timestamps and fractions', () => {
    const parsed = parseLrc('\uFEFF[ar:Openfy]\r\n[offset:-500]\r\n[00:02.5][00:05.250]Verso\r\n[00:03]Otro\r\n[00:04.00]\r\n[00:99.00]Inválido')
    expect(parsed.lines).toEqual([{ time: 2, text: 'Verso' }, { time: 2.5, text: 'Otro' }, { time: 3.5, text: '' }, { time: 4.75, text: 'Verso' }])
    expect(parsed.plainText).not.toContain('[ar:')
    expect(parseLrc('[offset:+250]\n[00:00.00]Inicio').lines[0]?.time).toBe(.25)
    expect(parseLrc('[offset:-500]\n[00:00.00]Inicio').lines[0]?.time).toBe(0)
  })
  it('tracks silence, exact boundaries, seeks backwards and simultaneous lines', () => {
    const lines = parseLrc('[00:01]A\n[00:02]B\n[00:02]C\n[00:03]\n[00:10]D').lines
    expect(activeLyricsTime(lines, 0)).toBeNull()
    expect(activeLyricsTime(lines, 2)).toBe(2)
    expect(activeLyricsTime(lines, 6)).toBe(3)
    expect(activeLyricsTime(lines, 1.5)).toBe(1)
    expect(activeLyricsTime([], 20)).toBeNull()
  })
  it('keeps recording versions and rejects incompatible measured durations', () => {
    expect(sameLyricsSignature(signature, { ...signature, duration: 36 })).toBe(true)
    expect(sameLyricsSignature(signature, { ...signature, duration: 40 })).toBe(false)
    expect(sameLyricsSignature(signature, { ...signature, title: 'Horizonte (Live)' })).toBe(false)
    expect(sameLyricsSignature({ ...signature, duration: null }, signature)).toBe(false)
    expect(lyricsSignature(youtubeEntry, undefined, 33).duration).toBe(33)
    expect(matchesLyrics(record, { ...signature, title: 'Horizonte (Remix)' })).toBe(false)
    expect(matchesLyrics({ ...record, artistName: 'Otro' }, signature)).toBe(false)
    expect(matchesLyrics({ ...record, duration: 40 }, signature)).toBe(false)
    expect(matchesLyrics({ ...record, artistName: 'Openfy & Invitado' }, signature)).toBe(true)
  })
  it('reads embedded plain text, LRC and millisecond SYLT, without treating MPEG frames as milliseconds', () => {
    const tag = { contentType: LyricsContentType.lyrics, timeStampFormat: TimestampFormat.notSynchronized, text: 'Letra original', syncText: [] }
    expect(embeddedLyrics([tag])).toEqual({ plainText: 'Letra original', lines: [], format: LYRICS_FORMAT })
    expect(embeddedLyrics([tag, { ...tag, text: '[00:01.00]Sincronizada' }])?.lines).toEqual([{ time: 1, text: 'Sincronizada' }])
    expect(embeddedLyrics([{ ...tag, text: undefined, timeStampFormat: TimestampFormat.milliseconds, syncText: [{ timestamp: 1500, text: 'SYLT' }] }])?.lines[0]?.time).toBe(1.5)
    expect(embeddedLyrics([{ ...tag, text: undefined, timeStampFormat: TimestampFormat.mpegFrameNumber, syncText: [{ timestamp: 1500, text: 'SYLT' }] }])).toEqual({ plainText: 'SYLT', lines: [], format: LYRICS_FORMAT })
  })
})

describe('LRCLIB client', () => {
  const immediate = async () => {}
  const wordYaml = contract.lyricsfile[0]!.yaml
  const wordRecord: LrcRecord = { ...record, hasWordSync: true, lyricsfile: wordYaml }

  it('requests exact metadata, identifies Openfy and normalizes synced records', async () => {
    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      return url.pathname === '/api/search' ? Response.json([]) : Response.json(record)
    })
    const result = await new LrcClient(fetcher, Date.now, immediate).get(signature)
    const url = new URL(String(fetcher.mock.calls[0]![0]))
    expect(url.origin).toBe('https://lrclib.net')
    expect(url.searchParams.get('duration')).toBe('35')
    expect(fetcher.mock.calls[0]![1]?.headers).toMatchObject({ 'User-Agent': expect.stringContaining('Openfy') })
    expect(result?.lines).toHaveLength(2)
  })
  it('distinguishes missing, instrumental, plain and mismatched recordings', async () => {
    const getQueue = [
      () => new Response(null, { status: 404 }),
      () => Response.json({ ...record, instrumental: true, syncedLyrics: null, plainLyrics: null }),
      () => Response.json({ ...record, syncedLyrics: null }),
      () => Response.json({ ...record, duration: 99 }),
    ]
    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      return url.pathname === '/api/search' ? Response.json([]) : getQueue.shift()!()
    })
    const client = new LrcClient(fetcher, Date.now, immediate)
    expect(await client.get(signature)).toBeNull()
    expect((await client.get(signature))?.instrumental).toBe(true)
    expect((await client.get(signature))?.lines).toEqual([])
    expect(await client.get(signature)).toBeNull()
  })
  it('serializes requests and honors provider cooldowns before making more requests', async () => {
    let now = 100000, simultaneous = 0, peak = 0
    const fetcher = vi.fn<typeof fetch>().mockImplementation(async () => {
      peak = Math.max(peak, ++simultaneous)
      await Promise.resolve(); simultaneous--
      return Response.json(wordRecord)
    })
    const delays: number[] = []
    const client = new LrcClient(fetcher, () => now, async ms => { delays.push(ms); now += ms })
    await Promise.all([client.get(signature), client.get(signature)])
    expect(peak).toBe(1); expect(delays).toContain(300)
    fetcher.mockResolvedValueOnce(new Response('busy', { status: 429, headers: { 'Retry-After': '10' } }))
    await expect(client.get(signature)).rejects.toMatchObject({ retryAfter: expect.any(Number) })
    const calls = fetcher.mock.calls.length
    await expect(client.get(signature)).rejects.toBeInstanceOf(LyricsProviderError)
    expect(fetcher).toHaveBeenCalledTimes(calls)
    now += 14000
    expect(await client.get(signature)).not.toBeNull()
  })
  it('treats timeouts, invalid JSON and malformed records as retryable errors', async () => {
    const fetcher = vi.fn<typeof fetch>().mockRejectedValueOnce(new DOMException('Timeout', 'TimeoutError'))
      .mockResolvedValueOnce(new Response('not json')).mockResolvedValueOnce(Response.json({ id: 1 }))
    const client = new LrcClient(fetcher, Date.now, immediate)
    for (let index = 0; index < 3; index++) await expect(client.get(signature)).rejects.toBeInstanceOf(LyricsProviderError)
  })
  it('prefers word-synced lyricsfile YAML and safely falls back to syncedLyrics when needed', async () => {
    const getQueue = [
      () => Response.json({ ...record, hasWordSync: true, lyricsfile: wordYaml }),
      () => Response.json({ ...record, hasWordSync: false, syncedLyrics: '[00:10.00]<00:10.00>A <00:11.00>B', lyricsfile: wordYaml }),
      () => Response.json({ ...record, hasWordSync: true, lyricsfile: 'version: "2.0"\nmetadata:\n  title: x\n  artist: y\n' }),
      () => Response.json({ ...record, hasWordSync: true, syncedLyrics: null, plainLyrics: null, lyricsfile: wordYaml }),
    ]
    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      return url.pathname === '/api/search' ? Response.json([]) : getQueue.shift()!()
    })
    const client = new LrcClient(fetcher, Date.now, immediate)

    const withWords = await client.get(signature)
    expect(withWords?.format).toBe(LYRICS_FORMAT)
    expect(withWords?.lines[0]?.words).toHaveLength(4)
    expect(withWords?.lines[0]?.words?.[0]?.end).toBe(10.5)

    const skippedYaml = await client.get(signature)
    expect(skippedYaml?.lines[0]?.words).toEqual([{ time: 10, text: 'A ' }, { time: 11, text: 'B' }])

    const fallbackLrc = await client.get(signature)
    expect(fallbackLrc?.lines).toHaveLength(2)
    expect(fallbackLrc?.lines[0]?.words).toBeUndefined()

    const yamlOnly = await client.get(signature)
    expect(yamlOnly?.lines).toHaveLength(2)
    expect(yamlOnly?.plainText).toContain("I've been enough")
  })
  it('upgrades a plain /api/get result using /api/search across albums and ignores invalid durations', async () => {
    const reflectionsSig: LyricsSignature = {
      title: 'Reflections',
      artists: ['The Neighbourhood'],
      album: 'Hard to Imagine the Neighbourhood Ever Changing',
      duration: 244,
    }
    const plainExact: LrcRecord = {
      id: 1406934, trackName: 'Reflections', artistName: 'The Neighbourhood',
      albumName: 'Hard to Imagine the Neighbourhood Ever Changing', duration: 244,
      instrumental: false, hasWordSync: false, plainLyrics: 'Where have you been?', syncedLyrics: null,
    }
    const wordOtherAlbum: LrcRecord = {
      id: 1406933, trackName: 'Reflections', artistName: 'The Neighbourhood',
      albumName: 'The Neighbourhood', duration: 244,
      instrumental: false, hasWordSync: true, plainLyrics: 'Where have you been?', syncedLyrics: null, lyricsfile: wordYaml,
    }
    const wordExplicitAlbum: LrcRecord = {
      id: 25153124, trackName: 'Reflections', artistName: 'The Neighbourhood',
      albumName: 'Hard to Imagine the Neighbourhood Ever Changing 🅴', duration: 244.013,
      instrumental: false, hasWordSync: true, plainLyrics: 'Where have you been?', syncedLyrics: null, lyricsfile: wordYaml,
    }
    const wrongDuration = { id: 30092885, trackName: 'Reflections', artistName: 'The Neighbourhood', albumName: 'Hard To Imagine The Neighbourhood Ever Changing', duration: 170, instrumental: false, plainLyrics: 'x', syncedLyrics: '[00:01.00]x' }
    const nullDuration = { id: 36564868, trackName: 'Reflections', artistName: 'The Neighbourhood', albumName: null, duration: null, instrumental: false, plainLyrics: 'x', syncedLyrics: null }

    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      if (url.pathname === '/api/get') return Response.json(plainExact)
      expect(url.searchParams.has('album_name')).toBe(false)
      expect(url.searchParams.get('track_name')).toBe('Reflections')
      expect(url.searchParams.get('artist_name')).toBe('The Neighbourhood')
      return Response.json([wrongDuration, nullDuration, plainExact, wordOtherAlbum, wordExplicitAlbum])
    })

    const result = await new LrcClient(fetcher, Date.now, immediate).get(reflectionsSig)
    expect(fetcher).toHaveBeenCalledTimes(2)
    expect(result?.sourceUrl).toBe('https://lrclib.net/api/get/25153124')
    expect(result?.lines[0]?.words).toHaveLength(4)
  })
  it('finds artist-prefixed official audio word-synced entries via keyword q search and cleans search titles', async () => {
    const decoratedSig: LyricsSignature = {
      title: 'The Neighbourhood - Reflections (Official Audio)',
      artists: ['The Neighbourhood'],
      album: 'Hard to Imagine the Neighbourhood Ever Changing',
      duration: 244,
    }
    const plainRecord: LrcRecord = {
      id: 1406934, trackName: 'Reflections', artistName: 'The Neighbourhood',
      albumName: 'Hard to Imagine the Neighbourhood Ever Changing', duration: 244,
      instrumental: false, hasWordSync: false, plainLyrics: 'Where have you been?', syncedLyrics: null,
    }
    const wordOfficialAudio: LrcRecord = {
      id: 7076517, trackName: 'The Neighbourhood - Reflections (Official Audio)', artistName: 'The Neighbourhood',
      albumName: 'The Neighbourhood', duration: 244,
      instrumental: false, hasWordSync: true, plainLyrics: 'Where have you been?', syncedLyrics: null, lyricsfile: wordYaml,
    }

    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      if (url.pathname === '/api/get') return new Response(null, { status: 404 })
      if (url.searchParams.has('q')) return Response.json([plainRecord, wordOfficialAudio])
      expect(url.searchParams.get('track_name')).toBe('Reflections')
      return Response.json([plainRecord])
    })

    const result = await new LrcClient(fetcher, Date.now, immediate).get(decoratedSig)
    expect(fetcher).toHaveBeenCalledTimes(3)
    expect(result?.sourceUrl).toBe('https://lrclib.net/api/get/7076517')
    expect(result?.lines[0]?.words).toHaveLength(4)
  })
  it('tries alternate artists when primary search yields no matches, and keeps synced match on upgrade 429', async () => {
    const multiSig: LyricsSignature = {
      title: 'Horizonte',
      artists: ['DJ Uno', 'Openfy'],
      album: null,
      duration: 35,
    }
    const fetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      if (url.pathname === '/api/get') return new Response(null, { status: 404 })
      if (url.searchParams.get('artist_name') === 'Openfy') return Response.json([wordRecord])
      return Response.json([])
    })
    const client = new LrcClient(fetcher, Date.now, immediate)
    const found = await client.get(multiSig)
    expect(found?.sourceUrl).toBe('https://lrclib.net/api/get/7')

    const partialFetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      if (url.pathname === '/api/get') return Response.json(record)
      return new Response('busy', { status: 429, headers: { 'Retry-After': '10' } })
    })
    const keptSynced = await new LrcClient(partialFetcher, Date.now, immediate).get(signature)
    expect(keptSynced?.lines).toHaveLength(2)

    const plainOnlyFetcher = vi.fn<typeof fetch>().mockImplementation(async input => {
      const url = new URL(String(input))
      if (url.pathname === '/api/get') return Response.json({ ...record, syncedLyrics: null })
      return new Response('busy', { status: 429, headers: { 'Retry-After': '10' } })
    })
    await expect(new LrcClient(plainOnlyFetcher, Date.now, immediate).get(signature)).rejects.toBeInstanceOf(LyricsProviderError)
  })
  it('verifies shared title parsing, candidate matching, and ranking contract fixtures', () => {
    for (const item of contract.matching.titleParsing) {
      expect(parseTitleMetadata(item.title, item.artists), item.title).toEqual(item.expected)
    }
    for (const item of contract.matching.candidateMatching) {
      const candidate: LrcRecord = {
        id: item.record.id,
        trackName: item.record.trackName,
        artistName: item.record.artistName,
        albumName: item.record.albumName,
        duration: item.record.duration,
        instrumental: false,
        plainLyrics: null,
        syncedLyrics: null,
      }
      expect(matchesLyrics(candidate, item.signature), item.name).toBe(item.expected)
    }
    for (const item of contract.matching.candidateRanking) {
      let bestId = -1, bestScore = -1
      for (const rec of item.records) {
        const candidate: LrcRecord = {
          id: rec.id,
          trackName: rec.trackName,
          artistName: rec.artistName,
          albumName: rec.albumName,
          duration: rec.duration,
          instrumental: rec.tier === 1,
          plainLyrics: null,
          syncedLyrics: null,
        }
        if (!matchesLyrics(candidate, item.signature)) continue
        const score = scoreLyricsCandidate(candidate, item.signature, rec.tier as 1 | 2 | 3 | 4)
        if (score > bestScore) {
          bestScore = score
          bestId = rec.id
        }
      }
      expect(bestId, item.name).toBe(item.expectedId)
    }
  })
})

async function importLyrics(text?: string) {
  const id = randomUUID(), path = join(root, `${id}.m4a`), stagingPath = join(dataPaths().staging, `${id}.m4a`)
  generateAudio(path, { format: 'aac', tags: true, lyrics: text, duration: 35, frequency: 220 + Math.random() * 100 })
  await copyFile(path, stagingPath)
  getDatabase().insert(imports).values({ id, filename: `${id}.m4a`, stagingPath, state: 'processing', createdAt: Date.now() }).run()
  await importFile(id)
  const job = getDatabase().select().from(imports).where(eq(imports.id, id)).get()!
  expect(job.state).toBe('complete')
  return { source: 'local' as const, trackId: job.trackId! }
}

describe('persistent lyrics resolution', () => {
  it('does not let a delayed earlier signature replace a corrected-duration result', async () => {
    let finish!: (value: ProviderLyrics) => void
    const entry = { ...youtubeEntry, song: { ...youtubeEntry.song!, videoId: 'oldnewlyric' + '0' } } as PlaybackEntry
    const older = resolveLyrics({ entry, duration: 30, refresh: true }, { lrc: () => new Promise(resolve => { finish = resolve }) })
    await resolveLyrics({ entry, duration: 60, refresh: true }, { lrc: async () => provider })
    finish(provider)
    await older
    expect(getDatabase().select().from(lyrics).where(eq(lyrics.key, 'youtube:oldnewlyric0')).get()?.result.signature.duration).toBe(60)
  })
  it('extracts embedded lyrics on import and prioritizes embedded synchronization', async () => {
    const entry = await importLyrics('[00:01.00]Verso incluido\n[00:10.00]Otro verso')
    const lrc = vi.fn().mockResolvedValue(provider)
    const result = await resolveLyrics({ entry }, { lrc })
    expect(result.source).toBe('embedded'); expect(result.status).toBe('synced'); expect(lrc).not.toHaveBeenCalled()
    expect(readLibrary().tracks.find(track => track.id === entry.trackId)).not.toHaveProperty('embeddedLyrics')
  })
  it('reads previously imported files lazily without reimporting', async () => {
    const entry = await importLyrics('Letra anterior')
    getDatabase().update(tracks).set({ embeddedLyrics: null, lyricsScanned: false }).where(eq(tracks.id, entry.trackId)).run()
    const result = await resolveLyrics({ entry }, { lrc: async () => null })
    expect(result.plainText).toBe('Letra anterior')
    expect(getDatabase().select().from(tracks).where(eq(tracks.id, entry.trackId)).get()?.lyricsScanned).toBe(true)
  })
  it('prefers synced LRCLIB over embedded plain and embedded plain over provider plain', async () => {
    const entry = await importLyrics('Texto incluido')
    expect((await resolveLyrics({ entry }, { lrc: async () => provider })).source).toBe('lrclib')
    const result = await resolveLyrics({ entry, refresh: true }, { lrc: async () => ({ ...provider, lines: [] }) })
    expect(result.source).toBe('embedded'); expect(result.plainText).toBe('Texto incluido')
  })
  it('caches positive results for 30 days and invalidates a changed duration', async () => {
    const lrc = vi.fn().mockResolvedValue(provider), now = Date.now()
    const first = await resolveLyrics({ entry: youtubeEntry, refresh: true }, { lrc, now: () => now })
    expect(first.expiresAt - now).toBe(30 * 86400000)
    await resolveLyrics({ entry: youtubeEntry }, { lrc, now: () => now + 1000 })
    expect(lrc).toHaveBeenCalledTimes(1)
    await resolveLyrics({ entry: youtubeEntry, duration: 42 }, { lrc })
    expect(lrc).toHaveBeenCalledTimes(2)
    await resolveLyrics({ entry: youtubeEntry, duration: 42 }, { lrc, now: () => now + 31 * 86400000 })
    expect(lrc).toHaveBeenCalledTimes(3)
  })
  it('uses YouTube text as fallback, keeps attribution and identifies instrumental records', async () => {
    const youtube = vi.fn().mockResolvedValue({ ...provider, lines: [], source: 'youtube', attribution: 'Créditos del proveedor' })
    const text = await resolveLyrics({ entry: youtubeEntry, refresh: true }, { lrc: async () => null, youtube })
    expect(text.status).toBe('plain'); expect(text.source).toBe('youtube'); expect(text.attribution).toBe('Créditos del proveedor')
    youtube.mockClear()
    const instrumental = await resolveLyrics({ entry: youtubeEntry, refresh: true }, {
      lrc: async () => ({ ...provider, plainText: '', lines: [], instrumental: true }), youtube,
    })
    expect(instrumental.status).toBe('instrumental'); expect(youtube).not.toHaveBeenCalled()
  })
  it('caches genuine absence for 24 hours and never caches transient failures as absence', async () => {
    const entry = await importLyrics(), now = Date.now()
    const missing = await resolveLyrics({ entry }, { lrc: async () => null, now: () => now })
    expect(missing.status).toBe('not_found'); expect(missing.expiresAt - now).toBe(86400000)
    const lrc = vi.fn().mockRejectedValue(new LyricsProviderError())
    await expect(resolveLyrics({ entry, refresh: true }, { lrc })).rejects.toBeInstanceOf(LyricsProviderError)
    expect(getDatabase().select().from(lyrics).where(eq(lyrics.key, entry.trackId)).get()?.result.fetchedAt).toBe(now)
  })
  it('serves useful fallback during outages without hiding the outage in a fresh cache', async () => {
    const entry = await importLyrics('Texto propio'), now = Date.now()
    const result = await resolveLyrics({ entry }, { lrc: async () => { throw new LyricsProviderError() }, now: () => now })
    expect(result.status).toBe('plain'); expect(result.expiresAt).toBe(now)
    expect(getDatabase().select().from(lyrics).where(eq(lyrics.key, entry.trackId)).get()).toBeUndefined()
  })
  it('cleans up latestSignatures after resolution finishes or fails', async () => {
    const entry = await importLyrics('Texto propio')
    const { latestSignatures } = await import('../../server/utils/lyrics')
    expect(latestSignatures.size).toBe(0)
    await resolveLyrics({ entry }, { lrc: async () => null })
    expect(latestSignatures.size).toBe(0)

    const empty = await importLyrics('')
    await expect(resolveLyrics({ entry: empty, refresh: true }, { lrc: async () => { throw new LyricsProviderError() } })).rejects.toBeInstanceOf(LyricsProviderError)
    expect(latestSignatures.size).toBe(0)
  })
  it('migrates a v1 database in place and can reopen it repeatedly', () => {
    const before = readLibrary().tracks.map(track => track.id)
    const filename = join(dataPaths().root, 'openfy.sqlite')
    closeDatabase()
    const previous = new Database(filename)
    previous.exec('DROP TABLE lyrics; ALTER TABLE tracks DROP COLUMN embedded_lyrics; ALTER TABLE tracks DROP COLUMN lyrics_scanned; PRAGMA user_version = 1;')
    previous.close()
    expect(readLibrary().tracks.map(track => track.id)).toEqual(before)
    expect(getDatabase().select().from(lyrics).all()).toEqual([])
    closeDatabase()
    expect(readLibrary().tracks.map(track => track.id)).toEqual(before)
    closeDatabase()
    const migrated = new Database(filename)
    try { expect(migrated.pragma('user_version', { simple: true })).toBe(10) } finally { migrated.close() }
  })
})

describe('shared per-word lyrics contract', () => {
  it('parses enhanced LRC word stamps without showing them', () => {
    for (const example of contract.parse) expect(parseLrc(example.lrc).lines, example.name).toEqual(example.lines)
  })
  it('parses Lyricsfile 1.0 YAML safely and rejects unsafe or unknown documents', () => {
    for (const example of contract.lyricsfile) {
      const parsed = parseLyricsfile(example.yaml)
      expect(parsed ? parsed.lines : null, example.name).toEqual(example.lines)
      for (const line of parsed?.lines || []) {
        if (line.words) expect(line.words.map(word => word.text).join('')).toBe(line.text)
      }
    }
    expect(parseLyricsfile("version: '1.0'\nmetadata:\n  title: Dup\n  title: Dup2\n  artist: A\nlines:\n- text: Hi\n  start_ms: 0\n")).toBeNull()
    expect(parseLyricsfile("version: '1.0'\nmetadata: &m\n  title: A\n  artist: B\nplain: *m\n")).toBeNull()
    expect(parseLyricsfile("version: '1.0'\nmetadata:\n  title: !tag A\n  artist: B\nplain: hi\n")).toBeNull()
    expect(parseLyricsfile("version: '1.0'\nmetadata:\n  title: A\n  artist: B\n---\nother: 1\n")).toBeNull()
    expect(parseLyricsfile('a'.repeat(MAX_LYRICSFILE_LENGTH + 1))).toBeNull()
    expect(parseLyricsfile("version: '1.0'\nmetadata:\n  title: Inst\n  artist: A\n  instrumental: true\n")).toMatchObject({ instrumental: true, lines: [], plainText: '' })
    expect(parseLyricsfile("\uFEFFversion: '1.0'\nmetadata:\n  title: Plain\n  artist: A\nplain: |\n  Línea 1\n  Línea 2\n")).toMatchObject({ instrumental: false, lines: [], plainText: 'Línea 1\nLínea 2' })
  })
  it('finds the word being sung and its progress', () => {
    for (const example of contract.active) {
      const line = contract.lines[example.line as keyof typeof contract.lines] as LyricsLine
      const value = activeLyricsWord(line, example.next, example.position)
      if (example.expected === null) expect(value).toBeNull()
      else { expect(value?.index).toBe(example.expected.index); expect(value?.progress).toBeCloseTo(example.expected.progress, 6) }
    }
  })
  it('groups word-level SYLT fragments into timed lines', () => {
    const syncText = [{ timestamp: 1000, text: 'Hola ' }, { timestamp: 1500, text: 'mundo\n' }, { timestamp: 3000, text: 'Otra ' }, { timestamp: 3500, text: 'vez' }]
    const content = embeddedLyrics([{ descriptor: '', language: 'spa', contentType: 1, timeStampFormat: TimestampFormat.milliseconds, syncText } as never])
    expect(content?.lines).toEqual([
      { time: 1, text: 'Hola mundo', words: [{ time: 1, text: 'Hola ' }, { time: 1.5, text: 'mundo' }] },
      { time: 3, text: 'Otra vez', words: [{ time: 3, text: 'Otra ' }, { time: 3.5, text: 'vez' }] }])
    expect(content?.plainText).toBe('Hola mundo\nOtra vez')
  })
})

describe('enhanced LRC read through music-metadata', () => {
  it('keeps word stamps that arrive inside millisecond entries', () => {
    const syncText = [{ timestamp: 500, text: '<00:00.50>El <00:00.90>corazón<00:01.60>' }, { timestamp: 2000, text: 'Sin palabras' }]
    const content = embeddedLyrics([{ contentType: LyricsContentType.lyrics, timeStampFormat: TimestampFormat.milliseconds, text: 'x', syncText }])
    expect(content?.lines).toEqual([
      { time: .5, text: 'El corazón', words: [{ time: .5, text: 'El ' }, { time: .9, text: 'corazón' }], end: 1.6 },
      { time: 2, text: 'Sin palabras' }])
  })
})

describe('YouTube Music lyrics absence', () => {
  const id = 'KQMp0JYwTrw'
  it('treats the localized "no lyrics" message as an absence, not a provider failure', () => {
    // Thrown by Music.getLyrics when the lyrics page is a Message renderer (lang: es).
    expect(missingYouTubeLyrics(new Utils.InnertubeError('La letra no está disponible', id), id)).toBe(true)
    expect(missingYouTubeLyrics(new Utils.InnertubeError('Lyrics not available', id), id)).toBe(true)
    expect(missingYouTubeLyrics(new Utils.InnertubeError('Could not find target tab.'), id)).toBe(true)
    // Wording alone is enough when the SDK changes how it attaches the video id.
    expect(missingYouTubeLyrics(new Error('La letra no está disponible'), id)).toBe(true)
    expect(missingYouTubeLyrics(new Error('Las letras no están disponibles'), id)).toBe(true)
  })
  it('keeps network and parser failures retryable', () => {
    expect(missingYouTubeLyrics(new Utils.InnertubeError('Unexpected response', { contents: null }), id)).toBe(false)
    expect(missingYouTubeLyrics(new TypeError('fetch failed'), id)).toBe(false)
    expect(missingYouTubeLyrics('offline', id)).toBe(false)
  })
  it('records not_found for a downloaded song whose providers have no lyrics', async () => {
    const result = await resolveLyrics({ entry: youtubeEntry, refresh: true }, { lrc: async () => null, youtube: async () => null })
    expect(result.status).toBe('not_found')
    expect(result.expiresAt).toBeGreaterThan(Date.now())
  })
})

describe('downloaded lyrics automatic format upgrade', () => {
  it('auto-upgrades format 2 downloaded lyrics online, preserves on failure/404, and skips network for format 3', async () => {
    const db = getDatabase()
    const dlSong = { videoId: 'AutoUpgr001', title: 'Auto Upgrade', artists: ['Openfy'], album: 'Pruebas', artwork: null, duration: 35 }
    const dlEntry: PlaybackEntry = { source: 'youtube', song: dlSong }
    const sig = lyricsSignature(dlEntry, undefined, 35)
    const now = Date.now()
    db.insert(youtubeSongs).values({ videoId: dlSong.videoId, song: dlSong, addedAt: now }).run()
    db.insert(youtubeAudio).values({ videoId: dlSong.videoId, assetId: 'asset-upgr-1', duration: 35, palette: [], downloadedAt: now }).run()

    const legacyResult = {
      key: `youtube:${dlSong.videoId}`, signature: sig, status: 'synced' as const, source: 'lrclib' as const,
      attribution: 'Letras de LRCLIB', sourceUrl: 'https://lrclib.net/api/get/7',
      fetchedAt: now - 1000, expiresAt: now + 86400000, format: 2,
      plainText: 'Viejo verso', lines: [{ time: 1, text: 'Viejo verso' }],
    }
    db.insert(lyrics).values({ key: legacyResult.key, result: legacyResult }).run()

    // localOnly stays strictly offline
    const lrcFail = vi.fn(async () => { throw new LyricsProviderError() })
    const youtubePlain = vi.fn(async () => ({ ...provider, lines: [], plainText: 'Solo texto', source: 'youtube' as const }))
    expect(await resolveLyrics({ entry: dlEntry, localOnly: true }, { lrc: lrcFail, youtube: youtubePlain })).toEqual(legacyResult)
    expect(lrcFail).not.toHaveBeenCalled()

    // Outage keeps legacy format 2 without downgrading synced to YouTube plain text
    expect(await resolveLyrics({ entry: dlEntry }, { lrc: lrcFail, youtube: youtubePlain })).toEqual(legacyResult)
    expect(lrcFail).toHaveBeenCalledTimes(1)
    expect(db.select().from(lyrics).where(eq(lyrics.key, legacyResult.key)).get()?.result.format).toBe(2)

    // 404 online preserves useful downloaded lyrics and bumps format to LYRICS_FORMAT to avoid repeat queries
    const lrc404 = vi.fn(async () => null)
    const preserved = await resolveLyrics({ entry: dlEntry }, { lrc: lrc404, youtube: async () => null })
    expect(preserved.lines).toEqual(legacyResult.lines)
    expect(preserved.format).toBe(LYRICS_FORMAT)
    expect(await resolveLyrics({ entry: dlEntry }, { lrc: lrc404 })).toEqual(preserved)
    expect(lrc404).toHaveBeenCalledTimes(1)

    // Reset to format 2 and simulate online word-synced response: upgrades once and caches format 3
    db.update(lyrics).set({ result: legacyResult }).where(eq(lyrics.key, legacyResult.key)).run()
    const wordProvider = vi.fn(async () => ({
      ...provider,
      lines: [{ time: 1, text: 'Nuevo verso', words: [{ time: 1, text: 'Nuevo ', end: 1.4 }, { time: 1.5, text: 'verso', end: 2 }] }],
      plainText: 'Nuevo verso',
      format: LYRICS_FORMAT,
    }))
    const upgraded = await resolveLyrics({ entry: dlEntry }, { lrc: wordProvider })
    expect(upgraded.format).toBe(LYRICS_FORMAT)
    expect(upgraded.lines[0]?.words).toHaveLength(2)
    expect(await resolveLyrics({ entry: dlEntry }, { lrc: wordProvider })).toEqual(upgraded)
    expect(wordProvider).toHaveBeenCalledTimes(1)
  })
})
