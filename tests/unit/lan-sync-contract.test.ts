import { createHash } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import {
  PAIRING_CODE_ALPHABET,
  PAIRING_CODE_LENGTH,
  PREFERRED_SYNC_PORT,
  buildPairingPayload,
  formatPairingCode,
  isValidPairingCode,
  mergeSyncPreferences,
  normalizePairingCode,
  parseManualAddress,
  parsePairingPayload,
  portableKey,
  toPortableEntry,
} from '../../shared/utils/lan-sync'
import fixture from '../fixtures/lan-sync-contract.json'

describe('LAN sync shared contract', () => {
  it('fixes service constants', () => {
    expect(fixture.preferredPort).toBe(PREFERRED_SYNC_PORT)
    expect(fixture.pairingCode.alphabet).toBe(PAIRING_CODE_ALPHABET)
    expect(fixture.pairingCode.length).toBe(PAIRING_CODE_LENGTH)
  })

  it('normalizes, formats and validates pairing codes', () => {
    for (const item of fixture.pairingCode.normalize) {
      expect(normalizePairingCode(item.input)).toBe(item.output)
      expect(isValidPairingCode(item.input)).toBe(true)
    }
    for (const item of fixture.pairingCode.format) {
      expect(formatPairingCode(item.input)).toBe(item.output)
    }
    for (const invalid of fixture.pairingCode.invalid) {
      expect(isValidPairingCode(invalid)).toBe(false)
    }
  })

  it('computes SPKI certificate pins consistently', () => {
    for (const testCase of fixture.pin.cases) {
      const der = Buffer.from(testCase.spkiDerBase64, 'base64')
      const pin = createHash('sha256').update(der).digest('base64')
      expect(pin).toBe(testCase.pin)
    }
  })

  it('parses valid QR payloads and rejects invalid ones', () => {
    for (const testCase of fixture.qrPayload.valid) {
      const parsed = parsePairingPayload(testCase.text)
      expect(parsed).toEqual(testCase.parsed)
      const rebuilt = buildPairingPayload(parsed!)
      expect(parsePairingPayload(rebuilt)).toEqual(testCase.parsed)
    }
    for (const testCase of fixture.qrPayload.invalid) {
      expect(parsePairingPayload(testCase.text), testCase.reason).toBeNull()
    }
  })

  it('parses manual IPv4[:port] addresses and rejects invalid inputs', () => {
    for (const testCase of fixture.manualAddress.valid) {
      expect(parseManualAddress(testCase.input)).toEqual({ host: testCase.host, port: testCase.port })
    }
    for (const invalid of fixture.manualAddress.invalid) {
      expect(parseManualAddress(invalid), invalid).toBeNull()
    }
  })

  it('builds portable local entries without paths or ids', () => {
    for (const testCase of fixture.portableEntry.cases) {
      const portable = toPortableEntry(testCase.track)
      expect(portable).toEqual(testCase.portable)
      expect(Object.keys(portable).sort()).toEqual(['album', 'artist', 'durationMs', 'hash', 'source', 'title'])
      expect(portableKey(portable.hash)).toBe(testCase.key)
    }
  })

  it('merges preferences with last-write-wins and stored tie-breaker', () => {
    for (const testCase of fixture.preferences.cases) {
      expect(mergeSyncPreferences(testCase.stored, testCase.incoming)).toEqual(testCase.result)
    }
  })
})
