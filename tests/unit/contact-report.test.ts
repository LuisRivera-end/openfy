import { describe, expect, it } from 'vitest'
import * as rules from '../../shared/utils/contact-report'
import type { ContactArea, ContactKind, ContactLine } from '../../shared/utils/contact-report'
import fixture from '../fixtures/contact-report-contract.json'
import es from '../../shared/locales/es-MX.json'
import en from '../../shared/locales/en-US.json'

const lines = (value: string[][]) => value as unknown as ContactLine[]

describe('contact report contract', () => {
  it('keeps the shared values', () => {
    expect(rules.CONTACT_ADDRESS).toBe(fixture.address)
    expect(rules.MAX_MAILTO).toBe(fixture.maxMailto)
    expect(rules.MAX_LOG_CHARS).toBe(fixture.maxLogChars)
    expect(rules.CONTACT_PLATFORMS).toEqual(fixture.platforms)
    expect(rules.CONTACT_PLATFORMS).toContain('macOS')
    expect(Object.keys(rules.CONTACT_AREAS)).toEqual(fixture.areas)
    expect(rules.CONTACT_FREQUENCIES).toEqual(fixture.frequencies)
  })
  it('names every area and frequency in both languages', () => {
    for (const { settings: { contact } } of [es, en]) {
      expect(Object.keys(contact.areas)).toEqual(fixture.areas)
      expect(Object.keys(contact.frequencies)).toEqual(fixture.frequencies)
    }
    expect(es.settings.contact.areas).toEqual(rules.CONTACT_AREAS)
  })
  it.each(fixture.subject)('subject: $kind $area', item => {
    expect(rules.contactSubject(item.kind as ContactKind, item.area as ContactArea, item.platform, item.version, item.build)).toBe(item.result)
  })
  it.each(fixture.redact)('redact: $name', ({ input, output }) => {
    expect(rules.redactReport(input)).toBe(output)
    expect(rules.redactReport(output)).toBe(output)
  })
  it.each(fixture.message)('message', ({ fields, result }) => { expect(rules.contactMessage(lines(fields))).toBe(result) })
  it.each(fixture.errors)('recent errors', ({ input, result }) => { expect(rules.recentErrors(input)).toEqual(result) })
  it.each(fixture.tail)('tail of $limit', ({ input, limit, result }) => { expect(rules.tailLog(input, limit)).toBe(result) })
  it.each(fixture.report)('attached file', ({ subject, message, technical, logs, result }) => {
    expect(rules.contactReport(subject, message, lines(technical), lines(logs))).toBe(result)
  })
  it.each(fixture.mailto)('mailto: $name', ({ subject, message, technical, errors, url, truncated }) => {
    expect(rules.contactMailto(subject, message, lines(technical), errors)).toEqual({ url, truncated })
    expect(url.length).toBeLessThanOrEqual(fixture.maxMailto)
    expect(new URL(url).searchParams.get('body')).not.toContain('\ufffd')
  })
})
