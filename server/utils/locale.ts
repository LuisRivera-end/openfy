import type { H3Event } from 'h3'
import type { LocaleId } from '../../shared/types/locale'
import { isLocaleId, resolveLocale, translate, translatePlural } from '../../shared/utils/locale'

function parseAcceptLanguage(header: string | undefined): string[] {
  if (!header) return []
  return header
    .split(',')
    .map(part => part.split(';')[0]?.trim() || '')
    .filter(Boolean)
}

export function getRequestLocale(event: H3Event): LocaleId {
  const explicit = getHeader(event, 'x-openfy-locale')
  if (isLocaleId(explicit)) return explicit
  const accept = parseAcceptLanguage(getHeader(event, 'accept-language'))
  return resolveLocale('system', accept)
}

export function tServer(event: H3Event, key: string, params?: Record<string, string | number>): string {
  return translate(getRequestLocale(event), key, params)
}

export function tpServer(event: H3Event, baseKey: string, count: number, params?: Record<string, string | number>): string {
  return translatePlural(getRequestLocale(event), baseKey, count, params)
}
