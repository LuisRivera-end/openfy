import gsap from 'gsap'
import type { RecapSummary } from '../../../shared/types/recap'
import {
  RECAP_BRIDGE_PROTOCOL,
  type RecapArtworkSize,
  type RecapCloseReason,
  type RecapHostAdapter,
  type RecapHostToPlayerMessage,
  type RecapInitPayload,
  type RecapPlatform,
} from '../bridge/protocol'
import { resolveTopTracksGradient } from '../core/artwork'
import {
  buildStorySlides,
  contiguousTrackDwellMs,
  formatPeriodLabel,
  formatPeriodLower,
  type RecapSlideSpec,
} from '../core/format'
import { createRecapI18n, type RecapI18n, type RecapLocale } from '../core/i18n'
import { buildSlideAnnouncement, createScene } from '../scenes'
import type { SceneHandle } from '../scenes/types'
import { blobToBase64, renderStorySlideCardBlob } from '../share/card-renderer'
import { createBackdropController, type BackdropController } from './backdrop'
import { createBrandMarkSvg } from './brand'
import { attachKeyboardShortcuts, attachStageGestures } from './gestures'
import { applyToneVars } from './palettes'

const SVG_NS = 'http://www.w3.org/2000/svg'

export interface RecapPlayerState {
  index: number
  total: number
  slideId: string
  paused: boolean
  muted: boolean
  reduced: boolean
}

export interface RecapPlayerController {
  receive(msg: RecapHostToPlayerMessage): void
  getState(): RecapPlayerState
  dispose(): void
}

function makeSvgIcon(paths: Array<{ tag: 'path' | 'line' | 'polygon' | 'polyline'; attrs: Record<string, string> }>, size = 19): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, 'svg')
  svg.setAttribute('width', String(size))
  svg.setAttribute('height', String(size))
  svg.setAttribute('viewBox', '0 0 24 24')
  svg.setAttribute('fill', 'none')
  svg.setAttribute('stroke', 'currentColor')
  svg.setAttribute('stroke-width', '2')
  svg.setAttribute('stroke-linecap', 'round')
  svg.setAttribute('stroke-linejoin', 'round')
  svg.setAttribute('aria-hidden', 'true')
  for (const spec of paths) {
    const node = document.createElementNS(SVG_NS, spec.tag)
    for (const [k, v] of Object.entries(spec.attrs)) {
      node.setAttribute(k, v)
    }
    svg.appendChild(node)
  }
  return svg
}

function chevronLeftSvg(): SVGSVGElement {
  return makeSvgIcon([{ tag: 'path', attrs: { d: 'm15 18-6-6 6-6' } }], 22)
}

function chevronRightSvg(): SVGSVGElement {
  return makeSvgIcon([{ tag: 'path', attrs: { d: 'm9 18 6-6-6-6' } }], 22)
}

function volumeSvg(muted: boolean): SVGSVGElement {
  if (muted) {
    return makeSvgIcon([
      { tag: 'polygon', attrs: { points: '11 5 6 9 2 9 2 15 6 15 11 19 11 5' } },
      { tag: 'line', attrs: { x1: '22', y1: '9', x2: '16', y2: '15' } },
      { tag: 'line', attrs: { x1: '16', y1: '9', x2: '22', y2: '15' } },
    ], 19)
  }
  return makeSvgIcon([
    { tag: 'polygon', attrs: { points: '11 5 6 9 2 9 2 15 6 15 11 19 11 5' } },
    { tag: 'path', attrs: { d: 'M15.54 8.46a5 5 0 0 1 0 7.07' } },
    { tag: 'path', attrs: { d: 'M19.07 4.93a10 10 0 0 1 0 14.14' } },
  ], 19)
}

function shareSvg(): SVGSVGElement {
  return makeSvgIcon([
    { tag: 'path', attrs: { d: 'M12 3v12' } },
    { tag: 'path', attrs: { d: 'm7 8 5-5 5 5' } },
    { tag: 'path', attrs: { d: 'M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4' } },
  ], 19)
}

function closeSvg(): SVGSVGElement {
  return makeSvgIcon([
    { tag: 'path', attrs: { d: 'M18 6 6 18' } },
    { tag: 'path', attrs: { d: 'm6 6 12 12' } },
  ], 20)
}

function isFocusableVisible(el: HTMLElement, alwaysAllow: HTMLElement | null): boolean {
  if (el === alwaysAllow) return true
  const style = window.getComputedStyle(el)
  return style.display !== 'none' && style.visibility !== 'hidden'
}

function getHeroArtworkRaw(summary: RecapSummary, slide: RecapSlideSpec): string | null {
  switch (slide.id) {
    case 'topTrack':
    case 'topTracks':
      return summary.top.tracks[0]?.artwork ?? null
    case 'topArtist':
    case 'topArtists':
      return summary.top.artists[0]?.artwork ?? null
    case 'topAlbum':
    case 'topAlbums':
      return summary.top.albums[0]?.artwork ?? null
    case 'discoveries':
      return summary.discoveries.topNew[0]?.artwork ?? null
    default:
      return summary.top.tracks[0]?.artwork ?? null
  }
}

