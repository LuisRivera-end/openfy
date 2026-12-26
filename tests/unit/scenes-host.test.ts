import { afterEach, describe, expect, it, vi } from 'vitest'
import contract from '../fixtures/scenes-studio-contract.json'

afterEach(() => {
  vi.unstubAllGlobals()
  vi.useRealTimers()
  vi.resetModules()
})

describe('native scenes bridge', () => {
  it('uses the audible position between samples and freezes the clock in pause', async () => {
    vi.useFakeTimers()
    const postMessage = vi.fn()
    let receive: (event: { data: unknown }) => void = () => { throw Error('Missing message listener') }
    vi.stubGlobal('location', { search: '?stage' })
    vi.stubGlobal('window', { chrome: { webview: {
      postMessage, addEventListener: (_: string, listener: typeof receive) => { receive = listener },
    } } })
    const { connect, usePlayerStore, audioBands } = await import('../../scenes-player/bridge')
    connect()
    const player = usePlayerStore()
    expect(postMessage).toHaveBeenCalledWith({ type: 'ready' })
    const frame = { type: 'clock', playing: true, position: 5, duration: 15, bass: .9, mid: .4, high: .2 }
    expect(Object.keys(frame).sort()).toEqual([...contract.native.clockKeys].sort())
    receive({ data: frame })
    expect(audioBands()).toEqual({ bass: .9, mid: .4, high: .2 })
    vi.advanceTimersByTime(25)
    expect(player.livePosition()).toBeCloseTo(5.025, 3)
    vi.advanceTimersByTime(7000)
    expect(player.livePosition()).toBeCloseTo(5.15, 3)
    receive({ data: { ...frame, playing: false, position: 2.05 } })
    vi.advanceTimersByTime(900)
    expect(player.livePosition()).toBe(2.05)
    receive({ data: { ...frame, position: 14.99 } })
    vi.advanceTimersByTime(100)
    expect(player.livePosition()).toBe(15)
    receive({ data: { type: 'track', track: { id: 'next', artwork: null } } })
    receive({ data: { type: 'cover', id: 'previous', artwork: 'stale' } })
    expect(player.current?.artwork).toBeNull()
    receive({ data: { type: 'cover', id: 'next', artwork: 'current' } })
    expect(player.current?.artwork).toBe('current')
  })
})
