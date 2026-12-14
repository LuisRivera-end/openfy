import { describe, expect, it } from 'vitest'
import contract from '../fixtures/kinetic-lyrics-contract.json'
import lyricIcons from '../../shared/lyric-icons.json'
import type { LyricsLine } from '../../shared/types/lyrics'
import {
  BIG_PICTURE_SCENES, LYRIC_ICONS, LYRIC_ICON_TERMS, bigPictureStyle, fnv1a, interpolateWords, kineticStack, kineticWords, lyricIcon, normalizeLyricToken, sceneAt, sceneSections,
} from '../../shared/utils/kinetic'

describe('kinetic lyrics contract', () => {
  it('pins the constants', () => {
    expect(BIG_PICTURE_SCENES).toEqual(contract.constants)
  })

  it('falls back to the classic style', () => {
    for (const { input, expected } of contract.styles) expect(bigPictureStyle(input)).toBe(expected)
  })

  it('hashes UTF-8 with FNV-1a', () => {
    for (const { input, expected } of contract.hashes) expect(fnv1a(input)).toBe(expected)
  })

  it('interpolates words without timing and keeps real ones', () => {
    for (const { line, nextTime, expected } of contract.interpolation) {
      expect(interpolateWords(line as LyricsLine, nextTime)).toEqual(expected)
    }
  })

  it('builds words, stacks and sections', () => {
    for (const song of contract.songs) {
      const words = kineticWords(structuredClone(song.lines) as LyricsLine[], song.trackId)
      expect(words).toEqual(song.words)
      const sections = sceneSections(words, song.trackId)
      expect(sections).toEqual(song.sections)
      for (const stack of song.stacks) {
        const actual = kineticStack(words, stack.position)
        const pick = (word: typeof actual.current) => word && { line: word.line, word: word.word }
        expect({ position: stack.position, prev: pick(actual.prev), current: pick(actual.current), next: pick(actual.next), progress: Math.round(actual.progress * 1000) / 1000 })
          .toEqual(stack)
      }
      for (const scene of song.scenes) expect(sceneAt(sections, scene.position).index).toBe(scene.section)
    }
  })

  it('uses one section without lyrics', () => {
    expect(sceneSections([], contract.emptySong.trackId)).toEqual(contract.emptySong.sections)
  })

  it('never puts two boxes or two icons in a row', () => {
    for (const song of contract.songs) {
      song.words.forEach((word, i) => {
        expect(word.style === 'box' && song.words[i - 1]?.style === 'box').toBe(false)
        expect(word.style === 'icon' && song.words[i - 1]?.style === 'icon').toBe(false)
      })
    }
  })

  it('matches every semantic lyric icon cleanly without random icons on unrelated words', () => {
    expect(Object.keys(lyricIcons).sort()).toEqual([...LYRIC_ICONS].sort())
    for (const key of LYRIC_ICONS) {
      const entry = lyricIcons[key]
      expect(entry.paths.length).toBeGreaterThan(0)
      expect(typeof entry.tilt).toBe('number')
    }
    const seen = new Set<string>()
    for (const [icon, terms] of Object.entries(LYRIC_ICON_TERMS)) {
      for (const term of terms) {
        expect(seen.has(term)).toBe(false)
        seen.add(term)
        expect(lyricIcon(term)).toBe(icon)
      }
    }
    expect(normalizeLyricToken("«Star's!»")).toBe('star')
    expect(normalizeLyricToken('¡Corazón!')).toBe('corazon')
    expect(lyricIcon('missing')).toBeNull()
    expect(lyricIcon('stars')).toBe('star')
    const words = kineticWords([
      { time: 1, text: "I'm missing my stars" },
      { time: 3, text: 'love love fire' },
    ], 'test:track')
    expect(words.map(w => [w.text, w.style, w.icon ?? null])).toEqual([
      ["I'm", words[0]!.style, null],
      ['missing', words[1]!.style, null],
      ['my', words[2]!.style, null],
      ['stars', 'icon', 'star'],
      ['love', 'accent', null],
      ['love', 'icon', 'heart'],
      ['fire', 'accent', null],
    ])
    expect(words[1]!.style).not.toBe('icon')
  })
})
