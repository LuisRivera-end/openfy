import { shallowReactive } from 'vue'
import { catalog, emptyCatalog, isUuid, portableSong, type ListConflict } from '../shared/catalog'
import { DAY, FRIENDS_MS, HEARTBEAT_MS, PLAYLIST_CHECK_MS, REFRESH_MS, liveProfile, type PlaylistResponse, type PublicationSummary, type SelfProfile, type VisibleProfile, type Protection } from '../shared/policy'
import { PlaylistCache } from './playlist-cache'
import { randomId } from '../shared/vault'
import { Backup } from './backup'
import { BrowserRun } from './browser-run'
import { updateInvites } from './near'
import { errorMessage, type Host, type Playback } from './host'
import { erase, purge, readSecure, writeSecure } from './storage'
import { accountScope, serviceOrigin, SocialError, Transport, type Configuration, type Login } from './transport'

export type Status = { version: number, libraryRev: number, epoch: number, privateUntil: number, enabled: boolean,
  mode: Protection, now: number, mayShowDiscord: boolean, renewBy: number, sequence: number,
  heartbeatMs?: number, friendsMs?: number, pausedUntil?: number, friends?: VisibleProfile[] }
export interface DeviceItem { id: string, name: string, enabled: boolean, created: number }
const sessionKey = 'active-session'
export const officialOrigin = 'https://openfy-social.openfy.workers.dev'
type Saved = { origin: string, login: Login, boot: string, pending?: boolean, discovery?: boolean }
export class SocialController {
  state = shallowReactive({
    ready: false, busy: false, active: false, me: undefined as SelfProfile | undefined,
    friends: [] as VisibleProfile[], local: emptyCatalog(), cloud: emptyCatalog(),
    error: '', sync: '', notice: '', locked: false, privateUntil: 0, pending: false,
    config: undefined as Configuration | undefined, origin: '', now: Date.now(), home: false, generation: 0,
    scan: '', near: '', inviteRevision: 0, online: true, deviceEnabled: false, foreground: true, authorized: false,
    offlineDiscovery: false, returning: false, activityPaused: false, conflicts: [] as ListConflict[],
    cachedLibrary: false, otherLibrary: false,
  })
  transport = new Transport('')
  private playlists = new PlaylistCache()
  backup: Backup
  private lastBoot = ''
  private boot = ''
  process = ''
  private seq = 0
  private epoch = 0
  private clockOffset = 0
  private expires = 0
  private discord = false
  private tick?: ReturnType<typeof setInterval>
  private playTimer?: ReturnType<typeof setTimeout>
  private syncTimer?: ReturnType<typeof setTimeout>
  private uiTimer?: ReturnType<typeof setInterval>
  private running = false
  private starting?: Promise<void>
  private playback: Playback = { playing: false }
  private event = ''
  private manual = false
  private lastPoll = 0
  private lastBeat = 0
  private lastFriends = 0
  private friendsRequest = 0
  private lastStatus = 0
  private nextBackup = 0
  private heartbeatMs = HEARTBEAT_MS
  private friendsMs = FRIENDS_MS
  private budgetReset = 0
  private pausedUntil = 0
  private lastSummary = ''
  private edits = new Set<string>()
  private tabs?: BrowserRun
  constructor(public host: Host, private defaultOrigin = '') { this.backup = new Backup(this.transport, host) }
  private async launch(previous = '') {
    if (this.process) return this.process
    if (this.host.platform !== 'Web') return randomId()
    this.tabs ??= new BrowserRun(() => { void this.sessionChanged().catch(() => undefined) })
    return this.tabs.enter(previous)
  }
  private async sessionChanged() {
    const login = this.transport.auth
    if (!login) return
    const saved = await readSecure<Saved>(sessionKey)
    if (login !== this.transport.auth) return
    if (!saved || saved.login.device !== login.device || saved.origin !== this.transport.origin) {
      await this.forget(false)
      return
    }
    this.state.pending = !!saved.pending
    if (saved.pending) { this.discord = false; this.publishStatus(); return }
    await this.pulse(true)
  }
  async run<T>(fn: () => Promise<T>): Promise<T | undefined> {
    const s = this.state
    if (s.busy) return
    s.busy = true
    s.error = ''
    s.notice = ''
    try { return await fn() }
    catch (e) { await this.handle(e) }
    finally { s.busy = false }
  }
  private async handle(e: unknown) {
    if (e instanceof SocialError && e.code === 'session') await this.forget()
    if (e instanceof SocialError && e.code === 'offline') this.state.online = false
    this.state.error = errorMessage(e)
  }
  async request<T>(action: string, body: object = {}, op?: string): Promise<T> {
    try {
      const r = await this.transport.send<T>(action, body, op)
      if (action === 'relationship' || action === 'playlist/withdraw' || action === 'delete') this.playlists.clear()
      this.state.online = true
      return r
    } catch (e) {
      if (e instanceof SocialError && e.code === 'session') await this.forget()
      if (e instanceof SocialError && e.code === 'offline') this.state.online = false
      throw e
    }
  }
  private needsListStatus() {
    return !!this.transport.auth && Date.now() - this.lastPoll >= REFRESH_MS - PLAYLIST_CHECK_MS
  }
  private receiveListStatus(actor?: Login, current?: Status) {
    if (!current || !actor || actor !== this.transport.auth || current.now < this.lastStatus) return
    this.applyStatus(current)
    if (current.version === this.state.me?.version && !this.state.sync) this.lastPoll = Date.now()
    else void this.pulse(true)
  }
  async readSubscriptions(tag?: string) {
    const actor = this.transport.auth
    const result = await this.request<PublicationSummary[] | { tag: string, items?: PublicationSummary[], status?: Status }>(
      'subscriptions', { conditional: true, tag, withStatus: this.needsListStatus() || undefined })
    if (Array.isArray(result)) return { items: result, tag: undefined }
    this.receiveListStatus(actor, result.status)
    if (result.tag !== tag && !result.items) throw new SocialError('catalog', 'No se pudieron actualizar las playlists.')
    return result
  }
  async readPlaylist(id: string, copyVersion?: number) {
    const actor = this.transport.auth
    const scope = this.transport.origin + '/' + (actor?.device ?? 'guest')
    // Reuse the authenticated read for the next account check. Never reuse the
    // result of an earlier permission check for a new play or copy action.
    const withStatus = !copyVersion && this.needsListStatus()
    let current: Status | undefined
    const publication = await this.playlists.read(scope, id, async ifVersion => {
      const { status, ...row } = await this.request<PlaylistResponse & { status?: Status }>(
        copyVersion ? 'playlist/copy' : 'playlist', { id, version: copyVersion, ifVersion, withStatus: withStatus || undefined })
      current = status
      if (copyVersion && (row.version !== copyVersion || !row.canCopy)) throw new SocialError('conflict', 'La playlist cambió. Revisa los permisos.', 409)
      return row
    })
    this.receiveListStatus(actor, current)
    return publication
  }
  private service() {
    return serviceOrigin(this.defaultOrigin || localStorage.getItem('openfy-social-origin') || officialOrigin)
  }
  async connect() {
    if (this.state.config || this.transport.auth) return
    // Only a build setting or an existing installation can override this, never an incoming link.
    const origin = this.service()
    this.transport.origin = this.state.origin = origin
    this.state.config = await this.transport.configuration()
    localStorage.setItem('openfy-social-origin', origin)
    this.state.online = true
  }
  init() {
    return this.starting ??= this.initialize()
  }
  private async initialize() {
    if (this.state.ready || this.tick) return
    try {
      const origin = this.service()
      this.state.origin = this.transport.origin = origin
      if (!origin) return
      const saved = await readSecure<Saved>(sessionKey)
      if (saved?.login && saved.origin === origin) {
        this.transport.auth = saved.login
        this.state.returning = true
        this.state.offlineDiscovery = !!saved.discovery
        this.state.pending = !!saved.pending
        this.lastBoot = saved.boot
        this.boot = await this.launch(saved.boot)
        this.publishStatus()
        const cache = await this.backup.saved(saved.login.owner).catch(() => undefined)
        if (cache && this.transport.auth === saved.login) {
          this.state.cloud = cache
          this.state.cachedLibrary = true
        }
        if (!navigator.onLine) { this.state.online = false; return }
        await this.start()
      }
    } catch (e) { await this.handle(e) }
    finally {
      this.state.ready = true
      this.tick = setInterval(() => this.pulse(), 15_000)
      this.uiTimer = setInterval(() => {
        if (this.state.active || this.state.me?.home) this.state.now = Date.now() + this.clockOffset
        if (this.state.home && this.state.friends.length) this.publishStatus()
        if (this.transport.auth && this.expires <= Date.now() && this.discord) {
          this.discord = false
          this.publishStatus()
        }
      }, 1000)
    }
  }
  async signIn(fields: object) {
    if (!this.boot) this.boot = await this.launch()
    const result = await this.request<Login & { needsProfile?: boolean }>('login', { ...fields, boot: this.boot, device: this.host.platform })
    if (result.needsProfile) return false
    this.transport.auth = result
    this.lastBoot = this.boot
    try { await this.persist() }
    catch (error) {
      // A failed local write must not leave an authenticated presence running in the background.
      const session = new Transport(this.transport.origin, result)
      await this.forget(false)
      await session.send('logout').catch(() => undefined)
      throw error
    }
    this.tabs?.notify()
    await this.start()
    return true
  }
  private async persist() {
    if (!this.transport.auth) return
    await writeSecure(sessionKey, { origin: this.transport.origin, login: this.transport.auth,
      boot: this.lastBoot, pending: this.state.pending, discovery: this.state.offlineDiscovery } satisfies Saved)
  }
  private async start() {
    const s = this.state
    if (!s.config) s.config = await this.transport.configuration()
    const status = await this.request<Status>('start', { boot: this.boot, previous: this.lastBoot })
    this.lastBoot = this.boot
    await this.persist()
    this.applyStatus(status)
    await this.refresh()
    if (!s.me) return
    if (s.pending) await this.privateSession(true)
    if (s.me.home || s.active) await this.refreshFriends()
    await this.synchronize()
    await updateInvites(this).catch(() => undefined)
    await this.publishPlayback().catch(() => undefined)
  }
  async refresh(confirmed?: SelfProfile) {
    const s = this.state
    if (!this.transport.auth) return
    const me = confirmed ?? await this.request<SelfProfile>('me')
    if (me.id !== this.transport.auth?.owner || me.device !== this.transport.auth.device)
      throw new SocialError('session', 'La cuenta no coincide con este dispositivo.', 401)
    if (me.epoch < this.epoch || s.me && me.version < s.me.version) return
    this.observePrivacy(me.epoch, me.privateUntil, me.activityEnabled)
    s.me = me
    s.authorized = true
    s.returning = true
    s.home = me.home
    this.publishStatus()
    if (me.discover !== s.offlineDiscovery) {
      s.offlineDiscovery = me.discover
      await this.persist()
      if (s.me !== me) return
    }
    const local = await this.assignedCatalog(me.id)
    if (s.me !== me) return
    s.local = local
    if (!me.home && !s.active) s.friends = []
    this.publishStatus()
  }
  private async assignedCatalog(id: string) {
    const owner = await readSecure<string>('library-owner')
    const other = !!owner && owner !== accountScope(this.transport.origin, id)
    if (this.state.me?.id === id) this.state.otherLibrary = other
    if (other) return emptyCatalog()
    return catalog(await this.host.export())
  }
  async group(group: 'incoming'|'followers'|'following'|'friends', first?: VisibleProfile[]) {
    const user = this.state.me
    if (!user) return []
    const total = group === 'friends' ? user.followers.filter(id => user.following.includes(id)).length : user[group].length
    const people: VisibleProfile[] = first ? [...first] : []
    for (let offset = first ? 100 : 0; offset < total; offset += 100) {
      people.push(...await this.request<VisibleProfile[]>('people', { group, offset }))
    }
    return people
  }
  async refreshFriends(first?: VisibleProfile[]) {
    const me = this.state.me
    if (!me) return
    const version = ++this.friendsRequest
    try {
      const rows = await this.group('friends', first)
      if (version !== this.friendsRequest || me.id !== this.state.me?.id) return
      if (me.version !== this.state.me.version) { this.state.friends = []; this.lastFriends = 0; return }
      this.state.friends = rows
      this.lastFriends = Date.now()
    }
    catch (err) { if (version === this.friendsRequest) this.state.friends = []; throw err }
    finally { this.publishStatus() }
  }
  async synchronize(options: Parameters<Backup['run']>[1] = {}) {
    const s = this.state
    if (!s.me) return
    if (!Object.keys(options).length && Date.now() < this.nextBackup) return
    try {
      const user = s.me
      const before = user.libraryRev
      await this.backup.run(user, options)
      if (s.me?.id !== user.id) return
      s.cloud = this.backup.cloud
      s.locked = this.backup.locked
      s.cachedLibrary = !s.locked
      s.conflicts = this.backup.conflicts
      s.sync = ''
      this.nextBackup = 0
      if (before !== user.libraryRev || options.combine) await this.refresh()
    } catch (e) {
      s.locked = this.backup.locked
      s.conflicts = this.backup.conflicts
      if (s.locked) { s.cloud = emptyCatalog(); s.cachedLibrary = false }
      s.sync = errorMessage(e)
      if (e instanceof SocialError && (e.status === 429 || e.status === 413)) this.nextBackup = Date.now() + 30 * 60_000
      if (options.code || options.mode || options.edit || options.resolve || options.combine) throw e
    }
  }
  libraryChanged(edited?: string) {
    if (!this.state.me) return
    if (isUuid(edited)) this.edits.add(edited.toLowerCase())
    clearTimeout(this.syncTimer)
    this.syncTimer = setTimeout(async () => {
      try {
        const s = this.state
        if (!s.me) return
        const owner = s.me.id
        const local = await this.assignedCatalog(owner)
        if (s.me?.id !== owner) return
        s.local = local
        if (!s.locked) {
          const edited = Array.from(this.edits)
          this.edits.clear()
          await this.synchronize({ edited })
        }
      } catch (e) { this.state.sync = errorMessage(e) }
    }, 1400)
  }
  async privateSession(enabled: boolean) {
    const s = this.state
    if (enabled) {
      s.pending = true
      this.discord = false
      this.publishStatus()
      await this.persist()
      this.tabs?.notify()
    }
    const status = await this.request<Status>('private', { enabled, epoch: this.epoch }, randomId())
    s.pending = false
    await this.persist()
    this.tabs?.notify()
    this.applyStatus(status)
    this.event = ''
    this.manual = false
    await this.refresh()
  }
  private observePrivacy(epoch: number, until: number, enabled: boolean) {
    // The account view can observe a complete private interval between status polls.
    // Invalidate the selection before accepting the newer epoch or awaiting local storage.
    if (until || !enabled || this.epoch && epoch !== this.epoch) {
      this.event = ''
      this.manual = false
      this.discord = false
    }
    this.epoch = epoch
    this.state.privateUntil = until
    this.state.deviceEnabled = enabled
  }
  private applyStatus(status: Status) {
    const s = this.state
    if (status.epoch < this.epoch || status.epoch === this.epoch && status.now < this.lastStatus) return
    this.observePrivacy(status.epoch, status.privateUntil, status.enabled)
    this.lastStatus = status.now
    if (this.budgetReset <= status.now) {
      this.budgetReset = (Math.floor(status.now / DAY) + 1) * DAY
      this.heartbeatMs = HEARTBEAT_MS
      this.friendsMs = FRIENDS_MS
      this.pausedUntil = 0
    }
    this.pausedUntil = status.pausedUntil ?? this.pausedUntil
    this.heartbeatMs = status.heartbeatMs ?? this.heartbeatMs
    this.friendsMs = status.friendsMs ?? this.friendsMs
    s.activityPaused = this.pausedUntil > status.now
    this.clockOffset = status.now - Date.now()
    s.now = status.now
    this.seq = Math.max(this.seq, status.sequence)
    this.discord = status.mayShowDiscord && !s.pending
    this.expires = Date.now() + Math.max(0, status.renewBy - status.now)
    this.publishStatus()
  }
  get homeFriends() {
    const s = this.state
    if (!s.home || !s.online || !s.foreground) return []
    return s.friends.map(p => liveProfile(p, s.now)).filter(f => f.now || f.last).slice(0, 4)
  }
  private publishStatus() {
    const s = this.state
    const summary = this.homeFriends.map(f => f.name + ' · ' + (f.now ?? f.last?.song)?.title)
    const state = { private: s.pending || s.privateUntil > Date.now() + this.clockOffset || !!s.me && !s.deviceEnabled,
      epoch: this.epoch, enabled: this.discord,
      ready: !!s.me, expires: this.expires, summary, signed: !!this.transport.auth }
    const encoded = JSON.stringify(state)
    if (encoded !== this.lastSummary) { this.lastSummary = encoded; this.host.status(state) }
  }
  updatePlayback(next: Playback) {
    const value = portableSong(next.song)
    const changed = value?.videoId !== this.playback.song?.videoId || !!next.event && next.event !== this.playback.event
    const { me } = this.state
    const suppressed = this.state.pending || this.state.privateUntil > Date.now() + this.clockOffset ||
      !!me && (!this.state.deviceEnabled || me.privacy.now.audience === 'onlyMe' && me.privacy.last.audience === 'onlyMe')
    // Manual controls include pause, resume and seeking. They can transfer priority between
    // devices but only a new queue entry or a new song may lift a previous privacy decision.
    if (changed) this.event = value && !suppressed ? randomId() : ''
    const unchanged = !changed && !next.manual && next.playing === this.playback.playing
    this.playback = { ...next, song: value }
    if (!this.state.me || unchanged) return
    this.manual ||= !!next.manual
    clearTimeout(this.playTimer)
    this.playTimer = setTimeout(() => void this.publishPlayback().catch(() => undefined), 300)
  }
  private async publishPlayback(withFriends = false) {
    const s = this.state, me = s.me
    if (!me || s.pending || !s.deviceEnabled || Math.max(this.pausedUntil, s.privateUntil) > Date.now() + this.clockOffset) { this.manual = false; return }
    if (Object.values(me.privacy).every(p => p.audience === 'onlyMe')) { this.manual = false; return }
    const manual = this.manual
    this.manual = false
    // A track selected in private mode must not appear later on a status renewal or the next pause/resume.
    const song = !this.event || me.privacy.now.audience === 'onlyMe' && me.privacy.last.audience === 'onlyMe' ? null : this.playback.song
    const status = await this.request<Status>('activity', { online: s.foreground || this.playback.playing, manual,
      epoch: this.epoch, boot: this.boot, sequence: ++this.seq, song: this.playback.playing ? song : null,
      playing: this.playback.playing, event: this.event || undefined, withFriends: withFriends || undefined })
    this.lastBeat = Date.now()
    this.applyStatus(status)
    return status
  }
  async pulse(force = false) {
    if (this.running || !this.transport.auth) return
    const s = this.state
    if (!force && !s.foreground && !this.playback.playing && this.host.platform !== 'Windows') return
    this.running = true
    try {
      if (!s.me) { await this.start(); return }
      const reconnect = !s.online
      const now = Date.now()
      const renew = this.heartbeatMs > 0 && now - this.lastBeat >= this.heartbeatMs - 1500 &&
        s.deviceEnabled && Math.max(this.pausedUntil, s.privateUntil) <= now + this.clockOffset &&
        Object.values(s.me.privacy).some(p => p.audience !== 'onlyMe')
      const needsFriends = (s.home || s.active) && s.foreground && (force || reconnect || now - this.lastFriends >= this.friendsMs - 1500)
      const withFriends = needsFriends && s.me.followers.some(id => s.me!.following.includes(id))
      const revision = this.friendsRequest
      let first: VisibleProfile[] | undefined
      if (withFriends || now - this.lastPoll >= REFRESH_MS - 1500 || renew || force || reconnect || s.pending) {
        const sent = renew && !s.pending && !reconnect ? await this.publishPlayback(withFriends) : undefined
        const status = sent ?? await this.request<Status>('status', withFriends ? { withFriends } : {})
        if (!sent) this.applyStatus(status)
        this.lastPoll = now
        if (!sent && renew) this.lastBeat = now
        if (s.pending) await this.privateSession(true)
        if (reconnect) await updateInvites(this).catch(() => undefined)
        if (s.me && (status.version !== s.me.version || force || reconnect)) {
          await this.refresh()
          if (s.me.libraryRev !== this.backup.rev && !s.locked || s.sync && !s.locked && !s.conflicts.length) await this.synchronize()
        } else if (s.sync && !s.locked && !s.conflicts.length) {
          await this.synchronize()
        }
        if (reconnect) await this.publishPlayback()
        if (status.version === s.me?.version && status.now >= this.lastStatus) first = status.friends
      }
      if (needsFriends && revision === this.friendsRequest && (s.home || s.active) && s.foreground) {
        await this.refreshFriends(first)
      }
    } catch (e) {
      s.friends = []
      s.online = false
      this.discord = false
      this.publishStatus()
      if (force) await this.handle(e)
    } finally { this.running = false }
  }
  async forget(removeSaved = true) {
    const device = this.transport.auth?.device
    const owner = this.transport.auth?.owner
    this.transport.auth = undefined
    this.playlists.clear()
    this.backup.reset()
    this.epoch = this.seq = 0
    this.lastBoot = ''
    this.friendsRequest++
    this.boot = ''
    this.edits.clear()
    this.nextBackup = 0
    this.clockOffset = this.lastStatus = this.lastBeat = this.lastPoll = this.lastFriends = this.pausedUntil = this.budgetReset = 0
    this.manual = false
    clearTimeout(this.playTimer)
    clearTimeout(this.syncTimer)
    this.discord = false
    this.event = ''
    this.expires = 0
    Object.assign(this.state, { me: undefined, friends: [], locked: false, pending: false, privateUntil: 0,
      local: emptyCatalog(), cloud: emptyCatalog(), home: false, authorized: false, error: '', notice: '', sync: '',
      offlineDiscovery: false, returning: false, scan: '', near: '', activityPaused: false, conflicts: [],
      cachedLibrary: false, otherLibrary: false })
    this.state.generation++
    this.publishStatus()
    if (!removeSaved || !device) return
    const saved = await readSecure<Saved>(sessionKey).catch(() => undefined)
    if (saved && saved.login.device !== device) return
    await erase(sessionKey)
    this.tabs?.notify()
    if (owner) {
      const scope = accountScope(this.transport.origin, owner)
      await Promise.all([erase('account:' + scope), erase('unlock:' + scope), erase('pending:' + scope), purge('media:')])
    }
  }
  async logout() {
    try { await this.request('logout') }
    finally { await this.forget() }
  }
  destroy() {
    this.tabs?.close()
    clearInterval(this.tick)
    clearInterval(this.uiTimer)
    clearTimeout(this.playTimer)
    clearTimeout(this.syncTimer)
    this.tick = undefined
    this.starting = undefined
    this.backup.reset()
  }
}
