import type { YouTubeSong } from '../../shared/types/music'
export const audiences = ['everyone','members','followers','friends','selected','onlyMe'] as const
export type Audience = typeof audiences[number]
export const signals = ['online','now','last'] as const
export type Signal = typeof signals[number]
export type Policy = { audience: Audience, selected: string[] }
export type Privacy = Record<Signal, Policy>
export const hidden = (): Policy => ({ audience: 'onlyMe', selected: [] })
export const privateSignals = (): Privacy => ({ online: hidden(), now: hidden(), last: hidden() })
export const SIX_HOURS = 21_600_000
export const DAY = 86_400_000
export const PRESENCE_MS = 125_000
export const ENCOUNTER_MS = 90_000
export const ACTIVITY_BUDGET = 58_000
export const REFRESH_MS = 45_000
export const FRIENDS_MS = 30_000
export const HEARTBEAT_MS = 90_000
export function activityPace(writes: number) {
  if (writes >= ACTIVITY_BUDGET * .9) return { heartbeatMs: 0, friendsMs: 120_000 }
  if (writes >= ACTIVITY_BUDGET * .7) return { heartbeatMs: 105_000, friendsMs: 60_000 }
  return { heartbeatMs: HEARTBEAT_MS, friendsMs: FRIENDS_MS }
}
export type SearchMode = 'name'|'exact'|'hidden'
export type Effect = 'still'|'pulse'|'aurora'|'drift'|'waves'
export type Mood = { color: string, effect: Effect, speed: number, intensity: number }
export const initialMood = (): Mood => ({ color: '#2db997', effect: 'aurora', speed: 1, intensity: 65 })
export type Visibility = 'public'|'private'
export type Graph = {
  followers: string[], following: string[], incoming: string[], outgoing: string[], blocked: string[], blockedBy: string[]
}
export const emptyGraph = (): Graph => ({ followers: [], following: [], incoming: [], outgoing: [], blocked: [], blockedBy: [] })
export type Owner = Graph & { id: string, visibility: Visibility, suspended: boolean }
export function relationship(owner: Owner, viewer?: string) {
  const self = owner.id === viewer
  const blocked = !!viewer && (owner.blocked.includes(viewer) || owner.blockedBy.includes(viewer))
  const follower = !!viewer && owner.followers.includes(viewer)
  const follows = !!viewer && owner.following.includes(viewer)
  return { self, blocked, follower, follows, friend: follower && follows,
    requested: !!viewer && owner.incoming.includes(viewer), requestedMe: !!viewer && owner.outgoing.includes(viewer),
    available: !owner.suspended && !blocked, approved: self || owner.visibility === 'public' || follower }
}
export function permits(owner: Owner, viewer: string | undefined, rule: Policy): boolean {
  const rel = relationship(owner, viewer)
  if (!rel.available) return false
  if (rel.self) return true
  if (!rel.approved) return false
  switch (rule.audience) {
    case 'everyone': return true
    case 'members': return !!viewer
    case 'followers': return rel.follower
    case 'friends': return rel.friend
    case 'selected': return !!viewer && rule.selected.includes(viewer)
    default: return false
  }
}
export type CopyPolicy = 'readers'|'members'|'none'
export type ListPolicy = Policy & { listed: boolean, copy: CopyPolicy, follow: boolean }
export function canCopy(owner: Owner, viewer: string | undefined, rule: ListPolicy) {
  return permits(owner, viewer, rule) && (rule.copy === 'readers' || (rule.copy === 'members' && !!viewer))
}
export type MediaKind = 'avatar'|'banner'
export type MediaMode = 'full'|'light'|'tap'|'poster'|'none'
export type MediaRef = { id: string, frames: number, fps: number, width: number, height: number, bytes: number }
export type ProfileBase = {
  anthem?: import('../shared/anthem').Anthem
  id: string, handle: string, name: string, bio: string, visibility: Visibility,
  avatar?: MediaRef, banner?: MediaRef, mood?: Mood, followerCount: number, followingCount: number,
}
export type VisibleProfile = ProfileBase & {
  rel: ReturnType<typeof relationship>, online?: boolean, activeUntil?: number, now?: YouTubeSong, last?: { song: YouTubeSong, at: number },
  lists?: PublicationSummary[], version: number
}
// A profile may remain on screen across a network outage or a delayed poll. Apply the
// same time bounds as the service, without extending them when a view is reopened.
export function liveProfile(p: VisibleProfile, now: number): VisibleProfile {
  const away = !!(p.online || p.now) && (!p.activeUntil || p.activeUntil <= now)
  const expired = !!p.last && p.last.at + DAY <= now
  if (!away && !expired) return p
  return { ...p, ...(away && { online: undefined, activeUntil: undefined, now: undefined }),
    ...(expired && { last: undefined }) }
}
export type PublicationSummary = {
  firstVideo?: string
  id: string, name: string, owner: string, version: number, count: number,
  following: boolean, canCopy: boolean, canFollow: boolean, source?: string, fingerprint?: string, rule?: ListPolicy
  compact?: boolean
}
export type Publication = PublicationSummary & { songs: YouTubeSong[], rule?: ListPolicy, source?: string }
export type PlaylistResponse = PublicationSummary & { songs?: YouTubeSong[], unchanged?: boolean, order?: string[] }
export const PLAYLIST_CHECK_MS = 0
export const LIVE = { protocol: 1, pingMs: 50_000, graceMs: 12_000, maxRetryMs: 60_000, maxTrackMs: 3_600_000, unknownMs: 300_000 } as const
export function presenceWindow(duration: unknown, position: unknown) {
  if (typeof duration !== 'number' || !Number.isFinite(duration) || duration <= 0) return LIVE.unknownMs
  const start = typeof position === 'number' && Number.isFinite(position) ? Math.max(0, position) : 0
  return Math.min(LIVE.maxTrackMs, Math.max(1000, Math.ceil((duration - start) * 1000)))
}
// Group private library edits. A published playlist or an open Friends view uses soonMs.
export const BACKUP = { soonMs: 1400, idleMs: 90_000, maxMs: 300_000 } as const
export const PLAYLIST_CACHE_ENTRIES = 6
export const PLAYLIST_CACHE_TRACKS = 10_000
export type PrivateSession = { origin: string, boot: string, until: number }
export type SelfProfile = VisibleProfile & {
  privacy: Privacy, search: SearchMode, home: boolean, discover: boolean, moderator: boolean,
  incoming: string[], following: string[], followers: string[], blocked: { id: string, handle: string }[],
  subscriptions: string[], privateUntil: number, device: string, activityEnabled: boolean,
  pendingMedia: MediaKind[], mode: Protection, libraryRev: number, epoch: number,
  audienceNames?: Record<string, string>, googleLinked?: boolean
}
export type Protection = 'automatic'|'advanced'
export type MediaBudget = {
  used: number, reserved: number, pending: number, viewsLeft: number, limit: number
}
export function mediaMode(b: MediaBudget): MediaMode {
  const room = b.limit - b.used - b.reserved - b.pending
  if (room <= 0) return 'none'
  const price = room / Math.max(b.viewsLeft, 1)
  if (price >= 1_000_000) return 'full'
  if (price >= 600_000) return 'light'
  if (price >= 200_000) return 'tap'
  if (price >= 100_000) return 'poster'
  return 'none'
}
export function activePrivate(s: PrivateSession | undefined, now: number) { return !!s && s.until > now }
export function restartEnds(s: PrivateSession | undefined, device: string, boot: string) {
  return !!s && s.origin === device && s.boot !== boot
}
export function changeEdge(owner: Graph, field: keyof Graph, id: string, add: boolean) {
  owner[field] = owner[field].filter(item => item !== id)
  if (add) owner[field].push(id)
}
export function sever(a: Graph & { id: string }, b: Graph & { id: string }) {
  for (const field of ['followers','following','incoming','outgoing'] as const) {
    changeEdge(a, field, b.id, false)
    changeEdge(b, field, a.id, false)
  }
}
