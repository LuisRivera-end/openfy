import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const direct = vi.hoisted(() => vi.fn(() => true))
const video = vi.hoisted(() => vi.fn(async (_id: string, height: number) => ({ height })))

vi.mock('../../android/provider-js/index', () => ({}))
vi.mock('../../server/utils/youtube-music', () => ({
  canUseDirectAudio: direct,
  youtubeSession: vi.fn(),
  resolveYouTubeAudio: vi.fn(async () => ({})),
}))
vi.mock('../../server/utils/youtube-video', () => ({ resolveYouTubeVideo: video }))

describe('mobile video startup descriptors', () => {
  type Options = { id: string, quality: number, fallback?: boolean }
  let prepare: (options: Options) => Promise<{ ok: boolean, fallback?: boolean }>
  const id = 'abcdefghijk'

  beforeEach(async () => {
    vi.resetModules()
    vi.clearAllMocks()
    const provider = { resolve: vi.fn(), resolveVideo: vi.fn() }
    vi.stubGlobal('openfy', provider)
    await import('../../android/provider-js/android')
    prepare = Reflect.get(provider, 'prepareVideo')
  })
  afterEach(() => vi.unstubAllGlobals())

  it('requests a second descriptor only for an opted-in direct HD selection', async () => {
    expect(await prepare({ id, quality: 1080, fallback: true })).toEqual({ ok: true, fallback: true })
    expect(video.mock.calls.map(call => call[1])).toEqual([1080, 360])
  })

  it('leaves mobile, single-quality and non-direct selections alone', async () => {
    await prepare({ id, quality: 360, fallback: true })
    await prepare({ id, quality: 1080 })
    direct.mockReturnValueOnce(false)
    await prepare({ id, quality: 1080, fallback: true })
    expect(video.mock.calls.map(call => call[1])).toEqual([360, 1080, 1080])
  })

  it('does not race identical or missing alternatives', async () => {
    video.mockResolvedValueOnce({ height: 360 })
    expect(await prepare({ id, quality: 1080, fallback: true })).toEqual({ ok: true })
    video.mockResolvedValueOnce({ height: 1080 }).mockRejectedValueOnce(new Error('unavailable'))
    expect(await prepare({ id, quality: 1080, fallback: true })).toEqual({ ok: true })
  })
})
