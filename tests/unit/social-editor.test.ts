import { reactive } from 'vue'
import { playProfileClip } from '../../app/lib/profile-clip'
import { afterEach, expect, test, vi } from 'vitest'
import { centered, cropRect, maxZoom, moveCrop } from '../../social/client/crop'
import { officialOrigin } from '../../social/client/controller'
import { copyText, copyTimeoutMs, shareOrCopy, shareTimeoutMs, systemShare } from '../../social/client/host'
import { parseReference, shareText } from '../../social/shared/links'
import { fallbackTheme, profileTheme } from '../../social/client/profile-theme'
import fixture from '../fixtures/social-contract.json'

afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals() })
test('white, dark and chromatic banners select a contrasting local profile surface', () => {
  expect(fallbackTheme('#ffffff')?.colorScheme).toBe('light')
  expect(fallbackTheme('#000000')?.colorScheme).toBe('dark')
  expect(fallbackTheme('#dd1122')?.['--of-top']).not.toBe(fallbackTheme('#11aa99')?.['--of-top'])
  expect(profileTheme(new Uint8ClampedArray(1024).fill(255))['--text']).toBe(fixture.friendsPanel.contrast.lightInk)
})
test('profile and playlist URLs carry a reference without a credential or a lookup', () => {
  const contract = fixture.sharing
  expect(officialOrigin).toBe(contract.origin)
  expect(copyTimeoutMs).toBe(contract.copyTimeoutMs)
  expect(shareTimeoutMs).toBe(contract.shareTimeoutMs)
  for (const p of contract.examples) {
    const item = parseReference(p.native)!
    const url = shareText(officialOrigin, item.kind, item.id)
    expect(url).toBe(contract.origin + '/open#' + p.reference)
    expect(parseReference(url, officialOrigin)).toEqual(item)
    expect(parseReference(p.reference)).toEqual(item)
    expect(shareText('http://127.0.0.1:4188', item.kind, item.id)).toBe(p.reference)
  }
})
test('a stalled platform prompt never holds a second clipboard operation or copies after a cancellation', async () => {
  vi.useFakeTimers()
  const pending = () => new Promise<void>(() => {})
  const writeText = vi.fn().mockImplementationOnce(pending).mockResolvedValue(undefined)
  const share = vi.fn().mockImplementationOnce(pending).mockRejectedValue(new DOMException('Cancelled', 'AbortError'))
  vi.stubGlobal('navigator', { clipboard: { writeText }, share })
  const first = systemShare('profile')
  const copy = copyText('profile')
  expect(await copyText('playlist')).toBe(true)
  await vi.advanceTimersByTimeAsync(copyTimeoutMs)
  expect(await copy).toBe(false)
  await vi.advanceTimersByTimeAsync(shareTimeoutMs - copyTimeoutMs)
  expect(await first).toBe('timeout')
  expect(await shareOrCopy('invitation')).toBe('shared')
  expect(writeText).toHaveBeenCalledTimes(2)
  expect(vi.getTimerCount()).toBe(0)
})
test('dragging, pinching, edge clamping and re-centering use the same crop for preview and output', () => {
  expect(maxZoom).toBe(fixture.sharing.maxZoom)
  for (const aspect of [1, fixture.sharing.bannerRatio]) {
    const width = 303, height = width / aspect
    const size = aspect === 1 ? 256 : 1200
    for (const [w, h] of [[2400, 400], [480, 1800], [900, 300], [340, 340]] as const) {
      const anchor = { x: .45 * width, y: .39 * height }
      const start = cropRect(w, h, width, height, centered())
      const zoomed = moveCrop(w, h, width, height, centered(), 2.35, anchor)
      const current = cropRect(w, h, width, height, zoomed)
      expect((anchor.x - current.x) / current.width).toBeCloseTo((anchor.x - start.x) / start.width, 8)
      expect((anchor.y - current.y) / current.height).toBeCloseTo((anchor.y - start.y) / start.height, 8)
      for (const dx of [-10000, -23, 0, 23, 10000]) {
        const shifted = moveCrop(w, h, width, height, zoomed, 99, anchor, { x: anchor.x + dx, y: anchor.y - dx })
        expect(shifted.zoom).toBe(maxZoom)
        const view = cropRect(w, h, width, height, shifted)
        expect(view.x).toBeLessThanOrEqual(0)
        expect(view.y).toBeLessThanOrEqual(0)
        expect(view.width + view.x).toBeGreaterThanOrEqual(width - 1e-6)
        expect(view.height + view.y).toBeGreaterThanOrEqual(height - 1e-6)
        const saved = cropRect(w, h, size, size / aspect, shifted)
        for (const k of ['x','y','width','height'] as const) expect(saved[k]).toBeCloseTo(view[k] * size / width, 8)
        expect(moveCrop(w, h, width, height, shifted, 0, anchor).zoom).toBe(1)
      }
    }
  }
})

test.each([false, true])('a delayed pill pause preserves the clip and respects manual overrides (%s)', async (override) => {
  vi.useFakeTimers()
  const done = vi.fn()
  const audio = { pause: vi.fn(), load: vi.fn(), play: vi.fn().mockResolvedValue(undefined), removeAttribute: vi.fn(),
    currentTime: 0, onplaying: () => {}, src: '' }
  vi.stubGlobal('Audio', class { constructor() { return audio } })
  const player = reactive({
    playing: true, volume: 0.5, manualControl: 0, queue: [{ queueId: 'original' }], index: 0,
    toggle() {
      this.manualControl++
      void Promise.resolve().then(() => { this.playing = !this.playing })
    },
  })
  const progress = vi.fn()
  const stop = playProfileClip(player, 'preview', 42, done, progress)
  await Promise.resolve()
  expect(player.playing).toBe(false)
  expect(audio.src).toBe('preview#t=42,72')
  expect(audio.currentTime).toBe(42)
  audio.onplaying()
  expect(fixture.profileSong.resumeOnRelease).toBe(true)
  audio.currentTime = 51
  await vi.advanceTimersByTimeAsync(fixture.profileSong.progressMs)
  expect(progress).toHaveBeenLastCalledWith(9)
  stop.scrub()
  await vi.advanceTimersByTimeAsync(31000)
  expect(done).not.toHaveBeenCalled()
  expect(player.playing).toBe(false)
  stop.scrub(85)
  expect(audio.src).toBe('preview#t=85,115')
  expect(audio.play).toHaveBeenCalledTimes(2)
  audio.onplaying()
  await vi.advanceTimersByTimeAsync(29999)
  expect(done).not.toHaveBeenCalled()
  if (override) player.manualControl++
  await vi.advanceTimersByTimeAsync(1)
  stop()
  expect(done).toHaveBeenCalledTimes(1)
  expect(done).toHaveBeenCalledWith(false)
  expect(player.playing).toBe(!override)
  expect(player.queue).toEqual([{ queueId: 'original' }])
})
