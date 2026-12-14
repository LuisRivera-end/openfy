import { describe, expect, it } from 'vitest'
import fixture from '../fixtures/video-scroll-contract.json'
import {
  VIDEO_SCROLL,
  isVideoQueueRevealed,
  videoGridColumns,
  videoQueueRevealOffset,
  videoQueueRevealThreshold,
  videoQueueToggleTarget,
  videoScrollProgress,
} from '../../shared/utils/video-scroll'

function num(value: number | string): number {
  return value === 'NaN' ? Number.NaN : Number(value)
}

describe('video-scroll contract', () => {
  it('matches contract constants', () => {
    expect(VIDEO_SCROLL).toEqual(fixture.constants)
  })

  it.each(fixture.progress)('videoScrollProgress: $name', ({ scrollOffset, viewportHeight, expected }) => {
    expect(videoScrollProgress(num(scrollOffset), viewportHeight)).toBeCloseTo(expected, 6)
  })

  it.each(fixture.revealThreshold)('videoQueueRevealThreshold: $name', ({ viewportHeight, expected }) => {
    expect(videoQueueRevealThreshold(viewportHeight)).toBe(expected)
  })

  it.each(fixture.isRevealed)('isVideoQueueRevealed: $name', ({ scrollOffset, viewportHeight, expected }) => {
    expect(isVideoQueueRevealed(scrollOffset, viewportHeight)).toBe(expected)
  })

  it.each(fixture.revealOffset)('videoQueueRevealOffset: $name', ({ viewportHeight, expected }) => {
    expect(videoQueueRevealOffset(viewportHeight)).toBe(expected)
  })

  it.each(fixture.toggleTarget)('videoQueueToggleTarget: $name', ({ scrollOffset, viewportHeight, expected }) => {
    expect(videoQueueToggleTarget(scrollOffset, viewportHeight)).toBe(expected)
  })

  it.each(fixture.gridColumns)('videoGridColumns: $name', ({ containerWidth, expected }) => {
    expect(videoGridColumns(containerWidth)).toBe(expected)
  })
})
