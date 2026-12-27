import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { Innertube } from 'youtubei.js'
import { openYouTubeStream, VIDEO_MIME } from '../../server/utils/youtube-stream'
import { normalizeCatalogVideos, itemVideoType } from '../../server/utils/music-normalize'
import { chooseVideoFormat, resolveYouTubeVideo, type VideoFormat } from '../../server/utils/youtube-video'
import { playbackInfo, resolveYouTubeAudio, type ResolvedAudio } from '../../server/utils/youtube-music'

beforeEach(() => { vi.spyOn(console, 'warn').mockImplementation(() => {}) })
afterEach(() => { vi.restoreAllMocks(); vi.useRealTimers() })

const id = 'abcdefghijk'
const resolved: ResolvedAudio = { url: 'https://rr1.googlevideo.com/videoplayback?expire=9999999999', mime: 'video/mp4; codecs="avc1.640028"', bytes: 100, expires: Date.now() + 60000 }
const options = (values = {}) => ({ method: 'GET' as const, signal: new AbortController().signal, ...values })
const upstream = (type: string) => new Response(new Uint8Array(100), { status: 200, headers: { 'Content-Type': type, 'Content-Length': '100' } })
const part = (start: number, body: BodyInit) => new Response(body, { status: 206,
  headers: { 'Content-Type': 'video/mp4', 'Content-Range': `bytes ${start}-99/100` } })

describe('music video proxy', () => {
  it.each(['early EOF', 'connection reset', 'idle timeout'])('resumes exactly at the missing byte after %s', async reason => {
    if (reason === 'idle timeout') vi.useFakeTimers()
    const source = new ReadableStream<Uint8Array>({
      start(controller) { controller.enqueue(Uint8Array.of(1, 2)) },
      pull(controller) {
        if (reason === 'early EOF') controller.close()
        if (reason === 'connection reset') controller.error(new TypeError('reset'))
      },
    })
    const fetcher = vi.fn().mockResolvedValueOnce(part(96, source)).mockResolvedValueOnce(part(98, Uint8Array.of(3, 4)))
    const resolve = vi.fn().mockResolvedValue(resolved)
    const response = await openYouTubeStream(id, options({ range: 'bytes=96-' }), { resolve, fetch: fetcher, mime: VIDEO_MIME })
    const body = response.arrayBuffer()
    if (reason === 'idle timeout') await vi.advanceTimersByTimeAsync(2500)
    expect(new Uint8Array(await body)).toEqual(Uint8Array.of(1, 2, 3, 4))
    expect(response.headers.get('content-range')).toBe('bytes 96-99/100')
    expect(fetcher.mock.calls.map(call => call[1].headers.Range)).toEqual(['bytes=96-99', 'bytes=98-99'])
    expect(resolve).toHaveBeenCalledTimes(1)
  })
  it('keeps one browser stream across four consecutive failures between chunks', async () => {
    const size = 1024 * 1024
    const resolve = vi.fn().mockResolvedValue({ ...resolved, bytes: size + 2 })
    const chunk = (start: number, end: number) => new Response(new Uint8Array(end - start + 1).fill(start ? 2 : 1),
      { status: 206, headers: { 'Content-Type': 'video/mp4', 'Content-Range': `bytes ${start}-${end}/${size + 2}` } })
    const fetcher = vi.fn().mockResolvedValueOnce(chunk(0, size - 1))
      .mockRejectedValueOnce(new TypeError('reset')).mockResolvedValueOnce(new Response(null, { status: 503 }))
      .mockRejectedValueOnce(new TypeError('reset')).mockResolvedValueOnce(new Response(null, { status: 502 }))
      .mockResolvedValueOnce(chunk(size, size + 1))
    const response = await openYouTubeStream(id, options(), { resolve, fetch: fetcher, mime: VIDEO_MIME })
    const result = new Uint8Array(await response.arrayBuffer())
    expect(result).toHaveLength(size + 2)
    expect([...result.slice(-3)]).toEqual([1, 2, 2])
    expect(fetcher.mock.calls.slice(1).map(call => call[1].headers.Range)).toEqual(Array(5).fill('bytes=1048576-1048577'))
    expect(resolve.mock.calls).toEqual([[id, false], [id, true]])
  })
  it('shares a finite retry budget across repeated short bodies', async () => {
    const fetcher = vi.fn().mockImplementation(() => part(96, new Uint8Array(0)))
    const response = await openYouTubeStream(id, options({ range: 'bytes=96-' }), {
      resolve: vi.fn().mockResolvedValue(resolved), fetch: fetcher, mime: VIDEO_MIME,
    })
    await expect(response.arrayBuffer()).rejects.toThrow('Incomplete video range')
    expect(fetcher).toHaveBeenCalledTimes(5)
  })
  it('does not splice a different representation, a mismatched range or a rate limit into the stream', async () => {
    for (const [next, code] of [[new Response(null, { status: 403 }), 'STREAM_CHANGED'],
      [part(96, Uint8Array.of(1)), 'STREAM_REJECTED'], [new Response(null, { status: 429 }), 'STREAM_REJECTED']] as const) {
      const fetcher = vi.fn().mockResolvedValueOnce(part(96, Uint8Array.of(1))).mockResolvedValueOnce(next)
      const resolve = vi.fn().mockResolvedValueOnce(resolved).mockResolvedValueOnce({ ...resolved, bytes: 200 })
      const response = await openYouTubeStream(id, options({ range: 'bytes=96-' }), { resolve, fetch: fetcher, mime: VIDEO_MIME })
      await expect(response.arrayBuffer()).rejects.toMatchObject({ code })
      expect(fetcher).toHaveBeenCalledTimes(2)
    }
  })
  it('cancels scheduled recovery when the browser leaves', async () => {
    const controller = new AbortController()
    const fetcher = vi.fn().mockResolvedValueOnce(part(96, Uint8Array.of(1)))
    vi.mocked(console.warn).mockImplementationOnce(() => queueMicrotask(() => controller.abort()))
    const response = await openYouTubeStream(id, options({ range: 'bytes=96-', signal: controller.signal }), {
      resolve: vi.fn().mockResolvedValue(resolved), fetch: fetcher, mime: VIDEO_MIME,
    })
    await expect(response.arrayBuffer()).rejects.toMatchObject({ name: 'AbortError' })
    expect(fetcher).toHaveBeenCalledTimes(1)
  })
  it('accepts video/mp4 only when asked for video', async () => {
    const response = await openYouTubeStream(id, options(), { resolve: vi.fn().mockResolvedValue(resolved), fetch: vi.fn().mockResolvedValue(upstream('video/mp4')), mime: VIDEO_MIME })
    expect(response.status).toBe(200)
    expect(response.headers.get('content-type')).toBe(resolved.mime)
    expect(response.headers.get('cache-control')).toBe('no-store')
    expect((await response.arrayBuffer()).byteLength).toBe(100)
  })
  it('rejects audio on the video stream and video on the audio stream', async () => {
    await expect(openYouTubeStream(id, options(), { resolve: vi.fn().mockResolvedValue(resolved), fetch: vi.fn().mockResolvedValue(upstream('audio/mp4')), mime: VIDEO_MIME }))
      .rejects.toMatchObject({ code: 'STREAM_REJECTED' })
    await expect(openYouTubeStream(id, options(), { resolve: vi.fn().mockResolvedValue(resolved), fetch: vi.fn().mockResolvedValue(upstream('video/mp4')) }))
      .rejects.toMatchObject({ code: 'STREAM_REJECTED' })
  })
})

