import { catalog, emptyCatalog, mergeCatalog, playlistTracks, reconcile, type Catalog } from '../shared/catalog'
import type { Protection, Publication, SelfProfile } from '../shared/policy'
import { checksum, randomId, seal, unlock, type LibraryCopy, type Revision } from '../shared/vault'
import type { Host } from './host'
import { erase, readSecure, writeSecure } from './storage'
import type { Transport } from './transport'

interface Index {
  rev: number, last: Catalog, cloud: Catalog, published: Record<string, { id: string, version: number, snapshot: string }>
}
export const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b)
export class Backup {
  code = ''
  locked = false
  cloud = emptyCatalog()
  rev = -1
  private queue: Promise<unknown> = Promise.resolve()
  private generation = 0
  constructor(private transport: Transport, private host: Host) {}
  reset() {
    this.generation++
    this.code = ''
    this.locked = false
    this.cloud = emptyCatalog()
    this.rev = -1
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
    const { candidate } = await this.transport.send<{ candidate: string }>('library/prepare', { rev, change: mode !== me.mode, copy, unlock: secret })
    const check = await this.transport.send<Revision & { proof: string }>('library/read', { candidate })
    if (check.rev !== rev + 1 || !check.copy || check.copy.mode !== mode || check.proof !== await checksum(JSON.stringify(check.copy)))
      throw new Error('La verificación falló. Se conserva la copia anterior.')
    const verified = check.copy.mode === 'advanced' ? (await unlock(me.id, check.rev, code, check.copy.data)).value : check.copy.data
    if (!same(verified, value)) throw new Error('La restauración no coincide. Se conserva la copia anterior.')
    await this.transport.send('library/commit', { candidate, proof: check.proof }, randomId())
    return check.rev
  }
  run(me: SelfProfile, options: { code?: string, mode?: Protection, force?: boolean, edit?: (c: Catalog) => Catalog } = {}) {
    const generation = this.generation
    const task = this.queue.then(async () => {
      if (generation !== this.generation || this.transport.auth?.owner !== me.id) return
      const key = 'account:' + me.id
      const stored = await readSecure<Index>(key)
      const assignment = await readSecure<string>('library-owner')
      const incoming = await this.host.export()
      const first = !assignment
      const local = first || assignment === me.id ? catalog(incoming) : emptyCatalog()
      if (!options.force && !options.edit && !options.mode && stored && stored.rev === me.libraryRev &&
        this.rev === me.libraryRev && same(stored.last, local)) return
      const live = await this.transport.send<Revision>('library/read')
      if (generation !== this.generation) return
      if (stored && live.rev < stored.rev) throw new Error('La versión remota es anterior. La copia local sigue protegida.')
      if (!this.code && live.mode === 'advanced') this.code = await readSecure<string>('unlock:' + me.id) || ''
      if (options.code && !options.mode) this.code = options.code
      if (live.mode === 'advanced') this.locked = true
      const opened = await this.open(live, me.id)
      const out = stored && !first ? reconcile(opened.value, stored.last, local) :
        { conflicts: [] as string[], value: mergeCatalog(opened.value, local) }
      if (out.conflicts.length) throw new Error('Una lista cambió en dos equipos. Se conservaron ambas versiones sin publicar.')
      if (generation !== this.generation) return
      const target = options.mode || live.mode
      let newCode = target === 'advanced' ? (options.code || this.code) : ''
      let merged = options.edit ? catalog(options.edit(out.value)) : out.value
      let rev = live.rev
      if (!live.copy || target !== live.mode || !same(merged, opened.value)) {
        if (live.mode !== me.mode && options.mode) throw new Error('Otro equipo cambió la protección. Actualiza la cuenta.')
        rev = await this.commit(me, live.rev, target, newCode, merged, opened.secret)
      }
      if (generation !== this.generation) return
      this.code = newCode
      this.locked = false
      this.cloud = merged
      this.rev = rev
      me.mode = target
      me.libraryRev = rev
      if (newCode) await writeSecure('unlock:' + me.id, newCode)
      else await erase('unlock:' + me.id)
      if (first) await writeSecure('library-owner', me.id)
      const index: Index = { rev, last: local, cloud: merged, published: stored?.published || {} }
      await writeSecure(key, index)
      if (assignment === me.id || first) await this.updatePublications(me, index, key, generation)
    })
    this.queue = task.catch(() => undefined)
    return task
  }
  async remember(me: SelfProfile, p: { source?: string, id: string, version: number }, snapshot?: string) {
    const key = 'account:' + me.id
    const index = await readSecure<Index>(key)
    if (index && p.source) {
      if (snapshot) index.published[p.source] = { id: p.id, version: p.version, snapshot }
      else delete index.published[p.source]
      await writeSecure(key, index)
    }
  }
  private async updatePublications(me: SelfProfile, index: Index, key: string, generation: number) {
    for (const [source, link] of Object.entries(index.published)) {
      if (this.generation !== generation || this.transport.auth?.owner !== me.id) return
      const p = index.last.playlists.find(item => item.id === source)
      if (p && JSON.stringify([p.name, p.trackIds]) === link.snapshot) continue
      const current = me.lists?.find(item => item.id === link.id)
      if (!current || link.version !== current.version) {
        delete index.published[source]
      } else if (!p || !p.trackIds.length) {
        await this.transport.send('playlist/withdraw', { id: link.id, version: link.version }, randomId())
        delete index.published[source]
      } else {
        const published = await this.transport.send<Publication>('playlist/publish', { id: link.id, source, version: link.version,
          automatic: true, name: p.name, songs: playlistTracks(index.last, p) }, randomId())
        link.version = published.version
        current.version = published.version
        link.snapshot = JSON.stringify([p.name, p.trackIds])
      }
      await writeSecure(key, index)
    }
  }
}
