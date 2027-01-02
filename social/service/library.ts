import { catalog, record } from '../shared/catalog'
import type { LibraryCopy, Sealed } from '../shared/vault'
import type { Protection } from '../shared/policy'
import { digest, save, strictId, token, type Identified } from './model'
import { recent } from './identity'
import { conflict, requireThat, unavailable } from './storage'

interface Manifest {
  id: string, owner: string, rev: number, mode: Protection, count: number, expires: number,
  authorization?: string, proof: string, device: string, saves?: [minute: number, count: number]
}
const block = (id: string, n: number) => 'part:' + id + ':' + n
const head = (id: string) => 'library:' + id
function sealed(raw: unknown): Sealed {
  const x = record(raw)
  requireThat(x.v === 1 && typeof x.iv === 'string' && /^[\w+/]{16}$/.test(x.iv) &&
    typeof x.data === 'string' && /^[\w+/]+={0,2}$/.test(x.data) && x.data.length >= 96 &&
    typeof x.authorization === 'string' && /^[0-9a-f]{64}$/.test(x.authorization))
  return { v: 1, iv: x.iv, data: x.data, authorization: x.authorization }
}
async function read(ctx: Identified, m: Manifest): Promise<LibraryCopy> {
  const values = await ctx.tx.many<{ chunk: string }>(Array.from({ length: m.count }, (_, n) => block(m.id, n)))
  requireThat(values.length === m.count, 'incomplete', 'La copia aún está incompleta. Conserva tu biblioteca local.', 503)
  const raw = values.map(v => v.chunk).join('')
  requireThat(await digest(raw) === m.proof, 'incomplete', 'No se ha podido verificar el respaldo. Vuelve a intentarlo.', 503)
  return JSON.parse(raw) as LibraryCopy
}
// Shared by both protocols. Nothing is written before these checks.
async function incoming(ctx: Identified, m?: Manifest) {
  const { body, account: a } = ctx
  const input = record(body.copy)
  requireThat(input.mode === 'automatic' || input.mode === 'advanced')
  if (input.mode !== a.mode) {
    requireThat(body.change === true, 'mode', 'Confirma el cambio de protección.', 409)
    recent(ctx)
  }
  if (m?.authorization) requireThat(typeof body.unlock === 'string' && (await digest(body.unlock)) === m.authorization,
    'locked', 'Desbloquea la biblioteca antes de modificarla.', 403)
  const copy: LibraryCopy = input.mode === 'automatic'
    ? { mode: 'automatic', data: catalog(input.data) } : { mode: 'advanced', data: sealed(input.data) }
  const raw = JSON.stringify(copy)
  const chunks: string[] = []
  for (let i = 0; i < raw.length;) {
    let end = Math.min(i + 350_000, raw.length)
    if (end < raw.length && /[\ud800-\udbff]/.test(raw[end - 1]!)) end--
    chunks.push(raw.slice(i, end))
    i = end
  }
  requireThat(chunks.length <= 24, 'capacity', 'La copia excede el límite actual. La versión anterior sigue protegida.', 413)
  return { chunks, mode: copy.mode, proof: await digest(raw), authorization: copy.mode === 'advanced' ? copy.data.authorization : undefined }
}
// One atomic batch replaces the copy. A rejected check, a stale revision or a lack of
// space leaves every block of the previous version in place.
async function replace(ctx: Identified, m?: Manifest) {
  const { tx, body, account: a, device, now } = ctx
  // The answer to this same copy was lost. Confirm it without another revision.
  if (m && body.rev === a.libraryRev - 1 && m.device === device.id && m.proof === body.proof)
    return { rev: a.libraryRev, mode: a.mode, version: a.version }
  if (body.rev !== a.libraryRev) throw conflict()
  const minute = Math.floor(now / 60_000)
  const saves = m?.saves?.[0] === minute ? m.saves[1] + 1 : 1
  requireThat(saves <= 12, 'quota', 'Límite de uso alcanzado. Vuelve a intentarlo más tarde.', 429)
  const next = await incoming(ctx, m)
  requireThat(body.proof === next.proof, 'incomplete', 'La verificación falló. Se conserva la copia anterior.', 409)
  const id = m?.id ?? token()
  const old = Array.from({ length: m?.count ?? 0 }, (_, n) => block(id, n))
  await tx.load(old)
  next.chunks.forEach((chunk, n) => {
    const key = block(id, n)
    if (!old.includes(key) || tx.loaded<{ chunk: string }>(key)?.chunk !== chunk) tx.put(key, { chunk }, { owner: a.id })
  })
  for (const key of old.slice(next.chunks.length)) tx.remove(key)
  a.libraryRev++
  a.mode = next.mode
  tx.put(head(a.id), { id, owner: a.id, rev: a.libraryRev, mode: next.mode, count: next.chunks.length, expires: 0,
    authorization: next.authorization, proof: next.proof, device: device.id, saves: [minute, saves] } satisfies Manifest, { owner: a.id })
  save(tx, a)
  return { rev: a.libraryRev, mode: a.mode, version: a.version }
}
export async function library(ctx: Identified) {
  const { tx, body, account: a, action, now, device } = ctx
  const m = await tx.get<Manifest>(head(a.id))
  const slot = 'preparing:' + device.id
  if ((m?.rev ?? 0) !== a.libraryRev || m && m.mode !== a.mode) throw conflict()
  if (action === 'library/read' && !body.candidate) {
    return { rev: a.libraryRev, mode: a.mode, copy: m ? await read(ctx, m) : undefined }
  }
  if (action === 'library/save') return replace(ctx, m)
  if (action === 'library/prepare') {
    if (body.rev !== a.libraryRev) throw conflict()
    const { chunks, mode, proof, authorization } = await incoming(ctx, m)
    const expires = now + 600_000
    const id = token()
    const candidate: Manifest = { owner: a.id, id, rev: a.libraryRev + 1, mode, count: chunks.length, expires,
      authorization, proof, device: device.id }
    // Only one unfinished copy per device. A failed replacement rolls this cleanup back as well.
    const previous = await tx.get<string>(slot)
    if (previous && previous !== m?.id) {
      tx.remove('draft:' + previous)
      tx.sql('DELETE FROM social_docs WHERE owner=? AND id >= ? AND id < ? AND expires>0', a.id, 'part:' + previous + ':', 'part:' + previous + ':\uffff')
    }
    tx.put(slot, id, { owner: a.id, expires })
    tx.put('draft:' + id, candidate, { owner: a.id, expires })
    chunks.forEach((chunk, n) => tx.put(block(id, n), { chunk }, { owner: a.id, expires }))
    return { candidate: id, rev: candidate.rev }
  }
  const id = strictId(body.candidate)
  const candidate = await tx.get<Manifest>('draft:' + id)
  if (!candidate || candidate.owner !== a.id || candidate.device !== device.id || candidate.expires <= now) throw unavailable()
  if (candidate.rev !== a.libraryRev + 1) throw conflict()
  if (action === 'library/read') return { rev: candidate.rev, mode: candidate.mode, copy: await read(ctx, candidate), proof: candidate.proof }
  requireThat(action === 'library/commit' && body.proof === candidate.proof)
  if (candidate.mode !== a.mode) recent(ctx)
  await read(ctx, candidate)
  // This batch is atomic. Failed uploads and expired drafts never replace the live manifest.
  if (m) for (let n = 0; n < m.count; n++) tx.remove(block(m.id, n))
  tx.remove('draft:' + id)
  if (await tx.get<string>(slot) === id) tx.remove(slot)
  tx.sql('UPDATE social_docs SET expires=0 WHERE owner=? AND id >= ? AND id < ?', a.id, 'part:' + id + ':', 'part:' + id + ':\uffff')
  tx.put(head(a.id), { ...candidate, expires: 0 }, { owner: a.id })
  a.libraryRev = candidate.rev
  a.mode = candidate.mode
  save(tx, a)
  return { rev: a.libraryRev, mode: a.mode }
}