const format = (mime: string, height: number, bitrate = 1000): VideoFormat => ({ mime_type: mime, has_audio: false, has_video: true, height, bitrate, decipher: async () => '' })
describe('music video startup', () => {
  it('resolves both tracks with one provider request and reuses each format independently', async () => {
    const getBasicInfo = vi.fn().mockResolvedValue({
      playability_status: { status: 'OK' },
      streaming_data: { adaptive_formats: [
        { ...format(resolved.mime, 1080), decipher: async () => resolved.url },
        { ...format('audio/mp4; codecs="mp4a.40.2"', 0), has_audio: true, has_video: false, decipher: async () => 'https://rr1.googlevideo.com/audio' },
      ] },
    })
    vi.spyOn(Innertube, 'create').mockResolvedValue({ session: {}, getBasicInfo } as unknown as Innertube)
    const [audio, video] = await Promise.all([resolveYouTubeAudio(id), resolveYouTubeVideo(id, 1080)])
    expect(audio.url).toBe('https://rr1.googlevideo.com/audio')
    expect(video).toMatchObject({ height: 1080, url: resolved.url })
    expect(await resolveYouTubeVideo(id, 1080)).toBe(video)
    expect(await resolveYouTubeAudio(id)).toBe(audio)
    expect(getBasicInfo).toHaveBeenCalledTimes(1)
    await resolveYouTubeVideo(id, 1080, true)
    expect(getBasicInfo).toHaveBeenCalledTimes(2)
  })

  it('never reuses a failed request, a different session or an old request on renewal', async () => {
    const getBasicInfo = vi.fn().mockRejectedValueOnce(new Error('offline')).mockResolvedValue({})
    const client = { getBasicInfo } as unknown as Innertube
    await expect(playbackInfo(client, id, false)).rejects.toThrow('offline')
    const normal = playbackInfo(client, id, false)
    const retry = playbackInfo(client, id, true)
    const other = playbackInfo({ getBasicInfo } as unknown as Innertube, id, false)
    await Promise.all([normal, retry, other])
    expect(getBasicInfo).toHaveBeenCalledTimes(4)
  })
})

