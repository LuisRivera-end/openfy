// Web APIs for the shared session inside QuickJS. Kotlin owns the network, the clock and the cipher.
// Nothing here stays pending inside the engine: Kotlin calls __wake() for each event, then the thread sleeps.
const quiet = () => {}
globalThis.console = { log: quiet, warn: quiet, error: quiet, info: quiet, debug: quiet }

const view = data => data instanceof ArrayBuffer ? new Int8Array(data) : new Int8Array(data.buffer, data.byteOffset, data.byteLength)
// A copy makes the typed array start at byte zero, which the native bridge expects.
const bytes = data => Int8Array.from(view(data))
const unsigned = data => new Uint8Array(data.buffer, data.byteOffset, data.byteLength)
globalThis.btoa = text => __base64(String(text), true)
globalThis.atob = text => __base64(String(text), false)
globalThis.TextEncoder = class { encode(text = '') { return unsigned(__encode(String(text))) } }
globalThis.TextDecoder = class { decode(data = new Uint8Array()) { return __decode(bytes(data)) } }

function cipher(encrypt, { iv, additionalData }, key, data) {
  const out = __cipher(encrypt, key.raw, bytes(iv), bytes(additionalData ?? new Uint8Array()), bytes(data))
  if (!out) throw Error('No se pudo abrir el contenido protegido.')
  return unsigned(out).buffer
}
globalThis.crypto = {
  getRandomValues(target) { view(target).set(__random(target.byteLength)); return target },
  subtle: {
    async digest(name, data) {
      if (name !== 'SHA-256') throw Error('Algoritmo no compatible.')
      return unsigned(__digest(bytes(data))).buffer
    },
    async importKey(format, raw) { return { raw: bytes(raw) } },
    async encrypt(options, key, data) { return cipher(true, options, key, data) },
    async decrypt(options, key, data) { return cipher(false, options, key, data) },
  },
}

// One native timer serves every pending callback. In the background, periodic interface work runs only while
// an event channel needs its deadline checked, and then seldom.
const BACKGROUND_INTERVAL = 30_000
const timers = new Map()
let nextTimer = 1, armed = 0, hidden = false
const sockets = new Map()
const waiting = timer => !timer.every || !hidden || sockets.size > 0
function arm() {
  let next = Infinity
  for (const timer of timers.values()) if (waiting(timer)) next = Math.min(next, timer.at)
  if (next === armed) return
  armed = next
  __timer(next === Infinity ? -1 : Math.max(0, next - Date.now()))
}
const period = timer => hidden ? Math.max(BACKGROUND_INTERVAL, timer.every) : timer.every
function schedule(fn, delay, repeat) {
  const id = nextTimer++
  const ms = Math.max(repeat ? 10 : 0, Number(delay) || 0)
  const timer = { fn, every: repeat ? ms : 0, at: 0 }
  timer.at = Date.now() + (repeat ? period(timer) : ms)
  timers.set(id, timer)
  arm()
  return id
}
function cancel(id) { if (timers.delete(id)) arm() }
globalThis.setTimeout = (fn, ms) => schedule(fn, ms, false)
globalThis.setInterval = (fn, ms) => schedule(fn, ms, true)
globalThis.clearTimeout = globalThis.clearInterval = cancel
export function background(value) {
  if (value === hidden) return
  hidden = value
  const now = Date.now()
  for (const timer of timers.values()) if (timer.every) timer.at = hidden ? now + period(timer) : Math.min(timer.at, now)
  arm()
}
function runTimers() {
  armed = 0
  const now = Date.now()
  for (const [id, timer] of [...timers]) {
    if (timer.at > now || !timers.has(id) || !waiting(timer)) continue
    if (timer.every) timer.at = now + period(timer)
    else timers.delete(id)
    try { timer.fn() } catch { /* A failed callback must not stop the others. */ }
  }
  arm()
}

globalThis.AbortController = class {
  constructor() {
    const listeners = []
    this.signal = { aborted: false, addEventListener: (_, fn) => listeners.push(fn) }
    this.abort = () => {
      if (this.signal.aborted) return
      this.signal.aborted = true
      for (const fn of listeners) fn()
    }
  }
}
let nextCall = 1
const calls = new Map()
globalThis.fetch = (url, { headers, body, signal } = {}) => new Promise((resolve, reject) => {
  const id = nextCall++
  calls.set(id, { resolve, reject })
  signal?.addEventListener('abort', () => {
    if (calls.delete(id)) { __abort(id); reject(Error('Cancelled')) }
  })
  __fetch(id, String(url), JSON.stringify(headers ?? {}), body ?? '')
})
globalThis.WebSocket = class {
  constructor(url) {
    this.readyState = 0
    this.id = nextCall++
    sockets.set(this.id, this)
    __socket(this.id, String(url))
  }
  send(text) { if (this.readyState === 1) __socketSend(this.id, text) }
  close() {
    if (this.readyState > 1) return
    this.readyState = 3
    sockets.delete(this.id)
    __socketClose(this.id)
    arm()
  }
}
function network(event) {
  if (event.kind === 'http') {
    const call = calls.get(event.id)
    calls.delete(event.id)
    if (event.failed) call?.reject(Error('Network'))
    else call?.resolve({ ok: event.status >= 200 && event.status < 300, status: event.status, async json() { return JSON.parse(event.body) } })
    return
  }
  const socket = sockets.get(event.id)
  if (!socket) return
  if (event.kind === 'open') { socket.readyState = 1; socket.onopen?.() }
  else if (event.kind === 'text') socket.onmessage?.({ data: event.data })
  else {
    socket.readyState = 3
    sockets.delete(event.id)
    socket.onclose?.({ code: event.code })
    arm()
  }
}
export function connect(receive) {
  globalThis.__wake = () => {
    for (let text = __next(); text; text = __next()) {
      const event = JSON.parse(text)
      if (event.kind === 'message') void receive(event.message).catch(() => __send('{"action":"failed"}'))
      else network(event)
    }
    runTimers()
  }
}
