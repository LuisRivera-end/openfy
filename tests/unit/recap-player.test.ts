import { execFileSync } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { RecapSummary } from '../../shared/types/recap'
import bridgeFixture from '../fixtures/recap-bridge-contract.json'
import { isHostMessage, isPlayerMessage } from '../../recap-player/src/bridge/protocol'
import { createWebViewHostAdapter } from '../../recap-player/src/bridge/webview-host'
import { buildStorySlides, contiguousTrackDwellMs } from '../../recap-player/src/core/format'
import { createRecapI18n } from '../../recap-player/src/core/i18n'
import { prepareIOSAudio } from '../../recap-player/src/share/media'
import { score } from '../../recap-player/src/engine/score'
import { buildSlideAnnouncement } from '../../recap-player/src/scenes'

const fixtureSummary = bridgeFixture.summary as unknown as RecapSummary

const REQUIRED_FONTS = [
  'anton.woff2',
  'Rubik[wght].ttf',
  'inter_regular.ttf',
  'inter_medium.ttf',
  'inter_semibold.ttf',
  'inter_bold.ttf',
  'nunito-900-latin.woff2',
  'nunito-900-latin-ext.woff2',
]

const ALLOWED_EXTERNAL_URL_PREFIXES = [
  'http://www.w3.org/2000/svg',
  'http://www.w3.org/1999/xhtml',
  'https://recap.openfy.local',
  // Static warning link bundled inside GSAP's nullTargetWarn helper (never fetched).
  'https://gsap.com',
]

describe('recap bridge protocol contract', () => {
  it('accepts every canonical hostToPlayer message from the fixture', () => {
    expect(bridgeFixture.protocolVersion).toBe(1)
    expect(bridgeFixture.hostToPlayer.length).toBeGreaterThan(0)
    for (const msg of bridgeFixture.hostToPlayer) {
      expect(isHostMessage(msg), JSON.stringify(msg)).toBe(true)
    }
  })

  it('accepts every canonical playerToHost message from the fixture', () => {
    expect(bridgeFixture.playerToHost.length).toBeGreaterThan(0)
    for (const msg of bridgeFixture.playerToHost) {
      expect(isPlayerMessage(msg), JSON.stringify(msg)).toBe(true)
    }
  })

  it('rejects malformed protocol payloads', () => {
    expect(isHostMessage({ protocol: 2, type: 'command', command: { type: 'next' } })).toBe(false)
    expect(isHostMessage({ protocol: 1, type: 'command', command: { type: 'seekSlide', index: '0', settled: true } })).toBe(false)
    expect(isHostMessage({ protocol: 1, type: 'audioState', started: true })).toBe(false)
    expect(isPlayerMessage({ protocol: 1, type: 'sharePng', requestId: 'x', mime: 'image/jpeg' })).toBe(false)
    expect(isPlayerMessage({ protocol: 1, type: 'close', reason: 'unknown' })).toBe(false)
    expect(isPlayerMessage(null)).toBe(false)
    const block = bridgeFixture.playerToHost.find(m => m.type === 'shareChunk')
    expect(isPlayerMessage({ ...block, offset: -1 })).toBe(false)
    expect(isPlayerMessage({ ...block, offset: 1.5 })).toBe(false)
    expect(isPlayerMessage({ ...block, base64: 'A'.repeat(524289) })).toBe(false)
  })
})

describe('messages a host must ignore', () => {
  const parse = (raw: string): unknown => { try { return JSON.parse(raw) } catch { return undefined } }
  it.each(bridgeFixture.invalidPlayerToHost.map(row => [row.name, row.message]))('%s', (_, message) => {
    expect(isPlayerMessage(parse(message!))).toBe(false)
  })
  it('accepts a chunk up to the shared limit only', () => {
    const chunk = (length: number) => ({ protocol: 1, type: 'shareChunk', requestId: '1-0', filename: 'a.gif', offset: 0, last: false, base64: 'A'.repeat(length) })
    expect(isPlayerMessage(chunk(bridgeFixture.maxChunkBase64))).toBe(true)
    expect(isPlayerMessage(chunk(bridgeFixture.maxChunkBase64 + 4))).toBe(false)
  })
})

