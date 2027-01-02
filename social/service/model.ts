import type { YouTubeSong } from '../../shared/types/music'
import { array, cleanText, record } from '../shared/catalog'
import { audiences, type Owner, type Policy, type Privacy, type ListPolicy, type MediaRef, type SearchMode, type PrivateSession, type Protection, type Mood, type MediaKind } from '../shared/policy'
import { requireThat, unavailable, type Transaction } from './storage'

const HOUR = 3_600_000
// Round the cleanup time, not the visible lifetime. Consecutive songs then share the
// same index entry. Readers always compare the exact timestamps inside the document.
export const retention = (until: number) => Math.ceil(until / HOUR) * HOUR

export interface Account extends Owner {
  anthem?: import('../shared/anthem').Anthem
  handle: string, name: string, bio: string, version: number, epoch: number,
  search: SearchMode, discover: boolean, home: boolean, privacy: Privacy, mood: Mood,
  avatar?: MediaRef, banner?: MediaRef, pending: Partial<Record<MediaKind, string>>,
  privateSession?: PrivateSession, mode: Protection, libraryRev: number, subscriptions: string[],
  ops?: [id: string, hash: string, until: number][]
  identities: string[], googleLinked?: boolean, devices: string[], publications: string[], created: number
}
export interface Device {
  owner: string, id: string, secret: string, name: string, expires: number,
  created: number, enabled: boolean, boot: string, sequence: number, verified: number
}
export interface Activity {
  owner: string, device: string, onlineUntil: number, now?: YouTubeSong, last?: { at: number, song: YouTubeSong }, event?: string
  // Last accepted order per device and launch. Avoids a second row for each song.
  marks?: Record<string, [boot: string, sequence: number]>
}
export interface SharedList {
  owner: string, id: string, source: string, name: string, version: number, rule: ListPolicy, fingerprint: string
  // Legacy documents keep inline songs until their next owner-authorized publication.
  songs?: YouTubeSong[]
  tracks?: (string | YouTubeSong)[]
  changed?: Record<string, number>
  contentVersion?: number
  compactSince?: number
}
export type ListMetadata = Omit<SharedList, 'songs'|'tracks'|'changed'> & { count: number, firstVideo?: string }
export interface Invitation {
  owner: string, id: string, type: 'near'|'invite', expires: number, opened: number, redeemed?: boolean
}
export interface Report {
  id: string, owner: string, reporter?: string, kind: 'avatar'|'banner'|'profile'|'playlist', reason: string,
  target: string, version: string, text: string, created: number, status: 'open'|'removed'|'dismissed'|'suspended'|'approved', priority: number, decision?: string,
  automatic?: boolean
}
export interface Identity {
  uid: string, verified: boolean, googleLinked?: boolean
}
export interface Provider {
  authenticate(body: Body, tx: Transaction): Promise<Identity>
  remove?(uid: string, body: Body): Promise<void>
}
export interface Notice {
  kind: 'activity'|'access'|'account'|'list'
  users: string[]
  lists: string[]
  privacy?: boolean
  // Only what the account shows changed. Watchers receive it without reading the profile again.
  presence?: boolean
  // Only the people named in users are affected. Other friends keep the same access.
  pair?: boolean
  actor?: string
}
export interface Settings {
  notify?: (event: Notice) => Promise<void>
  operator?: string, origin: string, local?: Provider,
  firebaseKey?: string, firebaseProject?: string, googleId?: string, googleSecret?: string, googleManaged?: boolean,
  transferBytes?: number, storageBytes?: number, disable?: string[], ip?: string, now?: number
}
export type Body = Record<string, unknown>
export interface Context {
  tx: Transaction, settings: Settings, account?: Account, device?: Device, admin: boolean,
  now: number, body: Body, action: string, afterCommit?: () => Promise<unknown>
}
export type Identified = Context & { account: Account, device: Device }
export function signed(ctx: Context): asserts ctx is Identified {
  requireThat(ctx.account && ctx.device, 'session', 'Inicia sesión para continuar.', 401)
}
export function strictId(v: unknown) {
  requireThat(typeof v === 'string' && /^[\da-f]{32}$/.test(v))
  return v
}
export function token(n = 16) {
  return Array.from(crypto.getRandomValues(new Uint8Array(n)), v => v.toString(16).padStart(2, '0')).join('')
}
export async function digest(value: string) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value))
  return Array.from(new Uint8Array(buf), b => b.toString(16).padStart(2, '0')).join('')
}
export function policy(value: unknown): Policy {
  const v = record(value)
  const audience = audiences.find(x => x === v.audience)
  requireThat(audience)
  const selected = audience === 'selected' ? Array.from(new Set(array(v.selected).map(strictId))) : []
  requireThat(selected.length <= 250)
  return { audience, selected }
}
export function listPolicy(value: unknown): ListPolicy {
  const raw = record(value)
  requireThat(raw.copy === 'none' || raw.copy === 'readers' || raw.copy === 'members')
  return { ...policy(value), listed: raw.listed === true, follow: raw.follow === true, copy: raw.copy }
}
export function save(tx: Transaction, a: Account) {
  a.version++
  tx.put('user:' + a.id, a, { owner: a.id,
    search: !a.suspended && a.search === 'name' ? a.handle + '\n' + a.name.toLowerCase() : undefined })
}
export async function getAccount(tx: Transaction, id: unknown): Promise<Account> {
  const account = await tx.get<Account>('user:' + strictId(id))
  if (!account || account.suspended) throw unavailable()
  return account
}
export function handleOf(v: unknown) {
  const name = cleanText(v, 128).toLowerCase().replace(/^@/, '')
  requireThat(/^[a-z0-9_]{3,24}$/.test(name), 'handle', 'Usa entre 3 y 24 letras, números o guiones bajos para tu usuario.')
  return name
}
export function checkName(v: unknown, length: number) {
  const name = cleanText(v, length)
  requireThat(!!name, 'name', 'Escribe un nombre.')
  return name
}
export function validSessionError() { requireThat(false, 'session', 'La sesión ha caducado. Vuelve a iniciar sesión.', 401) }
export function deviceKey(d: Device) { return 'device:' + d.id }
export function saveDevice(tx: Transaction, d: Device) {
  tx.put(deviceKey(d), d, { owner: d.owner, expires: d.expires })
}
export function sequenceOf(d: Device, activity?: Activity) {
  const mark = activity?.marks?.[d.id]
  return mark?.[0] === d.boot ? Math.max(mark[1], d.sequence) : d.sequence
}
// Forget the songs but keep the order marks. A delayed message from the same
// launch must not restore a selection that was hidden in the meantime.
export async function clearActivity(tx: Transaction, a: Account) {
  const key = 'activity:' + a.id
  const previous = await tx.get<Activity>(key)
  if (previous) tx.put(key, { owner: a.id, device: previous.device, onlineUntil: 0, marks: previous.marks } satisfies Activity,
    { owner: a.id, expires: retention(tx.now + HOUR) })
}
export function mayReview(a: Account | undefined, s: Settings) {
  return !!a && !!s.operator && a.identities.includes(s.operator)
}
