import gsap from 'gsap'
import { formatDateRange, parsePeriodParts } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  collectRawCovers,
  el,
  svgEl,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createIntroScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-intro')
  const periodParts = parsePeriodParts(summary.periodId)
  const yearText = String(periodParts.year)

  // Acoustic orbital rings layer behind the monumental year and triptych.
  const orbitWrap = el('div', 'rc-intro-orbit-wrap')
  orbitWrap.setAttribute('aria-hidden', 'true')
  const orbitSvg = svgEl('svg', { viewBox: '0 0 360 360', class: 'rc-intro-orbit' })
  orbitSvg.append(
    svgEl('circle', { cx: 180, cy: 180, r: 162, class: 'rc-orbit-ring rc-orbit-ring-outer' }),
    svgEl('circle', { cx: 180, cy: 180, r: 126, class: 'rc-orbit-ring rc-orbit-ring-mid' }),
    svgEl('circle', { cx: 180, cy: 180, r: 88, class: 'rc-orbit-ring rc-orbit-ring-inner' }),
    svgEl('circle', { cx: 180, cy: 18, r: 4.5, class: 'rc-orbit-node' }),
    svgEl('circle', { cx: 306, cy: 180, r: 3.5, class: 'rc-orbit-node rc-orbit-node-alt' }),
  )
  orbitWrap.appendChild(orbitSvg)

  // Monumental background year numeral revealed via clip-path mask.
  const yearBackdrop = el('div', 'rc-intro-year-mask')
  yearBackdrop.setAttribute('aria-hidden', 'true')
  const yearNum = el('span', 'rc-intro-year-text', yearText)
  yearBackdrop.appendChild(yearNum)

  // Floating 3-cover triptych with perspective depth.
  const triptych = el('div', 'rc-intro-triptych')
  triptych.setAttribute('aria-hidden', 'true')
  const pool = collectRawCovers(summary, 3)
  const coverInputs = [
    pool[0] ?? null,
    pool[1] ?? pool[0] ?? null,
    pool[2] ?? pool[0] ?? null,
  ]

  const tileClasses = ['rc-intro-tile rc-intro-tile-main', 'rc-intro-tile rc-intro-tile-sec', 'rc-intro-tile rc-intro-tile-ter']
  const tileSizes: Array<128 | 512 | 1024> = [512, 512, 512]
  const tiles = tileClasses.map((cls, idx) => {
    const tile = el('div', cls)
    appendArtwork(tile, ctx, coverInputs[idx], '', tileSizes[idx]!)
    triptych.appendChild(tile)
    return tile
  })

  const visualStage = el('div', 'rc-intro-visual')
  visualStage.append(orbitWrap, yearBackdrop, triptych)

  const titleText = summary.partial
    ? i18n.t('recap.story.introTitleYearPartial', { year: periodParts.year })
    : i18n.t('recap.story.introTitleYear', { year: periodParts.year })
  const { head, title, sub } = buildHead(titleText, i18n.t('recap.story.introSub'), {
    titleClass: 'rc-title-lg',
    headClass: 'rc-intro-head',
  })

  const strip = el('div', 'rc-intro-period-strip')
  const rangeEl = el('span', 'rc-intro-range', formatDateRange(summary.from, summary.to, locale))
  const daysEl = el('span', 'rc-intro-days', i18n.tp('recap.meta.activeDay', summary.totals.activeDays))
  strip.append(rangeEl, daysEl)

  const footer = el('div', 'rc-intro-footer')
  footer.append(head, strip)

  root.append(visualStage, footer)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(orbitSvg, { autoAlpha: 0.72, scale: 1, rotation: 0 })
    gsap.set(yearNum, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    gsap.set(tiles[0]!, { autoAlpha: 1, x: 0, y: 0, scale: 1, rotation: -3, rotationY: 8 })
    gsap.set(tiles[1]!, { autoAlpha: 1, x: 0, y: 0, scale: 1, rotation: 5, rotationY: -10 })
    gsap.set(tiles[2]!, { autoAlpha: 1, x: 0, y: 0, scale: 1, rotation: -1.5, rotationY: -6 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(strip, { autoAlpha: 1, y: 0 })
  }

  return {
    root,
    buildEnter(tl: gsap.core.Timeline): void {
      tl.fromTo(
        orbitSvg,
        { autoAlpha: 0, scale: 0.82, rotation: -24 },
        { autoAlpha: 0.72, scale: 1, rotation: 0, duration: 0.9, ease: 'power3.out' },
        0,
      )
      tl.fromTo(
        yearNum,
        { autoAlpha: 0.2, y: 26, clipPath: 'inset(100% 0% 0% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.78, ease: 'expo.out' },
        0.04,
      )
      tl.fromTo(
        tiles[0]!,
        { autoAlpha: 0, y: 42, x: -16, scale: 0.84, rotation: -9, rotationY: 22 },
        { autoAlpha: 1, y: 0, x: 0, scale: 1, rotation: -3, rotationY: 8, duration: 0.72, ease: 'power4.out' },
        0.16,
      )
      tl.fromTo(
        tiles[1]!,
        { autoAlpha: 0, y: -32, x: 24, scale: 0.82, rotation: 13, rotationY: -24 },
        { autoAlpha: 1, y: 0, x: 0, scale: 1, rotation: 5, rotationY: -10, duration: 0.68, ease: 'power4.out' },
        0.24,
      )
      tl.fromTo(
        tiles[2]!,
        { autoAlpha: 0, y: 38, x: 20, scale: 0.82, rotation: 6, rotationY: -18 },
        { autoAlpha: 1, y: 0, x: 0, scale: 1, rotation: -1.5, rotationY: -6, duration: 0.68, ease: 'power4.out' },
        0.32,
      )
      tl.fromTo(
        title,
        { autoAlpha: 0, y: 18, clipPath: 'inset(0% 0% 100% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.56, ease: 'power3.out' },
        0.36,
      )
      if (sub) {
        tl.fromTo(
          sub,
          { autoAlpha: 0, y: 12 },
          { autoAlpha: 1, y: 0, duration: 0.44, ease: 'power2.out' },
          0.48,
        )
      }
      tl.fromTo(
        strip,
        { autoAlpha: 0, y: 10 },
        { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power2.out' },
        0.58,
      )
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced) return null
      const amb = gsap.timeline({ repeat: -1 })
      amb.to(orbitSvg, { rotation: 360, duration: 36, ease: 'none', transformOrigin: '50% 50%' }, 0)
      amb.to(tiles[0]!, { y: -6, duration: 3.0, yoyo: true, repeat: 11, ease: 'sine.inOut' }, 0)
      amb.to(tiles[1]!, { y: 5, duration: 3.6, yoyo: true, repeat: 9, ease: 'sine.inOut' }, 0)
      amb.to(tiles[2]!, { y: -4, duration: 4.5, yoyo: true, repeat: 7, ease: 'sine.inOut' }, 0)
      return amb
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
