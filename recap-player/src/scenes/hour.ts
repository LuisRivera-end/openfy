import gsap from 'gsap'
import { formatHourLabel, formatMinutesText, peakHourWindow } from '../core/format'
import {
  addCounterTween,
  buildCounterText,
  buildDefaultExit,
  buildHead,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createHourScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-hour')

  const hours = Array.from({ length: 24 }, (_, idx) => summary.habits.hours[idx] ?? 0)
  const favHour = summary.habits.favoriteHour ?? 0
  const favHourMinutes = hours[favHour] ?? 0
  const maxHourMinutes = Math.max(1, ...hours)
  const hourWin = peakHourWindow(hours, favHour)

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.hourTitle'),
    i18n.t('recap.story.hourSub', {
      start: hourWin.start,
      end: hourWin.end,
      minutes: formatMinutesText(hourWin.minutes, locale, i18n.tp),
    }),
  )

  const heroBlock = el('div', 'rc-hour-hero')
  const clockNum = el('p', 'rc-hero-number rc-hour-clock', formatHourLabel(favHour))

  const finalUnit = i18n.t('recap.story.hourUnit', {
    minutes: formatMinutesText(favHourMinutes, locale, i18n.tp),
  })
  const unitEl = el('p', 'rc-hero-unit rc-hour-unit')
  const unitCounter = buildCounterText(finalUnit, finalUnit)
  unitEl.appendChild(unitCounter.wrapper)
  heroBlock.append(clockNum, unitEl)

  // 24-bar circadian waveform chart.
  const chartCard = el('div', 'rc-hour-chart')
  chartCard.setAttribute('role', 'img')
  chartCard.setAttribute(
    'aria-label',
    i18n.t('recap.sections.hourChartAria', {
      hour: formatHourLabel(favHour),
      minutes: formatMinutesText(favHourMinutes, locale, i18n.tp),
    }),
  )

  const barsGrid = el('div', 'rc-hour-bars')
  const barNodes: Array<{ node: HTMLElement; targetOpacity: number }> = []

  hours.forEach((mins, h) => {
    const col = el('div', h === favHour ? 'rc-hour-col is-peak' : 'rc-hour-col')
    const bar = el('div', h === favHour ? 'rc-hour-bar is-peak' : 'rc-hour-bar')
    const pctHeight = mins > 0 ? Math.max(8, (mins / maxHourMinutes) * 100) : 4
    // Static layout height is set once; animation strictly drives scaleY on the GPU.
    bar.style.height = `${pctHeight.toFixed(1)}%`
    const targetOpacity = mins === 0 ? 0.34 : 1
    bar.style.opacity = String(targetOpacity)
    col.appendChild(bar)
    barsGrid.appendChild(col)
    barNodes.push({ node: bar, targetOpacity })
  })

  const axis = el('div', 'rc-hour-axis')
  const ticks = [0, 6, 12, 18, 23]
  if (!ticks.includes(favHour)) {
    ticks.push(favHour)
    ticks.sort((a, b) => a - b)
  }
  ticks.forEach((h) => {
    const tick = el('span', h === favHour ? 'is-peak' : undefined, `${h} h`)
    axis.appendChild(tick)
  })

  chartCard.append(barsGrid, axis)
  root.append(head, heroBlock, chartCard)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(clockNum, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    gsap.set(unitEl, { autoAlpha: 1, y: 0 })
    unitCounter.anim.textContent = finalUnit
    gsap.set(chartCard, { autoAlpha: 1, y: 0 })
    barNodes.forEach(b => gsap.set(b.node, { scaleY: 1, autoAlpha: b.targetOpacity, transformOrigin: 'bottom center' }))
  }

  return {
    root,
    buildEnter(tl: gsap.core.Timeline): void {
      tl.fromTo(
        title,
        { autoAlpha: 0, y: 12, clipPath: 'inset(0% 0% 100% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.44, ease: 'power3.out' },
        0,
      )
      if (sub) {
        tl.fromTo(sub, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power2.out' }, 0.1)
      }
      tl.fromTo(
        clockNum,
        { autoAlpha: 0, y: 22, clipPath: 'inset(100% 0% 0% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.56, ease: 'expo.out' },
        0.1,
      )
      tl.fromTo(unitEl, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power2.out' }, 0.24)
      addCounterTween(
        tl,
        unitCounter.anim,
        favHourMinutes,
        v => i18n.t('recap.story.hourUnit', { minutes: formatMinutesText(v, locale, i18n.tp) }),
        0.72,
        0.24,
        { ease: 'power4.out' },
      )
      tl.fromTo(chartCard, { autoAlpha: 0, y: 18 }, { autoAlpha: 1, y: 0, duration: 0.42, ease: 'power3.out' }, 0.22)
      barNodes.forEach((b, idx) => {
        tl.fromTo(
          b.node,
          { scaleY: 0, autoAlpha: 0.15 },
          { scaleY: 1, autoAlpha: b.targetOpacity, duration: 0.56, ease: 'power4.out', transformOrigin: 'bottom center' },
          0.3 + idx * 0.016,
        )
      })
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
