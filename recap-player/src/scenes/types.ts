import gsap from 'gsap'
import type { RecapSummary } from '../../../shared/types/recap'
import { createArtworkElement } from '../core/artwork'
import type { RecapSlideSpec } from '../core/format'

export interface SceneI18n {
  t: (k: string, p?: Record<string, string | number>) => string
  tp: (k: string, c: number, p?: Record<string, string | number>) => string
}

export interface SceneContext {
  summary: RecapSummary
  slide: RecapSlideSpec
  index: number
  total: number
  locale: 'es-MX' | 'en-US'
  i18n: SceneI18n
  resolveArtwork: (raw: string | null | undefined, size: 128 | 512 | 1024) => string | undefined
  reduced: boolean
  capabilities: { share: boolean; motionArt: boolean }
  onAction: (
    action: 'share' | 'done' | 'settled' | 'requestMotionArt',
    payload?: { slideId?: 'topTrack' | 'topAlbum'; trackKey?: string },
  ) => void
}

export interface SceneHandle {
  root: HTMLElement
  /** Builds enter choreography onto `tl` starting at `0`. Must be safe to seek via `tl.progress(1)`. */
  buildEnter: (tl: gsap.core.Timeline) => void
  /** Optional continuous subtle motion while active (returns a looping/ambient timeline or tween to pause/kill). */
  buildAmbient?: () => gsap.core.Animation | null
  /** Optional exit transition choreography onto `tl`. */
  buildExit?: (tl: gsap.core.Timeline) => void
  /** Applies final settled state immediately (used by reduced motion & checkMode settled). */
  applySettled: () => void
  /** Attaches/updates muted looping motion art video once resolved by host. */
  setMotionArt?: (url: string | null) => void
  /** Updates ambient playing state (for motion art `<video>`). */
  setPlaying?: (playing: boolean) => void
  /** Applies dynamic cover-derived gradient colors (used by `topTracks`). */
  setTrackGradient?: (cssGradient: string) => void
  dispose?: () => void
}

export type SceneFactory = (ctx: SceneContext) => SceneHandle

export const SVG_NS = 'http://www.w3.org/2000/svg'

/** Creates a typed DOM element with optional class name and text content. */
export function el<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className?: string,
  text?: string,
): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag)
  if (className) node.className = className
  if (text !== undefined) node.textContent = text
  return node
}

/** Creates an SVG element with attributes. */
export function svgEl<K extends keyof SVGElementTagNameMap>(
  tag: K,
  attrs?: Record<string, string | number>,
): SVGElementTagNameMap[K] {
  const node = document.createElementNS(SVG_NS, tag)
  if (attrs) {
    for (const [k, v] of Object.entries(attrs)) {
      node.setAttribute(k, String(v))
    }
  }
  return node
}

/** Appends a resilient artwork container using `createArtworkElement` from core. */
export function appendArtwork(
  parent: HTMLElement,
  ctx: SceneContext,
  raw: string | null | undefined,
  alt: string,
  size: 128 | 512 | 1024,
  options: { circle?: boolean; fallbackInitial?: string } = {},
): HTMLElement {
  const url = ctx.resolveArtwork(raw, size)
  const artNode = createArtworkElement(url ?? null, alt, size, {
    circle: options.circle,
    fallbackInitial: options.fallbackInitial,
  })
  parent.appendChild(artNode)
  return artNode
}

/** Collects unique raw artwork strings from the summary up to `max` items. */
export function collectRawCovers(
  summary: RecapSummary,
  max: number,
): string[] {
  const seen = new Set<string>()
  const result: string[] = []
  const candidates: Array<string | null | undefined> = [
    ...summary.top.tracks.map(t => t.artwork),
    ...summary.top.albums.map(a => a.artwork),
    ...summary.top.artists.map(a => a.artwork),
    ...summary.discoveries.topNew.map(t => t.artwork),
  ]
  for (const raw of candidates) {
    if (!raw || seen.has(raw)) continue
    seen.add(raw)
    result.push(raw)
    if (result.length >= max) break
  }
  return result
}

/** Builds the shared `.story-head` block with `<h1>` title and optional subtitle. */
export function buildHead(
  titleText: string,
  subtitleText?: string,
  options: { titleClass?: string; headClass?: string } = {},
): { head: HTMLElement; title: HTMLHeadingElement; sub: HTMLParagraphElement | null } {
  const head = el('div', options.headClass ? `story-head ${options.headClass}` : 'story-head')
  const title = el('h1', options.titleClass ? `story-title ${options.titleClass}` : 'story-title', titleText)
  head.appendChild(title)
  let sub: HTMLParagraphElement | null = null
  if (subtitleText) {
    sub = el('p', 'rc-story-sub', subtitleText)
    head.appendChild(sub)
  }
  return { head, title, sub }
}

/** Builds a kinetic counter wrapped with `aria-hidden` + an `sr-only` final value span. */
export function buildCounterText(
  finalText: string,
  initialText: string,
  className?: string,
): { wrapper: HTMLSpanElement; anim: HTMLSpanElement; sr: HTMLSpanElement } {
  const wrapper = el('span', className)
  const anim = el('span', 'rc-counter-value', initialText)
  anim.setAttribute('aria-hidden', 'true')
  const sr = el('span', 'sr-only', finalText)
  wrapper.append(anim, sr)
  return { wrapper, anim, sr }
}

/**
 * Adds a deterministic numeric count-up tween to `tl`.
 * Safe for `tl.progress(1)` seeks: always lands on `finalValue`.
 */
