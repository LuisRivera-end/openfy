import { describe, expect, it } from 'vitest'
import type { NowPlaying, PlaybackEntry } from '../../shared/types/music'
import {
  QUEUE_DRAWER,
  nextQueueDrawerState,
  stepQueueDrawerFromWheel,
  videoQueuePresentation,
} from '../../shared/utils/queue-drawer'

function localTrack(artwork: string | null = '/api/artwork/abc.webp'): NowPlaying {
  return {
    id: 'local-1',
    source: 'local',
    title: 'Canción local',
    artist: 'Artista',
    album: 'Álbum',
    artwork,
    palette: ['#442266', '#111122'],
    duration: 210,
    favorite: false,
    format: 'FLAC',
  }
}

function youtubeTrack(artwork: string | null): NowPlaying {
  return {
    id: 'youtube:abc12345678',
    source: 'youtube',
    title: 'Video oficial',
    artist: 'Artista YT',
    album: '',
    artwork,
    palette: ['#224466'],
    duration: 240,
    favorite: false,
    format: 'YouTube',
  }
}

describe('Big Picture queue drawer state transitions', () => {
  it('handles toggle, chevron, open, peek, escape and select transitions', () => {
    expect(nextQueueDrawerState('closed', 'toggle')).toBe('open')
    expect(nextQueueDrawerState('peek', 'toggle')).toBe('open')
    expect(nextQueueDrawerState('open', 'toggle')).toBe('closed')

    expect(nextQueueDrawerState('closed', 'chevron')).toBe('open')
    expect(nextQueueDrawerState('peek', 'chevron')).toBe('open')
    expect(nextQueueDrawerState('open', 'chevron')).toBe('closed')

    expect(nextQueueDrawerState('closed', 'peek')).toBe('peek')
    expect(nextQueueDrawerState('open', 'peek')).toBe('open')

    expect(nextQueueDrawerState('open', 'escape')).toBe('closed')
    expect(nextQueueDrawerState('peek', 'escape')).toBe('closed')
    expect(nextQueueDrawerState('open', 'select')).toBe('closed')
  })

  it('steps through closed -> peek -> open -> closed on desktop wheel with cooldown', () => {
    const t0 = 1000
    const tiny = stepQueueDrawerFromWheel('closed', 5, { now: t0, lastTransitionAt: 0 })
    expect(tiny).toEqual({ state: 'closed', changed: false, lastTransitionAt: 0 })

    const first = stepQueueDrawerFromWheel('closed', 40, { now: t0, lastTransitionAt: 0 })
    expect(first).toEqual({ state: 'peek', changed: true, lastTransitionAt: t0 })

    // Cooldown prevents inertial momentum from jumping immediately to open.
    const duringCooldown = stepQueueDrawerFromWheel('peek', 60, {
      now: t0 + QUEUE_DRAWER.wheelCooldownMs - 10,
      lastTransitionAt: first.lastTransitionAt,
    })
    expect(duringCooldown).toEqual({ state: 'peek', changed: false, lastTransitionAt: t0 })

    const second = stepQueueDrawerFromWheel('peek', 40, {
      now: t0 + QUEUE_DRAWER.wheelCooldownMs + 5,
      lastTransitionAt: first.lastTransitionAt,
    })
    expect(second.state).toBe('open')
    expect(second.changed).toBe(true)

    // Scrolling up while the drawer content is scrolled down must not close the drawer.
    const scrolledDown = stepQueueDrawerFromWheel('open', -40, {
      now: second.lastTransitionAt + 500,
      lastTransitionAt: second.lastTransitionAt,
      atScrollTop: false,
    })
    expect(scrolledDown.state).toBe('open')
    expect(scrolledDown.changed).toBe(false)

    // Scrolling up at the top closes the drawer.
    const closed = stepQueueDrawerFromWheel('open', -40, {
      now: second.lastTransitionAt + 500,
      lastTransitionAt: second.lastTransitionAt,
      atScrollTop: true,
    })
    expect(closed.state).toBe('closed')
    expect(closed.changed).toBe(true)
  })

  it('opens directly from closed when allowPeek is false', () => {
    const res = stepQueueDrawerFromWheel('closed', 40, { now: 1000, lastTransitionAt: 0, allowPeek: false })
    expect(res.state).toBe('open')
    expect(res.changed).toBe(true)
  })
})

describe('videoQueuePresentation', () => {
  it('uses direct 16:9 thumbnail when artwork is a YouTube video thumbnail', () => {
    const thumb = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg'
    const entry: PlaybackEntry = {
      source: 'youtube',
      song: { videoId: 'dQw4w9WgXcQ', title: 'Clip', artists: ['Artist'], album: null, artwork: thumb, duration: 200, videoType: 'OMV' },
    }
    const card = videoQueuePresentation(entry, youtubeTrack(thumb))
    expect(card.kind).toBe('video')
    expect(card.src).toBe(thumb)
    expect(card.videoId).toBe('dQw4w9WgXcQ')
  })

  it('uses cached counterpart video thumbnail for a YouTube song with a resolved match', () => {
    const cover = 'https://lh3.googleusercontent.com/cover=w544-h544'
    const entry: PlaybackEntry = {
      source: 'youtube',
      song: { videoId: 'song1234567', title: 'Song', artists: ['Artist'], album: 'Alb', artwork: cover, duration: 200, videoType: 'ATV' },
    }
    const card = videoQueuePresentation(entry, youtubeTrack(cover), { videoId: 'clip9876543', duration: 215, kind: 'counterpart' })
    expect(card.kind).toBe('video')
    expect(card.src).toBe('https://i.ytimg.com/vi/clip9876543/hqdefault.jpg')
    expect(card.videoId).toBe('clip9876543')
  })

  it('adapts local tracks and audio-only YouTube songs into audio fallback cards', () => {
    const localEntry: PlaybackEntry = { source: 'local', trackId: 'local-1' }
    const localCard = videoQueuePresentation(localEntry, localTrack())
    expect(localCard.kind).toBe('audio')
    expect(localCard.src).toBe('/api/artwork/abc.webp?size=512')
    expect(localCard.palette).toEqual(['#442266', '#111122'])

    const cover = 'https://lh3.googleusercontent.com/cover=w544-h544'
    const ytSongEntry: PlaybackEntry = {
      source: 'youtube',
      song: { videoId: 'atv12345678', title: 'Solo Audio', artists: ['Artist'], album: 'Alb', artwork: cover, duration: 190, videoType: 'ATV' },
    }
    const ytCard = videoQueuePresentation(ytSongEntry, youtubeTrack(cover), { videoId: null, duration: null, kind: null })
    expect(ytCard.kind).toBe('audio')
    expect(ytCard.src).toContain('/api/artwork/remote?url=')
  })

  it('falls back to audio presentation when a video thumbnail fails to load', () => {
    const thumb = 'https://i.ytimg.com/vi/broken12345/hqdefault.jpg'
    const entry: PlaybackEntry = {
      source: 'youtube',
      song: { videoId: 'broken12345', title: 'Broken', artists: ['Artist'], album: null, artwork: thumb, duration: 200, videoType: 'OMV' },
    }
    const card = videoQueuePresentation(entry, youtubeTrack(thumb), null, true)
    expect(card.kind).toBe('audio')
  })
})
