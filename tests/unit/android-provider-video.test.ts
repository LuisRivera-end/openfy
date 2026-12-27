import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { YTMusic, YTNodes } from 'youtubei.js'

const ytm = vi.hoisted(() => ({
  getArtist: vi.fn(),
  getAlbum: vi.fn(),
  getPlaylist: vi.fn(),
  search: vi.fn(),
  actionsExecute: vi.fn(),
}))

vi.mock('../../server/utils/youtube-music', async importOriginal => {
  const actual = await importOriginal<typeof import('../../server/utils/youtube-music')>()
  return {
    ...actual,
    youtubeSession: async () => ({
      music: {
        getArtist: ytm.getArtist,
        getAlbum: ytm.getAlbum,
        getPlaylist: ytm.getPlaylist,
        search: ytm.search,
      },
      actions: {
        execute: ytm.actionsExecute,
      },
    }),
  }
})

import {
  artistSection,
  getYouTubeArtist,
  getYouTubeArtistVideos,
  searchYouTubeVideos,
} from '../../server/utils/youtube-catalog'
import { chooseVideoFormat, resolveMusicVideo, type VideoFormat } from '../../server/utils/youtube-video'

const root = resolve(__dirname, '../..')
const artistId = (letter: string) => 'UC' + letter.repeat(22)
const watch = (type: string) => ({
  payload: { watchEndpointMusicSupportedConfigs: { watchEndpointMusicConfig: { musicVideoType: `MUSIC_VIDEO_TYPE_${type}` } } },
})

const videoCard = (id: string, title: string, type: 'OMV' | 'UGC' | 'ATV', duration = 210) => ({
  id,
  item_type: 'video',
  title: { text: title },
  authors: [{ name: 'The Weeknd', channel_id: artistId('w') }],
  thumbnail: [{ url: `https://i.ytimg.com/vi/${id}/hq720.jpg`, width: 800 }],
  duration: { seconds: duration },
  endpoint: watch(type),
})

const playlistItem = (id: string, title: string, type: 'OMV' | 'UGC' | 'ATV', duration = 210) =>
  Object.assign(Object.create(YTNodes.MusicResponsiveListItem.prototype), {
    id,
    item_type: 'video',
    title: { text: title },
    authors: [{ name: 'The Weeknd', channel_id: artistId('w') }],
    thumbnail: [{ url: `https://i.ytimg.com/vi/${id}/hq720.jpg`, width: 800 }],
    duration: { seconds: duration },
    endpoint: watch(type),
  })

const searchPage = (shelf: unknown) =>
  Object.defineProperties(Object.create(YTMusic.Search.prototype), {
    contents: { value: { filterType: () => [shelf] } },
    has_continuation: { value: false },
    getContinuation: { value: vi.fn() },
  })

