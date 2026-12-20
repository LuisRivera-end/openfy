import gsap from 'gsap'
import { formatMinutes } from '../core/format'
import {
  addCounterTween,
  buildCounterText,
  buildDefaultExit,
  buildHead,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createTopGenresScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-top-genres')
  const genres = summary.top.genres.slice(0, 5)
  const topGenre = genres[0] ?? null

  if (!topGenre) {
    const { head } = buildHead(i18n.t('recap.sections.genres'))
    root.appendChild(head)
    return {
      root,
      buildEnter: () => {},
      applySettled: () => gsap.set(root, { autoAlpha: 1 }),
    }
  }

  const totalGenreMs = summary.top.genres.reduce((acc, g) => acc + g.listenedMs, 0)
  const maxGenreMs = Math.max(1, ...genres.map(g => g.listenedMs))
  const topPct = totalGenreMs > 0 ? Math.round((topGenre.listenedMs / totalGenreMs) * 100) : 0

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.topGenresTitle', { genre: topGenre.name }),
    i18n.t('recap.story.topGenresSub', { pct: topPct }),
  )

  // Oversized percentage callout for the dominant genre.
  const pctBand = el('div', 'rc-genre-pct-band')
  const pctNum = el('p', 'rc-hero-number rc-genre-pct')
  const pctCounter = buildCounterText(`${topPct}%`, `${topPct}%`)
  pctNum.appendChild(pctCounter.wrapper)
  const pctCaption = el('span', 'rc-genre-pct-label', topGenre.name)
  pctBand.append(pctNum, pctCaption)

  // 5 horizontal EQ-style bars animated strictly with scaleX.
  const barsCard = el('div', 'rc-genre-bars')
  barsCard.setAttribute('role', 'list')
  barsCard.setAttribute('aria-label', i18n.t('recap.sections.genres'))

  const rows: HTMLElement[] = []
  const fills: Array<{ node: HTMLElement; ratio: number }> = []

  genres.forEach((genre, idx) => {
    const row = el('div', idx === 0 ? 'rc-genre-row is-first' : 'rc-genre-row')
    row.setAttribute('role', 'listitem')

    const rowHead = el('div', 'rc-genre-row-head')
    rowHead.append(
      el('strong', undefined, `${idx + 1}. ${genre.name}`),
      el('span', undefined, i18n.t('recap.meta.minuteShort', { count: formatMinutes(genre.listenedMs, locale) })),
    )

    const track = el('div', 'rc-genre-track')
    const ratio = Math.max(0.06, Math.min(1, genre.listenedMs / maxGenreMs))
    const fill = el('div', 'rc-genre-fill')
    fill.style.transform = `scaleX(${ratio.toFixed(4)})`
    track.appendChild(fill)

    row.append(rowHead, track)
    barsCard.appendChild(row)
    rows.push(row)
    fills.push({ node: fill, ratio })
  })

  root.append(head, pctBand, barsCard)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(pctBand, { autoAlpha: 1, scale: 1, y: 0 })
    pctCounter.anim.textContent = `${topPct}%`
    gsap.set(barsCard, { autoAlpha: 1, y: 0 })
    gsap.set(rows, { autoAlpha: 1, x: 0 })
    fills.forEach(f => gsap.set(f.node, { scaleX: f.ratio, transformOrigin: 'left center' }))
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
        tl.fromTo(sub, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power2.out' }, 0.1)
      }
      tl.fromTo(
        pctBand,
        { autoAlpha: 0, scale: 0.9, y: 14 },
        { autoAlpha: 1, scale: 1, y: 0, duration: 0.54, ease: 'expo.out' },
        0.12,
      )
      addCounterTween(tl, pctCounter.anim, topPct, v => `${v}%`, 0.78, 0.14, { fromZero: true, ease: 'power4.out' })
      tl.fromTo(barsCard, { autoAlpha: 0, y: 18 }, { autoAlpha: 1, y: 0, duration: 0.42, ease: 'power3.out' }, 0.2)
      tl.fromTo(rows, { autoAlpha: 0, x: -12 }, { autoAlpha: 1, x: 0, duration: 0.36, stagger: 0.065, ease: 'power2.out' }, 0.24)
      fills.forEach((f, idx) => {
        tl.fromTo(
          f.node,
          { scaleX: 0 },
          { scaleX: f.ratio, duration: 0.7, ease: 'power4.out', transformOrigin: 'left center' },
          0.32 + idx * 0.07,
        )
      })
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
