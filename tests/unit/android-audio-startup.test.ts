import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const { create } = vi.hoisted(() => ({ create: vi.fn() }))
vi.mock('youtubei.js', () => ({
  Innertube: { create }, Platform: { shim: {} }, Log: { setLevel() {}, Level: { ERROR: 0 } },
}))
const cache = { cache_dir: '', get: vi.fn(), set: vi.fn(), remove: vi.fn() }
const denied = { playability_status: { status: 'LOGIN_REQUIRED' } }
const available = { playability_status: { status: 'OK' } }

beforeEach(() => {
  vi.resetModules()
  create.mockReset()
  vi.spyOn(console, 'warn').mockImplementation(() => {})
})
afterEach(() => { vi.restoreAllMocks() })

describe('Native audio startup', () => {
  const direct = {
    has_audio: true, has_video: false, mime_type: 'audio/mp4; codecs="mp4a.40.2"',
    content_length: 3200000, url: 'https://media.googlevideo.com/audio?itag=140&lmt=9',
    bitrate: 128000, loudness_db: -2,
  }
  it('plays an authorized complete resource with one SDK request and no player bootstrap', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    const getBasicInfo = vi.fn().mockResolvedValue({
      ...available, streaming_data: { adaptive_formats: [direct] },
    })
    create.mockResolvedValue({ getBasicInfo })
    const result = await sdk.resolveYouTubeAudio('abcdefghijk')
    expect(result).toMatchObject({ url: direct.url, bytes: direct.content_length, mime: direct.mime_type, loudnessDb: -2 })
    expect(await sdk.resolveYouTubeAudio('abcdefghijk')).toEqual(result)
    expect(getBasicInfo).toHaveBeenCalledTimes(1)
    expect(create).toHaveBeenCalledTimes(1)
    expect(create.mock.calls[0]![0].retrieve_player).toBe(false)
  })

  it('shares one lightweight SDK response for both Android video tracks', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    const { resolveYouTubeVideo } = await import('../../server/utils/youtube-video')
    sdk.configureAudioCache(cache)
    const video = { ...direct, has_video: true, has_audio: false, height: 1080,
      mime_type: 'video/mp4; codecs="avc1.640028"', url: 'https://media.googlevideo.com/video?itag=137&lmt=9' }
    const getBasicInfo = vi.fn().mockResolvedValue({ ...available, streaming_data: { adaptive_formats: [direct, video] } })
    create.mockResolvedValue({ getBasicInfo })
    const [sound, picture] = await Promise.all([
      sdk.resolveYouTubeAudio('abcdefghijk'),
      resolveYouTubeVideo('abcdefghijk', 1080, false, sdk.canUseDirectAudio()),
    ])
    expect(sound.url).toBe(direct.url)
    expect(picture.url).toBe(video.url)
    expect(getBasicInfo).toHaveBeenCalledTimes(1)
    expect(create).toHaveBeenCalledTimes(1)
    expect(create.mock.calls[0]![0].retrieve_player).toBe(false)
    expect(await resolveYouTubeVideo('abcdefghijk', 1080)).toEqual(picture)
  })

  it.each([
    [{ signature_cipher: 'present' }, 'UNSUPPORTED_FORMAT'],
    [{ drm_families: ['protected'] }, 'UNSUPPORTED_FORMAT'],
    [{ content_length: 0 }, 'UNSUPPORTED_FORMAT'],
    [{ url: 'https://example.org/video' }, 'INVALID_STREAM'],
  ] as const)('rejects unsafe or incomplete direct video (%o)', async (fields, code) => {
    const { resolveYouTubeVideo } = await import('../../server/utils/youtube-video')
    const video = { ...direct, has_video: true, has_audio: false, height: 360,
      mime_type: 'video/mp4; codecs="avc1.640028"', ...fields }
    create.mockResolvedValue({ getBasicInfo: async () => ({
      ...available, streaming_data: { adaptive_formats: [video] },
    }) })
    await expect(resolveYouTubeVideo('abcdefghijk', 360, false, true)).rejects.toMatchObject({ code })
    expect(create).toHaveBeenCalledTimes(1)
    expect(create.mock.calls[0]![0].retrieve_player).toBe(false)
  })

  it('rejects an untrusted media host without sending a request to it', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    create.mockResolvedValue({ getBasicInfo: async () => ({
      ...available, streaming_data: { adaptive_formats: [{ ...direct, url: 'https://example.org/audio' }] },
    }) })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({ code: 'INVALID_STREAM' })
    expect(create).toHaveBeenCalledTimes(1)
  })

  it.each([
    { content_length: undefined },
    { content_length: -1 },
    { has_video: true },
    { drm_families: ['protected'] },
    { signature_cipher: 'present' },
  ])('does not use incomplete or protected resources directly (%o)', async (override) => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    create.mockResolvedValueOnce({ getBasicInfo: async () => ({
      ...available, streaming_data: { adaptive_formats: [{ ...direct, ...override }] },
    }) }).mockResolvedValueOnce({ getBasicInfo: async () => denied })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({
      code: 'UNAVAILABLE', details: { providerStatus: 'LOGIN_REQUIRED' },
    })
    expect(create.mock.calls[1]![0].retrieve_player).toBe(true)
  })

  it.each([
    ['Sign in to confirm you’re not a bot', 'HUMAN_CHECK'],
    ['Inicia sesión para confirmar que no eres un robot', 'HUMAN_CHECK'],
    ['Confirma tu edad', 'AGE_CHECK'],
    ['Vídeo privado', 'PRIVATE'],
    ['Members only', 'MEMBERS_ONLY'],
    ['Sign in to continue', 'SIGN_IN'],
    ['unexpected message', 'OTHER'],
    ['', 'UNSPECIFIED'],
  ])('classifies the reason without returning untrusted text (%s)', async (reason, expected) => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    create.mockResolvedValue({ getBasicInfo: async () => ({
      playability_status: { status: 'LOGIN_REQUIRED', reason },
      streaming_data: { adaptive_formats: [direct] },
    }) })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({
      code: 'UNAVAILABLE', details: { providerStatus: 'LOGIN_REQUIRED', accessReason: expected },
    })
    expect(create).toHaveBeenCalledTimes(1)
  })

  it('returns the access requirement without constructing the audio session', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    create.mockResolvedValue({ getBasicInfo: vi.fn().mockResolvedValue(denied) })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({
      code: 'UNAVAILABLE', details: { providerStatus: 'LOGIN_REQUIRED' },
    })
    expect(create).toHaveBeenCalledTimes(1)
    expect(create.mock.calls[0]![0].retrieve_player).toBe(false)
  })

  it('validates playback independently, reuses the audio session and never caches the session itself', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.configureAudioCache(cache)
    const preview = vi.fn().mockResolvedValue(available)
    const audio = vi.fn().mockResolvedValue(denied)
    create.mockResolvedValueOnce({ getBasicInfo: preview }).mockResolvedValueOnce({ getBasicInfo: audio })
    for (const id of ['abcdefghijk', '12345678901']) {
      await expect(sdk.resolveYouTubeAudio(id)).rejects.toMatchObject({ code: 'UNAVAILABLE' })
    }
    expect(preview).toHaveBeenCalledTimes(1)
    expect(audio).toHaveBeenCalledTimes(2)
    expect(create.mock.calls[1]![0]).toMatchObject({ cache, retrieve_player: true, enable_session_cache: false })
  })

  it('uses an authorized AAC URL on iOS without a disk cache, then renews through the full SDK', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.preferDirectAudio()
    const first = vi.fn().mockResolvedValue({ ...available, streaming_data: { adaptive_formats: [direct] } })
    const renew = vi.fn().mockResolvedValue(denied)
    create.mockResolvedValueOnce({ getBasicInfo: first }).mockResolvedValueOnce({ getBasicInfo: renew })
    expect(await sdk.resolveYouTubeAudio('abcdefghijk')).toMatchObject({ url: direct.url, bytes: direct.content_length })
    expect(create.mock.calls[0]![0]).toMatchObject({ retrieve_player: false })
    expect(create.mock.calls[0]![0]).not.toHaveProperty('cache')
    await expect(sdk.resolveYouTubeAudio('abcdefghijk', true)).rejects.toMatchObject({ code: 'UNAVAILABLE' })
    expect(create.mock.calls[1]![0]).toMatchObject({ retrieve_player: true })
    expect(first).toHaveBeenCalledTimes(1)
    expect(renew).toHaveBeenCalledTimes(1)
  })

  it('does not attempt a second resolution after a human check on iOS', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    sdk.preferDirectAudio()
    create.mockResolvedValue({ getBasicInfo: async () => ({
      playability_status: { status: 'LOGIN_REQUIRED', reason: 'Confirm you are not a bot' },
    }) })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({
      details: { providerStatus: 'LOGIN_REQUIRED', accessReason: 'HUMAN_CHECK' },
    })
    expect(create).toHaveBeenCalledTimes(1)
  })

  it('leaves the default provider on its direct playback path', async () => {
    const sdk = await import('../../server/utils/youtube-music')
    create.mockResolvedValue({ getBasicInfo: vi.fn().mockResolvedValue(denied) })
    await expect(sdk.resolveYouTubeAudio('abcdefghijk')).rejects.toMatchObject({ code: 'UNAVAILABLE' })
    expect(create).toHaveBeenCalledTimes(1)
    expect(create.mock.calls[0]![0]).toMatchObject({ retrieve_player: true })
    expect(create.mock.calls[0]![0]).not.toHaveProperty('cache')
  })
})
