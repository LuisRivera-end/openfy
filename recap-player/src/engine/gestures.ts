export const HOLD_THRESHOLD_MS = 180
export const DRAG_TOLERANCE_PX = 14
const INTERACTIVE_SELECTOR = 'button, a, [role="button"]'

export interface StageGestureCallbacks {
  onPrev(): void
  onNext(): void
  onHoldStart?(): void
  onHoldEnd?(): void
  isReduced?(): boolean
  consumeTapPause?(): boolean
}

export interface KeyboardShortcutCallbacks {
  onPrev?(): void
  onNext?(): void
  onTogglePause?(): void
  onClose?(): void
  onToggleMute?(): void
  onTab?(event: KeyboardEvent): void
  isEnabled?(): boolean
}

function isInteractiveTarget(target: EventTarget | null): boolean {
  if (!(target instanceof Element)) return false
  return Boolean(target.closest(INTERACTIVE_SELECTOR))
}

function isEditableElement(el: Element | null): boolean {
  if (!el) return false
  if (
    el instanceof HTMLInputElement
    || el instanceof HTMLTextAreaElement
    || el instanceof HTMLSelectElement
  ) {
    return true
  }
  return el instanceof HTMLElement && el.isContentEditable
}

/** Attaches pointer hold-to-pause (>= 180 ms) and 1/3-left / 2/3-right tap navigation to the stage. */
export function attachStageGestures(stage: HTMLElement, callbacks: StageGestureCallbacks): () => void {
  let pointerDownAt = 0
  let pointerStartX = 0
  let pointerStartY = 0
  let holdTimer: ReturnType<typeof setTimeout> | null = null
  let holdTriggered = false

  const clearHoldTimer = () => {
    if (holdTimer !== null) {
      clearTimeout(holdTimer)
      holdTimer = null
    }
  }

  const cancelHold = () => {
    clearHoldTimer()
    if (holdTriggered) {
      holdTriggered = false
      callbacks.onHoldEnd?.()
    }
    pointerDownAt = 0
  }

  const onPointerDown = (event: PointerEvent) => {
    if (event.button !== 0 || isInteractiveTarget(event.target)) return
    pointerDownAt = performance.now()
    pointerStartX = event.clientX
    pointerStartY = event.clientY
    holdTriggered = false
    clearHoldTimer()
    holdTimer = setTimeout(() => {
      holdTimer = null
      if (callbacks.isReduced?.()) return
      holdTriggered = true
      callbacks.onHoldStart?.()
    }, HOLD_THRESHOLD_MS)
  }

  const onPointerUp = (event: PointerEvent) => {
    clearHoldTimer()
    if (holdTriggered) {
      holdTriggered = false
      pointerDownAt = 0
      callbacks.onHoldEnd?.()
      return
    }
    if (!pointerDownAt || isInteractiveTarget(event.target)) {
      pointerDownAt = 0
      return
    }
    const dx = Math.abs(event.clientX - pointerStartX)
    const dy = Math.abs(event.clientY - pointerStartY)
    pointerDownAt = 0
    if (dx > DRAG_TOLERANCE_PX || dy > DRAG_TOLERANCE_PX) return

    if (callbacks.consumeTapPause?.()) return
    const rect = stage.getBoundingClientRect()
    if (rect.width <= 0) return
    const relX = (event.clientX - rect.left) / rect.width
    if (relX < 1 / 3) callbacks.onPrev()
    else callbacks.onNext()
  }

  stage.addEventListener('pointerdown', onPointerDown)
  stage.addEventListener('pointerup', onPointerUp)
  stage.addEventListener('pointercancel', cancelHold)
  stage.addEventListener('pointerleave', cancelHold)

  return () => {
    cancelHold()
    stage.removeEventListener('pointerdown', onPointerDown)
    stage.removeEventListener('pointerup', onPointerUp)
    stage.removeEventListener('pointercancel', cancelHold)
    stage.removeEventListener('pointerleave', cancelHold)
  }
}

/** Attaches Recap keyboard navigation (`ArrowLeft`, `ArrowRight`, `Space`, `Escape`, `M`, optional `Tab` trap). */
export function attachKeyboardShortcuts(target: EventTarget, callbacks: KeyboardShortcutCallbacks): () => void {
  const onKeyDown = (rawEvent: Event) => {
    if (callbacks.isEnabled && !callbacks.isEnabled()) return
    const event = rawEvent as KeyboardEvent

    if (event.key === 'Escape') {
      if (!callbacks.onClose) return
      event.preventDefault()
      event.stopPropagation()
      callbacks.onClose()
      return
    }

    if (event.key === 'ArrowLeft') {
      if (!callbacks.onPrev) return
      event.preventDefault()
      event.stopPropagation()
      callbacks.onPrev()
      return
    }

    if (event.key === 'ArrowRight') {
      if (!callbacks.onNext) return
      event.preventDefault()
      event.stopPropagation()
      callbacks.onNext()
      return
    }

    if (event.key === ' ' || event.code === 'Space') {
      if (!callbacks.onTogglePause) return
      const active = typeof document !== 'undefined' ? document.activeElement : null
      if (isEditableElement(active)) return
      event.preventDefault()
      event.stopPropagation()
      callbacks.onTogglePause()
      return
    }

    if ((event.key === 'm' || event.key === 'M') && !event.ctrlKey && !event.metaKey && !event.altKey) {
      if (!callbacks.onToggleMute) return
      const active = typeof document !== 'undefined' ? document.activeElement : null
      if (isEditableElement(active)) return
      event.preventDefault()
      event.stopPropagation()
      callbacks.onToggleMute()
      return
    }

    if (event.key === 'Tab' && callbacks.onTab) {
      callbacks.onTab(event)
    }
  }

  target.addEventListener('keydown', onKeyDown)
  return () => {
    target.removeEventListener('keydown', onKeyDown)
  }
}
