import { catalog, emptyCatalog, listSnapshot, mergeCatalog, playlistTracks, reconcile, resolveConflicts,
  type Catalog, type CatalogList, type ConflictChoice, type ListConflict } from '../shared/catalog'
import type { Protection, Publication, SelfProfile } from '../shared/policy'
import { checksum, playlistId, randomId, seal, unlock, type LibraryCopy, type Revision } from '../shared/vault'
import type { Host } from './host'
import { erase, readSecure, writeSecure } from './storage'
import { accountScope, SocialError, type Transport } from './transport'

type Pending = Record<string, { id: string, version: number, target: string, reuse?: string[] }>
// secret authorizes the next encrypted revision. It has the same local protection as the recovery code.
interface Index { rev: number, mode: Protection, last: Catalog, cloud: Catalog, pending: Pending, secret?: string }
interface Current { rev: number, mode: Protection, value: Catalog, secret?: string, empty?: boolean }
interface Changes {
  code?: string, mode?: Protection, force?: boolean, edited?: string[], resolve?: Record<string, ConflictChoice>,
  source?: CatalogList, edit?: (c: Catalog) => Catalog, combine?: boolean
}
const find = (c: Catalog, id: string) => c.playlists.find(p => p.id === id)
const fingerprint = (p?: CatalogList) => p ? checksum(listSnapshot(p)) : ''
export const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
export class Backup {
  code = ''
  locked = false
  conflicts: ListConflict[] = []
  cloud = emptyCatalog()
  rev = -1
  // The account changed beyond this copy. Read it again.
  stale = false
  // A new revision was stored. Sibling tabs need to know.
  written = false
  private queue: Promise<unknown> = Promise.resolve()
  private generation = 0
  constructor(private transport: Transport, private host: Host) {}
  async saved(owner: string) {
    const scope = accountScope(this.transport.origin, owner)
    const cached = await readSecure<Index>('account:' + scope)
    if (!cached || cached.mode === 'advanced' && !await readSecure('unlock:' + scope)) return
    return catalog(cached.cloud)
  }
  reset() {
    this.generation++
    this.code = ''
    this.locked = false
    this.conflicts = []
    this.cloud = emptyCatalog()
    this.rev = -1
    this.stale = false
  }
  private async open(data: Revision, owner: string) {
    if (data.rev && !data.copy) throw new Error('La copia está incompleta. Vuelve a intentarlo.')
    if (data.mode === 'advanced' && !this.code) {
      this.locked = true
      throw new Error('Desbloquea tu biblioteca con el código de recuperación.')
    }
    if (!data.copy) return { value: emptyCatalog(), secret: undefined }
    if (data.copy.mode !== data.mode) throw new Error('La protección de esta cuenta ha cambiado.')
    if (data.copy.mode === 'automatic') return { value: catalog(data.copy.data), secret: undefined }
    return unlock(owner, data.rev, this.code, data.copy.data)
  }
  async commit(me: SelfProfile, rev: number, mode: Protection, code: string, value: Catalog, secret?: string) {
    if (this.transport.auth?.owner !== me.id) throw new Error('Vuelve a iniciar sesión.')
    const copy: LibraryCopy = mode === 'advanced' ? { mode, data: await seal(me.id, rev + 1, code, value) } : { mode, data: value }
    // Prove that the code opens this encrypted copy before it replaces the previous one.
    const own = copy.mode === 'advanced' ? await unlock(me.id, rev + 1, code, copy.data) : undefined
    if (own && !same(own.value, value)) throw new Error('La restauración no coincide. Se conserva la copia anterior.')
    const request = { rev, change: mode !== me.mode, copy, unlock: secret }
    if (this.transport.inline) {
      // The service stores the copy only if it computes this same fingerprint.
      const saved = await this.transport.send<{ rev: number, version: number }>('library/save',
        { ...request, proof: await checksum(JSON.stringify(copy)) })
      if (saved.rev !== rev + 1) throw new Error('La verificación falló. Se conserva la copia anterior.')
      return { rev: saved.rev, version: saved.version, secret: own?.secret }
    }
    const { candidate } = await this.transport.send<{ candidate: string }>('library/prepare', request)
    const check = await this.transport.send<Revision & { proof: string }>('library/read', { candidate })
    if (check.rev !== rev + 1 || !check.copy || check.copy.mode !== mode || check.proof !== await checksum(JSON.stringify(check.copy)))
      throw new Error('La verificación falló. Se conserva la copia anterior.')
    const verified = check.copy.mode === 'advanced' ? (await unlock(me.id, check.rev, code, check.copy.data)).value : check.copy.data
    if (!same(verified, value)) throw new Error('La restauración no coincide. Se conserva la copia anterior.')
    await this.transport.send('library/commit', { candidate, proof: check.proof }, randomId())
    return { rev: check.rev, version: undefined, secret: own?.secret }
  }
  // The copy confirmed earlier on this device is the base of the next edit while the
  // account still reports the same revision. The service rejects it if that is no longer true.
  private async confirmed(me: SelfProfile, stored: Index | undefined, scope: string): Promise<Current | undefined> {
    // An advanced account without a copy still needs its recovery code first.
    if (!stored) return me.libraryRev === 0 && me.mode === 'automatic' ? { rev: 0, mode: me.mode, value: emptyCatalog(), empty: true } : undefined
    if (!stored.rev || stored.rev !== me.libraryRev || stored.mode !== me.mode) return
    if (stored.mode === 'advanced') {
      if (!stored.secret) return
      this.code ||= await readSecure<string>('unlock:' + scope) || ''
      if (!this.code) return
    }
    return { rev: stored.rev, mode: stored.mode, value: catalog(stored.cloud), secret: stored.secret }
  }
  run(me: SelfProfile, options: Changes = {}) {
    const generation = this.generation
    const task = this.queue.then(async () => {
      const local = !options.force && !options.mode && !options.code && !options.resolve && !options.combine
      try { await this.reconcile(me, options, generation, local) }
      catch (err) {
        // Another device saved first. Repeat once from the current remote copy.
        if (!local || !(err instanceof SocialError) || !['conflict', 'locked', 'mode'].includes(err.code)) throw err
        await this.reconcile(me, options, generation, false)
      }
    })
    this.queue = task.catch(() => undefined)
    return task
  }
  private async reconcile(me: SelfProfile, options: Changes, generation: number, reuse: boolean) {
    if (generation !== this.generation || this.transport.auth?.owner !== me.id) return
    const scope = accountScope(this.transport.origin, me.id)
    const key = 'account:' + scope
    const stored = await readSecure<Index>(key)
    const assignment = await readSecure<string>('library-owner')
    const first = !assignment || !!options.combine && assignment !== scope
    const local = first || assignment === scope ? catalog(await this.host.export()) : emptyCatalog()
    if (generation !== this.generation) return
    const pending = stored?.pending ?? {}
    const base = reuse ? await this.confirmed(me, stored, scope) : undefined
    if (generation !== this.generation) return
    // Record the exact intended revision before going online. Restores, backups and
    // LAN sync have no edit event and can never generate a publishing instruction.
    if (stored && assignment === scope && options.edited?.length) {
      for (const source of options.edited) await this.enqueue(me, pending, source, stored.last, local)
      if (generation !== this.generation) return
      await writeSecure(key, { ...stored, pending })
    }
    if (!first && !options.edit && !Object.keys(pending).length && base && !base.empty && same(stored!.last, local)) {
      this.locked = false
      this.conflicts = []
      this.cloud = base.value
      this.rev = base.rev
      return
    }
    const live: Omit<Revision, 'copy'> & { copy?: unknown } = base ? { rev: base.rev, mode: base.mode, copy: base.empty ? undefined : true } :
      await this.transport.send<Revision>('library/read')
    if (generation !== this.generation) return
    if (stored && live.rev < stored.rev) throw new Error('La versión remota es anterior. La copia local sigue protegida.')
    if (!this.code && live.mode === 'advanced') this.code = await readSecure<string>('unlock:' + scope) || ''
    if (options.code && !options.mode) this.code = options.code
    if (live.mode === 'advanced' && !base) this.locked = true
    const opened = base ?? await this.open(live as Revision, me.id)
    const out = stored && !first ? reconcile(opened.value, stored.last, local) :
      { conflicts: [] as string[], value: mergeCatalog(opened.value, local) }
    if (out.conflicts.length) {
      const conflicts = await Promise.all(out.conflicts.map(async id => {
        delete pending[id]
        const remote = find(opened.value, id), current = find(local, id)
        return { id, remote, local: current, key: await checksum(JSON.stringify([id, live.rev, remote, current])) }
      }))
      if (generation !== this.generation) return
      this.locked = false
      this.conflicts = conflicts
      if (!options.resolve || conflicts.some(item => !options.resolve?.[item.key]))
        throw new Error('Hay cambios en dos equipos. Revisa las versiones antes de sincronizar. Las publicaciones se mantienen sin cambios.')
      out.value = resolveConflicts(out.value, local, conflicts, options.resolve, playlistId)
    }
    if (generation !== this.generation) return
    const target = options.mode || live.mode
    const newCode = target === 'advanced' ? (options.code || this.code) : ''
    if (options.source && !same(options.source, find(out.value, options.source.id)))
      throw new Error('La playlist cambió en otro equipo. Actualízala antes de editarla.')
    const merged = options.edit ? catalog(options.edit(out.value)) : out.value
    if (options.source && options.edit) await this.enqueue(me, pending, options.source.id, out.value, merged)
    let rev = live.rev, secret = opened.secret
    if (!live.copy || target !== live.mode || !same(merged, opened.value)) {
      if (live.mode !== me.mode && options.mode) throw new Error('Otro equipo cambió la protección. Actualiza la cuenta.')
      const saved = await this.commit(me, live.rev, target, newCode, merged, opened.secret)
      rev = saved.rev
      this.written = true
      secret = saved.secret
      if (generation !== this.generation) return
      if (saved.version === me.version + 1) me.version = saved.version
      else this.stale = true
    } else if (me.libraryRev !== rev || me.mode !== target) this.stale = true
    if (generation !== this.generation) return
    this.code = newCode
    this.locked = false
    this.conflicts = []
    this.cloud = merged
    this.rev = rev
    me.mode = target
    me.libraryRev = rev
    if (newCode) await writeSecure('unlock:' + scope, newCode)
    else await erase('unlock:' + scope)
    if (generation !== this.generation) return
    if (first) await writeSecure('library-owner', scope)
    const index: Index = { rev, mode: target, last: local, cloud: merged, pending, ...(target === 'advanced' && secret && { secret }) }
    await writeSecure(key, index)
    await this.updatePublications(me, index, key, generation)
  }
  private async enqueue(me: SelfProfile, pending: Pending, source: string, from: Catalog, to: Catalog) {
    const link = me.lists?.find(item => item.source === source)
    if (!link?.fingerprint) { delete pending[source]; return }
    const before = await fingerprint(find(from, source))
    const target = await fingerprint(find(to, source))
    if (before === target) return
    if (before === link.fingerprint || pending[source]?.target === before && pending[source]?.version === link.version) {
      const original = find(from, source)
      const updated = find(to, source)
      // Intersect with the last confirmed revision across a chain of offline
      // edits. A new ID must be accompanied by its own portable metadata.
      const base = before === link.fingerprint ? original?.trackIds.map(key => key.slice(8)) : pending[source]?.reuse
      const eligible = new Set(base)
      const prior = new Map(from.songs.map(t => [t.videoId, t]))
      const reuse = link.compact && updated ? playlistTracks(to, updated)
        .filter(t => eligible.has(t.videoId) && same(t, prior.get(t.videoId))).map(t => t.videoId) : undefined
      pending[source] = { id: link.id, version: link.version, target, reuse }
    } else delete pending[source]
  }
  private async updatePublications(me: SelfProfile, index: Index, key: string, generation: number) {
    for (const [source, link] of Object.entries(index.pending)) {
      if (this.generation !== generation || this.transport.auth?.owner !== me.id) return
      const p = find(index.cloud, source)
      const current = me.lists?.find(item => item.id === link.id)
      this.stale = true
      if (!current || link.version !== current.version || link.target !== await fingerprint(p)) {
        // A withdrawal or another edit supersedes an outstanding offline instruction.
      } else if (!p || !p.trackIds.length) {
        await this.transport.send('playlist/withdraw', { id: link.id, version: link.version }, randomId())
        me.lists = me.lists?.filter(item => item.id !== link.id)
      } else {
        const reuse = new Set(current.compact ? link.reuse : [])
        const songs = playlistTracks(index.cloud, p).map(t => reuse.has(t.videoId) ? t.videoId : t)
        const published = await this.transport.send<Publication>('playlist/publish', { id: link.id, source, version: link.version,
          automatic: true, name: p.name, songs }, randomId())
        Object.assign(current, published)
      }
      delete index.pending[source]
      if (this.generation !== generation) return
      await writeSecure(key, index)
    }
  }
}
