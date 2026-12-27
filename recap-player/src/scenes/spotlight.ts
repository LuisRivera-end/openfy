import gsap from 'gsap'
import { formatMinutes } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  createMotionVideoSlot,
  el,
  svgEl,
  type SceneContext,
  type SceneHandle,
} from './types'

function scatterOffset(index: number): { x: number; y: number } {
  const vectors = [
    { x: -66, y: -44 },
    { x: 66, y: -40 },
    { x: -60, y: 58 },
    { x: 60, y: 58 },
  ]
  return vectors[index] ?? { x: 0, y: 54 }
}

/** Handles both `topArtist` and `topAlbum` spotlight reveals while preserving required test classes. */
export function createSpotlightScene(ctx: SceneContext): SceneHandle {
  const { summary, slide, i18n, locale } = ctx
  const variant: 'artist' | 'album' = slide.id === 'topAlbum' ? 'album' : 'artist'
  const items = (variant === 'artist' ? summary.top.artists : summary.top.albums).slice(0, 5)
  const lead = items[0] ?? null
  const secondaries = items.slice(1, 5)

  const titleText = variant === 'artist'
    ? i18n.t('recap.story.topArtistTitle')
    : i18n.t('recap.story.topAlbumTitle')

  const root = el('div', `recap-spotlight is-${variant}${ctx.reduced ? ' is-reduced' : ''}`)

  if (!lead) {
    const emptyHead = el('div', 'story-head spotlight-final-copy')
    emptyHead.appendChild(el('h1', 'story-title', titleText))
    root.appendChild(emptyHead)
    root.classList.add('is-settled')
    return {
      root,
      buildEnter: () => {},
      applySettled: () => root.classList.add('is-settled'),
    }
  }

  const minsText = i18n.t('recap.meta.minuteShort', { count: formatMinutes(lead.listenedMs, locale) })
  const playsText = i18n.t('recap.meta.playShort', { count: lead.plays.toLocaleString(locale) })
  const metaText = variant === 'album' && lead.subtitle
    ? `${lead.subtitle} · ${minsText} · ${playsText}`
    : `${minsText} · ${playsText}`

  // Ambient glow behind settled hero portrait/cover.
  const ambientLayer = el('div', 'spotlight-ambient-layer rc-spotlight-ambient')
  ambientLayer.setAttribute('aria-hidden', 'true')
  const ambientGlow = el('div', 'rc-spotlight-glow')
  const ambientScrim = el('div', 'spotlight-ambient-scrim rc-spotlight-scrim')
  ambientLayer.append(ambientGlow, ambientScrim)

  // Intro head (fades out once satellites scatter).
  const introHead = el('div', 'story-head spotlight-intro-head')
  introHead.setAttribute('aria-hidden', 'true')
  introHead.appendChild(el('p', 'story-title', titleText))

  // Constellation scatter stage.
  const stageItems = el('div', 'spotlight-stage-items')
  stageItems.setAttribute('aria-hidden', 'true')

  const satNodes = secondaries.map((item, idx) => {
    const sat = el('div', `spotlight-sat spotlight-sat-${idx + 1}${variant === 'artist' ? ' is-circle' : ''}`)
    appendArtwork(sat, ctx, item.artwork, '', 512, {
      circle: variant === 'artist',
      fallbackInitial: variant === 'artist' ? item.name : undefined,
    })
    stageItems.appendChild(sat)
    return sat
  })

  let leadCluster: HTMLElement | null = null
  if (variant === 'artist') {
    leadCluster = el('div', 'spotlight-lead-cluster')
    appendArtwork(leadCluster, ctx, lead.artwork, '', 1024, {
      circle: true,
      fallbackInitial: lead.name,
    })
    stageItems.appendChild(leadCluster)
  }

  let heroContainer: HTMLElement
  let frameEl: HTMLElement
  let finalCopy: HTMLElement
  let orbitSvg: SVGSVGElement | null = null
  let vinylTrack: HTMLElement | null = null
  let vinylEl: HTMLElement | null = null
  let motionSlot: ReturnType<typeof createMotionVideoSlot> | null = null

  if (variant === 'artist') {
    const hasMedia = Boolean(lead.artwork)
    heroContainer = el('div', `spotlight-artist-hero ${hasMedia ? 'has-media' : 'has-fallback-hero'}`)
    const portraitWrap = el('div', 'spotlight-artist-portrait-wrap')

    const orbit = svgEl('svg', { viewBox: '0 0 320 320', class: 'rc-spotlight-orbit' })
    orbit.setAttribute('aria-hidden', 'true')
    orbit.append(
      svgEl('circle', { cx: 160, cy: 160, r: 146, class: 'rc-orbit-ring rc-orbit-ring-outer' }),
      svgEl('circle', { cx: 160, cy: 160, r: 124, class: 'rc-orbit-ring rc-orbit-ring-inner' }),
    )
    orbitSvg = orbit

    frameEl = el('div', 'spotlight-artist-frame')
    appendArtwork(frameEl, ctx, lead.artwork, hasMedia ? lead.name : '', 1024, {
      fallbackInitial: lead.name,
    })
    portraitWrap.append(orbit, frameEl)

    finalCopy = el('div', 'spotlight-final-copy spotlight-artist-copy')
    finalCopy.append(
      el('p', 'spotlight-kicker', titleText),
      el('h1', 'spotlight-artist-title', lead.name),
      el('p', 'spotlight-artist-meta', metaText),
    )
    heroContainer.append(portraitWrap, finalCopy)
  } else {
    heroContainer = el('div', 'spotlight-album-stage')
    const coverWrap = el('div', 'spotlight-album-cover-wrap')
    const sleevePack = el('div', 'rc-spotlight-album-pack')

    // Separate slide wrapper (`xPercent`) from spinning vinyl (`rotation`) so ambient spin never collides with entrance.
    vinylTrack = el('div', 'rc-spotlight-vinyl-track')
    vinylTrack.setAttribute('aria-hidden', 'true')
    vinylEl = el('div', 'rc-spotlight-vinyl')
    const vinylLabel = el('span', 'rc-vinyl-label')
    vinylEl.appendChild(vinylLabel)
    vinylTrack.appendChild(vinylEl)

    frameEl = el('div', 'spotlight-album-frame')
    appendArtwork(frameEl, ctx, lead.artwork, lead.name, 512)
    motionSlot = createMotionVideoSlot(frameEl, ctx.reduced)

    sleevePack.append(vinylTrack, frameEl)
    coverWrap.appendChild(sleevePack)

    finalCopy = el('div', 'spotlight-final-copy spotlight-album-copy')
    finalCopy.append(
      el('p', 'spotlight-kicker', titleText),
      el('h1', 'spotlight-album-title', lead.name),
      el('p', 'spotlight-album-meta', metaText),
    )
    heroContainer.append(coverWrap, finalCopy)
  }

  root.append(ambientLayer, introHead, stageItems, heroContainer)

  let didSettle = false
  let motionRequested = false

  function markSettled(animated: boolean): void {
    root.classList.add('is-settled')
    ambientLayer.classList.add('is-visible')
    if (didSettle) return
    didSettle = true
    if (motionSlot) {
      motionSlot.reveal(animated)
    }
    ctx.onAction('settled', {
      slideId: variant === 'album' ? 'topAlbum' : undefined,
      trackKey: lead?.trackKey ?? undefined,
    })
    if (variant === 'album' && !ctx.reduced && ctx.capabilities.motionArt && !motionRequested) {
      motionRequested = true
      ctx.onAction('requestMotionArt', {
        slideId: 'topAlbum',
        trackKey: lead?.trackKey ?? undefined,
      })
    }
  }

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(ambientLayer, { autoAlpha: 1 })
    gsap.set(introHead, { autoAlpha: 0, y: -10 })
    if (satNodes.length) gsap.set(satNodes, { autoAlpha: 0 })
    if (leadCluster) gsap.set(leadCluster, { autoAlpha: 0 })
    gsap.set(heroContainer, { autoAlpha: 1 })
    gsap.set(frameEl, { scale: 1, y: 0, autoAlpha: 1 })
    if (orbitSvg) gsap.set(orbitSvg, { autoAlpha: 0.55, scale: 1 })
    if (vinylTrack) gsap.set(vinylTrack, { xPercent: 34, autoAlpha: 1 })
    if (vinylEl) gsap.set(vinylEl, { rotation: 0 })
    gsap.set(finalCopy, { autoAlpha: 1, y: 0 })
    markSettled(false)
  }

  return {
    root,
    buildEnter(tl: gsap.core.Timeline): void {
      root.classList.remove('is-settled')
      ambientLayer.classList.remove('is-visible')
      didSettle = false

      if (variant === 'artist') {
        gsap.set(heroContainer, { autoAlpha: 0 })
        gsap.set(frameEl, { scale: 0.72, y: -20, autoAlpha: 0.25 })
        gsap.set(finalCopy, { autoAlpha: 0, y: 18 })
        gsap.set(ambientLayer, { autoAlpha: 0 })
        if (orbitSvg) gsap.set(orbitSvg, { autoAlpha: 0, scale: 0.7 })

        if (satNodes.length) {
          tl.fromTo(
            satNodes,
            { autoAlpha: 0, scale: 0.82 },
            { autoAlpha: 1, scale: 1, duration: 0.26, stagger: 0.035, ease: 'power2.out' },
            0,
          )
        }
        if (leadCluster) {
          tl.fromTo(
            leadCluster,
            { autoAlpha: 0, scale: 0.86 },
            { autoAlpha: 1, scale: 1, duration: 0.28, ease: 'power2.out' },
            0,
          )
        }

        satNodes.forEach((sat, idx) => {
          const offset = scatterOffset(idx)
          tl.to(
            sat,
            {
              x: offset.x,
              y: offset.y,
              scale: 0.74,
              autoAlpha: 0.16,
              duration: 0.44,
              ease: 'power3.out',
            },
            0.24,
          )
        })

        tl.to(introHead, { autoAlpha: 0, y: -12, duration: 0.26, ease: 'power1.out' }, 0.24)
        if (satNodes.length) {
          tl.to(satNodes, { autoAlpha: 0, duration: 0.26, ease: 'power1.out' }, 0.52)
        }
        if (leadCluster) {
          tl.to(leadCluster, { scale: 1.85, y: 56, duration: 0.44, ease: 'power2.inOut' }, 0.28)
            .to(leadCluster, { autoAlpha: 0, duration: 0.24, ease: 'power1.out' }, 0.52)
        }
        tl.to(ambientLayer, { autoAlpha: 1, duration: 0.55, ease: 'power2.out' }, 0.36)
          .to(heroContainer, { autoAlpha: 1, duration: 0.32, ease: 'power1.out' }, 0.38)
          .to(frameEl, { scale: 1, y: 0, autoAlpha: 1, duration: 0.54, ease: 'power3.out' }, 0.38)
        if (orbitSvg) {
          tl.to(orbitSvg, { autoAlpha: 0.55, scale: 1, duration: 0.64, ease: 'expo.out' }, 0.44)
        }
        tl.to(finalCopy, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power3.out' }, 0.78)
      } else {
        // Render album cover at final 1:1 dimensions and scale down at t=0 so the settled cover stays razor-sharp.
        gsap.set(heroContainer, { autoAlpha: 1 })
        gsap.set(frameEl, { scale: 0.48, y: -12, autoAlpha: 1 })
        gsap.set(finalCopy, { autoAlpha: 0, y: 18 })
        gsap.set(ambientLayer, { autoAlpha: 0 })
        if (vinylTrack) gsap.set(vinylTrack, { xPercent: 0, autoAlpha: 0 })
        if (vinylEl) gsap.set(vinylEl, { rotation: 0 })

        if (satNodes.length) {
          tl.fromTo(
            satNodes,
            { autoAlpha: 0, scale: 0.84 },
            { autoAlpha: 1, scale: 1, duration: 0.24, stagger: 0.035, ease: 'power2.out' },
            0,
          )
        }

        satNodes.forEach((sat, idx) => {
          const offset = scatterOffset(idx)
          tl.to(
            sat,
            {
              x: offset.x,
              y: offset.y,
              scale: 0.76,
              autoAlpha: 0.22,
              duration: 0.44,
              ease: 'power3.out',
            },
            0.22,
          )
        })

        tl.to(introHead, { autoAlpha: 0, y: -12, duration: 0.26, ease: 'power1.out' }, 0.22)
        if (satNodes.length) {
          tl.to(satNodes, { autoAlpha: 0, duration: 0.28, ease: 'power1.out' }, 0.5)
        }
        tl.to(ambientLayer, { autoAlpha: 1, duration: 0.58, ease: 'power2.out' }, 0.34)
          .to(frameEl, { scale: 1, y: 0, duration: 0.62, ease: 'power3.inOut' }, 0.28)
        if (vinylTrack) {
          tl.to(
            vinylTrack,
            { xPercent: 34, autoAlpha: 1, duration: 0.66, ease: 'expo.out' },
            0.56,
          )
        }
        tl.to(finalCopy, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power3.out' }, 0.78)
      }

      tl.eventCallback('onComplete', () => {
        markSettled(true)
      })
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced) return null
      if (variant === 'album' && vinylEl) {
        return gsap.to(vinylEl, { rotation: 360, duration: 14, repeat: -1, ease: 'none' })
      }
      if (variant === 'artist' && orbitSvg) {
        return gsap.to(orbitSvg, { rotation: 360, duration: 38, repeat: -1, ease: 'none', transformOrigin: '50% 50%' })
      }
      return null
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
    setMotionArt(url: string | null): void {
      if (!motionSlot) return
      motionSlot.setUrl(url)
      if (didSettle && url) {
        motionSlot.reveal(!ctx.reduced)
      }
    },
    setPlaying(playing: boolean): void {
      motionSlot?.setPlaying(playing)
    },
    dispose(): void {
      motionSlot?.dispose()
    },
  }
}
