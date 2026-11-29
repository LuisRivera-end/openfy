import type { Directive } from 'vue'
import { flipIndicatorPill, measureOffsetBox, type RectBox } from '../lib/motion'
import type { DropletVariant } from '../stores/appearance'

/** Resolves the active mobile bottom-nav droplet variant (`'liquid' | 'clay' | 'minimal' | null`). */
export function useDropletVariant() {
  const appearance = useAppearanceStore()
  return computed<DropletVariant | null>(() => appearance.dropletVariant)
}

/**
 * WAAPI FLIP sliding pill indicator for nav rails, segmented controls, and filter chip bars.
 * Zero idle listeners; disables itself cleanly when `appearance.effectiveMotionUi` is false.
 */
export function useSlidingIndicator(
  containerRef: Ref<HTMLElement | undefined>,
  activeSelector: string,
  deps?: () => unknown,
  options?: { desktopOnly?: boolean },
) {
  const appearance = useAppearanceStore()
  const phone = usePhone()
  let pill: HTMLSpanElement | null = null
  let prevBox: RectBox | null = null
  let activeAnim: Animation | undefined
  let observer: ResizeObserver | undefined

  const enabled = computed(() => appearance.effectiveMotionUi && (!options?.desktopOnly || !phone.value))

  function removePill() {
    activeAnim?.cancel()
    activeAnim = undefined
    pill?.remove()
    pill = null
    prevBox = null
  }

  function sync(animate = true) {
    const container = containerRef.value
    if (!container || !enabled.value) {
      removePill()
      return
    }
    const active = container.querySelector<HTMLElement>(activeSelector)
    if (!active) {
      if (pill) pill.style.opacity = '0'
      prevBox = null
      return
    }
    if (!pill || pill.parentElement !== container) {
      pill?.remove()
      pill = document.createElement('span')
      pill.className = 'motion-pill'
      pill.setAttribute('aria-hidden', 'true')
      container.prepend(pill)
      prevBox = null
    }
    const nextBox = measureOffsetBox(active)
    if (nextBox.width <= 0 || nextBox.height <= 0) return
    activeAnim?.cancel()
    activeAnim = flipIndicatorPill(pill, prevBox, nextBox, animate && !!prevBox)
    prevBox = nextBox
  }

  function attachObserver() {
    observer?.disconnect()
    observer = undefined
    const container = containerRef.value
    if (!container || !enabled.value || typeof ResizeObserver === 'undefined') return
    observer = new ResizeObserver(() => sync(false))
    observer.observe(container)
  }

  onMounted(() => {
    void nextTick(() => {
      sync(false)
      attachObserver()
    })
  })

  watch(enabled, (isOn) => {
    if (!isOn) {
      observer?.disconnect()
      observer = undefined
      removePill()
    } else {
      void nextTick(() => {
        sync(false)
        attachObserver()
      })
    }
  })

  watch(containerRef, () => {
    void nextTick(() => {
      sync(false)
      attachObserver()
    })
  })

  if (deps) {
    watch(deps, () => {
      void nextTick(() => sync(true))
    }, { flush: 'post' })
  }

  onBeforeUnmount(() => {
    observer?.disconnect()
    removePill()
  })

  return { sync }
}

/**
 * Syncs a sliding `.motion-pill` inside any dynamic `.filter-chips` container without requiring
 * page-level setup. Triggered on route changes and chip clicks only when Motion UI is active on Desktop.
 */
export function syncElementIndicator(container: HTMLElement, activeSelector: string, animate = true) {
  const active = container.querySelector<HTMLElement>(activeSelector)
  let pill = container.querySelector<HTMLSpanElement>(':scope > .motion-pill')
  if (!active) {
    if (pill) pill.style.opacity = '0'
    return
  }
  let prevBox: RectBox | null = null
  if (pill) {
    const x = Number.parseFloat(pill.dataset.pillX || '')
    const y = Number.parseFloat(pill.dataset.pillY || '')
    const w = Number.parseFloat(pill.dataset.pillW || '')
    const h = Number.parseFloat(pill.dataset.pillH || '')
    if (Number.isFinite(x) && Number.isFinite(y) && Number.isFinite(w) && Number.isFinite(h)) {
      prevBox = { left: x, top: y, width: w, height: h }
    }
  } else {
    pill = document.createElement('span')
    pill.className = 'motion-pill'
    pill.setAttribute('aria-hidden', 'true')
    container.prepend(pill)
  }
  const nextBox = measureOffsetBox(active)
  if (nextBox.width <= 0 || nextBox.height <= 0) return
  flipIndicatorPill(pill, prevBox, nextBox, animate && !!prevBox)
  pill.dataset.pillX = String(nextBox.left)
  pill.dataset.pillY = String(nextBox.top)
  pill.dataset.pillW = String(nextBox.width)
  pill.dataset.pillH = String(nextBox.height)
}

