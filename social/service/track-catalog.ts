import type { YouTubeSong } from '../../shared/types/music'
import { isVideo, portableSong, unique } from '../shared/catalog'
import { digest, token, type SharedList } from './model'
import { conflict, requireThat, type Transaction } from './storage'
import { findPages, releaseDirectory, updateDirectory } from './track-directory'

// A concurrent publisher can create a missing page between our hint read
// and the directory read. Restart only that inconsistent snapshot.
export class CatalogChanged extends Error {}

// A directory maps a video to a small immutable-address page. References are
// internal: the first 11 characters are the video ID, the rest identify the page.
// Never resolve arbitrary client-supplied IDs through this directory.
type Ref = string | YouTubeSong
type Entry = { uses: number, song: YouTubeSong }
type Page = Record<string, Entry>
const pageKey = (ref: string) => 'part:catalog:' + ref.slice(11)
const strings = (items: Ref[]) => items.filter((item): item is string => typeof item === 'string')
export const video = (item: Ref) => typeof item === 'string' ? item.slice(0, 11) : item.videoId
export const itemsOf = (p: SharedList): Ref[] => p.tracks ?? p.songs ?? []
const same = (a: YouTubeSong | undefined, b: YouTubeSong) => !!a && JSON.stringify(a) === JSON.stringify(b)
const pageBytes = 16_000
const pageLength = 80

// Keep the working set bounded even when every track happens to come from
// a different page. The sparse path projects only requested, authorized rows.
async function lookup(tx: Transaction, refs: string[]) {
  const pages = unique(refs.map(pageKey))
  const found = new Map<string, YouTubeSong>()
  if (pages.length > 128) {
    const rows = await tx.db.query<{ ref: string, song: string }>(
      `SELECT r.value AS ref,json_extract(d.data,'$."' || substr(r.value,1,11) || '".song') AS song
       FROM json_each(?) r JOIN social_docs d ON d.id='part:catalog:' || substr(r.value,12)`, JSON.stringify(refs))
    for (const row of rows) if (row.song) found.set(row.ref, JSON.parse(row.song))
  } else {
    await tx.load(pages)
    for (const ref of refs) {
      const song = (tx.loaded<Page>(pageKey(ref)))?.[video(ref)]?.song
      if (song) found.set(ref, song)
    }
  }
  return found
}
export async function resolveTracks(tx: Transaction, items: Ref[]) {
  const found = await lookup(tx, strings(items))
  return items.map(item => {
    const song = typeof item === 'string' ? found.get(item) : item
    if (!song || song.videoId !== video(item)) throw conflict()
    return song
  })
}

// These SQL operations run inside the same guarded batch as the list write.
// Multiple publications may reference one track. Remove its directory entry
// and its metadata only after its last reference is released.
function adjust(tx: Transaction, source: string, data: string, releasing: boolean) {
  const changes = `WITH edits(page,video,n) AS MATERIALIZED (${source})`
  if (releasing) releaseDirectory(tx, changes, data)
  const sign = releasing ? '-' : '+'
  tx.sql(`${changes}
    UPDATE social_docs AS page SET rev=rev+1, data=(
      SELECT json_group_object(t.key, json_set(t.value,'$.uses',json_extract(t.value,'$.uses') ${sign} COALESCE(e.n,0)))
      FROM json_each(page.data) AS t LEFT JOIN edits AS e ON e.page=page.id AND e.video=t.key
      WHERE json_extract(t.value,'$.uses') ${sign} COALESCE(e.n,0) > 0
    ) WHERE page.id IN (SELECT page FROM edits)`, data)
  if (releasing) tx.sql(`${changes} DELETE FROM social_docs WHERE id IN (SELECT page FROM edits) AND data='{}'`, data)
}
const perList = "SELECT 'part:catalog:' || substr(value,12),substr(value,1,11),1 FROM json_each(?)"
async function recount(tx: Transaction, remove: string[], add: string[], edits = new Map<string, string | undefined>()) {
  const refs = [...remove, ...add]
  const keys = unique(refs.map(pageKey))
  if (keys.length > 128) {
    await updateDirectory(tx, edits)
    if (remove.length) adjust(tx, perList, JSON.stringify(remove), true)
    if (add.length) adjust(tx, perList, JSON.stringify(add), false)
    return
  }
  // Mutate each small page once. Version guards also protect its directory
  // entries, so a concurrent last-reference deletion cannot race a new use.
  await tx.load(keys)
  const deleted = new Set(remove)
  for (const ref of refs) {
    const page = tx.loaded<Page>(pageKey(ref))
    const id = video(ref)
    const entry = page?.[id]
    if (!page || !entry) throw conflict()
    entry.uses += deleted.has(ref) ? -1 : 1
    if (!entry.uses) { delete page[id]; edits.set(id, undefined) }
  }
  for (const key of keys) {
    const page = (tx.loaded<Page>(key))!
    if (Object.keys(page).length) tx.rewrite(key, page)
    else tx.remove(key)
  }
  await updateDirectory(tx, edits)
}
export function releaseTracks(tx: Transaction, refs: Ref[]) {
  return recount(tx, strings(refs), [])
}
export function releaseAccountTracks(tx: Transaction, owner: string) {
  // Run before the owner's documents are removed. Keep even large deletions
  // independent of the number of list IDs and D1 bound-parameter limits.
  adjust(tx, `SELECT 'part:catalog:' || substr(t.value,12),substr(t.value,1,11),count(*)
    FROM social_docs l, json_each(l.data,'$.tracks') t
    WHERE l.owner=? AND l.id >= 'list:' AND l.id < 'list;' AND t.type='text'
    GROUP BY t.value`, owner, true)
}

