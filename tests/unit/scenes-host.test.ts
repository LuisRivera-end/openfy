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

describe('mobile scene studio', () => {
  it('mounts once after loading local settings and only persists scene choices', async () => {
    const postMessage = vi.fn()
    const mount = vi.fn()
    const phone = {
      webkit: { messageHandlers: { scenes: { postMessage } } },
      receiveScene: (_: object) => {},
      openfyStorage: undefined as Storage | undefined,
    }
    vi.stubGlobal('location', { hash: '#settings', protocol: 'file:' })
    vi.stubGlobal('window', phone)
    const { connect, menu, settings } = await import('../../scenes-player/bridge')
    connect(mount)
    expect(settings).toBe(true)
    expect(postMessage).toHaveBeenCalledWith({ type: 'ready' })
    expect(mount).not.toHaveBeenCalled()
    phone.receiveScene({ type: 'setup', preferences: '{"openfy-scenes-variant":"pulsar","token":"old"}' })
    phone.receiveScene({ type: 'setup', preferences: '{}' })
    phone.receiveScene({ type: 'open' })
    expect(menu.value).toBe(false)
    expect(mount).toHaveBeenCalledTimes(1)
    expect(phone.openfyStorage?.getItem('openfy-scenes-variant')).toBe('pulsar')
    expect(phone.openfyStorage?.getItem('token')).toBeNull()
    phone.openfyStorage?.setItem('openfy-scenes-3d', 'on')
    phone.openfyStorage?.setItem('openfy-big-picture-single-scene', 'nebula')
    phone.openfyStorage?.setItem('openfy-current-track', 'ignored')
    await Promise.resolve()
    const last = postMessage.mock.lastCall?.[0]
    expect(last.type).toBe('preferences')
    expect(JSON.parse(last.value)).toEqual({
      'openfy-scenes-variant': 'pulsar', 'openfy-scenes-3d': 'on', 'openfy-big-picture-single-scene': 'nebula',
    })
  })

  it('accepts a single native message port and handles open and dismiss', async () => {
    let route = (_: object) => {}
    const host = { addEventListener: (_: string, listener: typeof route) => { route = listener } }
    const port = { postMessage: vi.fn(), onmessage: (_: { data: string }) => {} }
    vi.stubGlobal('location', { hash: '#stage', protocol: 'https:', origin: 'https://scenes.openfy.invalid' })
    vi.stubGlobal('window', host)
    const { connect, menu } = await import('../../scenes-player/bridge')
    connect()
    route({ data: 'other', ports: [port] })
    expect(port.postMessage).not.toHaveBeenCalled()
    route({ data: 'openfy-scenes', ports: [port] })
    expect(port.postMessage).toHaveBeenCalledWith('{"type":"ready"}')
    port.onmessage({ data: '{"type":"setup","preferences":"{}"}' })
    const setProperty = vi.fn()
    vi.stubGlobal('document', { documentElement: { style: { setProperty } } })
    port.onmessage({ data: JSON.stringify({
      type: 'options', locale: 'es-MX', idle: false, effects: true, expanded: false, motion: true,
      transparency: 'default', theme: {}, insets: [58, 12, 34, 25], force24: false,
    }) })
    expect(setProperty.mock.calls).toEqual([
      ['--native-top', '58px'], ['--native-right', '12px'], ['--native-bottom', '34px'], ['--native-left', '25px'],
    ])
    port.onmessage({ data: '{"type":"open"}' })
    expect(menu.value).toBe(true)
    port.onmessage({ data: '{"type":"dismiss"}' })
    expect(menu.value).toBe(false)
    expect(contract.native.mobile.stage).toContain('seek')
    expect(contract.native.mobile.settings).not.toContain('seek')
  })
})

