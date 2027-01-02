import { array, isUuid, listSnapshot, unique } from '../shared/catalog'
import { canCopy, permits, type PlaylistResponse, type PublicationSummary } from '../shared/policy'
import { checkName, digest, getAccount, listPolicy, save, strictId, token, type Account, type Context, type Identified, type ListMetadata, type SharedList } from './model'
import { conflict, requireThat, unavailable } from './storage'
import { itemsOf, releaseTracks, resolveTracks, storeTracks, video } from './track-catalog'
import { status } from './activity'

export function summary(p: SharedList | ListMetadata, owner: Account, viewer?: Account): PublicationSummary {
  const first = 'count' in p ? undefined : itemsOf(p)[0]
  const firstVideo = 'count' in p ? p.firstVideo : first && video(first)
  return { firstVideo, id: p.id, name: p.name, owner: owner.id, version: p.version, count: 'count' in p ? p.count : itemsOf(p).length,
    ...(viewer?.id === owner.id && { source: p.source, fingerprint: p.fingerprint, rule: p.rule, compact: true }),
    following: viewer?.subscriptions.includes(p.id) ?? false, canCopy: canCopy(owner, viewer?.id, p.rule),
    canFollow: !!viewer && viewer.id !== p.owner && p.rule.follow }
}
export async function publish(ctx: Identified) {
  const { tx, account: a, body } = ctx
  const items = array(body.songs)
  requireThat(items.length && items.length <= 10000, 'catalog', 'Añade una canción del catálogo antes de compartir la lista.')
  const source = body.source
  requireThat(isUuid(source))
  const sourceKey = 'published:' + a.id + ':' + source
  const priorId = await tx.get<string>(sourceKey)
  const previous = priorId ? await tx.get<SharedList>('list:' + priorId) : undefined
  if (previous) {
    if (previous.owner !== a.id || previous.version !== body.version || previous.id !== body.id) throw conflict()
  } else {
    if (body.id || body.version || body.automatic) throw conflict()
    requireThat(a.publications.length < 250, 'quota', 'Has alcanzado el límite de listas compartidas.', 429)
  }
  const name = checkName(body.name, 100)
  const version = (previous?.version ?? 0) + 1
  const rule = previous && body.automatic ? previous.rule : listPolicy(body.rule)
  const catalog = await storeTracks(tx, items, previous, version)
  const fingerprint = await digest(listSnapshot({ name, trackIds: catalog.tracks.map(ref => 'youtube:' + video(ref)) }))
  const p: SharedList = { id: previous ? previous.id : token(), owner: a.id, source, name, fingerprint, version, rule, ...catalog }
  tx.put('list:' + p.id, p, { owner: a.id })
  if (!previous) {
    tx.put(sourceKey, p.id, { owner: a.id })
    a.publications.push(p.id)
  }
  save(tx, a)
  return { ...summary(p, a, a), source, rule: p.rule }
}
export async function withdraw(ctx: Identified) {
  const { tx, account: a, body } = ctx
  const p = await tx.get<SharedList>('list:' + strictId(body.id))
  if (!p || p.owner !== a.id) throw unavailable()
  if (p.version !== body.version) throw conflict()
  await unpublish(ctx, a, p)
  return { ok: true }
}
export async function unpublish(ctx: Context, a: Account, p: SharedList) {
  await releaseTracks(ctx.tx, itemsOf(p))
  ctx.tx.remove('list:' + p.id)
  ctx.tx.remove('published:' + a.id + ':' + p.source)
  a.publications = a.publications.filter(x => x !== p.id)
  forgetSubscriptions(ctx, [p.id])
  save(ctx.tx, a)
}
// A playlist can have subscribers who do not follow its owner. Remove dangling
// references atomically, including subscriptions confirmed just before this batch.
export function forgetSubscriptions(ctx: Context, ids: string[]) {
  if (!ids.length) return
  const encoded = JSON.stringify(ids)
  ctx.tx.sql(`
    UPDATE social_docs AS d SET rev = rev + 1, data = json_set(data,
      '$.version', json_extract(data,'$.version') + 1,
      '$.subscriptions', json((SELECT json_group_array(s.value) FROM json_each(d.data, '$.subscriptions') s
                              WHERE s.value NOT IN (SELECT value FROM json_each(?)))))
    WHERE d.id >= 'user:' AND d.id < 'user;' AND EXISTS(
      SELECT 1 FROM json_each(d.data,'$.subscriptions') s WHERE s.value IN (SELECT value FROM json_each(?)))`, encoded, encoded)
}
export async function permittedList(ctx: Context, since = 0) {
  const { tx, account: viewer, body } = ctx
  const p = await tx.publication(strictId(body.id), since)
  if (!p) throw unavailable()
  const author = await getAccount(tx, p.owner)
  if (!permits(author, viewer?.id, p.rule)) throw unavailable()
  return { p, info: summary(p, author, viewer) }
}

export async function playlist(ctx: Context): Promise<PlaylistResponse> {
  const { tx, body, action } = ctx
  const since = typeof body.ifVersion === 'number' && Number.isSafeInteger(body.ifVersion) && body.ifVersion > 0 ? body.ifVersion : 0
  const { p, info } = await permittedList(ctx, since)
  if (action === 'playlist/copy') {
    if (!info.canCopy) throw unavailable()
    if (body.version !== p.version) throw conflict()
    // Even a cache hit needs a serializable check of the copy permission.
    tx.sql('SELECT 1')
  }
  // Only the metadata is cacheable. Rebuild every viewer-dependent field.
  const meta = body.withStatus === true && ctx.account && ctx.device
    ? { ...info, status: await status({ ...ctx, account: ctx.account, device: ctx.device }) } : info
  if ('count' in p) return { ...meta, unchanged: true }
  const items = itemsOf(p)
  if (since && since < p.version && p.tracks && since >= (p.compactSince ?? 1)) {
    const changed = items.filter(item => (p.changed?.[video(item)] ?? 1) > since)
    return { ...meta, order: items.map(video), songs: await resolveTracks(tx, changed) }
  }
  return { ...meta, songs: await resolveTracks(tx, items) }
}
export async function subscribe(ctx: Identified) {
  const id = strictId(ctx.body.id)
  const a = ctx.account
  if (ctx.body.enabled === true) {
    const { info: p } = await permittedList(ctx)
    if (!p.canFollow) throw unavailable()
    a.subscriptions = unique([...a.subscriptions, id])
  } else a.subscriptions = a.subscriptions.filter(x => x !== id)
  save(ctx.tx, a)
  return { ok: true }
}
export async function subscriptions(ctx: Identified) {
  const rows = await ctx.tx.listMetadata(ctx.account.subscriptions)
  const authors = await ctx.tx.many<Account>(unique(rows.map(p => 'user:' + p.owner)))
  const people = new Map(authors.map(a => [a.id, a]))
  const allowed: PublicationSummary[] = []
  for (const p of rows) {
    const a = people.get(p.owner)
    if (a && p.rule.follow && permits(a, ctx.account.id, p.rule)) allowed.push(summary(p, a, ctx.account))
  }
  if (ctx.body.conditional !== true) return allowed
  // Recompute the viewer's projection before comparing the index. A block,
  // change of audience or loss of copy permissions can change this response
  // without any change in the set of subscriptions.
  const tag = await digest(JSON.stringify(allowed))
  return { tag, items: ctx.body.tag === tag ? undefined : allowed,
    status: ctx.body.withStatus === true ? await status(ctx) : undefined }
}