export async function storeTracks(tx: Transaction, input: unknown[], previous: SharedList | undefined, version: number) {
  const old = previous ? itemsOf(previous) : []
  const prior = new Map(old.map(item => [video(item), item]))
  const proposed = input.map(value => {
    // A short reference is valid only against the exact prior version of this
    // owner's publication. A new ID must always include its own sanitized data.
    if (isVideo(value)) {
      const priorItem = prior.get(value)
      requireThat(priorItem, 'catalog', 'La referencia no pertenece a esta playlist.')
      return priorItem
    }
    const song = portableSong(value)
    requireThat(song, 'catalog', 'Solo se permiten canciones del catálogo.')
    return song
  })
  const ids = proposed.map(video)
  requireThat(unique(ids).length === ids.length)
  const supplied = proposed.filter((t): t is YouTubeSong => typeof t !== 'string')
  // A second publisher may contribute the same collection in a different
  // order. A content hint saves all directory reads for matching pages. A
  // hint is never authority: compare every submitted field before reuse.
  const chunks: YouTubeSong[][] = []
  let length = 0
  for (const song of [...supplied].sort((a, b) => a.videoId < b.videoId ? -1 : a.videoId > b.videoId ? 1 : 0)) {
    const bytes = new TextEncoder().encode(JSON.stringify(song)).length + 48
    if (!chunks.length || chunks.at(-1)!.length >= pageLength || length + bytes > pageBytes) {
      chunks.push([])
      length = 0
    }
    chunks.at(-1)!.push(song)
    length += bytes
  }
  const hints = await Promise.all(chunks.map(async group => (await digest(JSON.stringify(group))).slice(0, 16)))
  await tx.load(hints.map(hint => 'part:catalog:' + hint))
  const keys = new Map<string, string>()
  const preferred = new Map<string, string>()
  for (const [i, group] of chunks.entries()) {
    const hint = hints[i]!
    const page = tx.loaded<Page>('part:catalog:' + hint)
    for (const song of group) {
      if (!page) preferred.set(song.videoId, hint)
      if (page?.[song.videoId] && same(page[song.videoId]!.song, song)) keys.set(song.videoId, song.videoId + hint)
    }
  }
  const missing = supplied.filter(s => !keys.has(s.videoId))
  for (const [id, page] of await findPages(tx, missing.map(song => song.videoId))) keys.set(id, id + page)
  const found = await lookup(tx, [...keys.values()])
  const additions: string[] = []
  const changes: Record<string, number> = {}
  const tracks: Ref[] = []
  let changed = old.length !== ids.length || ids.some((id, i) => id !== video(old[i]!))
  const fresh = new Map<string, Page>()
  const directory = new Map<string, string | undefined>()
  for (const item of proposed) {
    const id = video(item)
    const before = prior.get(id)
    let ref: Ref = item
    if (typeof item !== 'string') {
      const key = keys.get(id)
      if (key) {
        const canonical = found.get(key)
        if (!canonical) throw new CatalogChanged()
        // A different title, artist or artwork submitted for the same video
        // stays private to this list. Never substitute a stranger's metadata.
        if (same(canonical, item)) {
          ref = key
          if (before !== key) additions.push(key)
        }
      } else {
        const pageId = preferred.get(id) ?? token(8)
        let page = fresh.get(pageId)
        if (!page) {
          page = {}
          fresh.set(pageId, page)
          tx.put('part:catalog:' + pageId, page)
        }
        page[id] = { uses: 1, song: item }
        directory.set(id, pageId)
        ref = id + pageId
      }
    }
    const different = before !== ref && !(typeof before === 'object' && typeof item === 'object' && same(before, item))
    if (different && previous) { changes[id] = version; changed = true }
    else if (previous?.changed && Object.hasOwn(previous.changed, id)) changes[id] = previous.changed[id]!
    tracks.push(ref)
  }
  const retained = new Set(strings(tracks))
  await recount(tx, strings(old).filter(ref => !retained.has(ref)), additions, directory)
  return { tracks, changed: Object.keys(changes).length ? changes : undefined,
    compactSince: previous?.songs ? previous.version : previous?.compactSince,
    contentVersion: changed || !previous ? version : previous.contentVersion ?? previous.version }
}
