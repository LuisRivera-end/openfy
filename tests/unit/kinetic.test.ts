import { describe, expect, it } from 'vitest'
import contract from '../fixtures/kinetic-lyrics-contract.json'
import type { LyricsLine } from '../../shared/types/lyrics'
import {
  BIG_PICTURE_SCENES, bigPictureStyle, fnv1a, interpolateWords, kineticStack, kineticWords, sceneAt, sceneSections,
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

  it('never puts two boxes in a row', () => {
    for (const song of contract.songs) {
      song.words.forEach((word, i) => expect(word.style === 'box' && song.words[i - 1]?.style === 'box').toBe(false))
    }
  })
})