function makeRequestId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID()
  }
  return `share-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`
}

/**
 * Mounts the standalone GSAP Recap Cinema 2026 player into `container`.
 * Callers route host messages via `controller.receive(msg)` and clean up via `controller.dispose()`.
 */
export function mountRecapPlayer(
  container: HTMLElement,
  adapter: RecapHostAdapter,
  init?: RecapInitPayload,
): RecapPlayerController {
  let disposed = false
  let initialized = false
  let summary: RecapSummary | null = null
  let slides: RecapSlideSpec[] = []
  let locale: RecapLocale = 'es-MX'
  let i18n: RecapI18n = createRecapI18n(locale)
  let platform: RecapPlatform = 'web'
  let shareCapable = true
  let motionArtCapable = true
  let audioCapable = true
  let keyboardHintsCapable = true
  let explicitReducedMotion: boolean | undefined
  let systemReducedMotion = false

  let currentIndex = 0
  let manualPaused = false
  let holdPaused = false
  let hiddenPaused = typeof document !== 'undefined' ? document.hidden : false
  let hostPaused = false
  let sharePaused = false
  let lastEmittedPaused: boolean | null = null

  let audioStarted = false
  let audioMuted = false

  let sharing = false
  let activeShareRequestId: string | null = null
  let shareStatusText = ''
  let lastSeenPeriodId: string | null = null
  let motionRequestedForMount = false
  let gradientGen = 0
  let sceneMountGen = 0
  let manualSeekLock = false

  // Active animation & timer state
  let activeScene: SceneHandle | null = null
  let activeEnterTl: gsap.core.Timeline | null = null
  let activeAmbientAnim: gsap.core.Animation | null = null
  let outgoingEl: HTMLElement | null = null
  let outgoingExitTl: gsap.core.Timeline | null = null
  let rafId = 0
  let lastTick = 0
  let elapsedMs = 0
  let progressRatio = 0
  let segmentFills: HTMLElement[] = []
  let segmentNodes: HTMLSpanElement[] = []

  // Build persistent multi-layer stage DOM
  const root = document.createElement('div')
  root.className = 'recap-cinema-root'

  // Layer 0: ambient WebGL2 / CSS fallback backdrop
  const backdropEl = document.createElement('div')
  backdropEl.className = 'recap-cinema-backdrop'
  backdropEl.setAttribute('aria-hidden', 'true')
  root.appendChild(backdropEl)
  const backdrop: BackdropController = createBackdropController(backdropEl)

  // Layer 1: desktop corner meta + carousel with flanking nav buttons
  const cornerMeta = document.createElement('div')
  cornerMeta.className = 'rc-corner-meta'
  cornerMeta.setAttribute('aria-hidden', 'true')
  const cornerTitle = document.createElement('strong')
  const cornerPeriod = document.createElement('span')
  const cornerCount = document.createElement('span')
  cornerCount.className = 'rc-tabular'
  cornerMeta.append(cornerTitle, cornerPeriod, cornerCount)
  root.appendChild(cornerMeta)

  const carousel = document.createElement('div')
  carousel.className = 'rc-desktop-carousel'

  const prevNavBtn = document.createElement('button')
  prevNavBtn.type = 'button'
  prevNavBtn.className = 'rc-desktop-nav is-prev'
  prevNavBtn.appendChild(chevronLeftSvg())

  const nextNavBtn = document.createElement('button')
  nextNavBtn.type = 'button'
  nextNavBtn.className = 'rc-desktop-nav is-next'
  nextNavBtn.appendChild(chevronRightSvg())

  // Layer 2: 9:16 cinema frame
  const storyShell = document.createElement('div')
  storyShell.className = 'rc-story-shell'

  const stage = document.createElement('div')
  stage.className = 'rc-story-stage'

  const grainLayer = document.createElement('div')
  grainLayer.className = 'rc-cinema-grain'
  grainLayer.setAttribute('aria-hidden', 'true')

  const vignetteLayer = document.createElement('div')
  vignetteLayer.className = 'rc-cinema-vignette'
  vignetteLayer.setAttribute('aria-hidden', 'true')

  // Layer 3: scenes
  const sceneLayer = document.createElement('div')
  sceneLayer.className = 'rc-scene-layer'

  // Layer 4: HUD chrome
  const chrome = document.createElement('header')
  chrome.className = 'rc-story-chrome'

  const progressBar = document.createElement('div')
  progressBar.className = 'story-progress'
  progressBar.setAttribute('role', 'progressbar')
  progressBar.setAttribute('aria-valuemin', '1')

  const topbar = document.createElement('div')
  topbar.className = 'rc-topbar'

  const brand = document.createElement('div')
  brand.className = 'rc-brand'
  const brandMark = document.createElement('div')
  brandMark.className = 'rc-brand-mark'
  brandMark.appendChild(createBrandMarkSvg('#1ed760'))
  const brandCopy = document.createElement('div')
  brandCopy.className = 'rc-brand-copy'
  const brandStrong = document.createElement('strong')
  const brandSpan = document.createElement('span')
  brandCopy.append(brandStrong, brandSpan)
  brand.append(brandMark, brandCopy)

  const controls = document.createElement('div')
  controls.className = 'story-controls'

  // First button inside `.story-controls` MUST remain mute (aria-pressed).
  const muteBtn = document.createElement('button')
  muteBtn.type = 'button'
  muteBtn.className = 'rc-icon-btn'
  muteBtn.setAttribute('aria-pressed', 'false')
  muteBtn.appendChild(volumeSvg(false))

  const shareBtn = document.createElement('button')
  shareBtn.type = 'button'
  shareBtn.className = 'rc-icon-btn'
  shareBtn.appendChild(shareSvg())

  const closeBtn = document.createElement('button')
  closeBtn.type = 'button'
  closeBtn.className = 'rc-icon-btn'
  closeBtn.appendChild(closeSvg())

  controls.append(muteBtn, shareBtn, closeBtn)
  topbar.append(brand, controls)

  const shareStatusEl = document.createElement('p')
  shareStatusEl.className = 'rc-share-status'
  shareStatusEl.setAttribute('role', 'status')
  shareStatusEl.hidden = true

  chrome.append(progressBar, topbar, shareStatusEl)

  const liveRegion = document.createElement('div')
  liveRegion.className = 'sr-only'
  liveRegion.setAttribute('aria-live', 'polite')
  liveRegion.setAttribute('aria-atomic', 'true')

  stage.append(grainLayer, vignetteLayer, sceneLayer, chrome, liveRegion)
  storyShell.appendChild(stage)
  carousel.append(prevNavBtn, storyShell, nextNavBtn)
  root.appendChild(carousel)

  // Desktop keyboard hints bar
  const kbdBar = document.createElement('div')
  kbdBar.className = 'rc-kbd-bar'
  kbdBar.setAttribute('aria-hidden', 'true')
  const kbdChangePair = document.createElement('span')
  kbdChangePair.className = 'rc-kbd-pair'
  const kbdLeft = document.createElement('kbd')
  kbdLeft.textContent = '←'
  const kbdRight = document.createElement('kbd')
  kbdRight.textContent = '→'
  const kbdChangeText = document.createElement('span')
  kbdChangePair.append(kbdLeft, kbdRight, kbdChangeText)

  const kbdPausePair = document.createElement('span')
  kbdPausePair.className = 'rc-kbd-pair'
  const kbdSpace = document.createElement('kbd')
  const kbdPauseText = document.createElement('span')
  kbdPausePair.append(kbdSpace, kbdPauseText)

  const kbdClosePair = document.createElement('span')
  kbdClosePair.className = 'rc-kbd-pair'
  const kbdEsc = document.createElement('kbd')
  const kbdCloseText = document.createElement('span')
  kbdClosePair.append(kbdEsc, kbdCloseText)

  kbdBar.append(kbdChangePair, kbdPausePair, kbdClosePair)
  root.appendChild(kbdBar)

  container.appendChild(root)

  const isReduced = () => Boolean(explicitReducedMotion ?? systemReducedMotion)
  const isPaused = () => manualPaused || holdPaused || hiddenPaused || hostPaused || sharePaused
  const isEffectivelyMuted = () => !audioCapable || !audioStarted || audioMuted
  const currentSlide = (): RecapSlideSpec | null => slides[currentIndex] ?? slides[0] ?? null

  const safeArtworkUrl = (raw: string | null | undefined, size: RecapArtworkSize): string | undefined => {
    if (!raw) return undefined
    const resolved = adapter.resolveArtworkUrl(raw, size)
    return resolved || undefined
  }

  const mm = gsap.matchMedia()
  mm.add('(prefers-reduced-motion: reduce)', () => {
    systemReducedMotion = true
    syncReducedState()
    return () => {
      systemReducedMotion = false
      syncReducedState()
    }
  })

  function applySafeArea(insets?: { top: number; bottom: number; left: number; right: number }): void {
    if (!insets) {
      root.style.removeProperty('--safe-top')
      root.style.removeProperty('--safe-bottom')
      root.style.removeProperty('--safe-left')
      root.style.removeProperty('--safe-right')
      return
    }
    root.style.setProperty('--safe-top', `${Math.max(0, Math.round(insets.top))}px`)
    root.style.setProperty('--safe-bottom', `${Math.max(0, Math.round(insets.bottom))}px`)
    root.style.setProperty('--safe-left', `${Math.max(0, Math.round(insets.left))}px`)
    root.style.setProperty('--safe-right', `${Math.max(0, Math.round(insets.right))}px`)
  }

  function syncSummaryShareButton(): void {
    const summaryShareBtn = activeScene?.root.querySelector<HTMLButtonElement>('.rc-summary-share-btn')
    if (!summaryShareBtn) return
    summaryShareBtn.hidden = !shareCapable
    summaryShareBtn.disabled = !shareCapable || sharing
    summaryShareBtn.textContent = sharing
      ? i18n.t('recap.actions.preparingImage')
      : i18n.t('recap.actions.share')
  }

  function updateShareStatus(text: string): void {
    shareStatusText = text
    shareStatusEl.textContent = text
    shareStatusEl.hidden = text.length === 0
    syncSummaryShareButton()
  }

  function syncChromeLabels(): void {
    prevNavBtn.setAttribute('aria-label', i18n.t('recap.actions.previousCard'))
    nextNavBtn.setAttribute('aria-label', i18n.t('recap.actions.nextCard'))
    muteBtn.setAttribute('aria-label', i18n.t('recap.actions.mute'))
    shareBtn.setAttribute('aria-label', i18n.t('recap.actions.shareCard'))
    closeBtn.setAttribute('aria-label', i18n.t('common.close'))

    const muted = isEffectivelyMuted()
    muteBtn.setAttribute('aria-pressed', String(muted))
    muteBtn.disabled = !audioCapable
    muteBtn.replaceChildren(volumeSvg(muted))

    shareBtn.disabled = !shareCapable || sharing
    shareBtn.hidden = !shareCapable

    kbdBar.hidden = !keyboardHintsCapable
    kbdChangeText.textContent = i18n.t('recap.story.kbdHintChange')
    kbdSpace.textContent = i18n.t('recap.story.kbdSpace')
    kbdPauseText.textContent = isPaused()
      ? i18n.t('recap.story.kbdHintResume')
      : i18n.t('recap.story.kbdHintPause')
    kbdEsc.textContent = i18n.t('recap.story.kbdEsc')
    kbdCloseText.textContent = i18n.t('recap.story.kbdHintClose')

    const slide = currentSlide()
    if (!summary || !slide) return

    const periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, i18n.t)
    const pausedState = isPaused()
    cornerTitle.textContent = i18n.t('recap.title')
    cornerPeriod.textContent = periodLabel
    cornerCount.textContent = i18n.t('recap.meta.cardOfTotal', { current: currentIndex + 1, total: slides.length })

    const brandSubtitle = pausedState && !isReduced()
      ? i18n.t('recap.story.pausedPrefix', { period: periodLabel })
      : periodLabel

    brandStrong.textContent = slide.id === 'intro' ? 'Openfy' : i18n.t('recap.title')
    brandSpan.textContent = slide.id === 'intro' && !pausedState
      ? i18n.t('recap.title')
      : brandSubtitle

    progressBar.setAttribute('aria-valuemax', String(slides.length))
    progressBar.setAttribute('aria-valuenow', String(currentIndex + 1))
    progressBar.setAttribute(
      'aria-label',
      pausedState
        ? i18n.t('recap.story.progressPausedAria', { current: currentIndex + 1, total: slides.length })
        : i18n.t('recap.story.progressAria'),
    )

    prevNavBtn.disabled = currentIndex <= 0
    nextNavBtn.disabled = currentIndex >= slides.length - 1
  }

  function rebuildProgressSegments(): void {
    progressBar.style.setProperty('--seg-count', String(Math.max(1, slides.length)))
    progressBar.replaceChildren()
    segmentNodes = []
    segmentFills = []
    for (let i = 0; i < slides.length; i++) {
      const seg = document.createElement('span')
      seg.className = 'story-seg'
      const fill = document.createElement('span')
      fill.className = 'rc-seg-fill'
      seg.appendChild(fill)
      progressBar.appendChild(seg)
      segmentNodes.push(seg)
      segmentFills.push(fill)
    }
    paintProgressSegments()
  }

  function paintProgressSegments(): void {
    const clamped = Math.max(0, Math.min(1, progressRatio))
    for (let i = 0; i < segmentNodes.length; i++) {
      const seg = segmentNodes[i]!
      const fill = segmentFills[i]!
      if (i < currentIndex) {
        seg.className = 'story-seg done'
        fill.style.transform = 'scaleX(1)'
      } else if (i === currentIndex) {
        seg.className = 'story-seg active'
        fill.style.transform = `scaleX(${clamped.toFixed(4)})`
      } else {
        seg.className = 'story-seg'
        fill.style.transform = 'scaleX(0)'
      }
    }
  }

  function stopTimer(): void {
    if (rafId) {
      cancelAnimationFrame(rafId)
      rafId = 0
    }
  }

  function tick(now: number): void {
    rafId = 0
    if (disposed || !initialized || manualSeekLock) return
    const slide = currentSlide()
    const dwell = slide?.dwellMs ?? null
    if (isReduced() || dwell === null) {
      progressRatio = 1
      paintProgressSegments()
      return
    }
    if (!isPaused()) {
      if (lastTick > 0) {
        elapsedMs += now - lastTick
      }
      progressRatio = Math.min(1, elapsedMs / dwell)
      paintProgressSegments()
      if (progressRatio >= 1) {
        lastTick = 0
        nextSlide(false)
        return
      }
    }
    lastTick = now
    rafId = requestAnimationFrame(tick)
  }

  function startTimer(): void {
    stopTimer()
    elapsedMs = 0
    lastTick = 0
    if (disposed || !initialized || manualSeekLock) return
    const slide = currentSlide()
    const dwell = slide?.dwellMs ?? null
    if (isReduced() || dwell === null) {
      progressRatio = 1
      paintProgressSegments()
      return
    }
    progressRatio = 0
    paintProgressSegments()
    rafId = requestAnimationFrame(tick)
  }

  function emitPausedIfChanged(): void {
    const paused = isPaused()
    if (lastEmittedPaused === paused) return
    lastEmittedPaused = paused
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'playbackPaused',
      paused,
    })
  }

  function syncPauseConsumers(): void {
    const paused = isPaused()
    const activePlayback = !paused && !isReduced()
    if (activeEnterTl) {
      if (paused) activeEnterTl.pause()
      else activeEnterTl.resume()
    }
    if (activeAmbientAnim) {
      if (activePlayback) activeAmbientAnim.resume()
      else activeAmbientAnim.pause()
    }
    activeScene?.setPlaying?.(activePlayback)
    backdrop.setPlaying(activePlayback)
    syncChromeLabels()
    emitPausedIfChanged()
  }

  function syncReducedState(): void {
    const reduced = isReduced()
    root.classList.toggle('is-reduced', reduced)
    backdrop.setReduced(reduced)
    if (!initialized) return
    if (reduced) {
      stopTimer()
      holdPaused = false
      progressRatio = 1
      paintProgressSegments()
      killAnimations(false)
      activeScene?.applySettled()
      activeScene?.setPlaying?.(false)
      backdrop.setPlaying(false)
      syncChromeLabels()
    } else {
      syncPauseConsumers()
      if (!manualSeekLock) startTimer()
    }
  }

  function killOutgoing(): void {
    if (outgoingExitTl) {
      outgoingExitTl.kill()
      outgoingExitTl = null
    }
    if (outgoingEl) {
      outgoingEl.remove()
      outgoingEl = null
    }
  }

  function killAnimations(disposeScene = false): void {
    if (activeEnterTl) {
      activeEnterTl.kill()
      activeEnterTl = null
    }
    if (activeAmbientAnim) {
      activeAmbientAnim.kill()
      activeAmbientAnim = null
    }
    killOutgoing()
    if (disposeScene && activeScene) {
      activeScene.dispose?.()
      activeScene.root.remove()
      activeScene = null
    }
  }

  function markSeenOnce(): void {
    if (!summary || lastSeenPeriodId === summary.periodId) return
    lastSeenPeriodId = summary.periodId
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'seen',
      periodId: summary.periodId,
    })
  }

  function requestMotionArtOnce(slide: RecapSlideSpec): void {
    if (motionRequestedForMount || !motionArtCapable || isReduced()) return
    if (slide.id !== 'topTrack' && slide.id !== 'topAlbum') return
    motionRequestedForMount = true
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'requestMotionArt',
      slideId: slide.id,
      trackKey: slide.trackKey,
    })
  }

  function emitSlideChanged(slide: RecapSlideSpec): void {
    if (!summary) return
    const announcement = buildSlideAnnouncement(summary, slide, i18n)
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'slideChanged',
      index: currentIndex,
      total: slides.length,
      slideId: slide.id,
      trackKey: slide.trackKey,
      contiguousDwellMs: contiguousTrackDwellMs(slides, currentIndex),
      announcement,
    })
  }

  function announceCurrentSlide(): void {
    const slide = currentSlide()
    if (!summary || !slide) return
    liveRegion.textContent = buildSlideAnnouncement(summary, slide, i18n)
  }

  function startAmbient(scene: SceneHandle): void {
    if (isReduced() || !scene.buildAmbient) return
    const anim = scene.buildAmbient()
    if (!anim) return
    activeAmbientAnim = anim
    if (isPaused()) anim.pause()
  }

  async function triggerShare(): Promise<void> {
    if (disposed || !summary || !shareCapable || sharing) return
    const slide = currentSlide()
    if (!slide) return
    const requestId = makeRequestId()
    activeShareRequestId = requestId
    sharing = true
    sharePaused = true
    updateShareStatus(i18n.t('recap.actions.preparingImage'))
    syncPauseConsumers()

    try {
      const blob = await renderStorySlideCardBlob(
        summary,
        slide.id,
        { locale, t: i18n.t, tp: i18n.tp },
        (raw, size) => adapter.resolveArtworkUrl(raw, size),
      )
      if (disposed || activeShareRequestId !== requestId) return
      const base64 = await blobToBase64(blob)
      if (disposed || activeShareRequestId !== requestId) return
      const periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, i18n.t)
      const suffix = slide.id === 'summary' ? '' : `-${slide.id}`
      const filename = `${i18n.t('recap.story.summaryShareFilePrefix')}-${summary.periodId}${suffix}.png`
      const title = `${i18n.t('recap.title')} · ${periodLabel}`
      adapter.send({
        protocol: RECAP_BRIDGE_PROTOCOL,
        type: 'sharePng',
        requestId,
        slideId: slide.id,
        filename,
        title,
        mime: 'image/png',
        base64,
      })
    } catch (err) {
      if (disposed || activeShareRequestId !== requestId) return
      activeShareRequestId = null
      sharing = false
      sharePaused = false
      updateShareStatus(i18n.t('recap.states.shareError'))
      adapter.send({
        protocol: RECAP_BRIDGE_PROTOCOL,
        type: 'error',
        code: 'share-render-failed',
        message: err instanceof Error ? err.message : String(err),
      })
      syncPauseConsumers()
    }
  }

  function closePlayer(reason: RecapCloseReason): void {
    markSeenOnce()
    stopTimer()
    killAnimations(false)
    activeScene?.setPlaying?.(false)
    backdrop.setPlaying(false)
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'close',
      reason,
    })
  }

  function mountCurrentSlide(options: {
    manual: boolean
    settled?: boolean
    animateEntrance?: boolean
    crossfade?: boolean
  }): void {
    if (disposed || !summary) return
    const slide = currentSlide()
    if (!slide) return

    const ownMount = ++sceneMountGen
    motionRequestedForMount = false

    if (activeEnterTl) {
      activeEnterTl.kill()
      activeEnterTl = null
    }
    if (activeAmbientAnim) {
      activeAmbientAnim.kill()
      activeAmbientAnim = null
    }
    killOutgoing()

    const previousScene = activeScene
    activeScene = null

    const shouldInstantSettle = Boolean(options.settled) || isReduced()
    const shouldTransition = Boolean(options.crossfade && previousScene && !shouldInstantSettle)

    if (previousScene) {
      previousScene.setPlaying?.(false)
      if (shouldTransition) {
        outgoingEl = previousScene.root
        outgoingEl.classList.add('is-exiting')
        outgoingEl.setAttribute('aria-hidden', 'true')
        const exitTl = gsap.timeline({
          onComplete: () => {
            if (outgoingExitTl === exitTl) {
              previousScene.dispose?.()
              previousScene.root.remove()
              outgoingEl = null
              outgoingExitTl = null
            }
          },
        })
        outgoingExitTl = exitTl
        if (previousScene.buildExit) {
          previousScene.buildExit(exitTl)
        } else {
          exitTl.to(previousScene.root, {
            autoAlpha: 0,
            scale: 0.985,
            y: -12,
            duration: 0.24,
            ease: 'power2.in',
          }, 0)
        }
      } else {
        previousScene.dispose?.()
        previousScene.root.remove()
      }
    }

    applyToneVars(root, slide.tone)
    const heroRaw = getHeroArtworkRaw(summary, slide)
    if (heroRaw) {
      backdrop.setArtwork(safeArtworkUrl(heroRaw, 128) ?? null, slide.tone)
    } else {
      backdrop.setTone(slide.tone)
    }

    stage.classList.toggle('is-ambient-stage', slide.id === 'topTrack' && Boolean(summary.top.tracks[0]?.artwork))
    stage.classList.toggle('is-tracks-stage', slide.id === 'topTracks')
    stage.classList.toggle('is-spotlight-stage', slide.id === 'topArtist' || slide.id === 'topAlbum')

    const handle = createScene({
      summary,
      slide,
      index: currentIndex,
      total: slides.length,
      locale,
      i18n,
      resolveArtwork: safeArtworkUrl,
      reduced: isReduced(),
      capabilities: {
        share: shareCapable,
        motionArt: motionArtCapable,
      },
      onAction(action, payload) {
        if (disposed || ownMount !== sceneMountGen) return
        if (action === 'share') {
          void triggerShare()
        } else if (action === 'done') {
          closePlayer('done')
        } else if (action === 'settled') {
          if (slide.id === 'topTrack' || slide.id === 'topAlbum') {
            requestMotionArtOnce(slide)
          }
        } else if (action === 'requestMotionArt') {
          const targetSlide = payload?.slideId ?? (slide.id === 'topTrack' || slide.id === 'topAlbum' ? slide.id : undefined)
          if (targetSlide && motionArtCapable && !isReduced() && !motionRequestedForMount) {
            motionRequestedForMount = true
            adapter.send({
              protocol: RECAP_BRIDGE_PROTOCOL,
              type: 'requestMotionArt',
              slideId: targetSlide,
              trackKey: payload?.trackKey ?? slide.trackKey,
            })
          }
        }
      },
    })

    activeScene = handle
    sceneLayer.appendChild(handle.root)
    syncSummaryShareButton()

    if (slide.id === 'topTracks' && handle.setTrackGradient) {
      const ownGrad = ++gradientGen
      void resolveTopTracksGradient(
        summary.top.tracks,
        (raw, size) => adapter.resolveArtworkUrl(raw, size),
        adapter.loadArtworkImage,
      ).then((result) => {
        if (disposed || ownGrad !== gradientGen || ownMount !== sceneMountGen) return
        if (result.cssGradient) {
          handle.setTrackGradient?.(result.cssGradient)
        }
      })
    }

    if (shouldInstantSettle) {
      handle.applySettled()
      handle.setPlaying?.(false)
      if (slide.id === 'topTrack' || slide.id === 'topAlbum') {
        requestMotionArtOnce(slide)
      }
      progressRatio = 1
      paintProgressSegments()
    } else {
      const tl = gsap.timeline({
        onComplete: () => {
          if (disposed || ownMount !== sceneMountGen) return
          if (activeEnterTl === tl) activeEnterTl = null
          startAmbient(handle)
          if (slide.id === 'topTrack') {
            requestMotionArtOnce(slide)
          }
        },
      })
      activeEnterTl = tl
      if (shouldTransition) {
        gsap.set(handle.root, { autoAlpha: 0 })
        tl.to(handle.root, { autoAlpha: 1, duration: 0.22, ease: 'power2.out' }, 0.04)
      }
      handle.buildEnter(tl)
      if (isPaused() && !options.animateEntrance) {
        tl.pause()
      } else {
        tl.play(0)
      }
      handle.setPlaying?.(!isPaused() && !isReduced())
    }

    if (currentIndex >= slides.length - 1 || slide.id === 'summary') {
      markSeenOnce()
    }

    syncChromeLabels()
    if (options.manual) {
      announceCurrentSlide()
    }
    emitSlideChanged(slide)

    if (!manualSeekLock) {
      startTimer()
    }
  }

  function goToSlide(index: number, manual: boolean): void {
    if (!initialized || !slides.length) return
    const bounded = Math.max(0, Math.min(slides.length - 1, Math.trunc(index)))
    manualSeekLock = false
    sharePaused = false
    manualPaused = false
    if (shareStatusText) updateShareStatus('')
    currentIndex = bounded
    mountCurrentSlide({ manual, crossfade: true })
    syncPauseConsumers()
  }

  function prevSlide(): void {
    if (!initialized || !slides.length) return
    if (currentIndex <= 0) {
      manualSeekLock = false
      manualPaused = false
      sharePaused = false
      mountCurrentSlide({ manual: true, crossfade: false })
      syncPauseConsumers()
      return
    }
    goToSlide(currentIndex - 1, true)
  }

  function nextSlide(manual: boolean): void {
    if (!initialized || !slides.length) return
    if (currentIndex >= slides.length - 1) return
    goToSlide(currentIndex + 1, manual)
  }

  function togglePause(): void {
    if (sharePaused) {
      sharePaused = false
    } else {
      manualPaused = !manualPaused
    }
    syncPauseConsumers()
  }

  function toggleMute(): void {
    if (!audioCapable) return
    adapter.send({
      protocol: RECAP_BRIDGE_PROTOCOL,
      type: 'toggleMute',
    })
  }

  function seekSlide(index: number, settled: boolean, animateEntrance = false): void {
    if (!initialized || !slides.length) return
    const bounded = Math.max(0, Math.min(slides.length - 1, Math.trunc(index)))
    manualSeekLock = true
    stopTimer()
    currentIndex = bounded
    mountCurrentSlide({
      manual: true,
      settled,
      animateEntrance,
      crossfade: false,
    })
    if (settled) {
      progressRatio = 1
      paintProgressSegments()
    } else if (animateEntrance) {
      progressRatio = 0.25
      paintProgressSegments()
    }
  }

  function applyInit(payload: RecapInitPayload): void {
    summary = payload.summary
    locale = payload.locale
    i18n = createRecapI18n(locale)
    platform = payload.platform
    explicitReducedMotion = payload.reducedMotion
    shareCapable = payload.capabilities?.share !== false
    motionArtCapable = payload.capabilities?.motionArt !== false
    audioCapable = payload.capabilities?.audio !== false
    keyboardHintsCapable = payload.capabilities?.keyboardHints ?? (platform === 'web' || platform === 'windows')
    audioStarted = Boolean(payload.audioStarted)
    audioMuted = Boolean(payload.audioMuted)
    hostPaused = Boolean(payload.initialPaused)
    manualPaused = false
    holdPaused = false
    sharePaused = false
    manualSeekLock = false
    hiddenPaused = typeof document !== 'undefined' ? document.hidden : false
    lastSeenPeriodId = null
    lastEmittedPaused = null
    sharing = false
    activeShareRequestId = null
    updateShareStatus('')

    applySafeArea(payload.safeArea)
    slides = buildStorySlides(summary)
    currentIndex = Math.max(
      0,
      Math.min(slides.length - 1, Math.trunc(payload.initialSlideIndex ?? 0)),
    )
    initialized = true
    root.classList.toggle('is-reduced', isReduced())
    backdrop.setReduced(isReduced())
    rebuildProgressSegments()
    mountCurrentSlide({ manual: false, crossfade: false })
    syncPauseConsumers()
  }

  function receive(msg: RecapHostToPlayerMessage): void {
    if (disposed) return
    if (msg.protocol !== RECAP_BRIDGE_PROTOCOL) return

    switch (msg.type) {
      case 'init':
        applyInit(msg.payload)
        break
      case 'updateSummary': {
        if (!initialized) break
        const prevPeriod = summary?.periodId
        const prevSlideId = currentSlide()?.id
        summary = msg.summary
        slides = buildStorySlides(summary)
        if (prevPeriod !== summary.periodId) {
          currentIndex = 0
          lastSeenPeriodId = null
        } else {
          const keptIdx = prevSlideId ? slides.findIndex(s => s.id === prevSlideId) : -1
          currentIndex = keptIdx >= 0 ? keptIdx : Math.min(currentIndex, slides.length - 1)
        }
        rebuildProgressSegments()
        mountCurrentSlide({ manual: false, crossfade: false })
        break
      }
      case 'audioState':
        audioStarted = msg.started
        audioMuted = msg.muted
        syncChromeLabels()
        break
      case 'setPaused':
        hostPaused = msg.paused
        syncPauseConsumers()
        break
      case 'motionResolved': {
        const slide = currentSlide()
        if (!slide || slide.id !== msg.slideId) break
        if (msg.trackKey !== null && slide.trackKey !== null && msg.trackKey !== slide.trackKey) break
        if (!isReduced() && motionArtCapable) {
          activeScene?.setMotionArt?.(msg.url)
        }
        break
      }
      case 'shareResult': {
        if (activeShareRequestId && msg.requestId !== activeShareRequestId) break
        activeShareRequestId = null
        sharing = false
        sharePaused = false
        updateShareStatus(msg.ok ? '' : (msg.error || i18n.t('recap.states.shareError')))
        syncPauseConsumers()
        break
      }
      case 'command': {
        const cmd = msg.command
        if (cmd.type === 'next') nextSlide(true)
        else if (cmd.type === 'prev') prevSlide()
        else if (cmd.type === 'togglePause') togglePause()
        else if (cmd.type === 'toggleMute') toggleMute()
        else if (cmd.type === 'share') void triggerShare()
        else if (cmd.type === 'close') closePlayer('user')
        else if (cmd.type === 'seekSlide') seekSlide(cmd.index, cmd.settled, cmd.animateEntrance)
        break
      }
    }
  }

  // Wire UI button clicks
  const onPrevClick = () => prevSlide()
  const onNextClick = () => nextSlide(true)
  const onMuteClick = () => toggleMute()
  const onShareClick = () => {
    void triggerShare()
  }
  const onCloseClick = () => closePlayer('user')

  prevNavBtn.addEventListener('click', onPrevClick)
  nextNavBtn.addEventListener('click', onNextClick)
  muteBtn.addEventListener('click', onMuteClick)
  shareBtn.addEventListener('click', onShareClick)
  closeBtn.addEventListener('click', onCloseClick)

  const detachGestures = attachStageGestures(stage, {
    onPrev: () => prevSlide(),
    onNext: () => nextSlide(true),
    onHoldStart: () => {
      holdPaused = true
      syncPauseConsumers()
    },
    onHoldEnd: () => {
      holdPaused = false
      syncPauseConsumers()
    },
    isReduced,
    consumeTapPause: () => {
      if (sharePaused) {
        sharePaused = false
        syncPauseConsumers()
        return true
      }
      return false
    },
  })

  const detachKeyboard = attachKeyboardShortcuts(window, {
    isEnabled: () => !disposed && initialized,
    onPrev: () => prevSlide(),
    onNext: () => nextSlide(true),
    onTogglePause: () => togglePause(),
    onClose: () => closePlayer('escape'),
    onToggleMute: () => toggleMute(),
    onTab: (event) => {
      const list = Array.from(
        root.querySelectorAll<HTMLElement>('button:not(:disabled), a[href], [tabindex]:not([tabindex="-1"])'),
      ).filter(el => isFocusableVisible(el, closeBtn))
      if (!list.length) return
      event.preventDefault()
      const activeIdx = list.indexOf(document.activeElement as HTMLElement)
      const delta = event.shiftKey ? -1 : 1
      const nextIdx = activeIdx === -1 ? 0 : (activeIdx + delta + list.length) % list.length
      list[nextIdx]?.focus({ preventScroll: true })
    },
  })

  const onVisibilityChange = () => {
    hiddenPaused = document.hidden
    syncPauseConsumers()
  }
  document.addEventListener('visibilitychange', onVisibilityChange)

  if (init) {
    applyInit(init)
  } else {
    syncChromeLabels()
  }

  return {
    receive,
    getState(): RecapPlayerState {
      const slide = currentSlide()
      return {
        index: currentIndex,
        total: slides.length,
        slideId: slide?.id ?? 'intro',
        paused: isPaused(),
        muted: isEffectivelyMuted(),
        reduced: isReduced(),
      }
    },
    dispose(): void {
      if (disposed) return
      disposed = true
      sceneMountGen++
      gradientGen++
      activeShareRequestId = null
      stopTimer()
      detachGestures()
      detachKeyboard()
      document.removeEventListener('visibilitychange', onVisibilityChange)
      prevNavBtn.removeEventListener('click', onPrevClick)
      nextNavBtn.removeEventListener('click', onNextClick)
      muteBtn.removeEventListener('click', onMuteClick)
      shareBtn.removeEventListener('click', onShareClick)
      closeBtn.removeEventListener('click', onCloseClick)
      killAnimations(true)
      mm.revert()
      backdrop.dispose()
      root.remove()
    },
  }
}
