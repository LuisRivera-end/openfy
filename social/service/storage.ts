import type { ListMetadata, SharedList } from './model'

export type Arg = string | number | null
export type Query = [string, ...Arg[]]
export interface Storage {
  query<T>(sql: string, ...args: Arg[]): Promise<T[]>
  batch(items: Query[]): Promise<void>
}
export class ApiError extends Error {
  constructor(public status: number, public code: string, message: string) { super(message) }
}
export function requireThat(test: unknown, code = 'invalid', message = 'Revisa los datos e inténtalo de nuevo.', status = 400): asserts test {
  if (!test) throw new ApiError(status, code, message)
}
export function conflict() { return new ApiError(409, 'conflict', 'Hay cambios más recientes. Actualiza antes de guardar.') }
export function unavailable() { return new ApiError(404, 'unavailable', 'Este contenido no está disponible.') }
type Row = { id: string, rev: number, data: string, expires?: number, owner?: string | null, search?: string | null }
type Options = { expires?: number, owner?: string, search?: string }
type Change = Options & { value: unknown, dataOnly?: boolean }
const CHUNK = 75
const listFields = "json_set(json_remove(data,'$.songs','$.tracks','$.changed'),'$.count',COALESCE(json_array_length(data,'$.tracks'),json_array_length(data,'$.songs')),'$.firstVideo',COALESCE(json_extract(data,'$.songs[0].videoId'),json_extract(data,'$.tracks[0].videoId'),substr(json_extract(data,'$.tracks[0]'),1,11)))"
export const MAX_PAYLOAD_BYTES = 350_000_000
const fields = 'id,rev,data,expires,owner,search'
const indexed = ['expires','owner','search'] as const
const column = { rev: 1, data: 2, expires: 3, owner: 4, search: 5 }

