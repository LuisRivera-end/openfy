import { maxStart } from '../shared/anthem'
import { array, cleanText, portableSong, record, unique } from '../shared/catalog'
import { activePrivate, changeEdge, DAY, permits, relationship, sever, signals, type VisibleProfile, type Mood, type SelfProfile } from '../shared/policy'
import { checkName, getAccount, handleOf, listPolicy, policy, retention, save, strictId, type Account, type Activity, type Context, type Identified, type ListMetadata } from './model'
import { conflict, requireThat, unavailable } from './storage'
import { forgetSubscriptions, summary } from './playlists'
import { releaseAccountTracks } from './track-catalog'

export async function visibleProfile(ctx: Context, a: Account, full = false): Promise<VisibleProfile> {
  const viewer = ctx.account?.id
  const rel = relationship(a, viewer)
  if (!rel.available) throw unavailable()
  // Clients reuse a cached image when this row names it, so an operator pause must omit it here.
  const images = rel.self || !ctx.settings.disable?.includes('media')
  const result: VisibleProfile = {
    id: a.id, handle: a.handle, name: a.name, bio: a.bio, avatar: images ? a.avatar : undefined, visibility: a.visibility,
    followerCount: a.followers.length, followingCount: a.following.length, rel, version: a.version,
  }
  if (!rel.approved) return result
  if (images) result.banner = a.banner
  result.mood = a.mood
  if (!activePrivate(a.privateSession, ctx.now)) {
    const activity = await ctx.tx.get<Activity>('activity:' + a.id)
    if (activity && activity.onlineUntil > ctx.now) {
      if (permits(a, viewer, a.privacy.online)) result.online = true
      if (permits(a, viewer, a.privacy.now)) result.now = activity.now
      if (result.online || result.now) result.activeUntil = activity.onlineUntil
    }
    if (activity?.last && activity.last.at + DAY > ctx.now && permits(a, viewer, a.privacy.last)) result.last = activity.last
  }
  if (full) {
    if (a.anthem) result.anthem = a.anthem
    const shared = await ctx.tx.listMetadata(a.publications)
    result.lists = shared.filter(p => (p.rule.listed || rel.self) && permits(a, viewer, p.rule)).map(p => summary(p, a, ctx.account))
  }
  return result
}
export async function self(ctx: Identified): Promise<SelfProfile> {
  const { account: a, device: d, tx, now } = ctx
  const blocked = await tx.many<Account>(a.blocked.map(id => 'user:' + id))
  const profile = await visibleProfile(ctx, a, true)
  const ids = unique([...signals.flatMap(k => a.privacy[k].selected), ...(profile.lists || []).flatMap(p => p.rule?.selected ?? [])])
  const people = await tx.many<Account>(ids.slice(0, 500).map(id => 'user:' + id))
  const audienceNames = Object.fromEntries(people.filter(p => relationship(p, a.id).available).map(p => [p.id, p.handle]))
  return { ...profile, audienceNames, privacy: a.privacy, search: a.search, home: a.home, discover: a.discover,
    moderator: ctx.admin, googleLinked: a.googleLinked, blocked: blocked.map(u => ({ id: u.id, handle: u.handle })),
    subscriptions: a.subscriptions, incoming: a.incoming, followers: a.followers, following: a.following,
    privateUntil: activePrivate(a.privateSession, now) ? a.privateSession!.until : 0, epoch: a.epoch,
    device: d.id, activityEnabled: d.enabled, pendingMedia: Object.keys(a.pending) as SelfProfile['pendingMedia'],
    mode: a.mode, libraryRev: a.libraryRev }
}
export async function people(ctx: Context) {
  const { tx, account, body } = ctx
  let results: Account[] = []
  if (body.group) {
    requireThat(account, 'session', 'Inicia sesión para ver a tus amigos.', 401)
    const keys = body.group === 'friends' ? account.followers.filter(x => account.following.includes(x))
      : body.group === 'incoming' ? account.incoming : body.group === 'following' ? account.following
      : body.group === 'followers' ? account.followers : []
    const start = Number.isSafeInteger(body.offset) ? Math.max(0, Number(body.offset)) : 0
    results = await tx.many<Account>(keys.slice(start, start + 100).map(id => 'user:' + id))
  } else {
    const name = cleanText(body.query, 48).toLowerCase()
    const term = name.replace(/^@/, '')
    requireThat(term.length > 0, 'query', 'Busca por nombre o por @usuario.')
    results = await tx.search<Account>(term)
    if (name.startsWith('@') && /^[a-z0-9_]{3,24}$/.test(term)) {
      const alias = await tx.get<string>('alias:' + term)
      const exact = alias && await tx.get<Account>('user:' + alias)
      if (exact && exact.search === 'exact') results.unshift(exact)
    }
  }
  const allowed = results.filter(a => relationship(a, account?.id).available && a.id !== account?.id)
  await tx.load(allowed.map(a => 'activity:' + a.id))
  return Promise.all(allowed.map(a => visibleProfile(ctx, a)))
}
export async function profileUpdate(ctx: Identified) {
  const { account: a, body, tx } = ctx
  if (body.version !== a.version) throw conflict()
  if (body.handle !== undefined) {
    const h = handleOf(body.handle)
    if (h !== a.handle) {
      requireThat(!await tx.get('alias:' + h), 'handleTaken', 'Este nombre de usuario ya está en uso.', 409)
      tx.remove('alias:' + a.handle)
      tx.put('alias:' + h, a.id, { owner: a.id })
      a.handle = h
    }
  }
  if (body.name !== undefined) a.name = checkName(body.name, 48)
  if (body.bio !== undefined) a.bio = cleanText(body.bio, 240)
  if (body.anthem === null) delete a.anthem
  else if (body.anthem !== undefined) {
    const song = portableSong(body.anthem)
    requireThat(song, 'catalog', 'Elige una canción del catálogo.')
    const supplied = record(body.anthem).start
    // A client without the clip editor must not reset the cue on an unrelated edit.
    const start = supplied === undefined && a.anthem?.videoId === song.videoId
      ? Math.min(a.anthem.start ?? 0, maxStart(song)) : supplied ?? 0
    requireThat(typeof start === 'number' && Number.isInteger(start) && start >= 0 && start <= maxStart(song),
      'catalog', 'Revisa el inicio del fragmento.')
    a.anthem = { ...song, start }
  }
  if (body.search !== undefined) {
    requireThat(body.search === 'name' || body.search === 'exact' || body.search === 'hidden')
    a.search = body.search
  }
  if (typeof body.discover === 'boolean') a.discover = body.discover
  if (typeof body.home === 'boolean') a.home = body.home
  if (body.mood) {
    const m = record(body.mood)
    requireThat(typeof m.color === 'string' && /^#[\da-f]{6}$/i.test(m.color))
    const effect = (['still','aurora','pulse','drift','waves'] as const).find(k => k === m.effect)
    requireThat(effect && typeof m.speed === 'number' && m.speed >= 0.25 && m.speed <= 3 &&
      typeof m.intensity === 'number' && m.intensity >= 0 && m.intensity <= 100)
    a.mood = { color: m.color, effect, speed: m.speed, intensity: m.intensity } satisfies Mood
  }
  if (body.privacy) {
    for (const key of signals) a.privacy[key] = policy(record(body.privacy)[key])
    // Enabling a field never publishes a song heard while it was hidden.
    if (a.privacy.now.audience === 'onlyMe' || a.privacy.last.audience === 'onlyMe') {
      const activity = await tx.get<Activity>('activity:' + a.id)
      if (activity) {
        if (a.privacy.now.audience === 'onlyMe') delete activity.now
        if (a.privacy.last.audience === 'onlyMe') delete activity.last
        tx.put('activity:' + a.id, activity, { owner: a.id, expires: retention(Math.max(activity.onlineUntil, (activity.last?.at ?? 0) + DAY)) })
      }
    }
  }
  if (body.visibility !== undefined && body.visibility !== a.visibility) {
    requireThat(body.visibility === 'public' || body.visibility === 'private')
    if (body.visibility === 'public') {
      requireThat(body.reviewed === true, 'review', 'Revisa la actividad, las listas y las solicitudes antes de continuar.', 409)
      const responses = record(body.requests)
      const pending = await tx.many<Account>(a.incoming.map(id => 'user:' + id))
      requireThat(pending.every(user => user.suspended || ['accept','reject','block'].includes(String(responses[user.id]))),
        'review', 'Revisa todas las solicitudes.', 409)
      for (const person of pending) {
        if (person.suspended) {
          changeEdge(person, 'outgoing', a.id, false)
          save(tx, person)
        } else changeRelationship(a, person, String(responses[person.id]), ctx)
      }
      a.incoming = []
      // A playlist review and the change to a public account share one revision check.
      const shared = await tx.listMetadata(a.publications)
      const changed: ListMetadata[] = []
      for (const p of shared) {
        const review = record(record(body.lists)[p.id])
        if (review.version !== p.version) throw conflict()
        if (review.rule) {
          const next = listPolicy(review.rule)
          next.selected = next.selected.filter(id => !a.blocked.includes(id) && !a.blockedBy.includes(id))
          if (JSON.stringify(p.rule) === JSON.stringify(next)) continue
          p.rule = next
          p.version++
          changed.push(p)
        }
      }
      tx.updateListRules(changed)
    }
    a.visibility = body.visibility
  }
  save(tx, a)
  return self(ctx)
}
function changeRelationship(a: Account, b: Account, action: string, ctx: Identified) {
  const rel = relationship(b, a.id)
  if (a.id === b.id || (!rel.available && !['block','unblock'].includes(action))) throw unavailable()
  if (action === 'follow') {
    if (!rel.follower) {
      const request = b.visibility === 'private'
      changeEdge(a, request ? 'outgoing' : 'following', b.id, true)
      changeEdge(b, request ? 'incoming' : 'followers', a.id, true)
    }
  } else if (action === 'unfollow') {
    changeEdge(a, 'following', b.id, false)
    changeEdge(b, 'followers', a.id, false)
    changeEdge(a, 'outgoing', b.id, false)
    changeEdge(b, 'incoming', a.id, false)
  } else if (action === 'remove') {
    changeEdge(a, 'followers', b.id, false)
    changeEdge(b, 'following', a.id, false)
  } else if (action === 'accept' || action === 'reject') {
    requireThat(a.incoming.includes(b.id) && b.outgoing.includes(a.id), 'request', 'La solicitud ya no está pendiente.', 409)
    changeEdge(a, 'incoming', b.id, false)
    changeEdge(b, 'outgoing', a.id, false)
    if (action === 'accept') {
      changeEdge(a, 'followers', b.id, true)
      changeEdge(b, 'following', a.id, true)
    }
  } else if (action === 'block' || action === 'unblock') {
    if (action === 'block') {
      sever(a, b)
      a.subscriptions = a.subscriptions.filter(x => !b.publications.includes(x))
      b.subscriptions = b.subscriptions.filter(x => !a.publications.includes(x))
      for (const signal of signals) {
        a.privacy[signal].selected = a.privacy[signal].selected.filter(id => id !== b.id)
        b.privacy[signal].selected = b.privacy[signal].selected.filter(id => id !== a.id)
      }
      ctx.tx.clearSelection(a.id, b.id)
      ctx.tx.clearSelection(b.id, a.id)
    }
    changeEdge(a, 'blocked', b.id, action === 'block')
    changeEdge(b, 'blockedBy', a.id, action === 'block')
  } else throw unavailable()
  save(ctx.tx, b)
}
export async function relationshipUpdate(ctx: Identified) {
  const { account: a, body, tx } = ctx
  const b = await getAccount(tx, body.id)
  if (body.version !== undefined && a.version !== body.version) throw conflict()
  changeRelationship(a, b, String(body.change), ctx)
  save(tx, a)
  return { ok: true }
}
export async function removeAccountData(ctx: Identified) {
  const { tx, account: a } = ctx
  const selected = await tx.db.query<{ owner: string }>("SELECT owner FROM social_docs WHERE id >= 'user:' AND id < 'user;' AND instr(json_extract(data,'$.privacy'),?) > 0", a.id)
  const aliases = unique([...a.followers, ...a.following, ...a.incoming, ...a.outgoing, ...a.blocked, ...a.blockedBy,
    ...selected.map(x => x.owner)]).filter(id => id !== a.id)
  const people = await tx.many<Account>(aliases.map(id => 'user:' + id))
  for (const b of people) {
    sever(a, b)
    changeEdge(b, 'blocked', a.id, false)
    changeEdge(b, 'blockedBy', a.id, false)
    b.subscriptions = b.subscriptions.filter(x => !a.publications.includes(x))
    for (const signal of signals) b.privacy[signal].selected = b.privacy[signal].selected.filter(x => x !== a.id)
    save(tx, b)
  }
  if (a.publications.length) releaseAccountTracks(tx, a.id)
  tx.sql('DELETE FROM social_docs WHERE owner=?', a.id)
  forgetSubscriptions(ctx, a.publications)
  tx.clearSelection(undefined, a.id)
  tx.sql("DELETE FROM social_docs WHERE id >= 'report:' AND id < 'report;' AND json_extract(data,'$.reporter')=?", a.id)
  tx.sql("DELETE FROM social_docs WHERE id >= 'evidence:' AND id < 'evidence;' AND id NOT IN (SELECT 'evidence:' || json_extract(data,'$.version') FROM social_docs WHERE id >= 'report:' AND id < 'report;' AND json_extract(data,'$.status')='open')")
  return { deleted: true }
}
