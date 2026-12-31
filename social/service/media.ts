import { array, cleanText, record } from '../shared/catalog'
import { DAY, mediaMode, relationship, type MediaKind, type MediaRef } from '../shared/policy'
import { decode } from '../shared/vault'
import { inspectJpeg } from '../shared/jpeg'
import { digest, getAccount, save, strictId, token, type Account, type Context, type Identified, type Report, type SharedList } from './model'
import { conflict, quota, requireThat, unavailable } from './storage'
import { unpublish, permittedList } from './playlists'

export type Media = MediaRef & { owner: string, kind: MediaKind, parts: string[], poster?: string, created: number }
const KB = 1000
// Only accept the subset written by the client's canvas encoder. No metadata, URLs, SVG, or scripts.
export function jpeg(data: string) {
  requireThat(typeof data === 'string' && data.length <= 240_000 && /^\/9j\/[a-zA-Z0-9+/]+={0,2}$/.test(data), 'media', 'El formato de la imagen no es válido.')
  try { return inspectJpeg(decode(data)) }
  catch { requireThat(false, 'metadata', 'Vuelve a guardar la imagen sin metadatos.') }
}
function ref(m: Media): MediaRef {
  return { id: m.id, width: m.width, height: m.height, bytes: m.bytes, frames: m.frames, fps: m.fps }
}
function mediaKind(v: unknown): MediaKind {
  requireThat(v === 'avatar' || v === 'banner')
  return v
}
export function reportKey(id: string) { return 'report:' + id }
export async function upload(ctx: Identified) {
  const { body, account: a, tx, now } = ctx
  const kind = mediaKind(body.kind)
  const old = a[kind]
  const pending = a.pending[kind]
  if (pending) {
    tx.remove('media:' + pending)
    tx.remove(reportKey(pending))
    delete a.pending[kind]
  }
  if (ctx.action === 'media/remove') {
    if (old) tx.remove('media:' + old.id)
    delete a[kind]
    save(tx, a)
    return { ok: true }
  }
  const parts = array(body.parts)
  requireThat(parts.length && parts.length <= (kind === 'avatar' ? 1 : 60) && parts.every(x => typeof x === 'string'))
  const info = parts.map(jpeg)
  const first = info[0]!
  requireThat(info.every(i => i.width === first.width && i.height === first.height))
  const size = info.reduce((sum, i) => sum + i.bytes, 0)
  requireThat(size <= (kind === 'avatar' ? 35 : 900) * KB, 'media', 'Elige un clip más corto o una imagen más ligera.', 413)
  // Keep a smaller cover only when it differs. Old clients send avatar pixels twice.
  const poster = body.poster && body.poster !== parts[0] ? String(body.poster) : undefined
  requireThat((poster ? jpeg(poster).bytes : first.bytes) <= 80 * KB)
  const id = token()
  const item: Media = { id, kind, owner: a.id, width: first.width, height: first.height, fps: Math.max(1, Math.min(12, Math.floor(Number(body.fps) || 1))),
    bytes: size, frames: parts.length, parts, poster, created: now }
  tx.put('media:' + id, item, { owner: a.id })
  a.pending[kind] = id
  const report: Report = { id, owner: a.id, kind, automatic: true, created: now, target: a.id, version: id,
    text: '@' + a.handle, status: 'open', priority: 0, reason: 'Nueva imagen para revisión' }
  if (ctx.admin) {
    if (old) tx.remove('media:' + old.id)
    a[kind] = ref(item)
    delete a.pending[kind]
  } else tx.put(reportKey(id), report, { owner: a.id })
  save(tx, a)
  return { id, pending: !ctx.admin }
}
export async function getMedia(ctx: Context) {
  const { body, tx, now } = ctx
  const kind = mediaKind(body.kind)
  const a = await getAccount(tx, body.owner)
  const rel = relationship(a, ctx.account?.id)
  const id = strictId(body.id)
  const review = !!body.review && ctx.admin
  const allowed = rel.available && (kind === 'avatar' || rel.approved) && a[kind]?.id === id
  if (!review && !allowed && !(rel.self && a.pending[kind] === id)) throw unavailable()
  if (review) {
    const r = await tx.get<Report>(reportKey(strictId(body.review)))
    if (!r || r.status !== 'open' || r.owner !== a.id || r.version !== id || r.kind !== kind) throw unavailable()
  }
  const date = new Date(now), year = date.getUTCFullYear(), month = date.getUTCMonth()
  const end = Date.UTC(year, month + 1, 1), start = Date.UTC(year, month, 1)
  const key = 'traffic:' + start
  const limit = ctx.settings.transferBytes ?? 20_000_000_000
  const [usage] = await tx.db.query<{ value: number }>('SELECT value FROM social_limits WHERE id=?', key)
  const used = usage?.value ?? 0
  const mode = mediaMode({ used, limit, reserved: Math.min(1_000_000_000, limit / 20), pending: 0,
    viewsLeft: Math.ceil(Math.max(500, used / Math.max(DAY, now - start) * DAY / 1_000_000) * (end - now) / DAY) })
  if (body.cached === true && !review) return { cached: true, mode, id }
  if (mode === 'none' && !review) return { mode, id }
  const m = await tx.get<Media>('media:' + id)
  if (!m || m.owner !== a.id || m.kind !== kind) throw unavailable()
  const still = !review && (body.poster || mode === 'poster' || (mode === 'tap' && !body.play))
  let parts = still ? [m.poster ?? m.parts[0]!] : m.parts
  let fps = m.fps
  if (!review && !still && mode !== 'full' && parts.length > 1) {
    let step = 1
    while (parts.length > 1 && parts.reduce((sum, p) => sum + p.length, 0) > 660_000) {
      step++
      parts = m.parts.filter((_, i) => i % step === 0)
    }
    fps = Math.max(1, fps / step)
  }
  const bytes = JSON.stringify(parts).length + 240
  await quota(tx.db, key, limit, bytes, end + DAY)
  return { id, mode, parts, fps, still: !!still }
}
export async function report(ctx: Context) {
  const { tx, body, account: me, now } = ctx
  const owner = await getAccount(tx, body.owner)
  if (!relationship(owner, me?.id).available) throw unavailable()
  const reason = cleanText(body.reason, 400)
  requireThat(reason.length >= 3)
  const r: Report = { id: '', owner: owner.id, reporter: me?.id, created: now, kind: 'profile', target: owner.id,
    version: String(owner.version), text: '@' + owner.handle + ' · ' + owner.name + ' · ' + owner.bio, reason,
    status: 'open', priority: /menor|amenaz|violencia|acoso|abuso/i.test(reason) ? 2 : 1 }
  if (body.kind === 'playlist') {
    const { info: p } = await permittedList(ctx)
    if (p.owner !== owner.id) throw unavailable()
    Object.assign(r, { kind: 'playlist', target: p.id, version: String(p.version), text: p.name })
  } else if (body.kind === 'avatar' || body.kind === 'banner') {
    const m = owner[body.kind]
    if (!m || m.id !== body.id || body.kind === 'banner' && !relationship(owner, me?.id).approved) throw unavailable()
    r.kind = body.kind
    r.version = m.id
  }
  // Repeated submissions do not create a second ticket or extend retention.
  r.id = (await digest(JSON.stringify(['report-v1', r.owner, r.reporter, r.kind, r.target, r.version, r.reason]))).slice(0, 32)
  const prior = await tx.get<Report>(reportKey(r.id))
  if (prior && prior.created + DAY * 30 > now) return { ok: true }
  if (r.kind === 'avatar' || r.kind === 'banner') {
    const key = 'evidence:' + r.version
    if (!await tx.get<Media>(key)) {
      const media = await tx.get<Media>('media:' + r.version)
      if (media) tx.put(key, { ...media, captured: now }, { owner: owner.id, expires: now + DAY * 7 })
    }
  }
  tx.put(reportKey(r.id), r, { owner: owner.id, expires: now + DAY * 30 })
  return { ok: true }
}
export async function moderation(ctx: Identified) {
  if (!ctx.admin) throw unavailable()
  const { tx, body, action } = ctx
  if (action === 'moderation') {
    const rows = await tx.db.query<{data: string}>("SELECT data FROM social_docs WHERE id >= 'report:' AND id < 'report;' AND (expires=0 OR expires>?) AND json_extract(data,'$.status')='open' ORDER BY json_extract(data,'$.priority') DESC, json_extract(data,'$.created') LIMIT 100", ctx.now)
    return rows.map(row => { const { reporter, ...safe } = JSON.parse(row.data) as Report; return safe })
  }
  const r = await tx.get<Report>(reportKey(strictId(body.id)))
  if (!r || r.status !== 'open' || (!r.automatic && r.created + DAY * 30 <= ctx.now)) throw unavailable()
  if (action === 'moderation/evidence') {
    const evidence = await tx.get<Media & { captured: number }>('evidence:' + r.version)
    const m = evidence && evidence.captured + DAY * 7 > ctx.now ? evidence : await tx.get<Media>('media:' + r.version)
    if (!m || m.owner !== r.owner || m.kind !== r.kind) throw unavailable()
    return { parts: m.parts, fps: m.fps }
  }
  const decision = cleanText(body.reason, 300)
  const choice = body.decision
  requireThat(decision && ['approved','suspended','removed','dismissed'].includes(String(choice)))
  const a = await tx.get<Account>('user:' + r.owner)
  if (!a || a.id === ctx.account.id && choice === 'suspended') throw unavailable()
  if (choice === 'suspended') {
    a.suspended = true
    for (const id of a.devices) tx.remove('device:' + id)
    a.devices = []
    tx.remove('activity:' + a.id)
  } else if (r.automatic && (r.kind === 'banner' || r.kind === 'avatar')) {
    const m = await tx.get<Media>('media:' + r.version)
    if (!m || a.pending[r.kind] !== m.id) throw conflict()
    if (choice === 'approved') {
      const old = a[r.kind]
      if (old) tx.remove('media:' + old.id)
      a[r.kind] = ref(m)
    } else tx.remove('media:' + m.id)
    delete a.pending[r.kind]
  } else if (choice === 'removed') {
    if (r.kind === 'playlist') {
      const p = await tx.get<SharedList>('list:' + r.target)
      if (!p || p.owner !== a.id || String(p.version) !== r.version) throw conflict()
      await unpublish(ctx, a, p)
    } else if (r.kind === 'profile') {
      if (r.text !== '@' + a.handle + ' · ' + a.name + ' · ' + a.bio) throw conflict()
      a.bio = ''
      a.name = a.handle
    } else if (a[r.kind]?.id === r.version) {
      tx.remove('media:' + r.version)
      delete a[r.kind]
    } else throw conflict()
  }
  save(tx, a)
  if (!r.automatic && (r.kind === 'banner' || r.kind === 'avatar')) {
    tx.sql("DELETE FROM social_docs WHERE id=? AND NOT EXISTS(SELECT 1 FROM social_docs WHERE id >= 'report:' AND id < 'report;' AND json_extract(data,'$.version')=? AND json_extract(data,'$.status')='open')", 'evidence:' + r.version, r.version)
  }
  tx.put(reportKey(r.id), { ...r, status: choice, decision }, { owner: a.id, expires: ctx.now + DAY * 30 })
  return { ok: true }
}
