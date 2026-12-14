import { describe, expect, it } from 'vitest'
import {
  matchMusicVideo,
  mapPosition,
  normalizeVideoTitle,
  rankVideoResults,
  videoDrift,
  videoTitleFlags,
} from '../../shared/utils/music-video'
import type { YouTubeVideo } from '../../shared/types/music'

function video(overrides: Partial<YouTubeVideo> & Pick<YouTubeVideo, 'title'>): YouTubeVideo {
  return {
    videoId: 'v',
    artists: [],
    album: null,
    artwork: '',
    duration: null,
    views: null,
    videoType: 'OMV',
    ...overrides,
  } as YouTubeVideo
}

describe('normalizeVideoTitle', () => {
  it.each([
    ['Blinding Lights (Official Video)', [], 'blinding lights'],
    ['The Weeknd - Blinding Lights', ['The Weeknd'], 'blinding lights'],
    ['Starboy ft. Daft Punk (Official Video)', [], 'starboy'],
    ['Hong Kong (con 王菲季候風)', [], 'hong kong'],
    ['Canción Ñandú [4K]', [], 'cancion nandu'],
    ['DtMF', [], 'dtmf'],
  ])('normalizes %s', (title, artists, expected) => {
    expect(normalizeVideoTitle(title, artists)).toBe(expected)
  })

  it('keeps the words that flag a version', () => {
    expect(normalizeVideoTitle('Song (Official Visualizer)')).toBe('song official visualizer')
    expect(normalizeVideoTitle('Song (Lyric Video)')).toBe('song lyric video')
  })

  it('keeps non-decorative brackets such as remix tags', () => {
    expect(normalizeVideoTitle('X (Remix)')).toBe('x remix')
  })
})

describe('videoTitleFlags', () => {
  it.each([
    ['Song (En Vivo)', 'live'],
    ['Song (Official Audio)', 'audio'],
    ['Song (Visualizer)', 'visualizer'],
    ['Song (Drumless)', 'drumless'],
    ['Song (Acústico)', 'acoustic'],
    ['Song (Sped Up)', 'sped'],
  ])('flags %s as %s', (title, flag) => {
    expect(videoTitleFlags(title).has(flag)).toBe(true)
  })

  it('does not match flags inside other words', () => {
    expect(videoTitleFlags('Liveliness').size).toBe(0)
  })
})

describe('matchMusicVideo', () => {
  it('matches a video whose title carries only decoration', () => {
    const song = { title: 'Lo Siento BB:/', artists: ['Tainy', 'Bad Bunny', 'Julieta Venegas'], duration: 207 }
    const match = matchMusicVideo(song, [video({ title: 'Lo Siento BB:/ (Official Video)', duration: 251 })])
    expect(match?.title).toBe('Lo Siento BB:/ (Official Video)')
  })

  it('ignores UGC and ATV candidates', () => {
    const song = { title: 'Blinding Lights', artists: ['The Weeknd'], duration: 200 }
    const candidates = [
      video({ title: 'The Weeknd - Blinding Lights (Lyrics)', videoType: 'UGC', duration: 200 }),
      video({ title: 'Blinding Lights', videoType: 'ATV', duration: 200 }),
    ]
    expect(matchMusicVideo(song, candidates)).toBeNull()
  })

  it('matches the OMV and not the UGC lyric upload', () => {
    const song = { title: 'Blinding Lights', artists: ['The Weeknd'], duration: 200 }
    const candidates = [
      video({ title: 'The Weeknd - Blinding Lights (Lyrics)', videoType: 'UGC', duration: 200 }),
      video({ title: 'Blinding Lights', videoType: 'OMV', duration: 263 }),
    ]
    expect(matchMusicVideo(song, candidates)?.duration).toBe(263)
  })

  it('rejects versions the song title does not carry', () => {
    const song = { title: 'Song', artists: [], duration: 200 }
    for (const title of ['Song (En Vivo)', 'Song (Official Audio)', 'Song (Drumless)', 'Song (Visualizer)', '[Remix] (Official Lyric Video)']) {
      expect(matchMusicVideo(song, [video({ title, duration: 200 })])).toBeNull()
    }
  })

  it('accepts a remix when the song is the same remix', () => {
    const song = { title: 'X (Remix)', artists: [], duration: 200 }
    expect(matchMusicVideo(song, [video({ title: 'X (Remix)', duration: 200 })])).not.toBeNull()
  })

  it('rejects durations outside the window', () => {
    const song = { title: 'Song', artists: [], duration: 200 }
    expect(matchMusicVideo(song, [video({ title: 'Song', duration: 500 })])).toBeNull()
    expect(matchMusicVideo(song, [video({ title: 'Song', duration: 185 })])).toBeNull()
  })

  it('prefers an Official titled candidate over an earlier plain one', () => {
    const song = { title: 'Song', artists: [], duration: 200 }
    const candidates = [
      video({ title: 'Song', duration: 200 }),
      video({ title: 'Song (Official Music Video)', duration: 201 }),
    ]
    expect(matchMusicVideo(song, candidates)?.duration).toBe(201)
  })

  it('accepts null durations on either side', () => {
    expect(matchMusicVideo({ title: 'Song', artists: [], duration: null }, [video({ title: 'Song', duration: 300 })])).not.toBeNull()
    expect(matchMusicVideo({ title: 'Song', artists: [], duration: 200 }, [video({ title: 'Song', duration: null })])).not.toBeNull()
  })

  it('strips artist prefix joined by X, & or y before the title separator', () => {
    const song = { title: 'Tacata (Remix)', artists: ['Tiagz', 'Fuerza Regida', 'El Alfa'], duration: 157 }
    expect(matchMusicVideo(song, [
      video({ title: 'Tiagz X Fuerza Regida X El Alfa - TACATA (REMIX) [Official Video]', duration: 165 }),
    ])).not.toBeNull()
  })

  it('rejects candidates without an explicit OMV videoType', () => {
    const song = { title: 'Song', artists: [], duration: 200 }
    expect(matchMusicVideo(song, [video({ title: 'Song', videoType: undefined, duration: 200 })])).toBeNull()
  })

  it('rejects concerts, tours, fan-made and subtitled titles', () => {
    const song = { title: 'Song', artists: [], duration: 200 }
    for (const title of ['Song (Tour 2024)', 'Song (Concierto)', 'Song (Fan Made)', 'Song (Sub. Español)', 'Song (Subtitulada)', 'Song (Traducida)', 'Song [Legendado]']) {
      expect(matchMusicVideo(song, [video({ title, duration: 200 })])).toBeNull()
    }
  })

  it('allows an artist-shelf OMV titled "(En Vivo)" only when allowArtistLive is enabled', () => {
    const song = { title: 'El Azul', artists: ['Junior H', 'Peso Pluma'], duration: 188 }
    const liveClip = video({ title: 'El Azul (En Vivo)', videoType: 'OMV', duration: 190 })
    const studioClip = video({ title: 'El Azul (Official Video)', videoType: 'OMV', duration: 192 })

    expect(matchMusicVideo(song, [liveClip])).toBeNull()
    expect(matchMusicVideo(song, [liveClip], { allowArtistLive: true })?.title).toBe('El Azul (En Vivo)')
    expect(matchMusicVideo(song, [liveClip, studioClip], { allowArtistLive: true })?.title).toBe('El Azul (Official Video)')
    expect(matchMusicVideo(song, [video({ title: 'El Azul (En Vivo) (Cover)', videoType: 'OMV', duration: 190 })], { allowArtistLive: true })).toBeNull()
  })
})