describe('video format choice', () => {
  const formats = [
    format('video/mp4; codecs="avc1.640028"', 1080, 3_500_000), format('video/webm; codecs="vp9"', 1080), format('video/mp4; codecs="av01.0.08M.08"', 1080),
    format('video/mp4; codecs="avc1.4D401F"', 720), format('video/mp4; codecs="avc1.4D401E"', 360, 440_000), format('video/mp4; codecs="avc1.4D401E"', 360, 200_000),
    format('video/webm; codecs="vp9"', 360), { ...format('video/mp4; codecs="avc1.4D401E"', 1440), has_audio: false },
  ]
  it('picks the tallest H.264 rendition within the limit, never VP9 or AV1', () => {
    expect(chooseVideoFormat(formats, 1080).height).toBe(1080)
    expect(chooseVideoFormat(formats, 1080).mime_type).toMatch(/avc1/)
    expect(chooseVideoFormat(formats, 360)).toMatchObject({ height: 360, bitrate: 440_000 })
  })
  it('ignores muxed formats and fails without any H.264 video', () => {
    expect(() => chooseVideoFormat([{ ...format('video/mp4; codecs="avc1.42001E"', 360), has_audio: true }, format('video/webm; codecs="vp9"', 360)], 360))
      .toThrow(expect.objectContaining({ code: 'UNSUPPORTED_FORMAT' }))
  })
})

const watch = (type: string) => ({ payload: { watchEndpointMusicSupportedConfigs: { watchEndpointMusicConfig: { musicVideoType: `MUSIC_VIDEO_TYPE_${type}` } } } })
describe('video normalization', () => {
  it('reads search rows: authors, a single thumbnail, views and the type on the title run', () => {
    const row = { id: '4NRXx6U8ABQ', item_type: 'video', title: 'Blinding Lights', authors: [{ name: 'The Weeknd', channel_id: 'UClYV6hHlupm_S_ObS1W-DYw' }],
      thumbnail: [{ url: 'https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg', width: 400 }], duration: { seconds: 263 },
      flex_columns: [{ title: { text: 'Blinding Lights', runs: [{ text: 'Blinding Lights', endpoint: watch('OMV') }] } }, { title: { text: 'The Weeknd • 1089 M de visualizaciones • 4:23' } }] }
    expect(itemVideoType(row)).toBe('OMV')
    expect(normalizeCatalogVideos([row])).toEqual([{ videoId: '4NRXx6U8ABQ', title: 'Blinding Lights', artists: ['The Weeknd'], album: null,
      artwork: 'https://i.ytimg.com/vi/4NRXx6U8ABQ/hqdefault.jpg', duration: 263, videoType: 'OMV', views: '1089 M de visualizaciones',
      artistRefs: [{ id: 'UClYV6hHlupm_S_ObS1W-DYw', name: 'The Weeknd' }] }])
  })
  it('reads shelf cards (author, subtitle views, endpoint type) and drops songs and duplicates', () => {
    const card = { id: 'hX9S94XsySk', item_type: 'video', title: { text: 'Hong Kong' }, author: { name: 'The Weeknd' }, views: 'N/A',
      subtitle: { text: 'The Weeknd • 36 M de visualizaciones' }, thumbnail: [{ url: 'https://i.ytimg.com/vi/hX9S94XsySk/hq720.jpg', width: 800 }], endpoint: watch('OMV') }
    const song = { ...card, id: 'J7p4bzqLvCw', endpoint: watch('ATV') }
    const ugc = { ...card, id: 'j283yQlXyVs', endpoint: watch('UGC') }
    const videos = normalizeCatalogVideos([card, card, song, ugc, { ...card, id: 'bad' }])
    expect(videos.map(video => [video.videoId, video.videoType, video.views, video.duration])).toEqual([
      ['hX9S94XsySk', 'OMV', '36 M de visualizaciones', null], ['j283yQlXyVs', 'UGC', '36 M de visualizaciones', null]])
  })
})
