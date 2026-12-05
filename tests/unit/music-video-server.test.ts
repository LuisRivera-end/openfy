import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { openYouTubeStream, VIDEO_MIME } from '../../server/utils/youtube-stream'
import { normalizeCatalogVideos, itemVideoType } from '../../server/utils/music-normalize'
import { chooseVideoFormat, type VideoFormat } from '../../server/utils/youtube-video'
import type { ResolvedAudio } from '../../server/utils/youtube-music'

beforeEach(() => { vi.spyOn(console, 'warn').mockImplementation(() => {}) })
afterEach(() => { vi.restoreAllMocks() })

const id = 'abcdefghijk'
const resolved: ResolvedAudio = { url: 'https://rr1.googlevideo.com/videoplayback?expire=9999999999', mime: 'video/mp4; codecs="avc1.640028"', bytes: 100, expires: Date.now() + 60000 }
const options = (values = {}) => ({ method: 'GET' as const, signal: new AbortController().signal, ...values })
const upstream = (type: string) => new Response(new Uint8Array(100), { status: 200, headers: { 'Content-Type': type, 'Content-Length': '100' } })

describe('music video proxy', () => {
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