describe('rankVideoResults', () => {
  it('moves OMV results first and keeps the original order otherwise', () => {
    const items = [
      { id: 1, videoType: 'UGC' as const },
      { id: 2, videoType: 'OMV' as const },
      { id: 3, videoType: undefined },
      { id: 4, videoType: 'OMV' as const },
      { id: 5, videoType: 'ATV' as const },
    ]
    const ranked = rankVideoResults(items)
    expect(ranked.map(item => item.id)).toEqual([2, 4, 1, 3, 5])
    expect(ranked).not.toBe(items)
  })
})

describe('mapPosition', () => {
  it('scales the position between durations', () => {
    expect(mapPosition(100, 200, 400)).toBe(200)
  })

  it('clamps to the last second of the target', () => {
    expect(mapPosition(200, 200, 400)).toBe(399)
    expect(mapPosition(-5, 200, 400)).toBe(0)
  })

  it('falls back to a clamped position when a duration is missing', () => {
    expect(mapPosition(50, null, 400)).toBe(50)
    expect(mapPosition(50, 200, null)).toBe(50)
    expect(mapPosition(-3, null, null)).toBe(0)
    expect(mapPosition(500, 200, 0)).toBe(500)
  })

  it('never returns NaN', () => {
    expect(mapPosition(Number.NaN, 200, 400)).toBe(0)
    expect(mapPosition(Number.POSITIVE_INFINITY, 200, 400)).toBe(0)
  })
})

describe('videoDrift', () => {
  it('ignores small drift', () => {
    expect(videoDrift(10.05, 10)).toEqual({ action: 'none' })
  })

  it('nudges the video faster when it is behind the audio', () => {
    expect(videoDrift(10.2, 10)).toEqual({ action: 'nudge', rate: 1.03 })
  })

  it('nudges the video slower when it is ahead of the audio', () => {
    expect(videoDrift(9.8, 10)).toEqual({ action: 'nudge', rate: 0.97 })
  })

  it('seeks to the audio time for large drift', () => {
    expect(videoDrift(10.5, 10)).toEqual({ action: 'seek', to: 10.5 })
  })
})

describe('credited artists and Spanish remaster tags', () => {
  it('drops a parenthesised credited artist and «Remasterizado» tags', () => {
    expect(normalizeVideoTitle('Ella Baila Sola (Peso Pluma)', ['Eslabon Armado', 'Peso Pluma'])).toBe('ella baila sola')
    expect(normalizeVideoTitle('De Música Ligera (Remasterizado 2007)', ['Soda Stereo'])).toBe('de musica ligera')
    expect(normalizeVideoTitle('Ella Baila Sola (Peso Pluma)', [])).toBe('ella baila sola peso pluma')
  })
})
