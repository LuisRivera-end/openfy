import { watch, shallowReactive } from 'vue'
import { SocialController, officialOrigin } from '../client/controller'
import { errorMessage, parseInvite, type Host, type Playback } from '../client/host'
import { SocialError } from '../client/transport'
import { patchPresence } from '../client/live'
import { liveProfile, type VisibleProfile } from '../shared/policy'
import { catalog, type Catalog } from '../shared/catalog'
import { parseReference, shareText } from '../shared/links'
import { randomId } from '../shared/vault'
import { startOf } from '../shared/anthem'
import { profileClayTint } from '../../shared/utils/clay-tint'
import { fallbackTheme, profileTheme, type ProfilePalette } from '../client/profile-theme'
import { fetchFrames } from '../client/media'
import { windowsProfile } from '../native/windows-profile'
import { openForm, type OpenForm } from '../native/forms/model'
import { accessForm, type FormContext } from '../native/forms/access'
import { editForm } from '../native/forms/edit'
import { privacyForm } from '../native/forms/privacy'
import { accountForm } from '../native/forms/account'
import { backupForm } from '../native/forms/backup'
import { collectionForm } from '../native/forms/collection'
import { moderationForm } from '../native/forms/moderation'
import { nearForm } from '../native/forms/near'
import { attachStore, readSecure, writeSecure, erase } from './records'

// Send the exact same material colours as the web shell, including light profiles.
function frameTheme(theme?: ProfilePalette) {
  if (!theme) return
  const frame = profileClayTint(theme['--of-top'])
  return { ...theme, ...Object.fromEntries(Object.entries(frame).map(([key, color]) => ['--of-clay-' + key, color])) }
}

type Group = 'friends'|'incoming'|'followers'|'following'
type Message = { action: string, id: string, method: string, args: unknown[], data: unknown, error?: string,
  visit: number, foreground: boolean, process: string, reduced: boolean, origin?: string, owner: string,
  target: string, value: string, visible: boolean, expanded: boolean, edited?: string, kind: 'avatar'|'banner', pixels: number[],
  forms?: string[], key: string, seq?: number, token: string, start: number, elapsed: number }
