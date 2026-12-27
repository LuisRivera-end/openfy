import { describe, expect, it } from 'vitest'
import { mixDescribe, mixSeconds, type MixDescribeInput } from '../../shared/utils/mix-scene'
import contract from '../fixtures/mix-describe-contract.json'

describe('mix describe contract', () => {
  it.each(contract.cases)('mixDescribe: $name', ({ input, expected }) => {
    expect(mixDescribe(input as MixDescribeInput)).toEqual(expected)
  })

  it.each(contract.seconds)('mixSeconds($seconds) -> $expected', ({ seconds, expected }) => {
    expect(mixSeconds(seconds)).toBe(expected)
  })

  it('guards non-finite seconds and missing optional fields', () => {
    expect(mixSeconds(Number.NaN)).toBe('0.0')
    expect(mixSeconds(Number.NEGATIVE_INFINITY)).toBe('0.0')
    expect(mixDescribe({ mode: 'automix', durationSec: 6 })).toEqual({
      label: 'automix',
      figure: { kind: 'seconds' },
      note: { kind: 'automix' },
      countdown: true,
    })
  })
})