describe('messages from the native host while the player starts and closes', () => {
  const pause = (paused: boolean) => ({ protocol: 1, type: 'setPaused', paused, reason: 'background' })
  function page() {
    const sent: string[] = []
    const win = { location: { origin: 'https://recap.openfy.local' }, OpenfyRecapHost: { postMessage: (text: string) => { sent.push(text) } } } as unknown as Window
    vi.stubGlobal('window', win)
    return { win, sent }
  }
  afterEach(() => { vi.unstubAllGlobals() })

  it('keeps early messages in order until the player listens, and drops malformed ones', () => {
    const { win } = page()
    const adapter = createWebViewHostAdapter()
    const receive = win.__OPENFY_RECAP__!.receive
    expect([receive(JSON.stringify(pause(true))), receive('{"protocol":1'), receive({ protocol: 2, type: 'setPaused', paused: true }), receive(pause(false))])
      .toEqual([true, false, false, true])
    const got: unknown[] = []
    adapter.onHostMessage(message => got.push(message))
    receive(pause(true))
    expect(got).toEqual([pause(true), pause(false), pause(true)])
  })
  it('neither receives nor sends after closing, even through a reference kept by the host', () => {
    const { win, sent } = page()
    const adapter = createWebViewHostAdapter()
    const got: unknown[] = []
    adapter.onHostMessage(message => got.push(message))
    const receive = win.__OPENFY_RECAP__!.receive
    adapter.dispose()
    expect(receive(pause(true))).toBe(false)
    adapter.send({ protocol: 1, type: 'ready' })
    expect(got).toEqual([])
    expect(sent).toEqual([])
    expect(win.__OPENFY_RECAP__).toBeUndefined()
  })
  it('closing the previous player leaves the new one connected', () => {
    const { win } = page()
    const previous = createWebViewHostAdapter()
    const current = createWebViewHostAdapter()
    const got: unknown[] = []
    current.onHostMessage(message => got.push(message))
    previous.dispose()
    expect(win.__OPENFY_RECAP__!.receive(pause(true))).toBe(true)
    expect(got).toEqual([pause(true)])
  })
})

describe('recap-player i18n and slide announcements', () => {
  it('interpolates and pluralizes for es-MX and en-US', () => {
    const es = createRecapI18n('es-MX')
    const en = createRecapI18n('en-US')

    expect(es.locale).toBe('es-MX')
    expect(en.locale).toBe('en-US')
    expect(es.t('recap.story.topArtistTitle')).toBe('Tu artista del año')
    expect(en.t('recap.story.topArtistTitle').length).toBeGreaterThan(0)
    expect(en.t('recap.story.topArtistTitle')).not.toBe('recap.story.topArtistTitle')

    expect(es.t('recap.story.topGenresTitle', { genre: 'Synth pop' })).toContain('Synth pop')
    expect(en.t('recap.story.topGenresTitle', { genre: 'Synth pop' })).toContain('Synth pop')

    expect(es.tp('recap.meta.day', 1)).not.toBe(es.tp('recap.meta.day', 5))
    expect(en.tp('recap.meta.day', 1)).not.toBe(en.tp('recap.meta.day', 5))
    expect(es.t('common.close')).not.toBe('common.close')
    expect(en.t('common.close')).not.toBe('common.close')
  })

  it('builds localized slide announcements for key scenes', () => {
    const i18n = createRecapI18n('es-MX')
    const slides = buildStorySlides(fixtureSummary)
    const byId = new Map(slides.map(slide => [slide.id, slide]))

    expect(buildSlideAnnouncement(fixtureSummary, byId.get('intro')!, i18n)).toContain('2026')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('minutes')!, i18n)).toContain('240')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topTrack')!, i18n)).toContain('Noche de Neón')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topTracks')!, i18n)).toContain('Noche de Neón')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topArtist')!, i18n)).toContain('Tu artista del año')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topArtists')!, i18n)).toContain('Tus 5 artistas del año')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topAlbum')!, i18n)).toContain('Tu disco del año')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topAlbums')!, i18n)).toContain('Tus 5 discos del año')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('topGenres')!, i18n)).toContain('Synth pop')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('hour')!, i18n)).toContain('21:00')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('streak')!, i18n)).toContain('9')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('discoveries')!, i18n)).toContain('7')
    expect(buildSlideAnnouncement(fixtureSummary, byId.get('summary')!, i18n)).toContain('2026')
  })
})

