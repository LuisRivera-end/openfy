import { expect, it } from 'vitest'
import { bugReportUrl } from '../../shared/utils/bug-report'
import es from '../../shared/locales/es-MX.json'
import en from '../../shared/locales/en-US.json'

it.each(['Web', 'PWA'] as const)('prepares a %s email with only the release and the localized template', (platform) => {
  for (const { settings: { bugReport } } of [es, en]) {
    const url = new URL(bugReportUrl(platform, { version: '0.19.1', build: 42 }, bugReport.title, bugReport.questions))
    expect(url.protocol).toBe('mailto:')
    expect(url.pathname).toBe('leliezerrivera@gmail.com')
    expect([...url.searchParams]).toEqual([
      ['subject', `[Openfy · ${platform}] ${bugReport.title}`],
      ['body', `${platform} · Openfy 0.19.1 (42)\r\n\r\n${bugReport.questions.replaceAll('\n', '\r\n')}`],
    ])
  }
})
