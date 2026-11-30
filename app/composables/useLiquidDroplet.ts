import type { Ref } from 'vue'
import type { DropletVariant } from '../stores/appearance'

export interface DropletTabItem {
  to: string
  icon: string
  label: string
}

interface TabBox {
  left: number
  width: number
  center: number
}

let pendingTabDragNav = false

export function markTabDragNavigation() {
  pendingTabDragNav = true
}

export function consumeTabDragNavigation(): boolean {
  const active = pendingTabDragNav
  pendingTabDragNav = false
  return active
}

/**
 * 60/120fps Pointer Events + semi-implicit Euler spring controller for the bottom-nav sliding indicator
 * (`liquid` glass droplet, `clay` carved well, or `minimal` 2px accent bar).
 * Zero DOM layout reads occur inside `pointermove` or `rAF`; tab geometry is cached on mount, resize,
 * orientation changes, dock expansion, variant switches, and `pointerdown`.
 */
export function useLiquidDroplet(options: {
  navRef: Ref<HTMLElement | undefined>
  dropletRef: Ref<HTMLElement | undefined>
  items: Readonly<Ref<DropletTabItem[]>>
  activeIndex: Readonly<Ref<number>>
  enabled: Readonly<Ref<boolean>>
  compact: Readonly<Ref<boolean>>
  variant?: Readonly<Ref<DropletVariant | null>>
  onNavigate: (to: string) => void
}) {
  const variant = options.variant ?? computed<DropletVariant | null>(() => (options.enabled.value ? 'liquid' : null))
  const isDragging = ref(false)
  const hoveredIndex = ref<number | null>(null)
  const ready = ref(false)

  let navLeft = 0
  let tabBoxes: TabBox[] = []
  let phase: 'idle' | 'pending' | 'dragging' = 'idle'
  let pointerId: number | null = null
  let startX = 0
  let startY = 0
  let lastMoveX = 0
  let lastMoveTime = 0
  let suppressClick = false
  let suppressTimer: ReturnType<typeof setTimeout> | undefined
  let resizeObserver: ResizeObserver | undefined
  const pointerSamples: Array<{ x: number; t: number }> = []

  // Spring state (units: px and px/s)
  let x = 0
  let vx = 0
  let w = 0
  let vw = 0
  let targetX = 0
  let targetW = 0
  let specX = 50
  let rafId: number | null = null
  let lastFrameTime = 0

  function clamp(value: number, min: number, max: number) {
    return Math.min(max, Math.max(min, value))
  }

  function rubberBand(value: number, min: number, max: number, limit = 14) {
    if (value < min) {
      const over = min - value
      return min - limit * (1 - Math.exp(-over / 56))
    }
    if (value > max) {
      const over = value - max
      return max + limit * (1 - Math.exp(-over / 56))
    }
    return value
  }

  function measureTabs() {
    const nav = options.navRef.value
    if (!nav) return false
    const links = Array.from(nav.querySelectorAll<HTMLElement>('a'))
    if (!links.length) return false
    navLeft = nav.getBoundingClientRect().left
    tabBoxes = links.map(link => ({
      left: link.offsetLeft,
      width: link.offsetWidth,
      center: link.offsetLeft + link.offsetWidth / 2,
    }))
    return tabBoxes.some(box => box.width > 0)
  }

  function applyTransform(curX: number, curW: number, scaleX: number, scaleY: number) {
    const el = options.dropletRef.value
    if (!el || curW <= 0) return
    el.style.width = `${curW.toFixed(2)}px`
    el.style.transform = `translate3d(${curX.toFixed(2)}px, 0, 0) scale(${scaleX.toFixed(4)}, ${scaleY.toFixed(4)})`
    if (variant.value === 'liquid') {
      el.style.setProperty('--spec-x', `${specX.toFixed(1)}%`)
    } else {
      el.style.removeProperty('--spec-x')
    }
  }

  function snapToIndex(index: number) {
    if (!measureTabs()) return
    const box = tabBoxes[clamp(index, 0, tabBoxes.length - 1)]
    if (!box) return
    x = box.left
    targetX = box.left
    vx = 0
    w = box.width
    targetW = box.width
    vw = 0
    specX = 50
    ready.value = true
    applyTransform(x, w, 1, 1)
  }

  function stopLoop() {
    if (rafId !== null) {
      cancelAnimationFrame(rafId)
      rafId = null
    }
    lastFrameTime = 0
  }

  function step(now: number) {
    if (!options.enabled.value || options.compact.value) {
      stopLoop()
      return
    }
    const dt = lastFrameTime ? Math.min(0.032, Math.max(0.001, (now - lastFrameTime) / 1000)) : 1 / 60
    lastFrameTime = now

    const dragging = phase === 'dragging'
    const stiffness = dragging ? 620 : 380
    const damping = dragging ? 36 : 27
    const mass = dragging ? 1 : 0.9

    const ax = (stiffness * (targetX - x) - damping * vx) / mass
    vx += ax * dt
    x += vx * dt

    const aw = (stiffness * (targetW - w) - damping * vw) / mass
    vw += aw * dt
    w += vw * dt

    const baseScaleX = dragging ? 1.06 : 1
    const baseScaleY = dragging ? 1.14 : 1
    const stretch = Math.min(0.18, Math.abs(vx) * 0.00018)
    const scaleX = baseScaleX + stretch
    const scaleY = Math.max(0.76, baseScaleY - stretch * 0.45)

    applyTransform(x, w, scaleX, scaleY)

    const settled = !dragging
      && Math.abs(targetX - x) < 0.25
      && Math.abs(vx) < 2
      && Math.abs(targetW - w) < 0.25
      && Math.abs(vw) < 2

    if (settled) {
      x = targetX
      w = targetW
      vx = 0
      vw = 0
      applyTransform(x, w, 1, 1)
      stopLoop()
      return
    }

    rafId = requestAnimationFrame(step)
  }

  function startLoop() {
    if (rafId !== null) return
    lastFrameTime = performance.now()
    rafId = requestAnimationFrame(step)
  }

  function nearestTabIndex(centerX: number): number {
    let bestIndex = 0
    let bestDist = Infinity
    for (let i = 0; i < tabBoxes.length; i++) {
      const dist = Math.abs(tabBoxes[i]!.center - centerX)
      if (dist < bestDist) {
        bestDist = dist
        bestIndex = i
      }
    }
    return bestIndex
  }

  function updateHovered(idx: number | null) {
    if (hoveredIndex.value === idx) return
    hoveredIndex.value = idx
    if (idx !== null && phase === 'dragging') {
      try { navigator.vibrate?.(5) } catch {}
    }
  }

  function clearSuppressTimer() {
    if (suppressTimer !== undefined) {
      clearTimeout(suppressTimer)
      suppressTimer = undefined
    }
  }

  function releaseToIndex(index: number) {
    phase = 'idle'
    pointerId = null
    isDragging.value = false
    updateHovered(null)
    const box = tabBoxes[clamp(index, 0, Math.max(0, tabBoxes.length - 1))]
    if (box) {
      targetX = box.left
      targetW = box.width
      specX = 50
      startLoop()
    }
  }

  function onPointerdown(event: PointerEvent) {
    if (!options.enabled.value || options.compact.value) return
    if (pointerId !== null || !event.isPrimary || event.button !== 0) return
    if (!measureTabs()) return

    if (!ready.value) snapToIndex(options.activeIndex.value)
    pointerId = event.pointerId
    startX = event.clientX
    startY = event.clientY
    lastMoveX = event.clientX
    lastMoveTime = performance.now()
    pointerSamples.length = 0
    pointerSamples.push({ x: event.clientX, t: lastMoveTime })
    phase = 'pending'
  }

  function onPointermove(event: PointerEvent) {
    if (pointerId !== event.pointerId || phase === 'idle') return
    const dx = event.clientX - startX
    const dy = event.clientY - startY

    if (phase === 'pending') {
      if (Math.abs(dy) > 16 && Math.abs(dy) > Math.abs(dx) * 1.4) {
        phase = 'idle'
        pointerId = null
        pointerSamples.length = 0
        return
      }
      if (Math.abs(dx) > 6 && Math.abs(dx) >= Math.abs(dy)) {
        phase = 'dragging'
        isDragging.value = true
        try { options.navRef.value?.setPointerCapture(event.pointerId) } catch {}
      } else {
        return
      }
    }

    if (!tabBoxes.length) return
    const now = performance.now()
    lastMoveX = event.clientX
    lastMoveTime = now
    pointerSamples.push({ x: event.clientX, t: now })
    while (pointerSamples.length > 2 && now - pointerSamples[0]!.t > 80) pointerSamples.shift()

    const localX = event.clientX - navLeft
    const hovered = nearestTabIndex(localX)
    updateHovered(hovered)

    const hoveredBox = tabBoxes[hovered]
    const desiredW = hoveredBox?.width || w || 72
    const first = tabBoxes[0]!
    const last = tabBoxes[tabBoxes.length - 1]!
    const minLeft = first.left
    const maxLeft = Math.max(minLeft, last.left + last.width - desiredW)
    const rawLeft = localX - desiredW / 2

    targetW = desiredW
    targetX = rubberBand(rawLeft, minLeft, maxLeft)
    if (variant.value === 'liquid') {
      specX = clamp(((localX - x) / Math.max(1, w)) * 100, 8, 92)
    }
    startLoop()
  }

  function finishPointer(event: PointerEvent, commit: boolean) {
    if (pointerId !== event.pointerId) return
    const wasDragging = phase === 'dragging'
    try {
      if (wasDragging && options.navRef.value?.hasPointerCapture(event.pointerId)) {
        options.navRef.value.releasePointerCapture(event.pointerId)
      }
    } catch {}

    if (!wasDragging) {
      phase = 'idle'
      pointerId = null
      return
    }

    suppressClick = true
    clearSuppressTimer()
    suppressTimer = setTimeout(() => {
      suppressClick = false
      suppressTimer = undefined
    }, 120)

    if (commit && tabBoxes.length) {
      const now = performance.now()
      while (pointerSamples.length > 1 && now - pointerSamples[0]!.t > 80) pointerSamples.shift()
      const oldest = pointerSamples[0] ?? { x: event.clientX, t: now }
      const dt = Math.max(16, now - oldest.t)
      const stoppedBeforeRelease = now - lastMoveTime > 20 && Math.abs(event.clientX - lastMoveX) <= 1
      const fingerVx = stoppedBeforeRelease ? 0 : ((event.clientX - oldest.x) / dt) * 1000
      const flickOffset = Math.abs(fingerVx) > 380 ? clamp(fingerVx, -420, 420) * 0.065 : 0
      const localX = event.clientX - navLeft
      const projectedCenter = localX + flickOffset
      const chosen = nearestTabIndex(projectedCenter)
      pointerSamples.length = 0
      releaseToIndex(chosen)
      const targetItem = options.items.value[chosen]
      if (targetItem && chosen !== options.activeIndex.value) {
        markTabDragNavigation()
        options.onNavigate(targetItem.to)
      }
      return
    }

    pointerSamples.length = 0
    releaseToIndex(options.activeIndex.value)
  }

  function onPointerup(event: PointerEvent) {
    finishPointer(event, true)
  }

  function onPointercancel(event: PointerEvent) {
    finishPointer(event, false)
  }

  function onLostpointercapture(event: PointerEvent) {
    if (pointerId !== event.pointerId) return
    finishPointer(event, false)
  }

  function onClickCapture(event: MouseEvent) {
    if (!suppressClick) return
    event.preventDefault()
    event.stopPropagation()
    suppressClick = false
    clearSuppressTimer()
  }

  function onOrientationOrResize() {
    if (!options.enabled.value || options.compact.value || phase === 'dragging') return
    snapToIndex(options.activeIndex.value)
  }

  function onNavTransitionEnd(event: TransitionEvent) {
    if (event.target !== options.navRef.value) return
    if (event.propertyName === 'right' || event.propertyName === 'left') {
      onOrientationOrResize()
    }
  }

  watch(() => options.activeIndex.value, (nextIndex) => {
    if (!options.enabled.value || options.compact.value || phase === 'dragging') return
    if (!measureTabs()) return
    const box = tabBoxes[clamp(nextIndex, 0, Math.max(0, tabBoxes.length - 1))]
    if (!box) return
    if (!ready.value) {
      snapToIndex(nextIndex)
      return
    }
    targetX = box.left
    targetW = box.width
    specX = 50
    startLoop()
  }, { flush: 'post' })

  watch([() => options.enabled.value, () => options.compact.value, variant], ([isEnabled, isCompact, nextVariant]) => {
    if (!isEnabled || isCompact || !nextVariant) {
      phase = 'idle'
      pointerId = null
      isDragging.value = false
      ready.value = false
      updateHovered(null)
      stopLoop()
      return
    }
    void nextTick(() => snapToIndex(options.activeIndex.value))
  }, { flush: 'post' })

  onMounted(() => {
    if (typeof ResizeObserver !== 'undefined' && options.navRef.value) {
      resizeObserver = new ResizeObserver(onOrientationOrResize)
      resizeObserver.observe(options.navRef.value)
    }
    window.addEventListener('orientationchange', onOrientationOrResize, { passive: true })
    if (options.enabled.value && !options.compact.value) {
      void nextTick(() => snapToIndex(options.activeIndex.value))
    }
  })

  onBeforeUnmount(() => {
    stopLoop()
    clearSuppressTimer()
    resizeObserver?.disconnect()
    window.removeEventListener('orientationchange', onOrientationOrResize)
  })

  return {
    isDragging,
    hoveredIndex,
    ready,
    handlers: {
      onPointerdown,
      onPointermove,
      onPointerup,
      onPointercancel,
      onLostpointercapture,
      onTransitionend: onNavTransitionEnd,
    },
    onClickCapture,
  }
}
