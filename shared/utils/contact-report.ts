/** Contact email rules (bug report and suggestion). Pinned by tests/fixtures/contact-report-contract.json. */
export const CONTACT_ADDRESS = 'leliezerrivera@gmail.com'
/** Windows and Chromium drop external links over about 2000 characters. */
export const MAX_MAILTO = 1900
export const MAX_LOG_CHARS = 256 * 1024
const MAX_ERRORS = 5
const MAX_ERROR_CHARS = 160

export type ContactKind = 'bug' | 'idea'
export type ContactLine = readonly [label: string, value: string]

export const CONTACT_PLATFORMS = ['Web', 'PWA', 'Windows', 'Android', 'iOS', 'macOS'] as const
export type ContactPlatform = (typeof CONTACT_PLATFORMS)[number]

/** The subject stays in Spanish in every language so the recipient can filter it. */
export const CONTACT_AREAS = {
  playback: 'Reproducción', downloads: 'Descargas', lyrics: 'Letras', mixup: 'Mixup', sync: 'Sincronización',
  search: 'Búsqueda', appearance: 'Apariencia', updates: 'Actualizaciones', other: 'Otro',
} as const
export type ContactArea = keyof typeof CONTACT_AREAS
export const CONTACT_FREQUENCIES = ['always', 'sometimes', 'once'] as const

const REDACTIONS: readonly (readonly [RegExp, string])[] = [
  [/https?:\/\/[^\s"'<>)\]\\]*googlevideo\.com[^\s"'<>)\]\\]*/gi, 'https://<googlevideo>'],
  [/(https?:\/\/)[^\s/@"'<>\\]+@/gi, '$1'],
  [/(https?:\/\/[^\s"'<>)\]?#\\]+)[?#](?!<)[^\s"'<>)\]\\]*/gi, '$1?<redacted>'],
  [/Bearer[ \t]+[A-Za-z0-9._~+/=-]+/gi, 'Bearer <redacted>'],
  [/\b(sig|signature|token|key|password|secret|cookie|authorization)(["\\]*[ \t]*[=:][ \t]*["\\]*)[^\s&,;"'<>)\]\\}]+/gi, '$1$2<redacted>'],
  [/[A-Z0-9._%+-]+@[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.[A-Z]{2,}\b/gi, '<email>'],
  [/((?:[A-Z]:)?[\\/]+(?:Users|home)[\\/]+)(?:[^\\/"'\r\n:<>|]+(?=[\\/])|[^\\/\s"':<>|]+)/gi, '$1<user>'],
  [/\b[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.(?:ts\.net|local)\b/gi, '<host>'],
  [/(?<![\d.])(?!127\.0\.0\.1(?!\d))(?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(?![\d.]*\d)/g, '<ip>'],
  [/(?<![\w:])(?:fe80|f[cd][0-9a-f]{2}|2[0-9a-f]{3}):[0-9a-f:]*[0-9a-f](?:%\w+)?/gi, '<ip>'],
]

/** Removes signed links, credentials, addresses and the account name from a log. */
export const redactReport = (text: string) =>
  REDACTIONS.reduce((result, [pattern, replacement]) => result.replace(pattern, replacement), text)

export const contactSubject = (kind: ContactKind, area: ContactArea, platform: string, version: string, build: string) =>
  ['[Openfy] ' + (kind === 'bug' ? 'Error' : 'Mejora'), ...(kind === 'bug' ? [CONTACT_AREAS[area]] : []), `${platform} ${version} (${build})`].join(' · ')

/** Answers under their questions; unanswered questions are left out. */
export const contactMessage = (fields: readonly ContactLine[]) =>
  fields.filter(([, value]) => value.trim()).map(([label, value]) => `${label}\n${value.trim()}`).join('\n\n')

const technicalText = (technical: readonly ContactLine[]) =>
  technical.filter(([, value]) => value.trim()).map(([label, value]) => `${label}: ${value.trim()}`).join('\n')

/** Keeps the end of a long log, starting on a whole line. */
export function tailLog(text: string, limit = MAX_LOG_CHARS) {
  if (text.length <= limit) return text
  const tail = text.slice(-limit)
  return tail.slice(tail.indexOf('\n') + 1)
}

/** The last failures of a log, for the summary inside the email. */
export const recentErrors = (text: string) => text.split(/\r?\n/)
  .filter(line => line.includes('"outcome":"failed"') || / [EW]\/[\w.]+: /.test(line)).slice(-MAX_ERRORS)
  .map(line => Array.from(redactReport(line.trim())).slice(0, MAX_ERROR_CHARS).join(''))

/** The attached file. */
export const contactReport = (subject: string, message: string, technical: readonly ContactLine[], logs: readonly ContactLine[]) =>
  [subject, message, technicalText(technical), ...logs.map(([title, text]) => `--- ${title} ---\n${text.trim() || '-'}`)]
    .filter(Boolean).join('\n\n') + '\n'

const encode = (text: string) =>
  encodeURIComponent(text).replace(/[!'()*]/g, char => '%' + char.charCodeAt(0).toString(16).toUpperCase())

/** Drops the oldest errors first and then the end of the message until the draft fits. */
export function contactMailto(subject: string, message: string, technical: readonly ContactLine[], errors: readonly string[]) {
  const link = (text: string, lines: readonly string[]) => `mailto:${CONTACT_ADDRESS}?subject=${encode(subject)}&body=${encode(
    [text, technicalText(technical), lines.join('\n')].filter(Boolean).join('\n\n').replace(/\r?\n/g, '\r\n'))}`
  let kept = [...errors]
  while (kept.length && link(message, kept).length > MAX_MAILTO) kept = kept.slice(1)
  const full = link(message, kept)
  if (full.length <= MAX_MAILTO) return { url: full, truncated: false }
  const characters = Array.from(message)
  let low = 0, high = characters.length
  while (low < high) {
    const middle = Math.ceil((low + high) / 2)
    if (link(characters.slice(0, middle).join('') + '…', []).length <= MAX_MAILTO) low = middle
    else high = middle - 1
  }
  return { url: link(characters.slice(0, low).join('') + '…', []), truncated: true }
}
