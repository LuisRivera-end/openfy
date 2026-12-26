import { describe, expect, it } from 'vitest'
import fixture from '../fixtures/update-channel-contract.json'
import { offersRelease, type InstalledRelease } from '../../shared/utils/update-channel'

describe('update channel contract', () => {
  for (const item of fixture.cases) it(item.name, () => {
    expect(offersRelease(item.installed as InstalledRelease, item.candidate)).toBe(item.offered)
  })
})
