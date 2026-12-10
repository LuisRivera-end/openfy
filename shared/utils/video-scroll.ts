/**
 * Shared continuous video-scroll rules (YouTube-style fullscreen scroll).
 * Mirrored in Openfy.Core/VideoScroll.cs and Android playback/VideoScroll.kt,
 * pinned by tests/fixtures/video-scroll-contract.json.
 */
export const VIDEO_SCROLL = {
  revealThresholdRatio: 0.08,
  revealMinPx: 24,
  revealTargetRatio: 0.62,
  twoColumnMinWidth: 520,
  threeColumnMinWidth: 900,
} as const

/** Normalized scroll progress through the fullscreen hero viewport [0, 1]. */
export function videoScrollProgress(scrollOffset: number, viewportHeight: number): number {
  if (!Number.isFinite(scrollOffset) || !Number.isFinite(viewportHeight) || viewportHeight <= 0 || scrollOffset <= 0) {
    return 0
  }
  const ratio = scrollOffset / viewportHeight
  return ratio >= 1 ? 1 : ratio
}

/** Minimum scroll offset before the queue section is considered revealed. */
export function videoQueueRevealThreshold(viewportHeight: number): number {
  if (!Number.isFinite(viewportHeight) || viewportHeight <= 0) {
    return VIDEO_SCROLL.revealMinPx
  }
  return Math.max(VIDEO_SCROLL.revealMinPx, Math.round(viewportHeight * VIDEO_SCROLL.revealThresholdRatio))
}

/** True once the user has scrolled far enough down to reveal the video queue below the hero. */
export function isVideoQueueRevealed(scrollOffset: number, viewportHeight: number): boolean {
  if (!Number.isFinite(scrollOffset) || scrollOffset <= 0) return false
  return scrollOffset >= videoQueueRevealThreshold(viewportHeight)
}

/** Target scroll offset when clicking the chevron or queue button from fullscreen video. */
export function videoQueueRevealOffset(viewportHeight: number): number {
  if (!Number.isFinite(viewportHeight) || viewportHeight <= 0) return 0
  return Math.round(viewportHeight * VIDEO_SCROLL.revealTargetRatio)
}

/** Target scroll offset when toggling the queue button or chevron: reveals queue or returns to top. */
export function videoQueueToggleTarget(scrollOffset: number, viewportHeight: number): number {
  return isVideoQueueRevealed(scrollOffset, viewportHeight) ? 0 : videoQueueRevealOffset(viewportHeight)
}

/** Responsive 16:9 video queue grid column count for a given container width (px or dp). */
export function videoGridColumns(containerWidth: number): 1 | 2 | 3 {
  if (!Number.isFinite(containerWidth) || containerWidth < VIDEO_SCROLL.twoColumnMinWidth) return 1
  if (containerWidth < VIDEO_SCROLL.threeColumnMinWidth) return 2
  return 3
}
