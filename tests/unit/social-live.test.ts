import { expect, test, vi } from 'vitest'
import { SocialLive } from '../../social/service/worker'
import { fresh } from '../../social/service/live'
import { LIVE, presenceWindow } from '../../social/shared/policy'
import { Events, acceptSequence, patchPresence, retryMs } from '../../social/client/live'
import type { VisibleProfile } from '../../social/shared/policy'
import contract from '../fixtures/social-contract.json'

test('realtime contract replaces playlist polling and bounds unknown and long songs', () => {
  expect(contract.events).toEqual(LIVE)
  expect(contract.playlistCache.accessCheckMs).toBe(0)
  expect(presenceWindow(213, 188)).toBe(25000)
  expect(presenceWindow(213, -1)).toBe(213000)
  expect(presenceWindow(213, 230)).toBe(1000)
  expect(presenceWindow(86400, 0)).toBe(3600000)
  expect(presenceWindow(null, 0)).toBe(300000)
})
test('duplicates cannot resurrect an old projection and a gap forces recovery', () => {
  expect(acceptSequence(5, 4)).toBe('old')
  expect(acceptSequence(5, 5)).toBe('old')
  expect(acceptSequence(5, 6)).toBe('accept')
  expect(acceptSequence(5, 8)).toBe('gap')
  expect(retryMs(0, 0)).toBe(500)
  expect(retryMs(2, .5)).toBe(3000)
  expect(retryMs(100, 1)).toBe(60000)
  const row = { id: 'a', name: 'Persona', online: true, activeUntil: 60000, now: { title: 'A' }, last: { at: 1 } } as VisibleProfile
  const cleared = patchPresence(row, { type: 'change', seq: 6, patches: { a: {} } })
  expect(cleared.name).toBe(row.name)
  expect(cleared.now).toBeUndefined()
  expect(cleared.last).toBeUndefined()
  expect(cleared.activeUntil).toBeUndefined()
  expect(cleared.online).toBeUndefined()
})

test('an unanswered ping drops access, ignores late events and revalidates the subscription exactly once', () => {
  vi.useFakeTimers()
  const sockets: Socket[] = []
  class Socket {
    readyState = 1
    send = vi.fn()
    close = vi.fn()
    onopen?: () => void
    onmessage?: (ev: {data: string}) => void
    onclose?: (ev: {code: number}) => void
    constructor(readonly url: string) { sockets.push(this) }
    ready() {
      this.onopen!()
      this.onmessage!({ data: JSON.stringify({ type: 'ready', seq: 1 }) })
    }
  }
  vi.stubGlobal('WebSocket', Socket)
  const receive = vi.fn(), lost = vi.fn(), alive = vi.fn()
  const events = new Events(receive, lost, alive)
  try {
    const login = { session: 'test-session', owner: 'reader', device: 'phone', mode: 'automatic' as const }
    const interest = { people: {}, lists: { subscribed: 3 } }
    events.sync('https://example.org', login, interest, false)
    const first = sockets[0]!
    expect(first.url).toBe('wss://example.org/v1/events')
    first.ready()
    events.sync('https://example.org', login, interest, false)
    expect(first.send).toHaveBeenCalledTimes(2)
    vi.advanceTimersByTime(LIVE.pingMs)
    expect(first.send).toHaveBeenLastCalledWith('ping')
    first.onmessage!({ data: 'pong' })
    vi.advanceTimersByTime(LIVE.pingMs + LIVE.graceMs - 1)
    expect(lost).not.toHaveBeenCalled()
    vi.advanceTimersByTime(1)
    expect(lost.mock.calls).toEqual([[false]])
    expect(first.close).toHaveBeenCalledOnce()
    vi.advanceTimersByTime(1000)
    expect(sockets).toHaveLength(2)
    const second = sockets[1]!
    second.ready()
    first.onmessage!({ data: JSON.stringify({ type: 'change', seq: 2 }) })
    first.onclose!({ code: 4001 })
    expect(receive).toHaveBeenCalledTimes(2)
    expect(JSON.parse(second.send.mock.calls[1]![0])).toMatchObject({ type: 'watch', ...interest })
    second.onclose!({ code: 4001 })
    vi.advanceTimersByTime(LIVE.maxRetryMs * 2)
    expect(lost.mock.calls).toEqual([[false], [true]])
    expect(sockets).toHaveLength(2)
  } finally {
    events.stop()
    vi.unstubAllGlobals()
    vi.useRealTimers()
  }
})

test('the hibernating object acknowledges an incoming close even in CLOSING state', async () => {
  const hub = Object.create(SocialLive.prototype) as SocialLive
  const disconnect = vi.fn().mockResolvedValue(undefined)
  Object.assign(hub, { ctx: { storage: {} }, hub: { disconnect } })
  const close = vi.fn()
  const ws = { close, readyState: 2, deserializeAttachment: fresh } as unknown as Parameters<SocialLive['webSocketClose']>[0]
  await hub.webSocketClose(ws, 1000)
  expect(close.mock.calls).toEqual([[1000]])
  await hub.webSocketClose(ws, 1006)
  await hub.webSocketClose({ ...ws, readyState: 3 } as typeof ws, 1000)
  expect(close).toHaveBeenCalledTimes(1)
  expect(disconnect).toHaveBeenCalledTimes(3)
})

test('activity uses the open channel, gets its own reply and fails cleanly when the channel drops', async () => {
  const sockets: Socket[] = []
  class Socket {
    readyState = 1
    send = vi.fn()
    close = vi.fn()
    onopen?: () => void
    onmessage?: (ev: {data: string}) => void
    onclose?: (ev: {code: number}) => void
    constructor() { sockets.push(this) }
  }
  vi.stubGlobal('WebSocket', Socket)
  const receive = vi.fn()
  const events = new Events(receive, vi.fn(), vi.fn())
  try {
    const login = { session: 'test-session', owner: 'reader', device: 'phone', mode: 'automatic' as const }
    events.sync('https://example.org', login, { people: { friend: 4 }, lists: {}, open: ['friend'] }, false)
    const ws = sockets[0]!
    expect(events.activity({})).toBeUndefined()
    const message = (data: object) => ws.onmessage!({ data: JSON.stringify(data) })
    message({ type: 'ready', seq: 1 })
    const last = () => JSON.parse(ws.send.mock.lastCall![0])
    expect(last()).toMatchObject({ type: 'watch', open: ['friend'], people: { friend: 4 } })
    message({ type: 'snapshot', seq: 2, watch: last().watch, patches: { friend: {} } })
    expect(receive.mock.lastCall![0]).toMatchObject({ type: 'snapshot', versions: { friend: 4 } })
    const first = events.activity({ sequence: 1 })!
    expect(last()).toMatchObject({ type: 'activity', body: { sequence: 1 } })
    expect(JSON.stringify(last())).not.toContain('test-session')
    message({ type: 'reply', seq: 3, id: last().id, data: { sequence: 1 } })
    expect(await first).toEqual({ sequence: 1 })
    const second = events.activity({ sequence: 2 })!
    message({ type: 'reply', seq: 4, id: last().id, error: 'conflict', message: 'Cambió.', status: 409 })
    await expect(second).rejects.toMatchObject({ code: 'conflict', status: 409 })
    // Replies are not account events.
    expect(receive).toHaveBeenCalledTimes(2)
    const third = events.activity({ sequence: 3 })!
    ws.onclose!({ code: 1006 })
    await expect(third).rejects.toMatchObject({ code: 'offline' })
    expect(events.activity({})).toBeUndefined()
  } finally {
    events.stop()
    vi.unstubAllGlobals()
  }
})
