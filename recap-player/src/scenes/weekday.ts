import gsap from 'gsap'
import { formatMinutesText, minutesFromMs } from '../core/format'
import {
  buildDefaultExit,
  buildHead,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createWeekdayScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-weekday')

  const weekdaysMs = Array.from({ length: 7 }, (_, i) => summary.habits.weekdays[i] ?? 0)
  const weekdayMins = weekdaysMs.map(ms => minutesFromMs(ms))
  const favWeekday = summary.habits.favoriteWeekday ?? 0
  const maxMins = Math.max(1, ...weekdayMins)

  const sorted = weekdaysMs
    .map((ms, index) => ({ index, ms }))
    .sort((a, b) => b.ms - a.ms)
  const second = sorted[1] && sorted[1].ms > 0 ? sorted[1] : null

  const subText = second
    ? i18n.t('recap.story.weekdaySub', {
      minutes: formatMinutesText(weekdayMins[favWeekday] ?? 0, locale, i18n.tp),
      weekday: i18n.t(`recap.weekdays.full${favWeekday}`),
      second: i18n.t(`recap.weekdays.full${second.index}`),
    })
    : i18n.t('recap.story.weekdaySubSingle', {
      minutes: formatMinutesText(weekdayMins[favWeekday] ?? 0, locale, i18n.tp),
      weekday: i18n.t(`recap.weekdays.full${favWeekday}`),
    })

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.weekdayTitle', { weekday: i18n.t(`recap.weekdays.plural${favWeekday}`) }),
    subText,
  )

  const chartCard = el('div', 'rc-weekday-chart')
  chartCard.setAttribute('role', 'img')
  chartCard.setAttribute(
    'aria-label',
    i18n.t('recap.sections.weekdayChartAria', {
      summary: weekdayMins.map((m, i) => `${i18n.t(`recap.weekdays.full${i}`)} ${m}`).join(', '),
    }),
  )

  const barsGrid = el('div', 'rc-weekday-bars')
  const bars: HTMLElement[] = []
  const values: HTMLElement[] = []
  const labels: HTMLElement[] = []

  weekdayMins.forEach((mins, day) => {
    const isPeak = day === favWeekday
    const col = el('div', isPeak ? 'rc-weekday-col is-peak' : 'rc-weekday-col')
    const val = el('span', 'rc-weekday-val', mins.toLocaleString(locale))
    const wrap = el('div', 'rc-weekday-bar-wrap')
    const bar = el('div', 'rc-weekday-bar')
    const pctHeight = mins > 0 ? Math.max(8, (mins / maxMins) * 100) : 4
    // Static layout height; motion strictly animates scaleY from bottom center.
    bar.style.height = `${pctHeight.toFixed(1)}%`
    wrap.appendChild(bar)
    const label = el('span', 'rc-weekday-label', i18n.t(`recap.weekdays.short${day}`))

    col.append(val, wrap, label)
    barsGrid.appendChild(col)
    bars.push(bar)
    values.push(val)
    labels.push(label)
  })

  chartCard.appendChild(barsGrid)
  root.append(head, chartCard)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(chartCard, { autoAlpha: 1, y: 0 })
    gsap.set(bars, { scaleY: 1, transformOrigin: 'bottom center' })
    gsap.set(values, { autoAlpha: 1, y: 0 })
    gsap.set(labels, { autoAlpha: 1, y: 0 })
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
      tl.fromTo(chartCard, { autoAlpha: 0, y: 18 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power3.out' }, 0.14)
      tl.fromTo(
        bars,
        { scaleY: 0 },
        { scaleY: 1, duration: 0.62, stagger: 0.055, ease: 'power4.out', transformOrigin: 'bottom center' },
        0.22,
      )
      tl.fromTo(
        values,
        { autoAlpha: 0, y: 8 },
        { autoAlpha: 1, y: 0, duration: 0.3, stagger: 0.055, ease: 'power2.out' },
        0.48,
      )
      tl.fromTo(
        labels,
        { autoAlpha: 0, y: 6 },
        { autoAlpha: 1, y: 0, duration: 0.3, stagger: 0.04, ease: 'power2.out' },
        0.34,
      )
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
