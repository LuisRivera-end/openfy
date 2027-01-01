import { LIVE, type VisibleProfile } from '../shared/policy'
import { SocialError, type Login } from './transport'
import { randomId } from '../shared/vault'

export type Interest = { people: Record<string, number>, lists: Record<string, number>, open?: string[] }
export type Frame = { type: 'ready'|'change'|'snapshot'|'reply', id?: string, data?: unknown, error?: string, message?: string, status?: number, stale?: string[], seq: number, expires?: number, now?: number,
  self?: boolean, privacy?: boolean, version?: number, epoch?: number, changes?: string[], reset?: string[], versions?: Record<string, number>,
  patches?: Record<string, Pick<VisibleProfile, 'online'|'now'|'last'|'activeUntil'>>, watch?: number }
export function patchPresence(row: VisibleProfile, data: Frame) {
  const patch = data.patches?.[row.id]
  if (!patch) return row
  return { ...row, online: patch.online, now: patch.now, last: patch.last, activeUntil: patch.activeUntil }
}
export function retryMs(failures: number, jitter = Math.random()) {
  return Math.round(Math.min(LIVE.maxRetryMs, 1000 * 2 ** Math.min(10, failures)) * (.5 + jitter * .5))
}
export function acceptSequence(last: number, next: number) {
  return !Number.isSafeInteger(next) || next > last + 1 ? 'gap' : next <= last ? 'old' : 'accept'
}
type Timer = ReturnType<typeof setTimeout>
export class Events {
  private socket?: WebSocket
  private retry?: Timer
  private ping?: Timer
  private deadline?: Timer
  private failures = 0
  private seq = 0
  private revision = 0
  private sent = ''
  private people: Record<string, number> = {}
  private url = ''
  private login?: Login
  private interest: Interest = { people: {}, lists: {} }
  private channel?: BroadcastChannel
  private other = new Map<string, Interest>()
  private peer = ''
  private leader = false
  private unlock?: () => void
  private abort?: AbortController
  private ready?: Frame
  private waiting = new Map<string, { accept: (value: unknown) => void, reject: (reason: Error) => void, timer: Timer }>()
  constructor(private receive: (msg: Frame) => void, private lost: (expired: boolean) => void, private alive: () => void,
    private outdated: () => void = () => {}) {}
  // Use the open socket when this context owns it. Returns nothing when a request must carry the activity.
  activity(body: object): Promise<unknown> | undefined {
    const socket = this.socket
    if (!this.leader || !this.ready || socket?.readyState !== 1) return
    const id = randomId()
    return new Promise((accept, reject) => {
      const timer = setTimeout(() => this.settle(id, new SocialError('offline', 'El canal de eventos no respondió.')), 20_000)
      this.waiting.set(id, { accept, reject, timer })
      socket.send(JSON.stringify({ type: 'activity', id, body }))
    })
  }
  private settle(id: string, result: unknown) {
    const call = this.waiting.get(id)
    if (!call) return
    clearTimeout(call.timer)
    this.waiting.delete(id)
    if (result instanceof Error) call.reject(result)
    else call.accept(result)
  }
  private abandon() {
    for (const id of [...this.waiting.keys()]) this.settle(id, new SocialError('offline', 'Se interrumpió el canal de eventos.'))
  }
  // Sibling tabs share the device, so the service does not notify them of our own changes.
  announce() { this.channel?.postMessage({ kind: 'outdated' }) }
  sync(origin: string, login: Login | undefined, interest: Interest, tabs: boolean) {
    if (origin !== this.url || this.login !== login) this.stop()
    this.interest = interest
    if (!origin || typeof WebSocket === 'undefined') return
    if (this.url) {
      if (this.leader) this.subscribe()
      else this.broadcast()
      return
    }
    this.url = origin
    this.login = login
    if (!tabs || !navigator.locks || typeof BroadcastChannel === 'undefined') { this.leader = true; this.open(); return }
    // Only same-origin tabs of this installation share a socket. No bearer
    // credential is ever put in a broadcast, a URL or a persistent queue.
    const key = 'openfy-events:' + origin + '/' + (login?.device ?? 'guest')
    this.peer = randomId()
    const bus = this.channel = new BroadcastChannel(key)
    bus.onmessage = ({ data }) => {
      if (bus !== this.channel) return
      if (data.kind === 'leader') this.broadcast()
      if (data.kind === 'outdated') { this.outdated(); return }
      if (this.leader) {
        if (data.kind === 'watch') {
          this.other.set(data.peer, data.interest)
          if (this.ready && data.join) // This greeting may be old. Without a version the new tab checks its account once.
            bus.postMessage({ kind: 'data', msg: { ...this.ready, version: undefined }, to: data.peer })
          this.subscribe()
        } else if (data.kind === 'leave') { this.other.delete(data.peer); this.subscribe() }
      } else if (!data.to || data.to === this.peer) {
        if (data.kind === 'data') { this.alive(); this.receive(data.msg) }
        if (data.kind === 'alive') this.alive()
        if (data.kind === 'lost') this.lost(data.expired)
      }
    }
    this.broadcast(true)
    this.abort = new AbortController()
    void navigator.locks.request(key, { signal: this.abort.signal }, () => {
      if (bus !== this.channel) return
      this.leader = true
      bus.postMessage({ kind: 'leader' })
      this.open()
      return new Promise<void>(release => { this.unlock = release })
    }).catch(() => { if (this.channel === bus) this.lost(false) })
  }
  private broadcast(join = false) {
    this.channel?.postMessage({ kind: 'watch', peer: this.peer, interest: this.interest, join })
  }
  private subscribe() {
    if (!this.ready || this.socket?.readyState !== 1) return
    const people = { ...this.interest.people }, lists = { ...this.interest.lists }
    const open = new Set(this.interest.open)
    for (const value of this.other.values()) {
      Object.assign(people, value.people)
      Object.assign(lists, value.lists)
      for (const id of value.open ?? []) open.add(id)
    }
    const key = JSON.stringify([people, lists, [...open]])
    if (key === this.sent) return
    this.sent = key
    this.people = people
    this.socket.send(JSON.stringify({ type: 'watch', people, lists, open: [...open].slice(0, 20), watch: ++this.revision }))
  }
  private arm(socket: WebSocket, delay: number) {
    clearTimeout(this.deadline)
    this.deadline = setTimeout(() => this.failed(socket), delay)
  }
  private open() {
    if (!this.url || !this.leader) return
    let socket: WebSocket
    try { socket = new WebSocket(this.url.replace(/^http/, 'ws') + '/v1/events') }
    catch { this.failed(); return }
    this.socket = socket
    this.seq = 0
    this.arm(socket, LIVE.graceMs)
    socket.onopen = () => {
      if (socket === this.socket) socket.send(JSON.stringify({ type: 'hello', version: LIVE.protocol, session: this.login?.session }))
    }
    socket.onclose = event => this.failed(socket, event.code === 4001 && !!this.login)
    socket.onmessage = e => {
      if (socket !== this.socket) return
      if (e.data === 'pong') {
        if (this.ready) { clearTimeout(this.deadline); this.alive(); this.channel?.postMessage({ kind: 'alive' }) }
        return
      }
      let msg: Frame
      try { msg = JSON.parse(e.data) } catch { return this.failed(socket) }
      const order = acceptSequence(this.seq, msg.seq)
      if (order === 'gap') return this.failed(socket)
      if (order === 'old') return
      this.seq = msg.seq
      if (msg.type === 'reply') {
        this.alive()
        this.settle(msg.id!, msg.error ? new SocialError(msg.error, msg.message || 'Vuelve a intentarlo.', msg.status) : msg.data)
        return
      }
      if (msg.type === 'ready') {
        clearTimeout(this.deadline)
        this.ready = msg
        this.failures = 0
        this.sent = ''
        this.subscribe()
        const ping = () => {
          if (this.socket !== socket || socket.readyState !== 1) return
          // Cloudflare answers this transport check without waking the object or reading D1.
          socket.send('ping')
          this.arm(socket, LIVE.graceMs)
          this.ping = setTimeout(ping, LIVE.pingMs)
        }
        this.ping = setTimeout(ping, LIVE.pingMs)
      } else if (msg.type === 'snapshot') {
        if (msg.watch !== this.revision) return
        // Tabs may hold different revisions of one profile. Say which one was confirmed.
        msg.versions = this.people
      }
      this.alive()
      this.receive(msg)
      this.channel?.postMessage({ kind: 'data', msg })
    }
  }
  private failed(socket?: WebSocket, expired = false) {
    if (socket !== this.socket || !this.url) return
    this.socket = this.ready = undefined
    this.abandon()
    clearTimeout(this.ping)
    clearTimeout(this.deadline)
    socket?.close()
    this.channel?.postMessage({ kind: 'lost', expired })
    if (!expired) this.retry = setTimeout(() => this.open(), retryMs(this.failures++))
    this.lost(expired)
  }
  // Coming back to the app should not wait for the rest of a long retry delay.
  retryNow() {
    if (!this.url || !this.leader || this.socket) return
    clearTimeout(this.retry)
    this.failures = 0
    this.open()
  }
  reconnect() {
    if (this.leader && this.socket) this.failed(this.socket)
    else if (this.channel) this.broadcast(true)
  }
  stop() {
    this.url = ''
    this.abandon()
    this.login = this.ready = undefined
    this.leader = false
    this.channel?.postMessage({ kind: 'leave', peer: this.peer })
    this.channel?.close()
    this.channel = undefined
    this.other.clear()
    this.abort?.abort()
    this.unlock?.()
    this.unlock = undefined
    clearTimeout(this.retry)
    clearTimeout(this.ping)
    clearTimeout(this.deadline)
    const socket = this.socket
    this.socket = undefined
    socket?.close()
  }
}
