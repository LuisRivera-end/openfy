import { array, isUuid, listSnapshot, portableSong, trackKey, unique } from '../shared/catalog'
import { canCopy, permits, type Publication, type PublicationSummary } from '../shared/policy'
import { checkName, digest, getAccount, listPolicy, save, strictId, token, type Account, type Context, type Identified, type ListMetadata, type SharedList } from './model'
import { conflict, requireThat, unavailable } from './storage'

export function summary(p: SharedList | ListMetadata, owner: Account, viewer?: Account): PublicationSummary {
  return { id: p.id, name: p.name, owner: owner.id, version: p.version, count: 'count' in p ? p.count : p.songs.length,
    ...(viewer?.id === owner.id && { source: p.source, fingerprint: p.fingerprint, rule: p.rule }),
    following: viewer?.subscriptions.includes(p.id) ?? false, canCopy: canCopy(owner, viewer?.id, p.rule),
    canFollow: !!viewer && viewer.id !== p.owner && p.rule.follow }
}
export async function publish(ctx: Identified) {
  const { tx, account: a, body } = ctx
  const items = array(body.songs)
  requireThat(items.length && items.length <= 10000, 'catalog', 'Añade una canción del catálogo antes de compartir la lista.')
  const songs = items.map(portableSong)
  requireThat(songs.every(s => !!s), 'catalog', 'Solo se permiten canciones del catálogo.')
  requireThat(unique(songs.map(trackKey)).length === songs.length)
  const source = body.source
  requireThat(isUuid(source))
  const sourceKey = 'published:' + a.id + ':' + source
  const priorId = await tx.get<string>(sourceKey)
  const previous = priorId && await tx.get<SharedList>('list:' + priorId)
  if (previous) {
    if (previous.owner !== a.id || previous.version !== body.version || previous.id !== body.id) throw conflict()
  } else {
    if (body.id || body.version || body.automatic) throw conflict()
    requireThat(a.publications.length < 250, 'quota', 'Has alcanzado el límite de listas compartidas.', 429)
  }
  const name = checkName(body.name, 100)
  const fingerprint = await digest(listSnapshot({ name, trackIds: songs.map(trackKey) }))
  const p: SharedList = { id: previous ? previous.id : token(), owner: a.id, source, name, fingerprint,
    version: (previous ? previous.version : 0) + 1, rule: previous && body.automatic ? previous.rule : listPolicy(body.rule), songs }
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
  unpublish(ctx, a, p)
  return { ok: true }
}
export function unpublish(ctx: Context, a: Account, p: SharedList) {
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
export async function playlist(ctx: Context): Promise<Publication> {
  const { tx, account: viewer, body, action } = ctx
  const p = await tx.get<SharedList>('list:' + strictId(body.id))
  if (!p) throw unavailable()
  const author = await getAccount(tx, p.owner)
  if (!permits(author, viewer?.id, p.rule)) throw unavailable()
  if (action === 'playlist/copy') {
    if (!canCopy(author, viewer?.id, p.rule)) throw unavailable()
    if (body.version !== p.version) throw conflict()
    // Recheck the reader's identity, relationship and playlist version at commit.
    tx.sql('SELECT 1')
  }
  return { ...summary(p, author, viewer), songs: p.songs,
    ...(viewer?.id === p.owner && action !== 'playlist/copy' && { source: p.source, rule: p.rule }) }
}
export async function subscribe(ctx: Identified) {
  const id = strictId(ctx.body.id)
  const a = ctx.account
  if (ctx.body.enabled === true) {
    const p = await playlist(ctx)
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
  return allowed
}
