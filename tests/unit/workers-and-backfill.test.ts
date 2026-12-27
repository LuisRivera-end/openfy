import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { closeDatabase } from '../../server/database'
import { LYRICS_FORMAT } from '../../shared/types/lyrics'
import { conversionPaused, setPlaybackActivity } from '../../server/utils/workers'
import { backfillFailureDelay, DownloadedLyricsBackfill } from '../../server/utils/downloaded-lyrics'

let root: string
beforeAll(async () => {
  root = await mkdtemp(join(tmpdir(), 'openfy-workers-'))
  process.env.OPENFY_DATA_DIR = root
})
afterAll(async () => {
  closeDatabase()
  delete process.env.OPENFY_DATA_DIR
  await rm(root, { recursive: true, force: true })
})

describe('workers playback client timeout', () => {
  it('expires stale playing clients after 90s and resumes conversions', () => {
    let now = 100_000
    setPlaybackActivity('test-phone', true, now)
    expect(conversionPaused(now)).toBe(true)
    expect(conversionPaused(now + 90_000)).toBe(true)

    // After 90s (91s), client expires and conversion is no longer paused
    expect(conversionPaused(now + 91_000)).toBe(false)
  })
})

describe('downloaded lyrics backfill retries pruning', () => {
  it('checks bounded batches once and revisits only expired or changed downloads', async () => {
    const { getDatabase } = await import('../../server/database')
    const { lyrics, youtubeAudio, youtubeSongs } = await import('../../server/database/schema')
    const { lyricsSignature } = await import('../../shared/utils/lyrics')
    const db = getDatabase()
    let now = 10_000
    const resolver = vi.fn(async () => { throw new Error('offline') })
    const worker = new DownloadedLyricsBackfill(resolver, () => now)
    const due = () => db.$client.prepare('SELECT video_id FROM temp.lyrics_pending WHERE due <= ? ORDER BY video_id').pluck().all(now)
    try {
      for (let i = 0; i < 35; i++) {
        const videoId = 'item' + String(i).padStart(7, '0')
        const song = { videoId, title: 'Song', artists: ['Singer'], album: null, artwork: null, duration: 120 }
        db.insert(youtubeSongs).values({ videoId, song, addedAt: now }).run()
        db.insert(youtubeAudio).values({ videoId, assetId: videoId, duration: 120, palette: [], downloadedAt: now }).run()
        const key = 'youtube:' + videoId
        db.insert(lyrics).values({ key, result: {
          key, signature: lyricsSignature({ source: 'youtube', song }), status: i ? 'plain' : 'not_found',
          source: null, lines: [], plainText: i ? 'x'.repeat(20_000) : '', attribution: null, sourceUrl: null,
          fetchedAt: now, expiresAt: now + 120_000, format: LYRICS_FORMAT,
        } }).run()
      }
      expect(await worker.step()).toBe(50)
      expect(due()).toHaveLength(3)
      expect(await worker.step()).toBe(60_000)
      expect(due()).toEqual([])
      now += 60_000
      await worker.step()
      expect(resolver).not.toHaveBeenCalled()
      expect(due()).toEqual([])
      db.$client.exec("BEGIN; DELETE FROM lyrics WHERE key='youtube:item0000002'; ROLLBACK")
      db.$client.exec('UPDATE youtube_songs SET favorite = 1')
      expect(due()).toEqual([])
      now += 60_000
      expect(due()).toEqual(['item0000000'])
      await worker.step()
      expect(resolver).toHaveBeenCalledTimes(1)
      db.$client.exec(`
        UPDATE youtube_audio SET duration = 200 WHERE video_id='item0000001';
        DELETE FROM lyrics WHERE key = 'youtube:item0000002';
        UPDATE youtube_songs SET song = json_set(song, '$.title', 'Edited') WHERE video_id='item0000003';
        UPDATE lyrics SET result = json_set(result, '$.format', 1) WHERE key='youtube:item0000004';
      `)
      expect(due()).toEqual(['item0000000', 'item0000001', 'item0000002', 'item0000003', 'item0000004'])
      for (let i = 0; i < 5; i++) await worker.step()
      expect(resolver).toHaveBeenCalledTimes(5)
      expect(db.$client.prepare("SELECT name FROM main.sqlite_master WHERE name LIKE '%lyrics_pending%'").all()).toEqual([])
    } finally {
      await worker.stop()
      closeDatabase()
      const clean = getDatabase()
      clean.delete(lyrics).run(); clean.delete(youtubeAudio).run(); clean.delete(youtubeSongs).run()
    }
  })

  it('prunes entries from retries map when their time has passed', async () => {
    let now = 500_000
    const resolver = vi.fn(async () => ({ key: 'k', signature: {} as never, status: 'synced' as const, source: null, lines: [], plainText: '', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now, format: LYRICS_FORMAT }))
    const backfill = new DownloadedLyricsBackfill(resolver, () => now)
    const retries = (backfill as unknown as { retries: Map<string, number> }).retries

    retries.set('expired1', now - 1000)
    retries.set('expired2', now)
    retries.set('future', now + 60_000)

    expect(retries.size).toBe(3)
    await backfill.step()
    expect(retries.has('expired1')).toBe(false)
    expect(retries.has('expired2')).toBe(false)
    expect(retries.has('future')).toBe(true)
  })

  it('selects candidates lazily and stops at the first match', async () => {
    const { getDatabase } = await import('../../server/database')
    const { lyrics, youtubeAudio, youtubeSongs } = await import('../../server/database/schema')
    const db = getDatabase()
    let now = 1_000_000

    const song1 = { videoId: 'v1', title: 'T1', artists: ['A1'], album: null, artwork: null, duration: 100 }
    const song2 = { videoId: 'v2', title: 'T2', artists: ['A2'], album: null, artwork: null, duration: 200 }
    const song3 = { videoId: 'v3', title: 'T3', artists: ['A3'], album: null, artwork: null, duration: 300 }

    db.insert(youtubeSongs).values({ videoId: 'v1', song: song1, addedAt: now }).run()
    db.insert(youtubeSongs).values({ videoId: 'v2', song: song2, addedAt: now }).run()
    db.insert(youtubeSongs).values({ videoId: 'v3', song: song3, addedAt: now }).run()

    db.insert(youtubeAudio).values({ videoId: 'v1', assetId: 'a1', duration: 100, palette: [], downloadedAt: now }).run()
    db.insert(youtubeAudio).values({ videoId: 'v2', assetId: 'a2', duration: 200, palette: [], downloadedAt: now }).run()
    db.insert(youtubeAudio).values({ videoId: 'v3', assetId: 'a3', duration: 300, palette: [], downloadedAt: now }).run()

    // v1 has valid up-to-date lyrics
    const { lyricsSignature } = await import('../../shared/utils/lyrics')
    const sig1 = lyricsSignature({ source: 'youtube', song: song1 }, undefined, 100)
    db.insert(lyrics).values({
      key: 'youtube:v1',
      result: { key: 'youtube:v1', signature: sig1, status: 'synced', source: 'lrclib', lines: [], plainText: '', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now + 100000, format: LYRICS_FORMAT }
    }).run()

    const resolved: string[] = []
    const resolver = vi.fn(async (req: { entry: { source: 'youtube'; song: typeof song1 }; duration: number }) => {
      resolved.push(req.entry.song.videoId)
      const sig = lyricsSignature(req.entry, undefined, req.duration)
      return { key: 'youtube:' + req.entry.song.videoId, signature: sig, status: 'synced' as const, source: null, lines: [], plainText: '', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now + 100000, format: LYRICS_FORMAT }
    })

    const backfill = new DownloadedLyricsBackfill(resolver, () => now)

    // First step should pick v2 (missing lyrics), not v1
    expect(await backfill.step()).toBe(1000)
    expect(resolved).toEqual(['v2'])

    // Save v2 lyrics to simulate completion
    const sig2 = lyricsSignature({ source: 'youtube', song: song2 }, undefined, 200)
    db.insert(lyrics).values({
      key: 'youtube:v2',
      result: { key: 'youtube:v2', signature: sig2, status: 'synced', source: 'lrclib', lines: [], plainText: '', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now + 100000, format: LYRICS_FORMAT }
    }).run()

    // Second step should pick v3
    expect(await backfill.step()).toBe(1000)
    expect(resolved).toEqual(['v2', 'v3'])
  })
})