type Send = (message: object) => void
// The phones and the Mac run this same session inside their JavaScript engine. The phones have no sidebar card.
export function start(post: Send, platform: 'Windows'|'Android'|'iPhone'|'Mac' = 'Windows') {
  const phone = platform === 'Android' || platform === 'iPhone'
  const pending = new Map<string, { renew: () => void, resolve: (value: unknown) => void, reject: (e: Error) => void }>()
  function request(action: string, body: object = {}, limit = 60000) {
    const id = randomId()
    return new Promise<unknown>((resolve, reject) => {
      let timeout: ReturnType<typeof setTimeout>
      const renew = () => {
        clearTimeout(timeout)
        timeout = setTimeout(() => { pending.delete(id); reject(Error('Openfy no respondió.')) }, limit)
      }
      renew()
      pending.set(id, { renew, resolve(v) { clearTimeout(timeout); resolve(v) }, reject(e) { clearTimeout(timeout); reject(e) } })
      post({ action, ...body, id })
    })
  }
  attachStore(request)
  let clock: { token: string, cue: number, progress?: (elapsed: number) => void } | undefined
  const host: Host = {
    platform, status: value => post({ action: 'status', ...value }),
    async export() { return catalog(await request('catalog')) },
    async save(value) { await request('save', { library: catalog(value) }) },
    play(songs, start) { post({ action: 'play', songs, start, visit: page.visit }) },
    searchSongs(query, cursor) { return request('searchSongs', { query, cursor }) as ReturnType<NonNullable<Host['searchSongs']>> },
    preview(song, start, done, progress) {
      const token = randomId()
      const active = clock = { token, cue: start, progress }
      const stop = () => post({ action: 'stopPreview', token })
      void request('preview', { videoId: song.videoId, start, token }).then(() => done(false), () => { stop(); done(true) })
        .finally(() => { if (clock === active) clock = undefined })
      return Object.assign(stop, { scrub(at?: number) {
        active.cue = at ?? -1
        post({ action: 'scrubPreview', token, start: at })
      } })
    },
    near(token) { post({ action: 'near', visit: page.visit, token }) },
    scan() { post({ action: 'scan', visit: page.visit }) },
    // Choosing where to save waits for the person.
    async exportFile(value) { await request('export', { library: catalog(value), visit: page.visit }, 600000) },
    external() {},
  }
  let c: SocialController, card: ReturnType<typeof windowsProfile> | undefined
  function sendIdentity(action: string, data: object) {
    const me = c.state.me
    const theme = action === 'identity' && me ? fallbackTheme(me.mood?.color || '#30343b') : undefined
    post({ action, ...data, theme: frameTheme(theme) })
  }
  const page = shallowReactive({ visit: 0, route: '', query: '', searched: false, people: [] as VisibleProfile[],
    profile: undefined as VisibleProfile | undefined, list: '', previous: 'friends', profileId: '', base: '', baseList: '', searchFrom: 'friends' })
  const drawer = ['friends','followers','following','incoming','search']
  const forms = ['auth','near','edit','privacy','account','backup','moderation','collection','playlist','share']
  // Each app names the forms it already draws itself. The others still use the temporary page.
  let native: string[] = []
  const open = new Map<string, { list: string, visit: number, form: OpenForm }>()
  const nativeForm = (name: string) => native.includes(name) && name in creators
  const creators = { auth: accessForm, edit: editForm, privacy: privacyForm, account: accountForm, backup: backupForm, moderation: moderationForm, near: nearForm,
    playlist: (ctx: FormContext) => collectionForm(ctx, 'playlist'), collection: (ctx: FormContext) => collectionForm(ctx, 'collection'), share: (ctx: FormContext) => collectionForm(ctx, 'share') }
  function syncNative() {
    const wanted = new Map(([[page.base, page.baseList], [page.route, page.list]] as const).filter(([name]) => name && nativeForm(name)))
    for (const [name, item] of open) {
      if (c.state.active && wanted.get(name) === item.list && item.visit === page.visit) continue
      open.delete(name)
      item.form.close()
    }
    if (!c.state.active) return
    for (const [name, list] of wanted) {
      if (open.has(name)) continue
      const visit = page.visit
      const form = openForm(() => creators[name as keyof typeof creators]({
        client: c, list, copy: text => request('copy', { visit, text }, 5000),
        // Windows never offered the share sheet of the system here.
        ...(platform !== 'Windows' && { share: (text: string, title: string) => request('share', { visit, text, title }, 600000) }),
        external: url => post({ action: 'external', visit, url }),
        pick: kind => post({ action: 'pick', visit, kind }),
        go(target, value = '') {
          if (visit !== page.visit || page.route !== name) return
          return command({ target, value } as Message).catch(e => { c.state.error = errorMessage(e) })
        },
      }), view => post({ action: 'form', visit, route: name, ...view }), e => { c.state.error = errorMessage(e) })
      open.set(name, { list, visit, form })
    }
  }
  const isPanel = (name: string) => drawer.includes(name) || name === 'near' || name === 'auth'
  const forward: { route: string, id: string, query: string, searched: boolean, layered: boolean }[] = []
  let revision = 0
  function row() { return ['mine','edit'].includes(page.base || page.route) || page.route === 'share' ? c.state.me : page.profile }
  function rows() { return page.route === 'friends' ? c.state.friends : page.people }
  function navigate(route: string, id = '', overlay = false) {
    const s = c.state
    revision++
    if (isPanel(route) && overlay && page.route && !isPanel(page.route) && page.route !== 'share') {
      page.base = page.route
      page.baseList = page.list
    }
    if ((route === 'profile' || route === 'mine') && drawer.includes(page.route) && !page.base)
      page.previous = page.route
    if (!isPanel(route)) { page.base = ''; page.baseList = '' }
    if (page.base !== 'profile' && route !== 'profile' && route !== 'share' && route !== 'playlist') { page.profile = undefined; page.profileId = '' }
    if (route !== 'search') { page.people = []; page.searched = false }
    if (route === 'friends' && !page.base) { page.query = ''; page.previous = 'friends' }
    if (!forms.includes(route)) lastForm.clear()
    page.route = route
    page.list = id
    s.error = s.notice = ''
    s.showFriends = route === 'friends'
    s.watchedLists = []
    if (route === 'friends' && s.me) void c.showFriends().catch(e => { s.error = errorMessage(e) })
  }
  async function profile(id: string) {
    if (id === c.state.me?.id) { navigate('mine'); await c.showSelf(); return }
    const version = ++revision
    const fresh = await c.profile(id)
    if (version !== revision || !c.state.foreground || c.state.lost) return
    page.profile = fresh
    page.profileId = id
    navigate('profile')
  }
  async function search(query: string) {
    page.query = query.trim()
    if (!page.query) return
    const ref = parseReference(page.query, c.transport.origin)
    if (ref) {
      if (!c.state.config) await c.connect()
      if (ref.kind === 'playlist') navigate('playlist', ref.id)
      else await profile(ref.id)
      return
    }
    const invite = parseInvite(page.query)
    if (/^(https?:|openfy[-:])/i.test(page.query) && !invite) throw Error('El enlace de Openfy no es válido.')
    if (invite && c.state.me) return profile((await c.request<VisibleProfile>('invite/redeem', { id: invite })).id)
    const version = ++revision
    const list = await c.request<VisibleProfile[]>('people', { query: page.query })
    if (version === revision && !c.state.lost && c.state.foreground) { page.people = list; page.searched = true }
  }
  async function group(name: Group) {
    navigate(name)
    if (name === 'friends') return
    const version = revision
    const list = await c.group(name)
    if (version === revision && !c.state.lost && c.state.foreground) page.people = list
  }
  async function reload() {
    if (!c.state.foreground || c.state.lost) return
    if ((page.base || page.route) === 'profile' && page.profileId) {
      const version = revision
      try {
        const fresh = await c.profile(page.profileId)
        if (version === revision && c.state.foreground && !c.state.lost) page.profile = fresh
      } catch {
        if (version !== revision) return
        page.base = ''
        navigate('friends')
        c.state.error = 'Este perfil ya no está disponible.'
      }
    }
    if (page.route === 'search' && page.searched) await search(page.query)
    else if (['incoming','followers','following'].includes(page.route)) await group(page.route as Group)
  }
  function listenToState() {
    const s = c.state
    function hide() { revision++; page.people = []; page.profile = undefined }
    watch(() => s.generation, () => { forward.length = 0; page.base = ''; page.previous = 'friends'; hide(); navigate(s.active ? 'friends' : '') })
    watch(() => s.foreground && !s.lost, ok => { if (!ok) hide(); else void reload().catch(e => { s.error = errorMessage(e) }) })
    watch(() => s.frame, frame => {
      if (!frame || !s.foreground) return
      if (s.watched.some(p => frame.reset?.includes(p.id)) || frame.self && ['followers','following','incoming'].includes(page.route)) {
        hide()
        void reload().catch(e => { s.error = errorMessage(e) })
      } else if (page.profile && frame.stale?.includes(page.profile.id)) void reload().catch(e => { s.error = errorMessage(e) })
      else if (frame.patches) {
        if (page.profile) page.profile = patchPresence(page.profile, frame)
        if (page.people.length) page.people = page.people.map(p => patchPresence(p, frame))
      }
    })
    watch(() => [s.active, page.visit, page.route, page.list, page.base, page.baseList], syncNative, { flush: 'post' })
    watch(() => [page.route, page.profile, page.people], () => {
      s.watched = page.profile ? [page.profile, ...page.people] : page.people
      s.opened = page.profile?.id || ''
    })
    // Native navigation only receives the public presentation, never account credentials or the catalog.
    watch(() => {
      if (!s.active || !page.route) return ''
      const { route, visit, query, searched, list } = page
      const me = s.me, visible = s.foreground && !s.lost
      const current = visible && ['mine','profile','share'].includes(page.base || route) ? row() : undefined
      function person(p: VisibleProfile, full = false) {
        const { id, name, handle, visibility, avatar, banner, mood, rel, online, now, last, bio, anthem,
          followerCount, followingCount, lists } = liveProfile(p, s.now)
        return { id, name, handle, visibility, avatar: avatar?.id, online, rel, now, last: last?.song, color: mood?.color,
          ...(full && { banner: banner?.id, frames: banner?.frames, mood, bio, anthem, followerCount, followingCount,
            start: anthem && startOf(anthem), link: shareText(s.origin, 'profile', id),
            theme: frameTheme(fallbackTheme(mood?.color || '#30343b')), lists: lists?.map(({ id, name, count, firstVideo }) =>
              ({ id, name, count, firstVideo, link: shareText(s.origin, 'playlist', id) })) }) }
      }
      return JSON.stringify({ action: 'view', route, base: page.base, visit, query, searched, list, form: forms.includes(route), native: nativeForm(route), nativeBase: nativeForm(page.base),
        ...(phone && { me: me && { id: me.id, name: me.name, avatar: me.avatar?.id, color: me.mood?.color } }),
        signed: !!me, returning: s.returning, owner: c.transport.auth?.owner, lost: s.lost,
        error: s.error, notice: s.notice, pending: s.pending, locked: s.locked, sync: !!s.sync,
        minutes: Math.max(0, Math.ceil((s.privateUntil - s.now) / 60000)), paused: s.activityPaused,
        incoming: me?.incoming.length, moderator: me?.moderator, cached: s.cachedLibrary,
        rows: visible && drawer.includes(route) ? rows().map(p => person(p)) : [],
        profile: current && person(current, true) })
    }, value => { if (value) post(JSON.parse(value)) })
    watch(() => [s.me, s.foreground, s.lost, s.resumed, s.frame, s.online, s.config, s.cloud, s.local, s.inviteRevision], () => syncForm(false))
  }
  let lastForm = new Map<string, unknown>()
  function syncForm(full: boolean) {
    if (!forms.includes(page.route) || nativeForm(page.route)) { lastForm.clear(); return }
    const s = c.state
    const state = { me: s.me, config: s.config, foreground: s.foreground, online: s.online, lost: s.lost,
      frame: s.frame, resumed: s.resumed, returning: s.returning, generation: s.generation, origin: s.origin,
      locked: s.locked, sync: s.sync, conflicts: s.conflicts, offlineDiscovery: s.offlineDiscovery,
      inviteRevision: s.inviteRevision, otherLibrary: s.otherLibrary, cloud: s.cloud, local: s.local }
    const changed: Record<string, unknown> = {}
    for (const [key, value] of Object.entries(state)) {
      if (full || value !== lastForm.get(key)) changed[key] = value ?? null
      lastForm.set(key, value)
    }
    const login = c.transport.auth
    post({ action: 'formState', visit: page.visit, route: page.route, list: page.list, state: changed,
      current: c.currentCatalogSong, owner: login?.owner, device: login?.device, rev: c.backup.rev,
      code: page.route === 'backup' ? c.backup.code : undefined })
  }
  async function formCall(m: Message) {
    const a = m.args as Parameters<SocialController['request']>
    const [first, second] = a
    switch (m.method) {
      case 'connect': return c.connect()
      case 'signIn': return c.signIn(m.args[0] as object)
      case 'logout': return c.logout()
      case 'forget': return c.forget()
      case 'refresh': return c.refresh(m.args[0] as Parameters<typeof c.refresh>[0])
      case 'pulse': return c.pulse(true)
      case 'group': return c.group(first as Group)
      case 'readPlaylist': return c.readPlaylist(first, (m.args[1] ?? undefined) as number | undefined)
      case 'readSubscriptions': return c.readSubscriptions(first || undefined)
      case 'libraryChanged': return c.libraryChanged(first)
      case 'mutate':
        if (!['playlist/publish','playlist/withdraw','playlist/subscribe','device/revoke','device/activity','relationship'].includes(first))
          throw Error('Operación no válida.')
        return c.mutate(...a)
      case 'request':
        if (!['identity/cleanup','google/start','google/poll','people','moderation','moderation/evidence','moderation/resolve',
          'near/start','near/stop','near/resolve','devices','profile/update','media/remove','media/upload','media','delete',
          'link','reauth','invite/register','invite/create','invite/mutual','invite/cancel','invite/redeem','report'].includes(first))
          throw Error('Solicitud no válida.')
        return c.request(...a)
      case 'synchronize': {
        const opts = (m.args[0] ?? {}) as NonNullable<Parameters<typeof c.synchronize>[0]>
        const delta = m.args[1] as Catalog | undefined
        if (delta) {
          const source = opts.source
          const updated = source && delta.playlists.find(p => p.id === source.id)
          opts.edit = current => source ? { ...current, playlists: current.playlists.flatMap(p =>
            p.id !== source.id ? [p] : updated ? [updated] : []) } : catalog({ ...current,
            songs: [...current.songs, ...delta.songs], playlists: [...current.playlists, ...delta.playlists] })
        }
        return c.synchronize(opts)
      }
      case 'read': case 'write': case 'erase': {
        const scope = c.transport.origin + '/' + (c.transport.auth?.owner ?? 'guest')
        if (first !== 'pending:' + scope && !first.startsWith('media:' + scope + '/')) throw Error('Registro no válido.')
        if (m.method === 'read') return readSecure(first)
        return m.method === 'write' ? writeSecure(first, second) : erase(first)
      }
      default: throw Error('Operación de Amigos no válida.')
    }
  }
  async function command(m: Message) {
    const s = c.state
    const id = m.value, target = m.target, version = revision
    if (target === 'forward') {
      const next = forward.pop()
      if (!next) return
      if (next.route === 'profile') return profile(next.id)
      navigate(next.route, next.id, next.layered)
      if (next.route === 'search') {
        page.query = next.query
        if (next.searched) await search(next.query)
      } else if (drawer.includes(next.route) && next.route !== 'friends') await group(next.route as Group)
      return
    }
    if (target === 'back' || target === 'dismissDrawer') {
      if (forward.length === 50) forward.shift()
      forward.push({ route: page.route, id: page.route === 'profile' ? page.profileId : page.list,
        query: page.query, searched: page.searched, layered: !!page.base })
      if (page.base && (target === 'dismissDrawer' || !['search','near','auth'].includes(page.route))) {
        navigate(page.base, page.baseList)
        return
      }
    } else if (isPanel(target) || forms.includes(target) || ['mine','profile'].includes(target)) forward.length = 0
    if (target === 'search') {
      page.searchFrom = drawer.includes(page.route) && page.route !== 'search' ? page.route : 'friends'
      navigate('search', '', true); page.people = []; page.query = ''; page.searched = false; return }
    if (target === 'query') return search(id)
    if (target === 'clear') { revision++; page.people = []; page.searched = false; page.query = id; return }
    if (target === 'back') {
      if (page.route === 'search' && page.searchFrom !== 'friends') return group(page.searchFrom as Group)
      if (page.route === 'playlist' && page.profileId) return profile(page.profileId)
      if (['share','playlist','edit','privacy','account','backup','moderation'].includes(page.route) && s.me) navigate('mine')
      else if (['profile','mine'].includes(page.route) && page.previous === 'search') {
        navigate('search')
        if (page.query) await search(page.query)
      } else if (['profile','mine'].includes(page.route) && page.previous !== 'friends') return group(page.previous as Group)
      else navigate('friends')
      return
    }
    if (target === 'friends') { navigate('friends', '', true); return }
    if (drawer.includes(target)) return group(target as Group)
    if (target === 'mine') {
      if (page.route === 'auth' && page.list) { navigate('collection', page.list); return }
      navigate(s.me ? 'mine' : 'friends'); if (s.me) await c.showSelf(); return }
    if (forms.includes(target)) { navigate(target, id, true); return }
    if (target === 'private') return c.privateSession(s.pending || s.privateUntil <= s.now)
    if (target === 'retry') return c.pulse(true)
    if (target === 'dismiss') { s.notice = s.error = ''; return }
    if (target === 'profile') return profile(id)
    const p = row()?.id === id ? row() : rows().find(p => p.id === id)
    if (!p || s.lost || !s.foreground) return
    if (['now','last','anthem'].includes(target)) {
      const fresh = p.rel.self && target === 'anthem' ? s.me : await c.profile(id)
      if (version !== revision || !s.foreground || s.lost || !fresh) return
      if (target === 'anthem') {
        if (!fresh.rel.approved || !p.anthem || fresh.anthem?.videoId !== p.anthem.videoId ||
          startOf(fresh.anthem) !== startOf(p.anthem)) throw Error('La canción de perfil ha cambiado.')
        post({ action: 'anthem', visit: page.visit, owner: id, videoId: fresh.anthem.videoId, start: startOf(fresh.anthem) })
      } else {
        const song = target === 'now' ? fresh.now : fresh.last?.song
        if (!song) throw Error('Esta escucha ya no está disponible.')
        host.play([song], 0)
      }
    } else if (['accept','reject','follow','unfollow','remove','block'].includes(target)) {
      if (!s.me) { navigate('auth'); return }
      const { person } = await c.mutate('relationship', { change: target, id, version: s.me.version }, randomId())
      await c.showFriends()
      if (version !== revision) return
      if (target === 'block') { navigate('friends'); s.notice = 'Cuenta bloqueada. Se retiraron las relaciones en ambos sentidos.' }
      else if (page.route === 'profile' && person) page.profile = person
      else await reload()
    } else if (target === 'report') {
      await c.request('report', { owner: id, kind: m.kind, id: m.kind === 'avatar' || m.kind === 'banner' ? p[m.kind]?.id : undefined, reason: m.data })
      s.notice = 'Denuncia enviada a revisión.'
    }
  }
  return async function receive(m: Message) {
    if (m.action === 'reply') {
      const call = pending.get(m.id)
      pending.delete(m.id)
      if (m.error) call?.reject(Error(m.error))
      else call?.resolve(m.data ?? undefined)
      return
    }
    if (m.action === 'previewProgress') {
      if (clock && clock.token === m.token && clock.cue === m.start) {
        pending.get(m.id)?.renew()
        clock.progress?.(m.elapsed)
      }
      return
    }
    if (m.action === 'init') {
      native = m.forms ?? []
      if (!c) {
        c = new SocialController(host, m.origin || import.meta.env.VITE_OPENFY_SOCIAL_ORIGIN || officialOrigin)
        c.process = m.process
        c.state.foreground = m.foreground
        if (!phone) card = windowsProfile(c, sendIdentity)
        listenToState()
      }
      Object.assign(globalThis, { __openfyReduced: m.reduced })
      await c.init()
      post({ action: 'ready' })
      if (card && c.state.me) {
        const me = c.state.me
        sendIdentity('identity', { owner: me.id, name: me.name, handle: me.handle, visibility: me.visibility,
          bio: me.bio, anthem: me.anthem, anthemStart: me.anthem?.start ?? 0, color: me.mood?.color,
          avatar: me.avatar?.id, banner: me.banner?.id, connected: c.state.online && !c.state.lost })
      }
      return
    }
    const s = c.state
    if (m.action === 'visibility') {
      if (m.foreground !== s.foreground) c.visibility(m.foreground)
      if (m.visit === page.visit && m.visible === s.active) return
      forward.length = 0
      page.base = page.baseList = ''
      page.searchFrom = 'friends'
      page.visit = m.visit
      s.active = m.visible
      page.previous = 'friends'
      page.query = ''
      if (!s.active) { navigate(''); return }
      if (m.value && /^[a-f0-9-]{36}$/i.test(m.value)) navigate(s.me ? 'collection' : 'auth', m.value)
      else if (m.target && s.me) navigate(m.target)
      else {
        navigate('friends')
        if (m.value) await c.run(() => search(m.value))
        else if (s.returning && !s.me) await c.resume()
      }
    } else if (m.action === 'playback') c.updatePlayback(m as unknown as Playback)
    else if (m.action === 'changed') c.libraryChanged(m.edited)
    else if (m.action === 'card' && card) card.value = m.expanded
    else if (m.action === 'cardPalette' && s.me && s.me.id === m.owner && s.me.banner?.id === m.id && m.pixels.length === 1024)
      post({ action: 'cardPalette', owner: m.owner, id: m.id, theme: frameTheme(profileTheme(m.pixels)) })
    else if (m.action === 'signout') {
      // `run` drops what arrives while it is busy. Signing out waits its turn, and only for the same account.
      const same = () => (s.me?.id ?? c.transport.auth?.owner) === m.owner
      while (same() && s.busy) await new Promise<void>(done => {
        const stop = watch(() => s.busy, () => { stop(); done() }, { flush: 'sync' })
      })
      if (same()) await c.run(() => c.logout())
    }
    else if (m.visit === page.visit && s.active) {
      const shown = open.get(page.route)
      // Inner steps of a form close before the form itself.
      if (m.action === 'command' && m.target === 'back' && shown) shown.form.back()
      else if (m.action === 'command') {
        if (['clear','back','dismissDrawer','forward'].includes(m.target)) await command(m).catch(e => { s.error = errorMessage(e) })
        else await c.run(() => command(m))
      } else if (m.action === 'media' && s.foreground && !s.lost) {
        const p = row()?.id === m.owner ? row() : rows().find(p => p.id === m.owner) ??
          (phone && s.me?.id === m.owner ? s.me : undefined)
        const listed = p?.[m.kind]?.id === m.id
        const file = await (listed ? fetchFrames(c, m.owner, m.id, m.kind, m.expanded) : shown?.form.media(m.owner, m.id, m.kind))?.catch(() => undefined)
        if (file && s.foreground && !s.lost && m.visit === page.visit && s.active)
          post({ action: 'media', owner: m.owner, visit: page.visit, kind: m.kind, ...file })
      } else if (m.action === 'palette' && m.pixels.length === 1024 && row()?.id === m.owner)
        post({ action: 'palette', visit: page.visit, owner: m.owner, id: m.id, theme: frameTheme(profileTheme(m.pixels)) })
      else if (m.action === 'near' && page.route === 'near') s.near = m.value
      else if (m.action === 'scan' && page.route === 'near') s.scan = m.value
      else if (m.action === 'input') open.get(m.target)?.form.receive({ key: m.key, seq: m.seq, value: m.data })
      else if (forms.includes(page.route) && m.target === page.route) {
        if (m.action === 'formReady') syncForm(true)
        if (m.action === 'watch') s.watchedLists = m.data as typeof s.watchedLists
        if (m.action === 'call') {
          try {
            const data = await formCall(m)
            syncForm(false)
            post({ action: 'answer', visit: m.visit, id: m.id, data })
          } catch (e) {
            post({ action: 'answer', visit: m.visit, id: m.id, error: errorMessage(e),
              ...(e instanceof SocialError && { code: e.code, status: e.status }) })
          }
        }
      }
    }
  }
}
