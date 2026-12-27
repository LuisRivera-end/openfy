import gsap from 'gsap'
import { formatHoursMinutesParts, minutesFromMs } from '../core/format'
import {
  addCounterTween,
  buildCounterText,
  buildDefaultExit,
  buildHead,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createMinutesScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-minutes')

  const totalMinutes = minutesFromMs(summary.totals.listenedMs)
  const hoursParts = formatHoursMinutesParts(summary.totals.listenedMs, locale, i18n.tp)
  const subText = hoursParts.hasHours
    ? i18n.t('recap.story.minutesSubHours', { hours: hoursParts.hoursText, minutes: hoursParts.minutesText })
    : i18n.t('recap.story.minutesSubShort', { minutes: hoursParts.minutesText })

  const { head, title, sub } = buildHead(i18n.t('recap.story.minutesTitle'), subText)

  // Center kinetic counter stage with pulsing radial aura halo.
  const stage = el('div', 'rc-minutes-stage')
  const halo = el('div', 'rc-minutes-halo')
  halo.setAttribute('aria-hidden', 'true')
  const haloRing = el('div', 'rc-minutes-ring')
  haloRing.setAttribute('aria-hidden', 'true')

  const formattedTotal = totalMinutes.toLocaleString(locale)
  const heroNum = el('p', 'rc-hero-number rc-minutes-hero')
  const counter = buildCounterText(formattedTotal, formattedTotal)
  heroNum.appendChild(counter.wrapper)

  const rule = el('div', 'rc-minutes-rule')
  rule.setAttribute('aria-hidden', 'true')
  const unit = el('p', 'rc-hero-unit rc-minutes-unit', i18n.t('recap.sections.minutesListened'))

  stage.append(halo, haloRing, heroNum, rule, unit)

  // Three bottom metric cells with staggered reveals.
  const strip = el('div', 'rc-stat-strip')
  const metrics = [
    { value: summary.totals.plays.toLocaleString(locale), label: i18n.t('recap.sections.plays') },
    { value: summary.totals.distinctTracks.toLocaleString(locale), label: i18n.t('recap.sections.tracksShort') },
    { value: summary.totals.distinctArtists.toLocaleString(locale), label: i18n.t('recap.sections.artistsShort') },
  ]
  const cells = metrics.map((m) => {
    const cell = el('div', 'rc-stat-cell')
    cell.append(el('strong', undefined, m.value), el('span', undefined, m.label))
    strip.appendChild(cell)
    return cell
  })

  root.append(head, stage, strip)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(stage, { autoAlpha: 1, scale: 1, y: 0 })
    gsap.set(halo, { autoAlpha: 0.72, scale: 1 })
    gsap.set(haloRing, { autoAlpha: 0.45, scale: 1 })
    gsap.set(heroNum, { autoAlpha: 1, scale: 1 })
    gsap.set(rule, { scaleX: 1, autoAlpha: 1 })
    gsap.set(unit, { autoAlpha: 1, y: 0 })
    gsap.set(cells, { autoAlpha: 1, y: 0 })
    counter.anim.textContent = formattedTotal
  }

  return {
    root,
    buildEnter(tl: gsap.core.Timeline): void {
      tl.fromTo(
        title,
        { autoAlpha: 0, y: 14, clipPath: 'inset(0% 0% 100% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.48, ease: 'power3.out' },
        0,
      )
      if (sub) {
        tl.fromTo(
          sub,
          { autoAlpha: 0, y: 10 },
          { autoAlpha: 1, y: 0, duration: 0.42, ease: 'power2.out' },
          0.12,
        )
      }
      tl.fromTo(
        stage,
        { autoAlpha: 0, scale: 0.92, y: 18 },
        { autoAlpha: 1, scale: 1, y: 0, duration: 0.56, ease: 'power3.out' },
        0.08,
      )
      tl.fromTo(
        halo,
        { autoAlpha: 0, scale: 0.55 },
        { autoAlpha: 0.72, scale: 1, duration: 0.85, ease: 'power3.out' },
        0.1,
      )
      tl.fromTo(
        haloRing,
        { autoAlpha: 0, scale: 0.68 },
        { autoAlpha: 0.45, scale: 1, duration: 0.78, ease: 'expo.out' },
        0.16,
      )
      tl.fromTo(
        heroNum,
        { autoAlpha: 0, scale: 0.9 },
        { autoAlpha: 1, scale: 1, duration: 0.52, ease: 'power3.out' },
        0.14,
      )
      addCounterTween(
        tl,
        counter.anim,
        totalMinutes,
        v => v.toLocaleString(locale),
        0.92,
        0.14,
        { ease: 'power4.out' },
      )
      tl.fromTo(
        rule,
        { scaleX: 0, autoAlpha: 0 },
        { scaleX: 1, autoAlpha: 1, duration: 0.54, ease: 'expo.out', transformOrigin: 'left center' },
        0.38,
      )
      tl.fromTo(
        unit,
        { autoAlpha: 0, y: 10 },
        { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power2.out' },
        0.44,
      )
      tl.fromTo(
        cells,
        { autoAlpha: 0, y: 18 },
        { autoAlpha: 1, y: 0, duration: 0.44, stagger: 0.08, ease: 'power3.out' },
        0.54,
      )
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced) return null
      const amb = gsap.timeline({ repeat: -1, yoyo: true })
      amb.to(halo, { scale: 1.14, autoAlpha: 0.9, duration: 2.8, ease: 'sine.inOut' }, 0)
      amb.to(haloRing, { scale: 1.07, autoAlpha: 0.65, duration: 2.8, ease: 'sine.inOut' }, 0.2)
      return amb
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
