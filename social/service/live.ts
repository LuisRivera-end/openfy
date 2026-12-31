import { activePrivate, DAY, permits, relationship } from '../shared/policy'
import { readSession } from './identity'
import { strictId, token, type Account, type Activity, type Context, type Device, type Notice } from './model'
import { Transaction, type Storage } from './storage'

export type Peer = {
  key: string, seq: number, owner?: string, device?: string, expires: number,
  people: Record<string, number>, lists: Record<string, string>, ready: boolean, since: number, count: number
}
export interface Channel {
  read(): Promise<Peer>
  save(peer: Peer): Promise<void>
  send(data: string): void
  close(code: number): void
}
export function fresh(): Peer {
  return { key: token(), seq: 0, expires: Date.now() + 15_000, people: {}, lists: {}, ready: false, since: Date.now(), count: 0 }
}
function versions(value: unknown) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw Error()
  const entries = Object.entries(value)
  if (entries.length > 500) throw Error()
  return new Map(entries.map(([id, v]) => {
    if (!Number.isSafeInteger(v) || v < 1) throw Error()
    return [strictId(id), v as number]
  }))
}
function presence(a: Account, viewer: string | undefined, activity: Activity | undefined, now: number) {
  if (!activity || activePrivate(a.privateSession, now)) return {}
  const current = activity.onlineUntil > now
  const online = current && permits(a, viewer, a.privacy.online) || undefined
  const song = current && permits(a, viewer, a.privacy.now) ? activity.now : undefined
  const last = activity.last && activity.last.at + DAY > now && permits(a, viewer, a.privacy.last) ? activity.last : undefined
  return { online, now: song, last, activeUntil: online || song ? activity.onlineUntil : undefined }
}