// D1 and local SQLite run the same statements. Read versions cover permission checks as
// well as the changed keys, so a concurrent block can invalidate a pending copy.
export class Transaction {
  private versions = new Map<string, number>()
  private values = new Map<string, unknown>()
  private stored = new Map<string, Pick<Row, typeof indexed[number]>>()
  private changes = new Map<string, Change>()
  private metadata = new Map<string, ListMetadata>()
  private removedSelections: [string | null, string][] = []
  private extra: Query[] = []
  constructor(public db: Storage, public now: number, private capacity = MAX_PAYLOAD_BYTES) {}
  private remember(row: Row) {
    if (this.versions.has(row.id)) return
    this.versions.set(row.id, row.rev)
    this.values.set(row.id, JSON.parse(row.data))
    this.stored.set(row.id, row)
  }
  async load(ids: string[]) {
    const missing = [...new Set(ids)].filter(id => !this.versions.has(id))
    while (missing.length) {
      const batch = missing.splice(0, 10000)
      const rows = batch.length > CHUNK
        ? await this.db.query<Row>('SELECT ' + fields + ' FROM social_docs WHERE id IN (SELECT value FROM json_each(?))', JSON.stringify(batch))
        : await this.db.query<Row>('SELECT ' + fields + ' FROM social_docs WHERE id IN (' + batch.map(() => '?').join(',') + ')', ...batch)
      rows.forEach(row => this.remember(row))
      for (const id of batch) if (!this.versions.has(id)) this.versions.set(id, 0)
    }
  }
  async get<T>(id: string): Promise<T | undefined> {
    await this.load([id])
    return this.loaded<T>(id)
  }
  expiry(id: string) { return this.stored.get(id)?.expires }
  // Read a value shown in a response without making this write depend on its revision.
  async peek<T>(id: string): Promise<T | undefined> {
    if (this.versions.has(id)) return this.loaded<T>(id)
    const [row] = await this.db.query<Row>('SELECT data FROM social_docs WHERE id=?', id)
    return row && JSON.parse(row.data) as T
  }
  // Batch consumers may visit thousands of tracks. Avoid a new promise and
  // a one-element Set for each row that was already loaded in one statement.
  loaded<T>(id: string): T | undefined {
    if (!this.versions.has(id)) throw new Error('Expected a loaded row')
    return this.values.get(id) as T | undefined
  }
  async many<T>(ids: string[]): Promise<T[]> {
    await this.load(ids)
    return ids.map(id => this.values.get(id) as T).filter(Boolean)
  }
  // An account may own hundreds of playlists. Keep their track arrays in SQLite while
  // listing profiles, subscriptions or reviewing a transition to a public account.
  async publication(id: string, since: number): Promise<ListMetadata | SharedList | undefined> {
    const key = 'list:' + id
    if (!since) return this.get<SharedList>(key)
    const [row] = await this.db.query<Row>(
      `SELECT id,rev,CASE WHEN ? BETWEEN COALESCE(json_extract(data,'$.contentVersion'),json_extract(data,'$.version'))
        AND json_extract(data,'$.version') THEN ${listFields} ELSE data END AS data FROM social_docs WHERE id=?`,
      since, key)
    if (!row) return
    if (this.versions.has(key) && this.versions.get(key) !== row.rev) throw conflict()
    this.versions.set(key, row.rev)
    return JSON.parse(row.data) as ListMetadata | SharedList
  }
  async listMetadata(ids: string[]) {
    const missing = [...new Set(ids)].filter(id => !this.metadata.has(id))
    while (missing.length) {
      const batch = missing.splice(0, CHUNK).map(id => 'list:' + id)
      const sql = `SELECT id,rev,${listFields} AS data FROM social_docs WHERE id IN (SELECT value FROM json_each(?))`
      for (const row of await this.db.query<Row>(sql, JSON.stringify(batch))) {
        if (this.versions.has(row.id) && this.versions.get(row.id) !== row.rev) throw conflict()
        this.versions.set(row.id, row.rev)
        const p = JSON.parse(row.data) as ListMetadata
        this.metadata.set(p.id, p)
      }
    }
    return ids.map(id => this.metadata.get(id)).filter((p): p is ListMetadata => !!p)
  }
  updateListRules(rows: ListMetadata[]) {
    // Use one bound update per small batch, even when the owner reviewed many lists.
    for (let start = 0; start < rows.length; start += CHUNK) {
      const changes = rows.slice(start, start + CHUNK).map(p => ['list:' + p.id, p.rule, p.version])
      this.sql("UPDATE social_docs AS d SET rev=d.rev+1,data=json_set(d.data,'$.rule',json_extract(r.value,'$[1]'),'$.version',json_extract(r.value,'$[2]')) FROM json_each(?) AS r WHERE d.id=json_extract(r.value,'$[0]')", JSON.stringify(changes))
    }
  }
  clearSelection(owner: string | undefined, person: string) {
    this.removedSelections.push([owner ?? null, person])
  }
  async list<T>(prefix: string, owner?: string, limit = 100, after = ''): Promise<T[]> {
    const params: Arg[] = [prefix, prefix + '\uffff', after]
    if (owner) params.push(owner)
    const rows = await this.db.query<Row>('SELECT ' + fields + ' FROM social_docs WHERE id >= ? AND id < ? AND id > ?' +
      (owner ? ' AND owner=?' : '') + ' ORDER BY id LIMIT ?', ...params, limit)
    rows.forEach(row => this.remember(row))
    return rows.map(r => this.values.get(r.id) as T).filter(Boolean)
  }
  async search<T>(term: string) {
    const rows = await this.db.query<Row>('SELECT ' + fields + ' FROM social_docs WHERE search IS NOT NULL AND instr(search,?) > 0 ORDER BY search LIMIT 40', term)
    rows.forEach(row => this.remember(row))
    return rows.map(r => this.values.get(r.id) as T)
  }
  put(id: string, value: unknown, options: Options = {}) {
    if (!this.versions.has(id)) this.versions.set(id, 0)
    this.values.set(id, value)
    this.changes.set(id, { value, ...options })
  }
  // Heartbeats and sequence numbers do not need to rewrite owner, search or expiry indexes.
  rewrite(id: string, value: unknown) {
    if (!this.versions.get(id) || this.changes.has(id)) throw conflict()
    this.values.set(id, value)
    this.changes.set(id, { value, dataOnly: true })
  }
  remove(id: string) {
    this.values.delete(id)
    this.changes.set(id, { value: undefined })
  }
  sql(...q: Query) { this.extra.push(q) }
  changed(prefix: string) {
    return [...this.changes.keys()].filter(id => id.startsWith(prefix)).map(id => id.slice(prefix.length))
  }
  async commit() {
    if (!this.changes.size && !this.extra.length && !this.removedSelections.length) return
    const queries: Query[] = [
      ['INSERT INTO social_guard(ok) SELECT 0 WHERE EXISTS (SELECT 1 FROM json_each(?) AS expected LEFT JOIN social_docs AS d ON d.id=json_extract(expected.value, \'$[0]\') WHERE COALESCE(d.rev,0) <> json_extract(expected.value, \'$[1]\'))',
        JSON.stringify([...this.versions])],
    ]
    // Keep mass privacy reviews and account removal within a single D1 batch.
    // json_each also keeps parameter counts independent of the number of people affected.
    const removes: string[] = []
    // D1 bills every index entry. Update existing rows in place and name only the
    // indexed columns that changed. The guard above already proves that they exist.
    const groups = new Map<string, { rows: Arg[][], bytes: number }>()
    const flush = (kind: string) => {
      const rows = groups.get(kind)?.rows
      groups.delete(kind)
      if (!rows) return
      const values = JSON.stringify(rows)
      if (kind === 'new') {
        queries.push(['INSERT INTO social_docs(' + fields + ") SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]'),json_extract(value,'$[3]'),json_extract(value,'$[4]'),json_extract(value,'$[5]') FROM json_each(?)", values])
        return
      }
      const names = kind.split(',') as (keyof typeof column)[]
      if (rows.length === 1) queries.push(['UPDATE social_docs SET ' + names.map(name => name + '=?').join(',') + ' WHERE id=?', ...names.map(name => rows[0]![column[name]]!), rows[0]![0]!])
      else queries.push(['UPDATE social_docs AS d SET ' + names.map(name => name + "=json_extract(r.value,'$[" + column[name] + "]')").join(',') +
        " FROM json_each(?) AS r WHERE d.id=json_extract(r.value,'$[0]')", values])
    }
    for (const [id, v] of this.changes) {
      if (v.value === undefined) { removes.push(id); continue }
      const data = JSON.stringify(v.value)
      const size = new TextEncoder().encode(data).length
      requireThat(size <= 1_950_000, 'tooLarge', 'La biblioteca supera el espacio disponible para este bloque.', 413)
      // Separate keys may change together. Use a fresh revision even when an identifier is reused.
      const rev = crypto.getRandomValues(new Uint32Array(1))[0]! + 1
      const next = { expires: v.expires ?? 0, owner: v.owner ?? null, search: v.search ?? null }
      const row: Arg[] = [id, rev, data, next.expires, next.owner, next.search]
      const stored = this.stored.get(id)
      const changed = v.dataOnly ? [] : indexed.filter(name => !stored || stored[name] !== next[name])
      const kind = this.versions.get(id) ? ['rev', 'data', ...changed].join(',') : 'new'
      // Large blocks travel alone so a group stays far below the bound parameter limit.
      if ((groups.get(kind)?.bytes ?? 0) + size > 600_000) flush(kind)
      const group = groups.get(kind) ?? { rows: [], bytes: 0 }
      groups.set(kind, group)
      group.rows.push(row)
      group.bytes += size + id.length + 100
    }
    for (const kind of [...groups.keys()]) flush(kind)
    if (removes.length) queries.push(['DELETE FROM social_docs WHERE id IN (SELECT value FROM json_each(?))', JSON.stringify(removes)])
    queries.push(...this.extra)
    if (this.removedSelections.length) {
      // Blocks must take precedence even over an audience edited in this same review.
      queries.push([`WITH removed(owner,person) AS (SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]') FROM json_each(?))
        UPDATE social_docs AS d SET rev=rev+1,data=json_set(data,'$.version',json_extract(data,'$.version')+1,
          '$.rule.selected',json((SELECT json_group_array(value) FROM json_each(d.data,'$.rule.selected')
            WHERE value NOT IN (SELECT person FROM removed WHERE owner IS NULL OR owner=d.owner))))
        WHERE d.id >= 'list:' AND d.id < 'list;' AND EXISTS(
          SELECT 1 FROM json_each(d.data,'$.rule.selected') WHERE value IN
          (SELECT person FROM removed WHERE owner IS NULL OR owner=d.owner))`, JSON.stringify(this.removedSelections)])
    }
    // Leave headroom under the physical database ceiling for indexes, consent and account removal.
    // The final check and the upload are atomic, including simultaneous uploads from different devices.
    // Catalog growth always includes a list publication. A withdrawal that
    // only shrinks pages must still work after a reduction of the budget.
    const bulky = [...this.changes].filter(([id, row]) => row.value !== undefined &&
      /^(?:part|list|media|evidence):/.test(id) && !/^part:(?:directory|catalog):/.test(id))
    if (bulky.length) {
      const available = Math.min(MAX_PAYLOAD_BYTES, Math.max(0, this.capacity))
      const limit = bulky.some(([id]) => id.startsWith('media:')) ? available * .8 :
        bulky.some(([id]) => id.startsWith('list:')) ? available * .9 : available
      queries.push(['INSERT INTO social_capacity(ok) SELECT 0 WHERE (SELECT bytes FROM social_usage WHERE id=1) > ?', Math.floor(limit)])
    }
    try { await this.db.batch(queries) }
    catch (err) {
      if (String(err).includes('social_space') || String(err).includes('ok = 2') || String(err).includes('SQLITE_FULL'))
        throw new ApiError(429, 'capacity', 'No queda espacio para esta subida. Los datos de este equipo y la versión anterior se conservan.')
      if (String(err).includes('social_fresh') || String(err).includes('ok = 1')) throw conflict()
      throw err
    }
  }
}

