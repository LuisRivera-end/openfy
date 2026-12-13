import { describe, expect, it } from 'vitest'
import {
  MIX_SCENE,
  mixDepth,
  mixDim,
  mixFrame,
  mixGrow,
  mixPair,
  mixPhaseSeconds,
  mixPortraitFrame,
  mixPortraitPair,
  mixPresents,
  mixStepClock,
  scaledBox,
  type MixBox,
} from '../../shared/utils/mix-scene'
import contract from '../fixtures/mix-scene-contract.json'

const tol = contract.tolerance

function expectClose(actual: number, expected: number, label: string) {
  expect(Math.abs(actual - expected), `${label}: expected ${expected}, got ${actual}`).toBeLessThanOrEqual(tol)
}

function expectBoxClose(actual: MixBox, expected: MixBox, label: string) {
  expectClose(actual.x, expected.x, `${label}.x`)
  expectClose(actual.y, expected.y, `${label}.y`)
  expectClose(actual.width, expected.width, `${label}.width`)
  expectClose(actual.height, expected.height, `${label}.height`)
}

describe('mix scene contract', () => {
  it('matches all pinned constants', () => {
    for (const [key, expected] of Object.entries(contract.constants)) {
      const actual = MIX_SCENE[key as keyof typeof MIX_SCENE]
      expectClose(actual, expected, `constants.${key}`)
    }
  })

  it.each(contract.phaseSeconds)('phaseSeconds($durationSec)', ({ durationSec, expected }) => {
    expectClose(mixPhaseSeconds(durationSec), expected, `phaseSeconds(${durationSec})`)
  })

  it.each(contract.presents)('presents($durationSec)', ({ durationSec, expected }) => {
    expect(mixPresents(durationSec)).toBe(expected)
  })

  it.each(contract.depth)('depth($gain)', ({ gain, expected }) => {
    expectClose(mixDepth(gain), expected, `depth(${gain})`)
  })

  it.each(contract.dim)('dim($gain)', ({ gain, expected }) => {
    expectClose(mixDim(gain), expected, `dim(${gain})`)
  })

  it.each(contract.grow)('grow($elapsedSec, $durationSec)', ({ elapsedSec, durationSec, expected }) => {
    expectClose(mixGrow(elapsedSec, durationSec), expected, `grow(${elapsedSec}, ${durationSec})`)
  })

  it.each(contract.pair)('pair $name', ({ name, stage, viewportWidth, expected }) => {
    const actual = mixPair(stage, viewportWidth)
    expectBoxClose(actual.left, expected.left, `pair[${name}].left`)
    expectBoxClose(actual.right, expected.right, `pair[${name}].right`)
    expectBoxClose(actual.bridge, expected.bridge, `pair[${name}].bridge`)
  })

  it.each(contract.frame)('frame $name', ({ name, elapsedSec, durationSec, slot, stage, viewportWidth, expected }) => {
    const actual = mixFrame(elapsedSec, durationSec, slot, stage, viewportWidth)
    expectBoxClose(actual.outgoing, expected.outgoing, `frame[${name}].outgoing`)
    expectClose(actual.outgoingOpacity, expected.outgoingOpacity, `frame[${name}].outgoingOpacity`)
    expectBoxClose(actual.incoming, expected.incoming, `frame[${name}].incoming`)
    expectClose(actual.incomingOpacity, expected.incomingOpacity, `frame[${name}].incomingOpacity`)
    expectClose(actual.beams, expected.beams, `frame[${name}].beams`)
    expectClose(actual.captions, expected.captions, `frame[${name}].captions`)
    expectClose(actual.fader, expected.fader, `frame[${name}].fader`)
    expectClose(actual.outgoingGain, expected.outgoingGain, `frame[${name}].outgoingGain`)
    expectClose(actual.incomingGain, expected.incomingGain, `frame[${name}].incomingGain`)
  })

  it.each(contract.stepClock)('stepClock $name', ({ name, previous, estimate, durationSec, dt, expected }) => {
    expectClose(mixStepClock(previous, estimate, durationSec, dt), expected, `stepClock[${name}]`)
  })

  it.each(contract.portraitPair)('portraitPair $name', ({ name, stage, viewportWidth, expected }) => {
    const actual = mixPortraitPair(stage, viewportWidth)
    expectBoxClose(actual.left, expected.left, `portraitPair[${name}].left`)
    expectBoxClose(actual.right, expected.right, `portraitPair[${name}].right`)
    expectBoxClose(actual.bridge, expected.bridge, `portraitPair[${name}].bridge`)
  })

  it.each(contract.portraitFrame)(
    'portraitFrame $name',
    ({ name, elapsedSec, durationSec, slot, stage, viewportWidth, expected }) => {
      const actual = mixPortraitFrame(elapsedSec, durationSec, slot, stage, viewportWidth)
      expectBoxClose(actual.outgoing, expected.outgoing, `portraitFrame[${name}].outgoing`)
      expectClose(actual.outgoingOpacity, expected.outgoingOpacity, `portraitFrame[${name}].outgoingOpacity`)
      expectBoxClose(actual.incoming, expected.incoming, `portraitFrame[${name}].incoming`)
      expectClose(actual.incomingOpacity, expected.incomingOpacity, `portraitFrame[${name}].incomingOpacity`)
      expectClose(actual.beams, expected.beams, `portraitFrame[${name}].beams`)
      expectClose(actual.captions, expected.captions, `portraitFrame[${name}].captions`)
      expectClose(actual.fader, expected.fader, `portraitFrame[${name}].fader`)
      expectClose(actual.outgoingGain, expected.outgoingGain, `portraitFrame[${name}].outgoingGain`)
      expectClose(actual.incomingGain, expected.incomingGain, `portraitFrame[${name}].incomingGain`)
    },
  )

  it('scales boxes about their centre and guards non-finite inputs', () => {
    expectBoxClose(scaledBox({ x: 100, y: 200, width: 400, height: 400 }, 0.5), { x: 200, y: 300, width: 200, height: 200 }, 'scaledBox')
    expect(mixPhaseSeconds(Number.NaN)).toBe(0)
    expect(mixPresents(Number.POSITIVE_INFINITY)).toBe(false)
    expect(mixStepClock(1, Number.NaN, 6, 0.016)).toBe(1)
    expect(mixStepClock(1, 2, 6, Number.NaN)).toBe(1)
    expect(mixGrow(Number.NaN, 6)).toBe(0)
  })
})