// All operations, including disconnect cleanup, are ordered. Hibernation can
// discard this instance: authority comes from the session rows, never memory.
export class LiveHub {
  private chain = Promise.resolve()
  constructor(private db: Storage, private sockets: () => Channel[]) {}
  private run(job: () => Promise<void>) {
    const next = this.chain.then(job)
    this.chain = next.catch(() => {})
    return next
  }
  private async emit(ws: Channel, p: Peer, data: object) {
    const seq = ++p.seq
    await ws.save(p)
    ws.send(JSON.stringify({ seq, ...data }))
  }
  private async valid(tx: Transaction, p: Peer) {
    if (p.expires <= tx.now) return false
    if (!p.device) return true
    await tx.load(['user:' + p.owner, 'device:' + p.device])
    const d = tx.loaded<Device>('device:' + p.device), a = tx.loaded<Account>('user:' + p.owner)
    return !!a && !a.suspended && d?.owner === a.id && a.devices.includes(d.id) && d.expires > tx.now
  }
  message(ws: Channel, raw: unknown) {
    return this.run(async () => {
      if (typeof raw !== 'string' || raw.length > 48000) throw Error()
      const msg = JSON.parse(raw)
      const p = await ws.read(), now = Date.now(), tx = new Transaction(this.db, now)
      if (now - p.since >= 60_000) { p.count = 0; p.since = now }
      if (++p.count > 120 || p.expires <= now) throw Error()
      if (!p.ready) {
        if (msg.type !== 'hello' || msg.version !== 1) throw Error()
        const ctx: Context = { tx, now, body: {}, admin: false, action: 'live', settings: { origin: '' } }
        if (msg.session !== undefined) {
          try { await readSession(ctx, 'Bearer ' + msg.session) }
          catch (err) {
            if ((err as { code?: string }).code === 'session') { ws.close(4001); return }
            throw err
          }
        }
        p.owner = ctx.account?.id
        p.device = ctx.device?.id
        p.expires = ctx.device?.expires ?? now + DAY
        p.ready = true
        await this.emit(ws, p, { type: 'ready', now, expires: p.expires, version: ctx.account?.version, epoch: ctx.account?.epoch })
        return
      }
      if (msg.type !== 'watch' || !Number.isSafeInteger(msg.watch)) throw Error()
      if (!await this.valid(tx, p)) return ws.close(4001)
      const profiles = versions(msg.people), lists = versions(msg.lists)
      const rows = await tx.listMetadata([...lists.keys()])
      const ids = [...profiles.keys()].filter(id => p.people[id] !== profiles.get(id))
      await tx.load([...ids.flatMap(id => ['user:' + id, 'activity:' + id]), ...rows.map(row => 'user:' + row.owner)])
      p.people = Object.fromEntries(Object.entries(p.people).filter(([id, version]) => profiles.get(id) === version))
      p.lists = {}
      const reset: string[] = [], changes: string[] = []
      const patches: Record<string, unknown> = {}
      for (const id of ids) {
        const a = tx.loaded<Account>('user:' + id)
        if (!a || !relationship(a, p.owner).available) { reset.push(id); continue }
        p.people[id] = a.version
        if (a.version !== profiles.get(id)) { delete p.people[id]; reset.push(id) }
        else patches[id] = presence(a, p.owner, tx.loaded('activity:' + id), now)
      }
      for (const id of lists.keys()) {
        const row = rows.find(r => r.id === id)
        const a = row && tx.loaded<Account>('user:' + row.owner)
        if (!row || !a || !permits(a, p.owner, row.rule)) { changes.push(id); continue }
        p.lists[id] = a.id
        if (row.version !== lists.get(id)) changes.push(id)
      }
      await this.emit(ws, p, { type: 'snapshot', reset, changes, patches, watch: msg.watch })
    }).catch(() => ws.close(4010))
  }
  notice(n: Notice) { return this.run(() => this.deliver(n)) }
  private async peers() {
    return Promise.all(this.sockets().map(async ws => ({ ws, p: await ws.read() })))
  }
  private async deliver(n: Notice) {
    const tx = new Transaction(this.db, Date.now())
    const interested = (await this.peers()).filter(({ p }) => p.ready && (
      p.owner && n.users.includes(p.owner) && n.kind !== 'activity' && p.device !== n.actor ||
      n.kind !== 'account' && n.users.some(id => Object.hasOwn(p.people, id)) ||
      n.kind === 'access' && !n.privacy && Object.values(p.lists).some(id => n.users.includes(id)) ||
      n.lists.some(id => p.lists[id])))
    if (!interested.length) return
    await tx.load([...interested.flatMap(({ p }) => p.device ? ['device:' + p.device, 'user:' + p.owner] : []),
      ...n.users.flatMap(id => ['user:' + id, 'activity:' + id])])
    for (const { ws, p } of interested) {
      try {
        if (!await this.valid(tx, p)) { ws.close(4001); continue }
        const self = p.owner && n.users.includes(p.owner) && n.kind !== 'activity' && p.device !== n.actor
        const reset: string[] = []
        const patches: Record<string, unknown> = {}
        const changes = Object.keys(p.lists).filter(id => n.lists.includes(id) || n.kind === 'access' && !n.privacy && n.users.includes(p.lists[id]!))
        for (const id of changes) delete p.lists[id]
        for (const id of Object.keys(p.people)) {
          if (!n.users.includes(id) || n.kind === 'account') continue
          const a = tx.loaded<Account>('user:' + id)
          if (n.privacy && a && relationship(a, p.owner).available) {
            if (Object.values(a.privacy).some(rule => permits(a, p.owner, rule)))
              patches[id] = presence(a, p.owner, tx.loaded('activity:' + id), tx.now)
            continue
          }
          if (n.kind !== 'activity' || !a || !relationship(a, p.owner).available) { reset.push(id); continue }
          if (Object.values(a.privacy).some(rule => permits(a, p.owner, rule)) && !activePrivate(a.privateSession, tx.now))
            patches[id] = presence(a, p.owner, tx.loaded('activity:' + id), tx.now)
        }
        for (const id of reset) delete p.people[id]
        if (self || reset.length || changes.length || Object.keys(patches).length)
          await this.emit(ws, p, { type: 'change', reset, patches, changes, self: !!self, privacy: !!self && n.privacy === true })
      } catch { ws.close(4010) }
    }
  }
  disconnect(ws: Channel) {
    return this.run(async () => {
      const p = await ws.read()
      if (!p.device || !p.owner || (await this.peers()).some(x => x.p.key !== p.key && x.p.device === p.device)) return
      const tx = new Transaction(this.db, Date.now()), key = 'activity:' + p.owner
      const current = await tx.get<Activity>(key)
      if (current?.device !== p.device || !current.onlineUntil) return
      if (current.last) {
        current.onlineUntil = 0
        delete current.now
        tx.rewrite(key, current)
      } else tx.remove(key)
      await tx.commit()
      await this.deliver({ kind: 'activity', users: [p.owner], lists: [] })
    })
  }
}