export async function quota(db: Storage, key: string, limit: number, amount: number, expires: number) {
  requireThat(Number.isSafeInteger(amount) && amount > 0 && amount <= limit,
    'quota', 'Límite de uso alcanzado. Vuelve a intentarlo más tarde.', 429)
  const [row] = await db.query<{ value: number }>('INSERT INTO social_limits(id,value,expires) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET value=value+excluded.value WHERE value+excluded.value<=? RETURNING value', key, amount, expires, limit)
  requireThat(row && row.value <= limit, 'quota', 'Límite de uso alcanzado. Vuelve a intentarlo más tarde.', 429)
  return row.value
}
// Triggers maintain the total in the same transaction as each document. Recount it
// once a day, in case a maintenance command bypassed them.
export const RECOUNT = "UPDATE social_usage SET bytes=(SELECT COALESCE(SUM(octet_length(data)),0) FROM social_docs WHERE id >= 'evidence:' AND id < 'evidence;' OR id >= 'list:' AND id < 'list;' OR id >= 'media:' AND id < 'media;' OR id >= 'part:' AND id < 'part;') WHERE id=1"
export async function cleanup(db: Storage, now: number) {
  if (now % 86_400_000 < 900_000) await db.batch([[RECOUNT]])
  await db.batch([
    ['DELETE FROM social_docs WHERE id IN (SELECT id FROM social_docs WHERE expires > 0 AND expires <= ? LIMIT 500)', now],
    ['DELETE FROM social_limits WHERE id IN (SELECT id FROM social_limits WHERE expires <= ? LIMIT 500)', now],
  ])
}
