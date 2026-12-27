import type { Ref } from 'vue'
import { stepQueueDrawerFromWheel, type QueueDrawerState } from '../../shared/utils/queue-drawer'

export interface QueueDrawerGestureOptions {
  state: Ref<QueueDrawerState>
  disabled: Ref<boolean>
  allowPeek: Ref<boolean>
  turned: Ref<boolean>
  drawerEl: Ref<HTMLElement | undefined>
  onActivity?: () => void
}

const OPEN_DRAG_DISTANCE = 52
const CLOSE_DRAG_DISTANCE = 68
const FLICK_VELOCITY = 0.45
const VELOCITY_WINDOW_MS = 90

let lastQueueDragEscapeAt = 0

/** Marks that Escape was just consumed to cancel a queue-item reorder drag (prevents WebKit <dialog> cancel from closing the drawer). */
export function markQueueDragEscape() {
  lastQueueDragEscapeAt = performance.now()
}

export function wasQueueDragEscape(windowMs = 150) {
  return lastQueueDragEscapeAt > 0 && performance.now() - lastQueueDragEscapeAt < windowMs
}

/**
 * Coordinates desktop wheel transitions (`closed -> peek -> open -> closed`) and
 * touch swipe-up / swipe-down gestures for the Big Picture queue drawer.
 */