describe('Mac scene studio', () => {
  const profile = contract.native.mac
  it.each([profile.stageFragment, profile.settingsFragment])('runs %s over WebKit with desktop controls', async hash => {
    const postMessage = vi.fn()
    const mount = vi.fn()
    const unmount = vi.fn()
    const host = Object.assign(new EventTarget(), {
      webkit: { messageHandlers: { scenes: { postMessage } } },
      chrome: { webview: { postMessage: vi.fn() } },
      receiveScene: (_: object) => {},
      openfyStorage: undefined as Storage | undefined,
    })
    vi.stubGlobal('location', { hash, protocol: 'file:' })
    vi.stubGlobal('window', host)
    vi.stubGlobal('document', { documentElement: { style: { setProperty: vi.fn() } } })
    const bridge = await import('../../scenes-player/bridge')
    bridge.connect(mount, unmount)
    const receive = host.receiveScene
    const settings = hash === '#settings-mac'
    expect(bridge.settings).toBe(settings)
    expect(bridge.transport).toBe(profile.transport)
    expect(bridge.mobile).toBe(false)
    expect(bridge.visible.value).toBe(false)
    expect(postMessage).toHaveBeenCalledWith({ type: 'ready' })
    expect(mount).not.toHaveBeenCalled()
    receive({ type: 'setup', preferences: '{"openfy-scenes-3d":"on"}' })
    receive({ type: 'setup', preferences: '{}' })
    expect(mount).toHaveBeenCalledTimes(1)
    expect(host.openfyStorage?.getItem('openfy-scenes-3d')).toBe('on')
    const options = { type: 'options', locale: 'es-MX', theme: {}, expanded: true, force24: false }
    receive(options)
    expect(bridge.visible.value).toBe(true)
    expect(bridge.maxFps.value).toBe(profile.maxFps)
    expect(profile.clockHz).toBe(60)
    expect(bridge.usePlayerStore().expanded).toBe(false)
    receive({ type: 'open' })
    expect(bridge.menu.value).toBe(!settings)
    receive({ ...options, expanded: false })
    expect(bridge.visible.value).toBe(false)
    receive({ ...options, force24: true })
    expect(bridge.maxFps.value).toBe(24)
    expect(bridge.visible.value).toBe(true)
    host.openfyStorage?.setItem('openfy-scenes-3d', 'off')
    receive({ type: 'track', track: { id: 'last' } })
    if (settings) host.dispatchEvent(new Event('pagehide'))
    receive({ type: profile.close })
    receive(options)
    await Promise.resolve()
    expect(unmount).toHaveBeenCalledTimes(1)
    expect(host.receiveScene).toBeUndefined()
    expect(host.openfyStorage).toBeUndefined()
    expect(bridge.usePlayerStore().current).toBeNull()
    expect(bridge.visible.value).toBe(false)
    expect(postMessage).toHaveBeenCalledTimes(1)
    expect(host.chrome.webview.postMessage).not.toHaveBeenCalled()
  })

  it('applies a scene chosen outside the page without mounting again or echoing it', async () => {
    const postMessage = vi.fn()
    const host = Object.assign(new EventTarget(), {
      webkit: { messageHandlers: { scenes: { postMessage } } },
      receiveScene: (_: object) => {},
      openfyStorage: undefined as Storage | undefined,
    })
    vi.stubGlobal('location', { hash: profile.stageFragment, protocol: 'file:' })
    vi.stubGlobal('window', host)
    vi.stubGlobal('requestAnimationFrame', vi.fn())
    vi.stubGlobal('cancelAnimationFrame', vi.fn())
    const bridge = await import('../../scenes-player/bridge')
    const mount = vi.fn()
    const reload = vi.fn(() => host.openfyStorage?.setItem('openfy-scenes-layout', 'poster'))
    bridge.connect(mount, vi.fn(), reload)
    host.receiveScene({ type: 'setup', preferences: '{"openfy-scenes-layout":"cinema","openfy-scenes-3d":"on"}' })
    host.receiveScene({ type: 'track', track: { id: 'song', lines: [] } })
    const sent = () => postMessage.mock.calls.map(([message]) => message).filter(message => message.type === 'preferences')
    host.receiveScene({ type: 'preferences', preferences: '{"openfy-scenes-layout":"poster","token":"no"}' })
    await Promise.resolve()
    expect(mount).toHaveBeenCalledTimes(1)
    expect(reload).toHaveBeenCalledTimes(1)
    expect(bridge.usePlayerStore().current?.id).toBe('song')
    expect(host.openfyStorage?.getItem('openfy-scenes-3d')).toBeNull()
    expect(host.openfyStorage?.getItem('token')).toBeNull()
    expect(sent()).toEqual([])
    host.receiveScene({ type: 'preferences', preferences: 'broken' })
    expect(reload).toHaveBeenCalledTimes(1)
    host.openfyStorage?.setItem('openfy-scenes-layout', 'center')
    await Promise.resolve()
    expect(sent()).toEqual([{ type: 'preferences', value: '{"openfy-scenes-layout":"center"}' }])
  })

  it.each([true, false])('reports the first picture once it is drawn, or after a while without frames (%s)', async frames => {
    vi.useFakeTimers()
    try {
      const postMessage = vi.fn()
      const queued: (() => void)[] = []
      const host = Object.assign(new EventTarget(), {
        webkit: { messageHandlers: { scenes: { postMessage } } },
        receiveScene: (_: object) => {},
      })
      vi.stubGlobal('location', { hash: profile.settingsFragment, protocol: 'file:' })
      vi.stubGlobal('window', host)
      vi.stubGlobal('document', { documentElement: { style: { setProperty: vi.fn() } } })
      vi.stubGlobal('requestAnimationFrame', (run: () => void) => queued.push(run))
      vi.stubGlobal('cancelAnimationFrame', vi.fn())
      const bridge = await import('../../scenes-player/bridge')
      bridge.connect(vi.fn(), vi.fn())
      host.receiveScene({ type: 'setup', preferences: '{}' })
      host.receiveScene({ type: 'track', track: { id: 'last' } })
      await Promise.resolve()
      await Promise.resolve()
      const painted = () => postMessage.mock.calls.filter(([message]) => message.type === 'painted').length
      expect(painted()).toBe(0)
      if (frames) {
        queued.shift()?.()
        expect(painted()).toBe(0)
        queued.shift()?.()
        expect(painted()).toBe(1)
      }
      vi.advanceTimersByTime(1500)
      expect(painted()).toBe(1)
    } finally {
      vi.useRealTimers()
    }
  })
})
