import gsap from 'gsap'
import {
  capitalizeFirst,
  formatDayMonth,
  formatMinutes,
  formatPeriodLabel,
  formatStreakSpan,
  streakCalendarMonth,
} from '../core/format'
import {
  addCounterTween,
  buildCounterText,
  buildDefaultExit,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createStreakScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-streak')

  const streakInfo = summary.habits.longestStreak
  const biggestDay = summary.habits.biggestDay
  const streakDays = streakInfo?.days ?? 0
  const cal = streakCalendarMonth(summary)
  const calTitle = capitalizeFirst(
    formatPeriodLabel(`${cal.year}-${String(cal.month).padStart(2, '0')}`, false, locale, i18n.t),
    locale,
  )

  // Head with giant streak numeral above title.
  const head = el('div', 'story-head rc-streak-head')
  const heroNum = el('p', 'rc-hero-number rc-streak-hero')
  const finalDaysText = i18n.tp('recap.meta.day', streakDays)
  const daysCounter = buildCounterText(finalDaysText, finalDaysText)
  heroNum.appendChild(daysCounter.wrapper)
  const title = el('h1', 'story-title', i18n.t('recap.story.streakTitle'))
  head.append(heroNum, title)

  let sub: HTMLParagraphElement | null = null
  if (streakInfo) {
    sub = el('p', 'rc-story-sub', i18n.t('recap.story.streakSub', formatStreakSpan(streakInfo.from, streakInfo.to, locale)))
    head.appendChild(sub)
  }

  // Monthly calendar where streak days ignite in domino sequence.
  const calendar = el('div', 'rc-streak-calendar')
  calendar.setAttribute('role', 'group')
  calendar.setAttribute(
    'aria-label',
    streakInfo
      ? i18n.t('recap.story.streakCalendarAria', {
        period: calTitle,
        ...formatStreakSpan(streakInfo.from, streakInfo.to, locale),
      })
      : calTitle,
  )

  const calHead = el('div', 'rc-streak-cal-head')
  const countLabel = summary.kind === 'month'
    ? i18n.t('recap.meta.ofTotalDays', { active: summary.totals.activeDays, total: cal.count })
    : i18n.tp('recap.meta.activeDay', summary.totals.activeDays)
  calHead.append(el('span', undefined, calTitle), el('span', 'rc-tabular', countLabel))

  const grid = el('div', 'rc-streak-grid')
  const streakCells: HTMLElement[] = []
  let biggestCell: HTMLElement | null = null

  for (let day = 1; day <= cal.count; day++) {
    const iso = `${cal.year}-${String(cal.month).padStart(2, '0')}-${String(day).padStart(2, '0')}`
    const inStreak = Boolean(streakInfo && iso >= streakInfo.from && iso <= streakInfo.to)
    const isBiggest = biggestDay?.day === iso
    const classes = ['rc-streak-day']
    if (inStreak) classes.push('is-streak')
    if (isBiggest) classes.push('is-biggest')
    const cell = el('span', classes.join(' '), String(day))
    grid.appendChild(cell)
    if (inStreak) streakCells.push(cell)
    if (isBiggest) biggestCell = cell
  }

  calendar.append(calHead, grid)

  // Bottom «Tu día más largo» highlight band.
  let biggestBand: HTMLElement | null = null
  if (biggestDay) {
    const biggestInStreak = Boolean(
      streakInfo && biggestDay.day >= streakInfo.from && biggestDay.day <= streakInfo.to,
    )
    const biggestWeekday = capitalizeFirst(
      i18n.t(`recap.weekdays.full${new Date(`${biggestDay.day}T12:00:00Z`).getUTCDay()}`),
      locale,
    )
    biggestBand = el('div', 'rc-biggest-day-band')
    const bandCopy = el('div', 'rc-biggest-day-copy')
    bandCopy.append(
      el('strong', undefined, i18n.t('recap.story.streakBiggestTitle', { date: formatDayMonth(biggestDay.day, locale) })),
      el(
        'span',
        undefined,
        biggestInStreak
          ? i18n.t('recap.story.streakBiggestSubInStreak', { weekday: biggestWeekday })
          : i18n.t('recap.story.streakBiggestSub', { weekday: biggestWeekday }),
      ),
    )
    const bandMins = el(
      'span',
      'rc-biggest-day-mins',
      i18n.t('recap.meta.minuteShort', { count: formatMinutes(biggestDay.listenedMs, locale) }),
    )
    biggestBand.append(bandCopy, bandMins)
  }

  root.append(head, calendar)
  if (biggestBand) root.appendChild(biggestBand)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(heroNum, { autoAlpha: 1, scale: 1 })
    daysCounter.anim.textContent = finalDaysText
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(calendar, { autoAlpha: 1, y: 0 })
    if (streakCells.length) gsap.set(streakCells, { scale: 1, autoAlpha: 1 })
    if (biggestCell) gsap.set(biggestCell, { scale: 1, autoAlpha: 1 })
    if (biggestBand) gsap.set(biggestBand, { autoAlpha: 1, y: 0 })
  }

  return {
    root,
    buildEnter(tl: gsap.core.Timeline): void {
      tl.fromTo(heroNum, { autoAlpha: 0, scale: 0.86 }, { autoAlpha: 1, scale: 1, duration: 0.5, ease: 'expo.out' }, 0)
      addCounterTween(
        tl,
        daysCounter.anim,
        streakDays,
        v => i18n.tp('recap.meta.day', v),
        0.62,
        0.04,
        { fromOne: true, ease: 'power4.out' },
      )
      tl.fromTo(
        title,
        { autoAlpha: 0, y: 12, clipPath: 'inset(0% 0% 100% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.44, ease: 'power3.out' },
        0.08,
      )
      if (sub) {
        tl.fromTo(sub, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.36, ease: 'power2.out' }, 0.16)
      }
      tl.fromTo(calendar, { autoAlpha: 0, y: 16 }, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power3.out' }, 0.18)
      if (streakCells.length) {
        tl.fromTo(
          streakCells,
          { scale: 0.72, autoAlpha: 0.25 },
          { scale: 1, autoAlpha: 1, duration: 0.28, stagger: 0.028, ease: 'back.out(1.6)' },
          0.3,
        )
      }
      if (biggestCell) {
        tl.fromTo(
          biggestCell,
          { scale: 0.8 },
          { scale: 1.08, duration: 0.26, yoyo: true, repeat: 1, ease: 'power2.out', immediateRender: false },
          0.3 + Math.min(streakCells.length, 16) * 0.028,
        )
      }
      if (biggestBand) {
        tl.fromTo(
          biggestBand,
          { autoAlpha: 0, y: 18 },
          { autoAlpha: 1, y: 0, duration: 0.44, ease: 'power3.out' },
          0.66,
        )
      }
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced || !biggestCell) return null
      return gsap.to(biggestCell, { scale: 1.09, duration: 1.4, yoyo: true, repeat: -1, ease: 'sine.inOut' })
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
