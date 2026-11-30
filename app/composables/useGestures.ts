import type { Ref } from 'vue'
import { isMotionUiActive } from '../lib/motion'

/**
 * Touch gestures for the phone shell. Each composable returns pointer handlers to `v-bind` on the element that
 * receives the gesture. They are no-ops on the desktop layout, and every action stays reachable with a button.
 */
type Handlers = Record<string, (event: Event) => void>

export interface SheetDragRelease {
  offset: number
  velocity: number
}

export interface SheetDragOptions {
  scrollContainer?: Ref<HTMLElement | undefined>
  onProgress?: (progress: number) => void
}

const DISMISS_DISTANCE = 80
const DISMISS_VELOCITY = .6 // px per ms
const VELOCITY_WINDOW_MS = 80
const reduced = () => prefersReducedMotion()

/**
 * Drag a sheet (or the expanded player) down to dismiss it. The element follows the finger, springs back when the
 * drag is short, and calls `dismiss` past 80 px or on a quick flick. Supports top-of-scroll handoff when
 * `scrollContainer` is provided, rubber-banding above 0 px, and `--sheet-progress` backdrop scrub.
 */
export function useSheetDrag(target: Ref<HTMLElement | undefined>, dismiss: (release?: SheetDragRelease) => void, options?: SheetDragOptions): Handlers {
  const phone = usePhone()
  let startX = 0, start = 0, distance = 0, pointer: number | null = null, dragging = false
  let axisLocked: 'none' | 'vertical' | 'horizontal' | 'scroll' = 'none'
  let downTarget: EventTarget | null = null
  let resetTimer: ReturnType<typeof setTimeout> | undefined
  const samples: Array<{ y: number; t: number }> = []

  function hasScrolledContainer(origin: EventTarget | null, boundary: HTMLElement): boolean {
    let node = origin instanceof HTMLElement ? origin : (origin as Element | null)?.parentElement ?? null
    while (node && node !== boundary) {
      if (node.scrollTop > 2 && node.scrollHeight > node.clientHeight + 2) return true
      node = node.parentElement
    }
    return boundary.scrollTop > 2
  }

  function clearResetTimer() {
    if (resetTimer !== undefined) {
      clearTimeout(resetTimer)
      resetTimer = undefined
    }
  }
  if (getCurrentInstance()) onBeforeUnmount(clearResetTimer)

  function reset(animate: boolean) {
    clearResetTimer()
    const element = target.value
    if (!element) return
    element.style.transition = animate && !reduced() ? 'transform .28s cubic-bezier(.32, .72, 0, 1)' : 'none'
    element.style.transform = ''
    element.style.removeProperty('--sheet-progress')
    options?.onProgress?.(1)
    if (animate) resetTimer = setTimeout(() => { resetTimer = undefined; if (element.style.transform === '') element.style.transition = '' }, 300)
  }

  return {
    onPointerdown(event: Event) {
      const down = event as PointerEvent
      if (pointer !== null || !down.isPrimary) return
      if (!phone.value || down.button !== 0 || (down.target as Element).closest('button, a, input, select, textarea, .queue-grip')) return
      const scroller = options?.scrollContainer?.value
      if (scroller && hasScrolledContainer(down.target, scroller)) return
      clearResetTimer()
      pointer = down.pointerId
      downTarget = down.target
      startX = down.clientX
      start = down.clientY
      distance = 0
      dragging = false
      axisLocked = 'none'
      samples.length = 0
      samples.push({ y: down.clientY, t: performance.now() })
    },
    onPointermove(event: Event) {
      const move = event as PointerEvent
      if (pointer !== move.pointerId || !target.value) return
      if (axisLocked === 'horizontal' || axisLocked === 'scroll') return
      const dx = move.clientX - startX
      const dy = move.clientY - start
      if (axisLocked === 'none') {
        if (Math.abs(dx) > 6 && Math.abs(dx) >= Math.abs(dy)) {
          axisLocked = 'horizontal'
          return
        }
        const scroller = options?.scrollContainer?.value
        if (scroller) {
          if (dy < -6 && Math.abs(dy) > Math.abs(dx)) {
            axisLocked = 'scroll'
            return
          }
          if (dy > 6 && Math.abs(dy) > Math.abs(dx) && !hasScrolledContainer(downTarget, scroller)) {
            axisLocked = 'vertical'
            dragging = true
            try { (move.currentTarget as Element).setPointerCapture(move.pointerId) } catch { /* Pointer already released. */ }
            target.value.style.transition = 'none'
          } else {
            return
          }
        } else if (Math.abs(dy) > 6 && Math.abs(dy) > Math.abs(dx)) {
          axisLocked = 'vertical'
          dragging = true
          try { (move.currentTarget as Element).setPointerCapture(move.pointerId) } catch { /* Pointer already released. */ }
          target.value.style.transition = 'none'
        } else {
          return
        }
      }
      const now = performance.now()
      samples.push({ y: move.clientY, t: now })
      while (samples.length > 2 && now - samples[0]!.t > VELOCITY_WINDOW_MS) samples.shift()
      if (dy < 0) {
        distance = 0
        if (!options?.scrollContainer?.value && isMotionUiActive()) {
          const rubber = -18 * (1 - Math.exp(dy / 80))
          target.value.style.transform = `translateY(${rubber.toFixed(1)}px)`
        } else {
          target.value.style.transform = 'translateY(0px)'
        }
      } else {
        distance = dy
        target.value.style.transform = `translateY(${distance.toFixed(1)}px)`
      }
      const sheetHeight = Math.max(180, target.value.offsetHeight || window.innerHeight || 1)
      const progress = Math.max(0, Math.min(1, 1 - distance / sheetHeight))
      target.value.style.setProperty('--sheet-progress', progress.toFixed(3))
      options?.onProgress?.(progress)
    },
    onPointerup(event: Event) {
      const up = event as PointerEvent
      if (pointer !== up.pointerId) return
      pointer = null
      downTarget = null
      axisLocked = 'none'
      if (!dragging) {
        samples.length = 0
        return
      }
      dragging = false
      const now = performance.now()
      while (samples.length > 1 && now - samples[0]!.t > VELOCITY_WINDOW_MS) samples.shift()
      const oldest = samples[0] ?? { y: start, t: now }
      const dt = Math.max(1, now - oldest.t)
      const velocity = (up.clientY - oldest.y) / dt
      samples.length = 0
      if (distance > DISMISS_DISTANCE || (velocity > DISMISS_VELOCITY && distance > 24)) {
        dismiss({ offset: distance, velocity })
      } else {
        reset(true)
      }
    },
    onPointercancel(event: Event) {
      const cancelled = event as PointerEvent
      if (pointer !== null && pointer !== cancelled.pointerId) return
      if (dragging) reset(true)
      pointer = null
      downTarget = null
      dragging = false
      axisLocked = 'none'
      samples.length = 0
    },
    onLostpointercapture(event: Event) {
      const lost = event as PointerEvent
      if (pointer !== lost.pointerId) return
      pointer = null
      downTarget = null
      axisLocked = 'none'
      samples.length = 0
      if (!dragging) return
      dragging = false
      reset(true)
    },
  }
}

