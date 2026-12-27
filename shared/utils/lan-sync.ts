import type { ManualSyncAddress, PairingPayload, PortableLocalEntry, SyncPreferences } from '../types/sync'

export const PAIRING_CODE_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ'
export const PAIRING_CODE_LENGTH = 8
export const PREFERRED_SYNC_PORT = 37421

const pairingCodePattern = /^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{8}$/
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const spkiPinPattern = /^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$/
const ipv4Pattern = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/
const manualAddressPattern = /^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$/

export function normalizePairingCode(input: string): string {
  return input.replace(/[\s-]+/g, '').toUpperCase()
}

export function isValidPairingCode(input: string): boolean {
  return pairingCodePattern.test(normalizePairingCode(input))
}

export function formatPairingCode(input: string): string {
  const normalized = normalizePairingCode(input)
  return normalized.length === PAIRING_CODE_LENGTH
    ? `${normalized.slice(0, 4)}-${normalized.slice(4)}`
    : normalized
}

export function isValidIpv4(ip: string): boolean {
  const match = ipv4Pattern.exec(ip)
  if (!match) return false
  for (let i = 1; i <= 4; i++) {
    const raw = match[i]!
    const value = Number(raw)
    if (value < 0 || value > 255 || String(value) !== raw) return false
  }
  return true
}

export function isPrivateIpv4(ip: string): boolean {
  const match = ipv4Pattern.exec(ip)
  if (!match || !isValidIpv4(ip)) return false
  const first = Number(match[1])
  const second = Number(match[2])
  return first === 10 || (first === 172 && second >= 16 && second <= 31) || (first === 192 && second === 168)
}

export function isValidPort(port: unknown): port is number {
  return typeof port === 'number' && Number.isInteger(port) && port >= 1 && port <= 65535
}

export function parsePairingPayload(text: string): PairingPayload | null {
  let raw: unknown
  try {
    raw = JSON.parse(text)
  } catch {
    return null
  }
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null
  const data = raw as Record<string, unknown>
  if (data.v !== 1) return null
  if (typeof data.id !== 'string' || !uuidPattern.test(data.id)) return null
  if (typeof data.name !== 'string') return null
  if (!Array.isArray(data.ips) || data.ips.length === 0 || !data.ips.every(ip => typeof ip === 'string' && isValidIpv4(ip))) return null
  if (!isValidPort(data.port)) return null
  if (typeof data.pin !== 'string' || !spkiPinPattern.test(data.pin)) return null
  if (typeof data.code !== 'string' || !isValidPairingCode(data.code)) return null
  return {
    v: 1,
    id: data.id,
    name: data.name,
    ips: [...data.ips],
    port: data.port,
    pin: data.pin,
    code: normalizePairingCode(data.code),
  }
}

export function buildPairingPayload(info: {
  id: string
  name: string
  ips: string[]
  port: number
  pin: string
  code: string
}): string {
  return JSON.stringify({
    v: 1,
    id: info.id,
    name: info.name,
    ips: info.ips,
    port: info.port,
    pin: info.pin,
    code: normalizePairingCode(info.code),
  })
}

export function parseManualAddress(input: string): ManualSyncAddress | null {
  const trimmed = input.trim()
  if (!trimmed) return null
  const match = manualAddressPattern.exec(trimmed)
  if (!match) return null
  const host = match[1]!
  if (!isValidIpv4(host)) return null
  const port = match[2] === undefined ? PREFERRED_SYNC_PORT : Number(match[2])
  if (!isValidPort(port)) return null
  return { host, port }
}

export function portableKey(hash: string): string {
  return `portable:${hash.toLowerCase()}`
}

export function toPortableEntry(track: {
  hash: string
  title: string
  artist: string
  album?: string | null
  durationMs?: number | null
  duration?: number | null
}): PortableLocalEntry {
  const durationMs = typeof track.durationMs === 'number'
    ? Math.round(track.durationMs)
    : track.durationMs === null
      ? null
      : typeof track.duration === 'number' && Number.isFinite(track.duration) && track.duration > 0
        ? Math.round(track.duration * 1000)
        : null
  return {
    source: 'portable',
    hash: track.hash.toLowerCase(),
    title: track.title,
    artist: track.artist,
    album: track.album || null,
    durationMs,
  }
}

export function mergeSyncPreferences(stored: SyncPreferences, incoming: SyncPreferences): SyncPreferences {
  return incoming.preferencesUpdatedAt > stored.preferencesUpdatedAt
    ? { ...incoming }
    : { ...stored }
}