describe('downloaded lyrics backfill failure backoff', () => {
  it('doubles the per-song wait after each failure, up to one day', () => {
    expect([1, 2, 3, 4, 5].map(backfillFailureDelay)).toEqual([300_000, 600_000, 1_200_000, 2_400_000, 4_800_000])
    expect(backfillFailureDelay(20)).toBe(86_400_000)
  })

  it('does not retry a persistently failing song every few minutes, and resets after success', async () => {
    const { getDatabase } = await import('../../server/database')
    const { lyrics, youtubeAudio, youtubeSongs } = await import('../../server/database/schema')
    const db = getDatabase()
    db.delete(lyrics).run(); db.delete(youtubeAudio).run(); db.delete(youtubeSongs).run()
    let now = 10_000_000
    const song = { videoId: 'fail0000001', title: 'Sin letra', artists: ['Openfy'], album: null, artwork: null, duration: 120 }
    db.insert(youtubeSongs).values({ videoId: song.videoId, song, addedAt: now }).run()
    db.insert(youtubeAudio).values({ videoId: song.videoId, assetId: 'af1', duration: 120, palette: [], downloadedAt: now }).run()
    let fail = true
    const resolver = vi.fn(async () => {
      if (fail) throw new Error('No se pudieron consultar las letras. Vuelve a intentarlo.')
      return { key: 'youtube:' + song.videoId, signature: {} as never, status: 'not_found' as const, source: null, lines: [], plainText: '', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now, format: LYRICS_FORMAT }
    })
    const backfill = new DownloadedLyricsBackfill(resolver, () => now)
    // Simulate the scheduler for six hours, one step per returned delay.
    const end = now + 6 * 3_600_000
    while (now < end) now += await backfill.step()
    // Attempts at 0, 5, 15, 35, 75, 155 and 315 min: seven instead of one every 5 minutes (72).
    expect(resolver).toHaveBeenCalledTimes(7)
    const retries = (backfill as unknown as { retries: Map<string, number> }).retries
    fail = false
    now = retries.get(song.videoId)!
    await backfill.step()
    expect(resolver).toHaveBeenCalledTimes(8)
    expect((backfill as unknown as { failures: Map<string, number> }).failures.has(song.videoId)).toBe(false)
  })

  it('upgrades format 2 downloads, backs off stale offline fallbacks and prunes deleted failures', async () => {
    const { eq } = await import('drizzle-orm')
    const { getDatabase } = await import('../../server/database')
    const { lyrics, youtubeAudio, youtubeSongs } = await import('../../server/database/schema')
    const { lyricsSignature } = await import('../../shared/utils/lyrics')
    const db = getDatabase()
    db.delete(lyrics).run(); db.delete(youtubeAudio).run(); db.delete(youtubeSongs).run()
    let now = 20_000_000
    const song = { videoId: 'legacy00001', title: 'Legacy', artists: ['Openfy'], album: null, artwork: null, duration: 120 }
    const sig = lyricsSignature({ source: 'youtube', song }, undefined, 120)
    db.insert(youtubeSongs).values({ videoId: song.videoId, song, addedAt: now }).run()
    db.insert(youtubeAudio).values({ videoId: song.videoId, assetId: 'al1', duration: 120, palette: [], downloadedAt: now }).run()
    db.insert(lyrics).values({
      key: 'youtube:' + song.videoId,
      result: { key: 'youtube:' + song.videoId, signature: sig, status: 'synced', source: 'lrclib', lines: [{ time: 1, text: 'Vieja' }], plainText: 'Vieja', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now + 100000, format: 2 },
    }).run()

    let upgrade = false
    const resolver = vi.fn(async () => {
      const nextResult = { key: 'youtube:' + song.videoId, signature: sig, status: 'synced' as const, source: 'lrclib' as const, lines: [{ time: 1, text: 'Nueva' }], plainText: 'Nueva', attribution: null, sourceUrl: null, fetchedAt: now, expiresAt: now + 100000, format: upgrade ? LYRICS_FORMAT : 2 }
      if (upgrade) db.update(lyrics).set({ result: nextResult }).where(eq(lyrics.key, nextResult.key)).run()
      return nextResult
    })
    const backfill = new DownloadedLyricsBackfill(resolver, () => now)
    // Stale format 2 fallback during outage triggers backoff + 60s pause instead of 1s spinning.
    expect(await backfill.step()).toBe(60_000)
    const failures = (backfill as unknown as { failures: Map<string, number> }).failures
    expect(failures.get(song.videoId)).toBe(1)

    // Deleting the download prunes its stale failure entry on the next scan.
    db.delete(youtubeAudio).where(eq(youtubeAudio.videoId, song.videoId)).run()
    expect(await backfill.step()).toBe(60_000)
    expect(failures.has(song.videoId)).toBe(false)

    // Re-adding and upgrading to LYRICS_FORMAT completes once and stops re-querying.
    db.insert(youtubeAudio).values({ videoId: song.videoId, assetId: 'al1', duration: 120, palette: [], downloadedAt: now }).run()
    upgrade = true
    now += 400_000
    expect(await backfill.step()).toBe(1000)
    expect(await backfill.step()).toBe(60_000)
    expect(resolver).toHaveBeenCalledTimes(2)
  })
})
