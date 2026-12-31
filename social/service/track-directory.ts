import { unique } from '../shared/catalog'
import { conflict, type Transaction } from './storage'

// A 128-entry directory fits in about 4 KiB. Start with one record, then
// divide only full records by one more character of the video ID. Different
// branches can be edited independently. No metadata or account data is stored.
type Directory = Record<string, string>
const prefix = 'part:directory:'
const key = (id: string, depth: number) => prefix + id.slice(11 - depth)
const limit = 128

async function locate(tx: Transaction, ids: string[]) {
  const paths = new Map<string, string>()
  let pending = ids
  for (let depth = 0; pending.length && depth <= 11; depth++) {
    await tx.load(unique(pending.map(id => key(id, depth))))
    const next = []
    for (const id of pending) {
      const path = key(id, depth)
      if (tx.loaded<Directory | true>(path) === true) next.push(id)
      else paths.set(id, path)
    }
    pending = next
  }
  if (pending.length) throw conflict()
  return paths
}
export async function findPages(tx: Transaction, ids: string[]) {
  const result = new Map<string, string>()
  for (const [id, path] of await locate(tx, ids)) {
    const entries = tx.loaded<Directory>(path)
    if (entries && Object.hasOwn(entries, id)) result.set(id, entries[id]!)
  }
  return result
}
function save(tx: Transaction, path: string, entries: Directory) {
  const ids = Object.keys(entries)
  if (!ids.length) { tx.remove(path); return }
  if (ids.length <= limit) { tx.put(path, entries); return }
  const depth = path.length - prefix.length + 1
  const groups = new Map<string, Directory>()
  for (const id of ids) {
    const child = key(id, depth)
    const subtree = groups.get(child) ?? Object.create(null)
    subtree[id] = entries[id]
    groups.set(child, subtree)
  }
  tx.put(path, true)
  for (const [child, subtree] of groups) save(tx, child, subtree)
}
export async function updateDirectory(tx: Transaction, edits: Map<string, string | undefined>) {
  const buckets = new Map<string, Directory>()
  for (const [id, path] of await locate(tx, [...edits.keys()])) {
    const entries = buckets.get(path) ?? tx.loaded<Directory>(path) ?? Object.create(null)
    const pointer = edits.get(id)
    if (pointer) entries[id] = pointer
    else delete entries[id]
    buckets.set(path, entries)
  }
  for (const [path, entries] of buckets) save(tx, path, entries)
}

// Deleting an account may release many thousands of songs. Apply a set
// operation on the paths that could own the released IDs, in the same batch.
export function releaseDirectory(tx: Transaction, changes: string, data: string) {
  const candidates = `${changes}, unused(video) AS MATERIALIZED (
      SELECT e.video FROM edits e JOIN social_docs p ON p.id=e.page
      WHERE json_extract(p.data,'$."' || e.video || '".uses')=e.n),
    paths(id) AS MATERIALIZED (
      SELECT DISTINCT '${prefix}' || substr(u.video,12-n.value)
      FROM unused u, json_each('[0,1,2,3,4,5,6,7,8,9,10,11]') n)`
  tx.sql(`${candidates} UPDATE social_docs AS d SET rev=rev+1, data=(
    SELECT json_group_object(k.key,k.value) FROM json_each(d.data) k WHERE k.key NOT IN (SELECT video FROM unused)
  ) WHERE id IN (SELECT id FROM paths) AND data<>'true'`, data)
  tx.sql(`${candidates} DELETE FROM social_docs WHERE id IN (SELECT id FROM paths) AND data='{}'`, data)
}