export function useQueueDrawerGestures(options: QueueDrawerGestureOptions) {
  const { state, disabled, allowPeek, turned, drawerEl, onActivity } = options
  const dragOffset = ref(0)
  const dragging = ref(false)

  let lastWheelTransition = 0
  let pointerId: number | null = null
  let startMain = 0
  let startCross = 0
  let axis: 'none' | 'vertical' | 'horizontal' | 'scroll' = 'none'
  let dragMode: 'open' | 'close' | 'expand' | null = null
  const samples: Array<{ pos: number; t: number }> = []

  const mainCoord = (e: PointerEvent) => (turned.value ? -e.clientX : e.clientY)
  const crossCoord = (e: PointerEvent) => (turned.value ? e.clientY : e.clientX)

  function activeDrawerScroller(target: EventTarget | null): HTMLElement | null {
    const root = drawerEl.value
    if (!root) return null
    let node = target instanceof HTMLElement ? target : (target as Element | null)?.parentElement ?? null
    while (node && node !== root) {
      if (node.scrollHeight > node.clientHeight + 2) {
        const overflowY = getComputedStyle(node).overflowY
        if (overflowY === 'auto' || overflowY === 'scroll') return node
      }
      node = node.parentElement
    }
    return root.querySelector<HTMLElement>('.queue-scroll, .bp-queue-body')
  }

  function stageHasScrollableDown(target: EventTarget | null, boundary: HTMLElement | null): boolean {
    let node = target instanceof HTMLElement ? target : (target as Element | null)?.parentElement ?? null
    while (node && node !== boundary) {
      if (node.scrollHeight > node.clientHeight + 2) {
        const overflowY = getComputedStyle(node).overflowY
        if ((overflowY === 'auto' || overflowY === 'scroll') && node.scrollTop + node.clientHeight < node.scrollHeight - 2) {
          return true
        }
      }
      node = node.parentElement
    }
    return false
  }

  function isInteractiveTarget(target: EventTarget | null): boolean {
    const el = target instanceof Element ? target : null
    return !!el?.closest('button, a, input, select, textarea, .queue-grip, .playback-mode')
  }

  function onWheel(event: WheelEvent) {
    if (disabled.value) return
    if (Math.abs(event.deltaX) > Math.abs(event.deltaY)) return
    const current = state.value
    const stage = event.currentTarget as HTMLElement | null

    if (current === 'closed') {
      if (event.deltaY <= 0) return
      if (stageHasScrollableDown(event.target, stage)) return
    }

    let atScrollTop = true
    if (current === 'open') {
      if (event.deltaY >= 0) return
      const scroller = activeDrawerScroller(event.target)
      atScrollTop = !scroller || scroller.scrollTop <= 1
    }

    const step = stepQueueDrawerFromWheel(current, event.deltaY, {
      now: performance.now(),
      lastTransitionAt: lastWheelTransition,
      atScrollTop,
      allowPeek: allowPeek.value,
    })

    if (step.changed) {
      lastWheelTransition = step.lastTransitionAt
      state.value = step.state
      onActivity?.()
      event.preventDefault()
    } else if (current === 'peek') {
      // Keep background stage / lyrics still while peeking over them.
      event.preventDefault()
    }
  }

  function resetDrag() {
    pointerId = null
    axis = 'none'
    dragMode = null
    dragging.value = false
    dragOffset.value = 0
    samples.length = 0
  }

  function onPointerDown(event: PointerEvent) {
    if (disabled.value || pointerId !== null || !event.isPrimary) return
    if (event.pointerType === 'mouse') return
    const target = event.target as Element | null
    const current = state.value
    const insideDrawer = !!(drawerEl.value && target && drawerEl.value.contains(target))
    const onHandle = !!target?.closest('.bp-queue-handle-bar')

    if (current === 'closed') {
      if (isInteractiveTarget(target)) return
      if (stageHasScrollableDown(target, event.currentTarget as HTMLElement | null)) return
      dragMode = 'open'
    } else {
      if (!insideDrawer) return
      if (target?.closest('.bp-queue-close, .bp-queue-chevron')) return
      if (!onHandle && target?.closest('.queue-grip, button, a, input, select, textarea')) return
      const scroller = activeDrawerScroller(target)
      const atTop = onHandle || !scroller || scroller.scrollTop <= 1
      if (current === 'open' && !atTop) return
      dragMode = current === 'peek' ? 'expand' : 'close'
    }

    pointerId = event.pointerId
    startMain = mainCoord(event)
    startCross = crossCoord(event)
    axis = 'none'
    samples.length = 0
    samples.push({ pos: startMain, t: performance.now() })
  }

  function onPointerMove(event: PointerEvent) {
    if (pointerId !== event.pointerId || !dragMode) return
    const pos = mainCoord(event)
    const cross = crossCoord(event)
    const dMain = pos - startMain
    const dCross = cross - startCross

    if (axis === 'horizontal' || axis === 'scroll') return
    if (axis === 'none') {
      if (Math.abs(dCross) > 10 && Math.abs(dCross) >= Math.abs(dMain)) {
        axis = 'horizontal'
        return
      }
      if (dragMode === 'open') {
        if (dMain > 8) {
          // Downward swipe belongs to useSheetDrag (dismiss expanded player).
          axis = 'scroll'
          return
        }
        if (dMain < -12 && Math.abs(dMain) > Math.abs(dCross)) {
          axis = 'vertical'
          dragging.value = true
        } else {
          return
        }
      } else if (dragMode === 'close') {
        if (dMain < -8) {
          axis = 'scroll'
          return
        }
        if (dMain > 12 && Math.abs(dMain) > Math.abs(dCross)) {
          axis = 'vertical'
          dragging.value = true
        } else {
          return
        }
      } else if (dragMode === 'expand') {
        if (Math.abs(dMain) > 12 && Math.abs(dMain) > Math.abs(dCross)) {
          axis = 'vertical'
          dragging.value = true
        } else {
          return
        }
      }
    }

    const now = performance.now()
    samples.push({ pos, t: now })
    while (samples.length > 2 && now - samples[0]!.t > VELOCITY_WINDOW_MS) samples.shift()

    if (dragMode === 'open') {
      dragOffset.value = Math.min(0, dMain)
    } else if (dragMode === 'close') {
      dragOffset.value = Math.max(0, dMain)
    } else {
      dragOffset.value = dMain
    }
  }

  function onPointerEnd(event: PointerEvent) {
    if (pointerId !== event.pointerId) return
    const mode = dragMode
    const offset = dragOffset.value
    const wasDragging = dragging.value
    let velocity = 0
    if (samples.length >= 2) {
      const first = samples[0]!
      const last = samples[samples.length - 1]!
      const dt = Math.max(1, last.t - first.t)
      velocity = (last.pos - first.pos) / dt
    }
    resetDrag()
    if (!wasDragging || !mode) return

    if (mode === 'open') {
      if (-offset >= OPEN_DRAG_DISTANCE || -velocity >= FLICK_VELOCITY) {
        state.value = 'open'
        onActivity?.()
      }
    } else if (mode === 'close') {
      if (offset >= CLOSE_DRAG_DISTANCE || velocity >= FLICK_VELOCITY) {
        state.value = 'closed'
        onActivity?.()
      }
    } else if (mode === 'expand') {
      if (-offset >= OPEN_DRAG_DISTANCE || -velocity >= FLICK_VELOCITY) {
        state.value = 'open'
        onActivity?.()
      } else if (offset >= CLOSE_DRAG_DISTANCE || velocity >= FLICK_VELOCITY) {
        state.value = 'closed'
        onActivity?.()
      }
    }
  }

  watch(turned, resetDrag)
  watch(disabled, isDisabled => { if (isDisabled) resetDrag() })

  const stageHandlers = {
    onWheel,
    onPointerdown: onPointerDown,
    onPointermove: onPointerMove,
    onPointerup: onPointerEnd,
    onPointercancel: onPointerEnd,
  }

  return {
    dragOffset,
    dragging,
    stageHandlers,
  }
}