/** A quick upward swipe (the mini player opening the expanded player). Taps keep their own click handler. */
export function useSwipeUp(action: () => void): Handlers {
  const phone = usePhone()
  let startX = 0, start = 0, pointer: number | null = null
  let axisLocked: 'none' | 'vertical' | 'horizontal' = 'none'
  return {
    onPointerdown(event: Event) {
      const down = event as PointerEvent
      if (pointer !== null || !down.isPrimary) return
      if (!phone.value || down.button !== 0 || (down.target as Element).closest('.transport button')) return
      pointer = down.pointerId
      startX = down.clientX
      start = down.clientY
      axisLocked = 'none'
    },
    onPointermove(event: Event) {
      const move = event as PointerEvent
      if (pointer !== move.pointerId || axisLocked !== 'none') return
      const dx = move.clientX - startX
      const dy = move.clientY - start
      if (Math.abs(dx) > 10 || Math.abs(dy) > 10) {
        axisLocked = Math.abs(dy) > Math.abs(dx) ? 'vertical' : 'horizontal'
      }
    },
    onPointerup(event: Event) {
      const up = event as PointerEvent
      if (pointer !== up.pointerId) return
      const dx = up.clientX - startX
      const dy = up.clientY - start
      const locked = axisLocked
      pointer = null
      axisLocked = 'none'
      if (locked !== 'horizontal' && start - up.clientY > 40 && Math.abs(dy) > Math.abs(dx)) action()
    },
    onPointercancel(event: Event) {
      if (pointer === (event as PointerEvent).pointerId) {
        pointer = null
        axisLocked = 'none'
      }
    },
  }
}

/**
 * Long press (500 ms without moving more than 10 px) or the context menu opens a song's options. The click that
 * follows a long press is swallowed so the song does not also start playing. Returns a binder per element:
 * `v-bind="press(() => open(item))"`; one press runs at a time.
 */
export function useLongPress() {
  let timer: ReturnType<typeof setTimeout> | undefined
  let anticipateTimer: ReturnType<typeof setTimeout> | undefined
  let pressingEl: HTMLElement | null = null
  let x = 0, y = 0, fired = false, pointer: number | null = null
  const clearPressing = () => {
    clearTimeout(anticipateTimer)
    anticipateTimer = undefined
    if (pressingEl) {
      pressingEl.classList.remove('is-pressing')
      pressingEl = null
    }
  }
  const cancel = () => { clearTimeout(timer); timer = undefined; clearPressing() }
  const reset = () => { cancel(); pointer = null }
  if (getCurrentInstance()) onBeforeUnmount(reset)
  return (action: () => void): Handlers => ({
    onPointerdown(event: Event) {
      const down = event as PointerEvent
      if (pointer !== null || !down.isPrimary) { reset(); return }
      fired = false
      if (down.pointerType === 'mouse' || down.button !== 0) return
      pointer = down.pointerId
      x = down.clientX; y = down.clientY
      cancel()
      pressingEl = down.currentTarget as HTMLElement | null
      anticipateTimer = setTimeout(() => {
        anticipateTimer = undefined
        if (pressingEl && isMotionUiActive()) pressingEl.classList.add('is-pressing')
      }, 120)
      timer = setTimeout(() => {
        timer = undefined
        pointer = null
        clearPressing()
        fired = true
        try { if (isMotionUiActive()) navigator.vibrate?.(10) } catch {}
        action()
      }, 500)
    },
    onPointermove(event: Event) {
      const move = event as PointerEvent
      if (pointer !== move.pointerId) return
      if (timer && Math.hypot(move.clientX - x, move.clientY - y) > 10) reset()
    },
    onPointerup(event: Event) { if (pointer === (event as PointerEvent).pointerId) reset() },
    onPointercancel(event: Event) { if (pointer === (event as PointerEvent).pointerId) reset() },
    // Desktop right-click, and touch browsers that fire contextmenu after their own long press (already handled).
    onContextmenu(event: Event) { event.preventDefault(); if (fired) return; reset(); action() },
    onClickCapture(event: Event) { if (fired) { event.preventDefault(); event.stopPropagation(); fired = false } },
  })
}
