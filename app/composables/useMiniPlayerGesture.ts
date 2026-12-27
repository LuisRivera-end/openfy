import type { Ref } from 'vue'

/**
 * 2-axis touch gesture controller for the phone mini-player (`.player-bar`):
 * - Horizontal drag translates `.now-playing` with opacity peek and switches Next / Previous past ±68 px or a fast flick.
 * - Upward drag lifts `.player-bar` elastically (`translateY(dy * 0.35)` + subtle scale) and opens `ImmersivePlayer`.
 * Preserves `.transport button` taps, `isPrimary` + `lostpointercapture` cleanup, and degrades cleanly when Motion UI is off.
 */
export function useMiniPlayerGesture(options: {
  barRef: Ref<HTMLElement | null>
  nowPlayingRef: Ref<HTMLElement | null>
  enabled: Readonly<Ref<boolean>>
  onExpand: () => void
  onAdvance: (delta: -1 | 1) => void
}) {
  const phone = usePhone()
  const appearance = useAppearanceStore()

  let pointerId: number | null = null
  let startX = 0
  let startY = 0
  let axis: 'none' | 'horizontal' | 'vertical' = 'none'
  let moved = false
  let suppressClick = false
  let resetTimer: ReturnType<typeof setTimeout> | undefined
  let suppressTimer: ReturnType<typeof setTimeout> | undefined
  const samples: Array<{ x: number; y: number; t: number }> = []

  function clearTimers() {
    if (resetTimer !== undefined) {
      clearTimeout(resetTimer)
      resetTimer = undefined
    }
    if (suppressTimer !== undefined) {
      clearTimeout(suppressTimer)
      suppressTimer = undefined
    }
  }

  function resetVisuals(animate: boolean) {
    if (resetTimer !== undefined) {
      clearTimeout(resetTimer)
      resetTimer = undefined
    }
    const bar = options.barRef.value
    const np = options.nowPlayingRef.value
    const ease = animate && appearance.effectiveMotionUi ? 'transform 260ms cubic-bezier(.32, .72, 0, 1), opacity 220ms ease' : 'none'
    if (bar) {
      bar.style.transition = ease
      bar.style.transform = ''
    }
    if (np) {
      np.style.transition = ease
      np.style.transform = ''
      np.style.opacity = ''
    }
    if (animate && appearance.effectiveMotionUi) {
      resetTimer = setTimeout(() => {
        resetTimer = undefined
        if (bar && bar.style.transform === '') bar.style.transition = ''
        if (np && np.style.transform === '') np.style.transition = ''
      }, 280)
    } else {
      if (bar) bar.style.transition = ''
      if (np) np.style.transition = ''
    }
  }

  function releaseCapture(event: PointerEvent) {
    try {
      const target = event.currentTarget as Element | null
      if (target?.hasPointerCapture?.(event.pointerId)) target.releasePointerCapture(event.pointerId)
    } catch {}
  }

  function onPointerdown(event: Event) {
    const down = event as PointerEvent
    if (pointerId !== null || !down.isPrimary || down.button !== 0) return
    if (!phone.value || !options.enabled.value) return
    if ((down.target as Element | null)?.closest('.transport button, .now-playing-favorite')) return

    clearTimers()
    pointerId = down.pointerId
    startX = down.clientX
    startY = down.clientY
    axis = 'none'
    moved = false
    samples.length = 0
    samples.push({ x: down.clientX, y: down.clientY, t: performance.now() })
  }

  function onPointermove(event: Event) {
    const move = event as PointerEvent
    if (pointerId !== move.pointerId) return
    const dx = move.clientX - startX
    const dy = move.clientY - startY

    if (axis === 'none') {
      if (Math.abs(dx) <= 10 && Math.abs(dy) <= 10) return
      axis = Math.abs(dx) > Math.abs(dy) ? 'horizontal' : 'vertical'
      moved = true
      try { (move.currentTarget as Element | null)?.setPointerCapture?.(move.pointerId) } catch {}
      if (appearance.effectiveMotionUi) {
        if (options.barRef.value) options.barRef.value.style.transition = 'none'
        if (options.nowPlayingRef.value) options.nowPlayingRef.value.style.transition = 'none'
      }
    }

    const now = performance.now()
    samples.push({ x: move.clientX, y: move.clientY, t: now })
    while (samples.length > 2 && now - samples[0]!.t > 80) samples.shift()

    if (!appearance.effectiveMotionUi) return

    if (axis === 'horizontal' && options.nowPlayingRef.value) {
      const clampedDx = dx * 0.82
      const opacity = Math.max(0.32, 1 - Math.abs(dx) / 170)
      options.nowPlayingRef.value.style.transform = `translate3d(${clampedDx.toFixed(1)}px, 0, 0)`
      options.nowPlayingRef.value.style.opacity = `${opacity.toFixed(3)}`
    } else if (axis === 'vertical' && options.barRef.value && dy < 0) {
      const lift = dy * 0.35
      const scale = 1 + Math.min(0.03, Math.abs(dy) * 0.00025)
      options.barRef.value.style.transform = `translate3d(0, ${lift.toFixed(1)}px, 0) scale(${scale.toFixed(4)})`
    }
  }

  function finish(event: PointerEvent, commit: boolean) {
    if (pointerId !== event.pointerId) return
    releaseCapture(event)
    const activeAxis = axis
    const wasMoved = moved
    const dx = event.clientX - startX
    const dy = event.clientY - startY
    const now = performance.now()
    while (samples.length > 1 && now - samples[0]!.t > 80) samples.shift()
    const oldest = samples[0] ?? { x: startX, y: startY, t: now }
    const dt = Math.max(1, now - oldest.t)
    const vx = (event.clientX - oldest.x) / dt
    const vy = (event.clientY - oldest.y) / dt

    pointerId = null
    axis = 'none'
    moved = false
    samples.length = 0

    if (!wasMoved) return

    suppressClick = true
    suppressTimer = setTimeout(() => {
      suppressClick = false
      suppressTimer = undefined
    }, 120)

    if (commit) {
      if (activeAxis === 'horizontal' && (Math.abs(dx) > 68 || (Math.abs(vx) > 0.45 && Math.abs(dx) > 24))) {
        resetVisuals(true)
        options.onAdvance(dx < 0 ? 1 : -1)
        return
      }
      if (activeAxis === 'vertical' && (-dy > 40 || (vy < -0.45 && -dy > 20))) {
        resetVisuals(false)
        options.onExpand()
        return
      }
    }

    resetVisuals(true)
  }

  function onPointerup(event: Event) {
    finish(event as PointerEvent, true)
  }

  function onPointercancel(event: Event) {
    finish(event as PointerEvent, false)
  }

  function onLostpointercapture(event: Event) {
    if (pointerId !== (event as PointerEvent).pointerId) return
    finish(event as PointerEvent, false)
  }

  function onClickCapture(event: Event) {
    if (!suppressClick) return
    event.preventDefault()
    event.stopPropagation()
    suppressClick = false
    if (suppressTimer !== undefined) {
      clearTimeout(suppressTimer)
      suppressTimer = undefined
    }
  }

  onBeforeUnmount(() => {
    clearTimers()
  })

  return {
    onPointerdown,
    onPointermove,
    onPointerup,
    onPointercancel,
    onLostpointercapture,
    onClickCapture,
  }
}