export function addCounterTween(
  tl: gsap.core.Timeline,
  node: HTMLElement,
  finalValue: number,
  format: (value: number) => string,
  durationSec: number,
  atSec: number,
  options: { fromZero?: boolean; fromOne?: boolean; ease?: string } = {},
): void {
  if (finalValue <= 0) {
    node.textContent = format(0)
    return
  }
  const startValue = options.fromZero
    ? 0
    : options.fromOne || finalValue <= 30
      ? 1
      : Math.round(finalValue * 0.58)
  const proxy = { val: startValue }
  tl.fromTo(
    proxy,
    { val: startValue },
    {
      val: finalValue,
      duration: durationSec,
      ease: options.ease ?? 'power4.out',
      onUpdate: () => {
        node.textContent = format(Math.round(proxy.val))
      },
      onComplete: () => {
        node.textContent = format(finalValue)
      },
    },
    atSec,
  )
}

/** Manages a muted looping motion-art `<video>` layer inside an artwork frame. */
export interface MotionVideoSlot {
  setUrl: (url: string | null) => void
  setPlaying: (playing: boolean) => void
  reveal: (animated: boolean) => void
  dispose: () => void
}

export function createMotionVideoSlot(hostFrame: HTMLElement, reduced: boolean): MotionVideoSlot {
  let videoEl: HTMLVideoElement | null = null
  let currentUrl: string | null = null
  let isPlaying = true
  let isRevealed = false

  function syncPlayback(): void {
    if (!videoEl) return
    if (reduced || !isPlaying || !isRevealed) {
      videoEl.pause()
      return
    }
    const playPromise = videoEl.play()
    if (playPromise && typeof playPromise.catch === 'function') {
      playPromise.catch(() => {
        // Autoplay may be rejected by WebView policy; static cover stays crisp underneath.
      })
    }
  }

  function destroyVideo(): void {
    if (!videoEl) return
    videoEl.pause()
    videoEl.removeAttribute('src')
    videoEl.load()
    videoEl.remove()
    videoEl = null
  }

  return {
    setUrl(url: string | null): void {
      if (reduced || !url) {
        currentUrl = null
        destroyVideo()
        return
      }
      if (currentUrl === url && videoEl) {
        syncPlayback()
        return
      }
      destroyVideo()
      currentUrl = url
      const v = document.createElement('video')
      v.className = 'rc-motion-video'
      v.src = url
      v.muted = true
      v.loop = true
      v.playsInline = true
      v.setAttribute('muted', '')
      v.setAttribute('loop', '')
      v.setAttribute('playsinline', '')
      v.setAttribute('aria-hidden', 'true')
      v.preload = 'auto'
      gsap.set(v, { autoAlpha: 0 })
      v.addEventListener('canplay', () => {
        if (videoEl !== v) return
        if (isRevealed) {
          gsap.to(v, { autoAlpha: 1, duration: 0.45, ease: 'power2.out' })
          syncPlayback()
        }
      }, { once: true })
      v.addEventListener('error', () => {
        if (videoEl === v) destroyVideo()
      }, { once: true })
      hostFrame.appendChild(v)
      videoEl = v
      syncPlayback()
    },
    setPlaying(playing: boolean): void {
      isPlaying = playing
      syncPlayback()
    },
    reveal(animated: boolean): void {
      isRevealed = true
      if (!videoEl) return
      if (animated) {
        gsap.to(videoEl, { autoAlpha: 1, duration: 0.45, ease: 'power2.out' })
      } else {
        gsap.set(videoEl, { autoAlpha: 1 })
      }
      syncPlayback()
    },
    dispose(): void {
      currentUrl = null
      destroyVideo()
    },
  }
}

/** Creates a subtle default exit choreography that fades and shifts content gently upward. */
export function buildDefaultExit(root: HTMLElement, tl: gsap.core.Timeline): void {
  tl.to(root, { autoAlpha: 0, y: -14, scale: 0.985, duration: 0.24, ease: 'power2.in' }, 0)
}

/** Builds a ranked list row (`#2..#5` or `#1..#3`) with optional proportional bar. */
export function buildRankRow(
  ctx: SceneContext,
  options: {
    rank: number
    artwork: string | null
    title: string
    subtitle: string
    valueTop: string
    valueSub?: string
    ratio?: number
    circle?: boolean
    isFirst?: boolean
    fallbackInitial?: string
  },
): { item: HTMLLIElement; barFill: HTMLElement | null } {
  const item = el('li', options.isFirst ? 'rc-rank-item is-first' : 'rc-rank-item')
  const num = el('span', 'rc-rank-num', String(options.rank))
  const artWrap = el('div', options.circle ? 'rc-rank-art is-circle' : 'rc-rank-art')
  appendArtwork(artWrap, ctx, options.artwork, options.title, 128, {
    circle: options.circle,
    fallbackInitial: options.fallbackInitial,
  })

  const copy = el('div', 'rc-rank-copy')
  copy.appendChild(el('strong', undefined, options.title))
  if (options.subtitle) {
    copy.appendChild(el('span', undefined, options.subtitle))
  }

  let barFill: HTMLElement | null = null
  if (options.ratio !== undefined) {
    const clamped = Math.max(0.06, Math.min(1, options.ratio))
    const track = el('div', 'rc-rank-bar-track')
    track.setAttribute('aria-hidden', 'true')
    barFill = el('div', 'rc-rank-bar-fill')
    barFill.style.transform = `scaleX(${clamped.toFixed(4)})`
    barFill.dataset.targetScale = clamped.toFixed(4)
    track.appendChild(barFill)
    copy.appendChild(track)
  }

  const val = el('div', 'rc-rank-val')
  val.appendChild(document.createTextNode(options.valueTop))
  if (options.valueSub) {
    val.appendChild(el('small', undefined, options.valueSub))
  }

  item.append(num, artWrap, copy, val)
  return { item, barFill }
}