describe('android provider video bundle', () => {
  let tmpDir = ''
  let bundle = ''

  beforeEach(() => {
    vi.clearAllMocks()
    vi.spyOn(console, 'warn').mockImplementation(() => {})
  })
  afterEach(() => {
    vi.restoreAllMocks()
  })
  afterAll(() => {
    if (tmpDir) rmSync(tmpDir, { recursive: true, force: true })
  })

  it('builds the Android provider bundle with video entrypoints, enabled flag, OMV-only filter and LIVE_VIDEO_SHELF', () => {
    tmpDir = mkdtempSync(join(tmpdir(), 'openfy-android-provider-'))
    execFileSync(process.execPath, [resolve(root, 'scripts/build-android-provider.mjs'), tmpDir], {
      cwd: root,
      stdio: 'pipe',
    })
    bundle = readFileSync(join(tmpDir, 'openfy-provider.js'), 'utf8')

    for (const symbol of ['searchVideos', 'artistVideos', 'resolveMusicVideo', 'resolveVideo', 'prepareVideo']) {
      expect(bundle).toContain(symbol)
    }
    expect(bundle).not.toContain('process.env.OPENFY_MUSIC_VIDEO')
    expect(bundle).toMatch(/videoType\s*===\s*['"]OMV['"]/)
    expect(bundle).toContain('LIVE_VIDEO_SHELF')
    expect(bundle).toContain('live\\s+performances?')
    expect(bundle).toContain('allowArtistLive')
  })
})

describe('android provider video catalog & matching rules (no network)', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    vi.spyOn(console, 'warn').mockImplementation(() => {})
  })
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('skips "Live performances" shelves and selects only the non-live videos carousel', () => {
    const liveShelf = Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
      header: { title: { text: 'Live performances' } },
      contents: [videoCard('LIVE1234567', 'Blinding Lights (Live)', 'OMV')],
    })
    const officialShelf = Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
      header: { title: { text: 'Vídeos' }, more_content: { endpoint: { payload: { browseId: 'VLOLAK5uy_videos' } } } },
      contents: [videoCard('4NRXx6U8ABQ', 'Blinding Lights', 'OMV')],
    })

    expect(artistSection([liveShelf], 'videos')).toBeUndefined()
    expect(artistSection([liveShelf, officialShelf], 'videos')).toBe(officialShelf)
  })

  it('drops UGC videos from artist profiles, artist video playlists, and video searches', async () => {
    const liveShelf = Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
      header: { title: { text: 'Live performances' } },
      contents: [videoCard('LIVE1234567', 'Concert Clip', 'OMV')],
    })
    const videosShelf = Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
      header: { title: { text: 'Vídeos' }, more_content: { endpoint: { payload: { browseId: 'VLOLAK5uy_vids1' } } } },
      contents: [
        videoCard('4NRXx6U8ABQ', 'Blinding Lights', 'OMV'),
        videoCard('UGC12345678', 'Fan Upload', 'UGC'),
      ],
    })
    const songShelf = Object.assign(Object.create(YTNodes.MusicShelf.prototype), {
      contents: [{ id: 'ATV12345678', item_type: 'song', title: 'Blinding Lights', duration: { seconds: 200 }, album: { id: 'MPREb_ah', name: 'After Hours' } }],
    })

    ytm.getArtist.mockResolvedValue({
      header: { title: { text: 'The Weeknd' } },
      sections: [songShelf, liveShelf, videosShelf],
    })
    ytm.getPlaylist.mockResolvedValue({
      items: {
        filterType: () => [
          playlistItem('4NRXx6U8ABQ', 'Blinding Lights', 'OMV'),
          playlistItem('UGC12345678', 'Fan Upload', 'UGC'),
        ],
      },
      has_continuation: false,
      getContinuation: vi.fn(),
    })

    const profile = await getYouTubeArtist(artistId('a'))
    expect(profile.videos?.map(v => v.videoId)).toEqual(['4NRXx6U8ABQ'])

    const artistVids = await getYouTubeArtistVideos(artistId('a'))
    expect(artistVids.videos.map(v => v.videoId)).toEqual(['4NRXx6U8ABQ'])

    const searchShelf = Object.assign(Object.create(YTNodes.MusicShelf.prototype), {
      contents: [
        videoCard('4NRXx6U8ABQ', 'Blinding Lights', 'OMV'),
        videoCard('UGC99999999', 'Blinding Lights Cover', 'UGC'),
        videoCard('ATV99999999', 'Blinding Lights', 'ATV'),
      ],
    })
    ytm.search.mockResolvedValue(searchPage(searchShelf))

    const searched = await searchYouTubeVideos('The Weeknd Blinding Lights')
    expect(searched.videos.map(v => v.videoId)).toEqual(['4NRXx6U8ABQ'])
  })

  it('never offers a UGC video from resolveMusicVideo and supports allowArtistLive on the artist shelf', async () => {
    const ugcSong = {
      videoId: 'UGC00000001',
      title: 'Fan Video',
      artists: ['The Weeknd'],
      album: null,
      artwork: null,
      duration: 200,
      videoType: 'UGC' as const,
    }
    await expect(resolveMusicVideo(ugcSong)).resolves.toEqual({ videoId: null, duration: null, kind: null })
    expect(ytm.actionsExecute).not.toHaveBeenCalled()

    // ATV song whose only candidate matches are UGC -> must return NONE.
    const songOnlyUgc = {
      videoId: 'ATV00000002',
      title: 'Save Your Tears',
      artists: ['The Weeknd'],
      album: 'After Hours',
      artwork: null,
      duration: 215,
      artistRefs: [{ id: artistId('b'), name: 'The Weeknd' }],
    }
    ytm.actionsExecute.mockResolvedValue({
      data: { videoDetails: { musicVideoType: 'MUSIC_VIDEO_TYPE_ATV', lengthSeconds: '215' } },
    })
    ytm.getArtist.mockResolvedValue({
      header: { title: { text: 'The Weeknd' } },
      sections: [
        Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
          header: { title: { text: 'Vídeos' } },
          contents: [videoCard('UGC00000003', 'Save Your Tears', 'UGC', 215)],
        }),
      ],
    })
    const emptySearchShelf = Object.assign(Object.create(YTNodes.MusicShelf.prototype), {
      contents: [videoCard('UGC00000004', 'Save Your Tears', 'UGC', 215)],
    })
    ytm.search.mockResolvedValue(searchPage(emptySearchShelf))

    await expect(resolveMusicVideo(songOnlyUgc)).resolves.toEqual({ videoId: null, duration: null, kind: null })

    // ATV song matched by an artist's own "Vídeos" OMV live clip while skipping "Live performances" shelf.
    const songArtistLive = {
      videoId: 'ATV00000005',
      title: 'Starboy',
      artists: ['The Weeknd'],
      album: 'Starboy',
      artwork: null,
      duration: 230,
      artistRefs: [{ id: artistId('c'), name: 'The Weeknd' }],
    }
    ytm.getArtist.mockResolvedValue({
      header: { title: { text: 'The Weeknd' } },
      sections: [
        Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
          header: { title: { text: 'Live performances' } },
          contents: [videoCard('LIVE0000001', 'Starboy', 'OMV', 230)],
        }),
        Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
          header: { title: { text: 'Vídeos' } },
          contents: [videoCard('OMVLIVE0001', 'Starboy (En Vivo)', 'OMV', 235)],
        }),
      ],
    })

    await expect(resolveMusicVideo(songArtistLive)).resolves.toEqual({
      videoId: 'OMVLIVE0001',
      duration: 235,
      kind: 'counterpart',
    })

    // Never falls back to general video search (Content-ID fan uploads can be disguised as OMV there).
    ytm.search.mockClear()
    const songNoOfficialVideo = {
      videoId: 'ATV00000006',
      title: 'Cry Baby',
      artists: ['The Neighbourhood'],
      album: 'Wiped Out!',
      artwork: null,
      duration: 236,
      artistRefs: [{ id: artistId('d'), name: 'The Neighbourhood' }],
    }
    ytm.getArtist.mockResolvedValue({
      header: { title: { text: 'The Neighbourhood' } },
      sections: [
        Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
          header: { title: { text: 'Vídeos' } },
          contents: [videoCard('9BOv7VEEaUw', 'Cry Baby (Memo - Official Audio)', 'OMV', 70)],
        }),
      ],
    })
    const spoofedSearchShelf = Object.assign(Object.create(YTNodes.MusicShelf.prototype), {
      contents: [videoCard('x7t23REpZYE', 'Cry Baby', 'OMV', 236)],
    })
    ytm.search.mockResolvedValue(searchPage(spoofedSearchShelf))

    await expect(resolveMusicVideo(songNoOfficialVideo)).resolves.toEqual({ videoId: null, duration: null, kind: null })
    expect(ytm.search).not.toHaveBeenCalled()

    // Collaborator fallback: checks all credited artists together so a collaborator's
    // official video beats both a live-shelf duplicate and a live fallback on the first artist.
    const songCollab = {
      videoId: 'ATV00000007',
      title: 'Tacata (Remix)',
      artists: ['Tiagz', 'Fuerza Regida', 'El Alfa'],
      album: null,
      artwork: null,
      duration: 157,
      artistRefs: [
        { id: artistId('e'), name: 'Tiagz' },
        { id: artistId('f'), name: 'Fuerza Regida' },
      ],
    }
    ytm.getArtist.mockImplementation(async (id: string) => ({
      header: { title: { text: id === artistId('e') ? 'Tiagz' : 'Fuerza Regida' } },
      sections: id === artistId('e')
        ? [
            Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
              header: { title: { text: 'Vídeos' } },
              contents: [
                videoCard('bB3feot6fdk', 'Tacata (Remix)', 'OMV', 179),
                videoCard('LIVEFALL001', 'Tacata (Remix) (En Vivo)', 'OMV', 175),
              ],
            }),
            Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
              header: { title: { text: 'Actuaciones en directo' } },
              contents: [videoCard('bB3feot6fdk', 'Tacata (Remix)', 'OMV', 179)],
            }),
          ]
        : [
            Object.assign(Object.create(YTNodes.MusicCarouselShelf.prototype), {
              header: { title: { text: 'Vídeos' } },
              contents: [videoCard('LGEBBJJaOWY', 'Tacata (Remix)', 'OMV', 165)],
            }),
          ],
    }))

    await expect(resolveMusicVideo(songCollab)).resolves.toEqual({
      videoId: 'LGEBBJJaOWY',
      duration: 165,
      kind: 'counterpart',
    })
  })

  it('throws UNSUPPORTED_FORMAT (422) from chooseVideoFormat when no AVC video-only stream exists', () => {
    const vp9Only: VideoFormat[] = [
      { mime_type: 'video/webm; codecs="vp9"', has_audio: false, has_video: true, height: 1080, bitrate: 2_000_000, decipher: async () => '' },
      { mime_type: 'video/mp4; codecs="avc1.42001E"', has_audio: true, has_video: true, height: 360, bitrate: 500_000, decipher: async () => '' },
    ]
    expect(() => chooseVideoFormat(vp9Only, 1080)).toThrow(
      expect.objectContaining({ code: 'UNSUPPORTED_FORMAT', statusCode: 422 }),
    )
  })
})
