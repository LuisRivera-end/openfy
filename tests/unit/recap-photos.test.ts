import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { RecapSummary } from '../../shared/types/recap'

vi.mock('../../server/utils/youtube-catalog', () => ({
  getYouTubeArtist: vi.fn(),
  searchYouTubeArtists: vi.fn(),
}))
// The photo path never touches the library or telemetry; mock them so importing recap.ts has no side effects.
vi.mock('../../server/utils/library', () => ({ readLibrary: vi.fn() }))
vi.mock('../../server/utils/telemetry', () => ({ listeningGeneration: vi.fn(() => 0), listeningItems: vi.fn(), readListeningSessions: vi.fn(() => []) }))

type Catalog = typeof import('../../server/utils/youtube-catalog')
type RecapModule = typeof import('../../server/utils/recap')

const artistId = (letter: string) => `UC${letter.repeat(22)}`
const yearly = (artists: Array<{ name: string; id: string | null }>, kind: RecapSummary['kind'] = 'year'): RecapSummary => ({
  version: 1,
  periodId: (kind === 'year' ? '2026' : '2026-11') as RecapSummary['periodId'],
  kind,
  from: '2026-01-01',
  to: '2026-12-31',
  timezone: 'Europe/Madrid',
  partial: false,
  dataFrom: null,
  generatedAt: 0,
  totals: {} as RecapSummary['totals'],
  top: {
    tracks: [],
    albums: [],
    genres: [],
    artists: artists.map(artist => ({ name: artist.name, subtitle: '', id: artist.id, artwork: null, listenedMs: 1000, plays: 1, trackKey: null })),
  },
  habits: {} as RecapSummary['habits'],
  discoveries: { newTracks: 0, newArtists: 0, topNew: [] },
} as unknown as RecapSummary)

const never = () => new Promise<never>(() => {})

let catalog: Catalog
let recap: RecapModule

beforeEach(async () => {
  // Fresh module instances reset the process-wide photo caches between tests.
  vi.resetModules()
  catalog = await import('../../server/utils/youtube-catalog')
  recap = await import('../../server/utils/recap')
  vi.mocked(catalog.getYouTubeArtist).mockReset()
  vi.mocked(catalog.searchYouTubeArtists).mockReset()
})

afterEach(() => {
  vi.useRealTimers()
  delete process.env.OPENFY_ARTIST_PHOTOS
})

describe('withArtistPhotos', () => {
  it('returns null artwork after the 2500 ms timeout and does not wait longer', async () => {
    vi.useFakeTimers()
    vi.mocked(catalog.getYouTubeArtist).mockImplementation(() => never() as ReturnType<Catalog['getYouTubeArtist']>)
    const pending = recap.withArtistPhotos(yearly([{ name: 'Lento', id: artistId('a') }]))
    let settled = false
    void pending.then(() => { settled = true })

    await vi.advanceTimersByTimeAsync(2400)
    expect(settled).toBe(false)
    await vi.advanceTimersByTimeAsync(200)
    const result = await pending
    expect(settled).toBe(true)
    expect(result.top.artists[0]!.artwork).toBeNull()
    expect(result.top.artists[0]!.id).toBe(artistId('a'))
  })

  it('caches a timed-out lookup as a failure for an hour', async () => {
    vi.useFakeTimers()
    vi.mocked(catalog.getYouTubeArtist).mockImplementation(() => never() as ReturnType<Catalog['getYouTubeArtist']>)
    const first = recap.withArtistPhotos(yearly([{ name: 'Lento', id: artistId('b') }]))
    await vi.advanceTimersByTimeAsync(2500)
    await first
    await recap.withArtistPhotos(yearly([{ name: 'Lento', id: artistId('b') }]))
    expect(catalog.getYouTubeArtist).toHaveBeenCalledTimes(1)
  })

  it('shares one in-flight lookup between concurrent requests', async () => {
    vi.mocked(catalog.getYouTubeArtist).mockImplementation(async () => {
      await new Promise(resolve => setTimeout(resolve, 5))
      return { artwork: 'https://img.test/a.jpg' } as Awaited<ReturnType<Catalog['getYouTubeArtist']>>
    })
    const summary = yearly([{ name: 'Compartido', id: artistId('c') }])
    const [one, two] = await Promise.all([recap.withArtistPhotos(summary), recap.withArtistPhotos(summary)])
    expect(catalog.getYouTubeArtist).toHaveBeenCalledTimes(1)
    expect(one.top.artists[0]!.artwork).toBe('https://img.test/a.jpg')
    expect(two.top.artists[0]!.artwork).toBe('https://img.test/a.jpg')
  })

  it('uses the artwork of a search result without fetching the profile', async () => {
    vi.mocked(catalog.searchYouTubeArtists).mockResolvedValue({ artists: [{ id: artistId('d'), name: 'Nombre', artwork: 'https://img.test/d.jpg' }], nextCursor: null } as Awaited<ReturnType<Catalog['searchYouTubeArtists']>>)
    const result = await recap.withArtistPhotos(yearly([{ name: 'Nombre', id: null }]))
    expect(catalog.getYouTubeArtist).not.toHaveBeenCalled()
    expect(result.top.artists[0]!.id).toBe(artistId('d'))
    expect(result.top.artists[0]!.artwork).toBe('https://img.test/d.jpg')
  })

  it('skips photo lookups for month summaries', async () => {
    const summary = yearly([{ name: 'Mes', id: artistId('e') }], 'month')
    const result = await recap.withArtistPhotos(summary)
    expect(catalog.getYouTubeArtist).not.toHaveBeenCalled()
    expect(catalog.searchYouTubeArtists).not.toHaveBeenCalled()
    expect(result.top.artists[0]).toEqual(summary.top.artists[0])
  })

  it('skips photo lookups when OPENFY_ARTIST_PHOTOS is off', async () => {
    process.env.OPENFY_ARTIST_PHOTOS = 'off'
    const result = await recap.withArtistPhotos(yearly([{ name: 'Apagado', id: artistId('f') }]))
    expect(catalog.getYouTubeArtist).not.toHaveBeenCalled()
    expect(catalog.searchYouTubeArtists).not.toHaveBeenCalled()
    expect(result.top.artists[0]!.artwork).toBeNull()
  })
})
