import { watch, shallowReactive } from 'vue'
import { catalog, emptyCatalog, isUuid, portableSong, type ListConflict } from '../shared/catalog'
import { DAY, LIVE, liveProfile, type PlaylistResponse, type PublicationSummary, type SelfProfile, type VisibleProfile, type Protection } from '../shared/policy'
import { Events, patchPresence, type Frame } from './live'
import { mergeProfile, profileTags, type ProfileDelta } from '../shared/profile-delta'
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
    showFriends: false, frame: undefined as Frame | undefined, lost: false, resumed: 0, playing: false,
    watched: [] as VisibleProfile[], watchedLists: [] as PublicationSummary[],
  })
  transport = new Transport('')
  private playlists = new PlaylistCache()
  private profiles = new Map<string, VisibleProfile>()
  async profile(id: string) {
    const actor = this.transport.auth
    const previous = this.profiles.get(id)
    const fields = previous ? { base: previous.version, tags: await profileTags(previous) } : {}
    if (actor !== this.transport.auth) throw new SocialError('changed', 'La sesión cambió.')
    try {
      const result = await this.request<VisibleProfile | ProfileDelta>('profile', { id, ...fields })
      const row = mergeProfile(id, result, previous)
      this.profiles.delete(id)
      if (!this.state.lost) this.profiles.set(id, row)
      if (this.profiles.size > 20) this.profiles.delete(this.profiles.keys().next().value!)
      return row
    } catch (error) { this.profiles.delete(id); throw error }
  }
  backup: Backup
  private lastBoot = ''
  private boot = ''
  process = ''
  private seq = 0
  private epoch = 0
  private clockOffset = 0
  private expires = 0
  private discord = false
  private unwatch?: () => void
  private link = new Events(frame => this.receive(frame), expired => this.offline(expired), () => this.alive())
  private deadline = 0
  private sessionEnd = Infinity
  private connected = false
  private retryPulse = false
  private privacyTimer?: ReturnType<typeof setTimeout>
  private alive() {
    this.deadline = Date.now() + LIVE.pingMs + LIVE.graceMs
    if (this.discord) { this.expires = Math.min(this.deadline, this.sessionEnd); this.publishStatus() }
  }
  private offline(expired: boolean) {
    this.connected = false
    this.deadline = 0
    this.discord = false
    this.friendsRequest++
    this.state.friends = []
    this.profiles.clear()
    this.state.lost = true
    this.state.online = false
    this.state.frame = undefined
    this.playlists.clear()
    this.publishStatus()
    if (expired && this.transport.auth) void this.forget()
  }
  private receive(frame: Frame) {
    const s = this.state
    if (frame.type === 'ready') {
      const recovering = s.lost
      this.connected = true
      this.sessionEnd = Date.now() + (frame.expires! - frame.now!)
      s.lost = false
      if (recovering) s.resumed++
      if (s.me && frame.epoch === this.epoch && frame.version === s.me.version && !recovering) {
        this.discord = s.deviceEnabled && !s.pending && !s.privateUntil
        this.alive()
      }
      if (s.me && (recovering || frame.version !== s.me.version || frame.epoch !== this.epoch)) {
        void this.pulse(true).then(() => { if (recovering && this.playback.playing) void this.publishPlayback().catch(() => {}) })
      }
      return
    }
    if (frame.privacy) {
      this.discord = false
      this.event = ''
      this.manual = false
      this.publishStatus()
    }
    for (const id of frame.reset ?? []) this.profiles.delete(id)
    const reload = s.friends.some(p => frame.reset?.includes(p.id))
    if (reload) this.friendsRequest++
    if (reload || s.friends.some(p => frame.patches?.[p.id]))
      s.friends = s.friends.filter(p => !frame.reset?.includes(p.id)).map(p => patchPresence(p, frame))
    s.frame = frame
    this.publishStatus()
    if (frame.self) void this.pulse(true)
    else if (reload && s.foreground && (s.home || s.active)) void this.refreshFriends().catch(() => {})
  }
  private disconnected = () => {
    if (!this.connected) return
    this.offline(false)
    this.link.reconnect()
  }
  private observeEvents() {
    const s = this.state
    this.unwatch = watch(() => {
      const interested = s.foreground && (s.active || s.home)
      const friends = s.active ? s.showFriends : s.home
      const profiles = interested ? [...(friends ? s.friends : []), ...s.watched] : []
      const lists = interested ? s.watchedLists : []
      const people = Object.fromEntries(profiles.map(p => [p.id, p.version]))
      const refs = Object.fromEntries(lists.map(p => [p.id, p.version]))
      const needed = s.config?.events === 1 && (s.me && (s.foreground || s.playing) || interested && !!(profiles.length || lists.length || s.lost))
      return JSON.stringify([needed, this.transport.auth?.device, people, refs])
    }, value => {
      const [needed, , people, lists] = JSON.parse(value)
      if (!needed) { this.connected = false; this.deadline = 0; this.discord = false; this.publishStatus() }
      this.link.sync(needed ? this.transport.origin : '', this.transport.auth, { people, lists }, this.host.platform === 'Web')
    }, { immediate: true })
  }
  private playTimer?: ReturnType<typeof setTimeout>
  private syncTimer?: ReturnType<typeof setTimeout>
  private uiTimer?: ReturnType<typeof setInterval>
  private running = false
  private starting?: Promise<void>
  private playback: Playback = { playing: false }
  private event = ''
  private positionAt = Date.now()
  private manual = false
  private friendsRequest = 0
  private lastStatus = 0
  private nextBackup = 0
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
      if (action === 'relationship') this.profiles.clear()
      if (action === 'relationship' || action === 'playlist/withdraw' || action === 'delete') this.playlists.clear()
      this.state.online = true
      return r
    } catch (e) {
      if (e instanceof SocialError && e.code === 'session') await this.forget()
      if (e instanceof SocialError && e.code === 'offline') this.state.online = false
      throw e
    }
  }
  async readSubscriptions(tag?: string) {
    const result = await this.request<PublicationSummary[] | { tag: string, items?: PublicationSummary[], status?: Status }>(
      'subscriptions', { conditional: true, tag })
    if (Array.isArray(result)) return { items: result, tag: undefined }
    if (result.tag !== tag && !result.items) throw new SocialError('catalog', 'No se pudieron actualizar las playlists.')
    return result
  }
  async readPlaylist(id: string, copyVersion?: number) {
    const actor = this.transport.auth
    const scope = this.transport.origin + '/' + (actor?.device ?? 'guest')
    const publication = await this.playlists.read(scope, id, async ifVersion => {
      const row = await this.request<PlaylistResponse>(
        copyVersion ? 'playlist/copy' : 'playlist', { id, version: copyVersion, ifVersion })
      if (copyVersion && (row.version !== copyVersion || !row.canCopy)) throw new SocialError('conflict', 'La playlist cambió. Revisa los permisos.', 409)
      return row
    })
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
    if (this.state.ready || this.unwatch) return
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
      this.observeEvents()
      if (typeof window !== 'undefined') window.addEventListener('offline', this.disconnected)
      this.uiTimer = setInterval(() => {
        if (this.connected && (Date.now() >= this.deadline || Date.now() >= this.sessionEnd)) {
          this.link.stop()
          this.offline(Date.now() >= this.sessionEnd && !!this.transport.auth)
          this.unwatch?.()
          this.observeEvents()
        }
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
    this.profiles.clear()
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
      if (version !== this.friendsRequest || me.id !== this.state.me?.id || this.state.lost) return
      if (me.version !== this.state.me.version) { this.state.friends = []; return }
      this.state.friends = rows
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
    clearTimeout(this.privacyTimer)
    if (until > Date.now() + this.clockOffset) {
      this.privacyTimer = setTimeout(() => {
        if (this.state.foreground || this.state.playing) void this.pulse(true)
      }, Math.min(21_601_000, until - Date.now() - this.clockOffset + 300))
    }
    this.state.deviceEnabled = enabled
  }
  private applyStatus(status: Status) {
    const s = this.state
    if (status.epoch < this.epoch || status.epoch === this.epoch && status.now < this.lastStatus) return
    this.clockOffset = status.now - Date.now()
    this.observePrivacy(status.epoch, status.privateUntil, status.enabled)
    this.lastStatus = status.now
    if (this.budgetReset <= status.now) {
      this.budgetReset = (Math.floor(status.now / DAY) + 1) * DAY
      this.pausedUntil = 0
    }
    this.pausedUntil = status.pausedUntil ?? this.pausedUntil
    s.activityPaused = this.pausedUntil > status.now
    s.now = status.now
    this.seq = Math.max(this.seq, status.sequence)
    this.discord = status.mayShowDiscord && !s.pending && !s.lost && (s.config?.events !== 1 || this.connected)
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
    this.positionAt = Date.now()
    this.state.playing = next.playing && !!value
    if (!this.state.me || unchanged) return
    this.manual ||= !!next.manual
    clearTimeout(this.playTimer)
    this.playTimer = setTimeout(() => void this.publishPlayback().catch(() => undefined), 300)
  }
  private async publishPlayback() {
    const s = this.state, me = s.me
    if (!me || s.pending || s.lost || !s.deviceEnabled || Math.max(this.pausedUntil, s.privateUntil) > Date.now() + this.clockOffset) { this.manual = false; return }
    if (Object.values(me.privacy).every(p => p.audience === 'onlyMe')) { this.manual = false; return }
    const manual = this.manual
    this.manual = false
    // A track selected in private mode must not appear later on a status renewal or the next pause/resume.
    const song = !this.event || me.privacy.now.audience === 'onlyMe' && me.privacy.last.audience === 'onlyMe' ? null : this.playback.song
    const status = await this.request<Status>('activity', { online: s.foreground || s.playing, manual,
      epoch: this.epoch, boot: this.boot, sequence: ++this.seq, song: this.playback.playing ? song : null,
      playing: this.playback.playing && !!song, event: this.event || undefined, events: 1,
      position: song && this.playback.playing ? (this.playback.position || 0) + Math.max(0, Date.now() - this.positionAt) / 1000 : undefined })
    this.applyStatus(status)
    return status
  }
  async pulse(force = false) {
    if (!force || !this.transport.auth) return
    if (this.running) { this.retryPulse = true; return }
    this.running = true
    const s = this.state
    try {
      if (!s.me) { await this.start(); return }
      const reconnect = !s.online
      const needsFriends = (s.home || s.active) && s.foreground
      const withFriends = needsFriends && s.me.followers.some(id => s.me!.following.includes(id))
      const status = await this.request<Status>('status', withFriends ? { withFriends } : {})
      this.applyStatus(status)
      if (s.pending) await this.privateSession(true)
      if (reconnect) await updateInvites(this).catch(() => undefined)
      if (status.version !== s.me.version || reconnect) await this.refresh()
      if (!s.locked && (s.me.libraryRev !== this.backup.rev || s.sync && !s.conflicts.length)) await this.synchronize()
      if (needsFriends) await this.refreshFriends(status.version === s.me.version ? status.friends : undefined)
    } catch (e) {
      s.friends = []
      s.online = false
      this.discord = false
      this.publishStatus()
      await this.handle(e)
    } finally {
      this.running = false
      if (this.retryPulse) { this.retryPulse = false; void this.pulse(true) }
    }
  }
  async forget(removeSaved = true) {
    const device = this.transport.auth?.device
    const owner = this.transport.auth?.owner
    this.link.stop()
    this.connected = false
    this.sessionEnd = Infinity
    this.profiles.clear()
    this.state.lost = false
    this.state.frame = undefined
    this.transport.auth = undefined
    this.playlists.clear()
    this.backup.reset()
    clearTimeout(this.privacyTimer)
    this.epoch = this.seq = 0
    this.lastBoot = ''
    this.friendsRequest++
    this.boot = ''
    this.edits.clear()
    this.nextBackup = 0
    this.clockOffset = this.lastStatus = this.pausedUntil = this.budgetReset = 0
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
    if (typeof window !== 'undefined') window.removeEventListener('offline', this.disconnected)
    this.tabs?.close()
    this.unwatch?.()
    this.link.stop()
    clearTimeout(this.privacyTimer)
    clearInterval(this.uiTimer)
    clearTimeout(this.playTimer)
    clearTimeout(this.syncTimer)
    this.unwatch = undefined
    this.starting = undefined
    this.backup.reset()
  }
}