describe('Recap soundtrack and chapter timing', () => {
  it('prepares the exact native iOS cuts in order and stops if one song is unavailable', async () => {
    const parts = score(fixtureSummary).slice(0, 2)
    const job = { exportId: '123', signal: new AbortController().signal, progress: vi.fn() }
    const fetchClip = vi.fn(async (_url: string) => new Response('OK'))
    vi.stubGlobal('fetch', fetchClip)
    try {
      await prepareIOSAudio(job, parts)
      expect(fetchClip.mock.calls.map(([url]) => Object.fromEntries(new URL(url, 'https://app').searchParams)))
        .toEqual(parts.map((part, index) => ({
          key: part.trackKey, cue: String(part.cue), ms: String(Math.round(part.duration * 1000)),
          exportId: '123', index: String(index), count: '2',
        })))
      fetchClip.mockClear().mockResolvedValueOnce(new Response(null, { status: 404 }))
      await expect(prepareIOSAudio(job, parts)).rejects.toThrow('audio')
      expect(fetchClip).toHaveBeenCalledTimes(1)
    } finally {
      vi.unstubAllGlobals()
    }
  })

  it('keeps the same songs across each pair but changes the start point', () => {
    const summary = structuredClone(fixtureSummary)
    const lead = summary.top.tracks[0]!
    const alternative = { key: 'alternative', title: 'B', artist: 'Aura Solar', album: 'Otro', genres: ['Synth pop'], plays: 11 }
    summary.soundtrack = [
      alternative,
      { ...alternative, key: 'album', album: 'Horizonte', title: 'C', plays: 5 },
      { ...alternative, key: 'other', artist: 'Luz', title: 'D', plays: 19 },
    ]
    const chapters = score(summary)
    expect(chapters).toHaveLength(14)
    expect(chapters.map(chapter => chapter.trackKey).slice(0, 9)).toEqual([
      'other', 'other', lead.key, lead.key, 'alternative', 'alternative', 'album', 'album', 'alternative',
    ])
    for (const i of [0, 2, 4, 6]) expect(chapters[i]!.cue).not.toBe(chapters[i+1]!.cue)
    expect(chapters[12]!.trackKey).toBe(summary.discoveries.topNew[0]!.key)
    expect(chapters[13]!.trackKey).toBe(lead.key)
    expect(chapters[13]!.cue).not.toBe(chapters[2]!.cue)
    expect(chapters[13]!.start + chapters[13]!.duration).toBe(104.75)
  })

  it('omits unsupported chapters and does not renumber the remaining cue points', () => {
    const summary = structuredClone(fixtureSummary)
    summary.habits.favoriteHour = null
    summary.dataFrom = summary.from
    expect(score(summary).some(p => p.id === 'discoveries' || p.id === 'hour')).toBe(false)
    const track = { ...summary.top.tracks[0]!, key: 'outside-the-top', title: 'Giro', artist: 'Sol' }
    summary.highlight = { kind: 'obsession', track, previousPlays: 0, plays: 5, from: '2026-12-17', to: '2026-12-23' }
    const chapters = score(summary)
    expect(chapters.at(-2)).toMatchObject({ slot: 12, cue: 430, trackKey: track.key, label: 'Tu mayor obsesión' })
    expect(chapters.at(-1)).toMatchObject({ slot: 13, start: 89.65 })
    expect(buildSlideAnnouncement(summary, chapters.at(-2)!, createRecapI18n('es-MX')))
      .toBe('Tu mayor obsesión · Giro · Sol · De 0 a 5 reproducciones en una semana')
    summary.highlight.kind = 'loop'
    expect(score(summary).at(-2)).toMatchObject({ slot: 12, cue: 620, trackKey: track.key, label: 'Tu canción en bucle' })
    expect(buildSlideAnnouncement(summary, chapters.at(-2)!, createRecapI18n('es-MX')))
      .toBe('Tu canción en bucle · Giro · Sol · 5 veces seguidas')
    expect(isHostMessage({ protocol: 1, type: 'updateSummary', summary })).toBe(true)
    summary.highlight.plays = 2
    expect(isHostMessage({ protocol: 1, type: 'updateSummary', summary })).toBe(false)
  })
})

describe('recap-player format helpers', () => {
  it('builds all 14 slides including discoveries and sums contiguous track dwell', () => {
    const slides = buildStorySlides(fixtureSummary)
    expect(slides.map(slide => slide.id)).toEqual([
      'intro',
      'minutes',
      'topTrack',
      'topTracks',
      'topArtist',
      'topArtists',
      'topAlbum',
      'topAlbums',
      'topGenres',
      'hour',
      'weekday',
      'streak',
      'discoveries',
      'summary',
    ])

    const firstKey = slides[0]!.trackKey
    const firstBreak = slides.findIndex(slide => slide.trackKey !== firstKey || slide.dwellMs === null)
    const expectedContiguous = slides
      .slice(0, firstBreak)
      .reduce((sum, slide) => sum + (slide.dwellMs ?? 0), 0)
    expect(contiguousTrackDwellMs(slides, 0)).toBe(expectedContiguous)
    expect(contiguousTrackDwellMs(slides, slides.length - 1)).toBe(0)
  })
})

describe('build-recap-player standalone bundle', () => {
  it('builds self-contained assets, copies all fonts, and emits no external CDN URLs', () => {
    const tempDir = mkdtempSync(join(tmpdir(), 'openfy-recap-build-'))
    try {
      const scriptPath = resolve('scripts/build-recap-player.mjs')
      execFileSync(process.execPath, [scriptPath, tempDir], { stdio: 'pipe' })

      for (const file of ['index.html', 'recap-player.js', 'recap-player.css', 'NOTICE-recap.txt']) {
        const full = join(tempDir, file)
        expect(existsSync(full), `missing ${file}`).toBe(true)
        expect(statSync(full).size, `empty ${file}`).toBeGreaterThan(0)
      }

      for (const font of REQUIRED_FONTS) {
        const fontPath = join(tempDir, 'fonts', font)
        expect(existsSync(fontPath), `missing font ${font}`).toBe(true)
        expect(statSync(fontPath).size, `empty font ${font}`).toBeGreaterThan(0)
      }

      const urlPattern = /https?:\/\/[^\s"'`)<>]+/g
      for (const file of ['index.html', 'recap-player.css', 'recap-player.js']) {
        const contents = readFileSync(join(tempDir, file), 'utf8')
        const matches = contents.match(urlPattern) ?? []
        const disallowed = matches.filter(
          url => !ALLOWED_EXTERNAL_URL_PREFIXES.some(prefix => url.startsWith(prefix)),
        )
        expect(disallowed, `disallowed external URLs in ${file}`).toEqual([])
      }
    } finally {
      rmSync(tempDir, { recursive: true, force: true })
    }
  })
})
