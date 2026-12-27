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
type Row = { id: string, rev: number, data: string }
type Options = { expires?: number, owner?: string, search?: string }
type Change = Options & { value: unknown, dataOnly?: boolean }
const CHUNK = 75

// D1 and local SQLite run the same statements. Read versions cover permission checks as
// well as the changed keys, so a concurrent block can invalidate a pending copy.
export class Transaction {
  private versions = new Map<string, number>()
  private values = new Map<string, unknown>()
  private changes = new Map<string, Change>()
  private extra: Query[] = []
  constructor(public db: Storage, public now: number) {}
  private remember(row: Row) {
    if (this.versions.has(row.id)) return
    this.versions.set(row.id, row.rev)
    this.values.set(row.id, JSON.parse(row.data))
  }
  async load(ids: string[]) {
    const missing = [...new Set(ids)].filter(id => !this.versions.has(id))
    while (missing.length) {
      const batch = missing.splice(0, CHUNK)
      const rows = await this.db.query<Row>('SELECT id,rev,data FROM social_docs WHERE id IN (' + batch.map(() => '?').join(',') + ')', ...batch)
      rows.forEach(row => this.remember(row))
      for (const id of batch) if (!this.versions.has(id)) this.versions.set(id, 0)
    }
  }
  async get<T>(id: string): Promise<T | undefined> {
    await this.load([id])
    return this.values.get(id) as T | undefined
  }
  async many<T>(ids: string[]): Promise<T[]> {
    await this.load(ids)
    return ids.map(id => this.values.get(id) as T).filter(Boolean)
  }
  async list<T>(prefix: string, owner?: string, limit = 100, after = ''): Promise<T[]> {
    const params: Arg[] = [prefix, prefix + '\uffff', after]
    if (owner) params.push(owner)
    const rows = await this.db.query<Row>('SELECT id,rev,data FROM social_docs WHERE id >= ? AND id < ? AND id > ?' +
      (owner ? ' AND owner=?' : '') + ' ORDER BY id LIMIT ?', ...params, limit)
    rows.forEach(row => this.remember(row))
    return rows.map(r => this.values.get(r.id) as T).filter(Boolean)
  }
  async search<T>(term: string) {
    const rows = await this.db.query<Row>('SELECT id,rev,data FROM social_docs WHERE search IS NOT NULL AND instr(search,?) > 0 ORDER BY search LIMIT 40', term)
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
  async commit() {
    if (!this.changes.size && !this.extra.length) return
    const queries: Query[] = [
      ['INSERT INTO social_guard(ok) SELECT 0 WHERE EXISTS (SELECT 1 FROM json_each(?) AS expected LEFT JOIN social_docs AS d ON d.id=json_extract(expected.value, \'$[0]\') WHERE COALESCE(d.rev,0) <> json_extract(expected.value, \'$[1]\'))',
        JSON.stringify([...this.versions])],
    ]
    // Keep mass privacy reviews and account removal within a single D1 batch.
    // json_each also keeps parameter counts independent of the number of people affected.
    const removes: string[] = []
    let puts: Arg[][] = []
    let bytes = 0
    const flush = () => {
      if (!puts.length) return
      queries.push(["INSERT OR REPLACE INTO social_docs(id,rev,data,expires,owner,search) SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]'),json_extract(value,'$[3]'),json_extract(value,'$[4]'),json_extract(value,'$[5]') FROM json_each(?)", JSON.stringify(puts)])
      puts = []
      bytes = 0
    }
    for (const [id, v] of this.changes) {
      if (v.value === undefined) { removes.push(id); continue }
      const data = JSON.stringify(v.value)
      const size = new TextEncoder().encode(data).length
      requireThat(size <= 1_950_000, 'tooLarge', 'La biblioteca supera el espacio disponible para este bloque.', 413)
      // Separate keys may change together. Use a fresh revision even when an identifier is reused.
      const rev = crypto.getRandomValues(new Uint32Array(1))[0]! + 1
      if (v.dataOnly) {
        queries.push(['UPDATE social_docs SET data=?, rev=? WHERE id=?', data, rev, id])
        continue
      }
      const row: Arg[] = [id, rev, data, v.expires ?? 0, v.owner ?? null, v.search ?? null]
      if (size > 240_000) {
        queries.push(['INSERT OR REPLACE INTO social_docs(id,rev,data,expires,owner,search) VALUES (?,?,?,?,?,?)', ...row])
      } else {
        if (bytes + size > 600_000) flush()
        puts.push(row)
        bytes += size + id.length + 100
      }
    }
    flush()
    if (removes.length) queries.push(['DELETE FROM social_docs WHERE id IN (SELECT value FROM json_each(?))', JSON.stringify(removes)])
    queries.push(...this.extra)
    try { await this.db.batch(queries) }
    catch (err) {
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
export async function cleanup(db: Storage, now: number) {
  await db.batch([
    ['DELETE FROM social_docs WHERE id IN (SELECT id FROM social_docs WHERE expires > 0 AND expires <= ? LIMIT 500)', now],
    ['DELETE FROM social_limits WHERE id IN (SELECT id FROM social_limits WHERE expires <= ? LIMIT 500)', now],
  ])
}
