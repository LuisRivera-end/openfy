/**
 * Native Web Animation API (WAAPI) & FLIP helpers for Openfy's Motion UI engine.
 * Zero third-party animation dependencies; respects `data-motion-ui` and reduced motion.
 */

export const MOTION_EASE_SPRING = 'cubic-bezier(0.22, 1, 0.36, 1)'
export const MOTION_EASE_BOUNCY = 'cubic-bezier(0.34, 1.45, 0.64, 1)'

export interface RectBox {
  left: number
  top: number
  width: number
  height: number
}

/** True when Motion UI is active on the root element and OS reduced motion is off. */
export function isMotionUiActive(): boolean {
  if (!import.meta.client) return false
  return (
    document.documentElement.dataset.motionUi === 'on'
    && !matchMedia('(prefers-reduced-motion: reduce)').matches
  )
}

/** Measure an element's layout box relative to its offsetParent container. */
export function measureOffsetBox(el: HTMLElement): RectBox {
  return {
    left: el.offsetLeft,
    top: el.offsetTop,
    width: el.offsetWidth,
    height: el.offsetHeight,
  }
}

/**
 * Position a `.motion-pill` element over `next` and WAAPI-FLIP it from `prev` using GPU transforms.
 * Returns the active WAAPI Animation if animated.
 */
export function flipIndicatorPill(
  pill: HTMLElement,
  prev: RectBox | null,
  next: RectBox,
  animate: boolean,
): Animation | undefined {
  pill.style.width = `${next.width}px`
  pill.style.height = `${next.height}px`
  pill.style.transformOrigin = '0 0'
  pill.style.transform = `translate3d(${next.left}px, ${next.top}px, 0)`
  pill.style.opacity = next.width > 0 && next.height > 0 ? '1' : '0'

  if (!animate || !prev || prev.width <= 0 || prev.height <= 0 || next.width <= 0 || next.height <= 0) {
    return undefined
  }
  if (prev.left === next.left && prev.top === next.top && prev.width === next.width && prev.height === next.height) {
    return undefined
  }
  if (typeof pill.animate !== 'function') return undefined

  const sx = prev.width / next.width
  const sy = prev.height / next.height
  return pill.animate(
    [
      { transform: `translate3d(${prev.left}px, ${prev.top}px, 0) scale(${sx}, ${sy})` },
      { transform: `translate3d(${next.left}px, ${next.top}px, 0) scale(1, 1)` },
    ],
    { duration: 240, easing: MOTION_EASE_SPRING },
  )
}

/**
 * Shared-element WAAPI cover morph from `fromRect` (e.g. PlayerBar cover) to `toEl` (ImmersivePlayer cover).
 * Animates a detached clone on `document.body` so `<dialog class="immersive">` and `toEl` stay untransformed.
 */
export function morphCoverClone(
  fromRect: DOMRect,
  toEl: HTMLElement,
  src?: string | null,
  palette?: string[],
): () => void {
  if (!isMotionUiActive() || fromRect.width <= 0 || typeof document === 'undefined') return () => {}
  const toRect = toEl.getBoundingClientRect()
  if (toRect.width <= 0 || toRect.height <= 0) return () => {}

  const clone = document.createElement('div')
  clone.className = 'motion-cover-morph'
  clone.setAttribute('aria-hidden', 'true')
  clone.style.top = '0'
  clone.style.left = '0'
  clone.style.transformOrigin = 'top left'
  clone.style.width = `${toRect.width}px`
  clone.style.height = `${toRect.height}px`
  clone.style.background = `linear-gradient(145deg, ${palette?.[0] || '#28483e'}, #151b23)`

  if (src) {
    const img = document.createElement('img')
    img.src = src
    img.alt = ''
    clone.appendChild(img)
  }

  const host = toEl.closest('dialog') || document.body
  host.appendChild(clone)
  const prevOpacity = toEl.style.opacity
  toEl.style.opacity = '0'

  const sx = fromRect.width / Math.max(1, toRect.width)
  const sy = fromRect.height / Math.max(1, toRect.height)
  const anim = typeof clone.animate === 'function'
    ? clone.animate(
        [
          { transform: `translate3d(${fromRect.left}px, ${fromRect.top}px, 0) scale(${sx}, ${sy})`, borderRadius: '8px' },
          { transform: `translate3d(${toRect.left}px, ${toRect.top}px, 0) scale(1, 1)`, borderRadius: '12px' },
        ],
        { duration: 260, easing: MOTION_EASE_SPRING },
      )
    : undefined

  let cleaned = false
  const cleanup = () => {
    if (cleaned) return
    cleaned = true
    anim?.cancel()
    toEl.style.opacity = prevOpacity
    clone.remove()
  }

  if (anim) {
    anim.onfinish = cleanup
    anim.oncancel = cleanup
  } else {
    cleanup()
  }
  return cleanup
}
