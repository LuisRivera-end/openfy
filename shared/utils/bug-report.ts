export const BUG_REPORT_ADDRESS = 'leliezerrivera@gmail.com'

export function bugReportUrl(platform: 'Web' | 'PWA', release: { version: string, build: number }, title: string, questions: string) {
  const subject = `[Openfy · ${platform}] ${title}`
  const body = `${platform} · Openfy ${release.version} (${release.build})\n\n${questions}`.replace(/\r?\n/g, '\r\n')
  return `mailto:${BUG_REPORT_ADDRESS}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(body)}`
}