interface SpecularState {
  raf: number
  lastEvent: PointerEvent | null
  move: (event: PointerEvent) => void
  leave: () => void
}

const specularStates = new WeakMap<HTMLElement, SpecularState>()

/**
 * `v-specular` directive: tracks cursor position (--px, --py) throttled to 1 rAF per element,
 * active only on fine hover pointers when `appearance.effectiveMotionUi && appearance.isLiquid`.
 */
export const vSpecular: Directive<HTMLElement> = {
  mounted(el) {
    if (!import.meta.client) return
    if (!matchMedia('(hover: hover) and (pointer: fine)').matches) return
    const appearance = useAppearanceStore()

    const state: SpecularState = {
      raf: 0,
      lastEvent: null,
      move(event: PointerEvent) {
        if (!appearance.effectiveMotionUi || !appearance.isLiquid) {
          if (el.dataset.specular) state.leave()
          return
        }
        state.lastEvent = event
        if (state.raf) return
        state.raf = requestAnimationFrame(() => {
          state.raf = 0
          const ev = state.lastEvent
          if (!ev || !appearance.effectiveMotionUi || !appearance.isLiquid) return
          const rect = el.getBoundingClientRect()
          if (rect.width <= 0 || rect.height <= 0) return
          const px = Math.max(0, Math.min(100, ((ev.clientX - rect.left) / rect.width) * 100))
          const py = Math.max(0, Math.min(100, ((ev.clientY - rect.top) / rect.height) * 100))
          el.style.setProperty('--px', `${px.toFixed(1)}%`)
          el.style.setProperty('--py', `${py.toFixed(1)}%`)
          el.dataset.specular = 'active'
        })
      },
      leave() {
        cancelAnimationFrame(state.raf)
        state.raf = 0
        state.lastEvent = null
        delete el.dataset.specular
        el.style.removeProperty('--px')
        el.style.removeProperty('--py')
      },
    }

    specularStates.set(el, state)
    el.addEventListener('pointermove', state.move, { passive: true })
    el.addEventListener('pointerleave', state.leave)
  },
  unmounted(el) {
    const state = specularStates.get(el)
    if (!state) return
    cancelAnimationFrame(state.raf)
    el.removeEventListener('pointermove', state.move)
    el.removeEventListener('pointerleave', state.leave)
    delete el.dataset.specular
    specularStates.delete(el)
  },
}

interface MotionToastItem {
  id: number
  message: string
  icon?: string
}

const activeToast = ref<MotionToastItem | null>(null)
let toastCounter = 0
let toastTimer: ReturnType<typeof setTimeout> | undefined

/** Transient Desktop HUD toast for keyboard shortcuts & micro-actions (suppressed when Motion UI is off). */
export function useMotionToast() {
  const appearance = useAppearanceStore()

  function showToast(message: string, icon?: string, durationMs = 1800) {
    if (!import.meta.client || !message) return
    if (!appearance.effectiveMotionUi) return
    clearTimeout(toastTimer)
    activeToast.value = { id: ++toastCounter, message, icon }
    toastTimer = setTimeout(() => {
      activeToast.value = null
      toastTimer = undefined
    }, durationMs)
  }

  function clearToast() {
    clearTimeout(toastTimer)
    toastTimer = undefined
    activeToast.value = null
  }

  return { toast: readonly(activeToast), showToast, clearToast }
}

interface CoverOrigin {
  rect: DOMRect
  src?: string | null
  palette?: string[]
  capturedAt: number
}

let pendingCoverOrigin: CoverOrigin | null = null

/** Captures the PlayerBar artwork rect before ImmersivePlayer opens so it can morph across shells. */
export function captureCoverOrigin(el: HTMLElement | null | undefined, src?: string | null, palette?: string[]) {
  if (!import.meta.client || !el) return
  const rect = el.getBoundingClientRect()
  if (rect.width <= 0 || rect.height <= 0) return
  const img = el.querySelector('img')
  const resolvedSrc = img?.currentSrc || img?.getAttribute('src') || src
  pendingCoverOrigin = { rect, src: resolvedSrc, palette, capturedAt: performance.now() }
}

/** Consumes the captured cover origin if fresh (< 400ms). */
export function consumeCoverOrigin(): CoverOrigin | null {
  const origin = pendingCoverOrigin
  pendingCoverOrigin = null
  if (!origin || performance.now() - origin.capturedAt > 400) return null
  return origin
}
