import gsap from 'gsap'
import { formatMinutes, formatPeriodLower } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  buildRankRow,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createTopTracksScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-top-tracks rc-ranked-scene')

  // Multi-stop dynamic gradient background driven by setTrackGradient().
  const bgLayer = el('div', 'rc-tracks-bg')
  bgLayer.setAttribute('aria-hidden', 'true')
  const gradientEl = el('div', 'story-tracks-gradient')
  const veilEl = el('div', 'rc-tracks-veil')
  bgLayer.append(gradientEl, veilEl)

  const periodLower = formatPeriodLower(summary.periodId, locale)
  const { head, title, sub } = buildHead(
    i18n.t('recap.story.topTracksTitle', { count: summary.top.tracks.length }),
    i18n.t('recap.story.topTracksSub', { period: periodLower }),
  )

  const lead = summary.top.tracks[0] ?? null
  const maxMs = Math.max(1, ...summary.top.tracks.slice(0, 5).map(t => t.listenedMs))

  let heroCard: HTMLElement | null = null
  if (lead) {
    heroCard = el('div', 'rc-hero-card rc-track-hero')
    const art = el('div', 'rc-track-hero-art')
    appendArtwork(art, ctx, lead.artwork, lead.title, 128)
    const info = el('div', 'rc-hero-card-info')
    info.append(
      el('span', 'rc-hero-rank-badge', i18n.t('recap.meta.rankBadge', { rank: 1 })),
      el('h2', undefined, lead.title),
      el('p', undefined, lead.artist),
      el(
        'span',
        'rc-hero-card-metric',
        `${i18n.t('recap.meta.minuteShort', { count: formatMinutes(lead.listenedMs, locale) })} · ${i18n.t('recap.meta.playShort', { count: lead.plays.toLocaleString(locale) })}`,
      ),
    )
    heroCard.append(art, info)
  }

  const list = el('ol', 'rc-rank-list')
  list.setAttribute('start', '2')
  const items: HTMLLIElement[] = []
  const bars: Array<{ node: HTMLElement; target: number }> = []

  summary.top.tracks.slice(1, 5).forEach((track, idx) => {
    const ratio = track.listenedMs / maxMs
    const row = buildRankRow(ctx, {
      rank: idx + 2,
      artwork: track.artwork,
      title: track.title,
      subtitle: track.artist,
      valueTop: i18n.t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, locale) }),
      valueSub: i18n.t('recap.meta.playShort', { count: track.plays.toLocaleString(locale) }),
      ratio,
    })
    list.appendChild(row.item)
    items.push(row.item)
    if (row.barFill) {
      bars.push({ node: row.barFill, target: Number(row.barFill.dataset.targetScale ?? 1) })
    }
  })

  root.append(bgLayer, head)
  if (heroCard) root.appendChild(heroCard)
  root.appendChild(list)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    if (heroCard) gsap.set(heroCard, { autoAlpha: 1, scale: 1, y: 0 })
    gsap.set(items, { autoAlpha: 1, x: 0, y: 0 })
    bars.forEach(b => gsap.set(b.node, { scaleX: b.target, transformOrigin: 'left center' }))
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
        tl.fromTo(sub, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.36, ease: 'power2.out' }, 0.1)
      }
      if (heroCard) {
        tl.fromTo(
          heroCard,
          { autoAlpha: 0, scale: 0.94, y: 16 },
          { autoAlpha: 1, scale: 1, y: 0, duration: 0.54, ease: 'power3.out' },
          0.12,
        )
      }
      if (items.length) {
        tl.fromTo(
          items,
          { autoAlpha: 0, x: -18, y: 10 },
          { autoAlpha: 1, x: 0, y: 0, duration: 0.44, stagger: 0.075, ease: 'power3.out' },
          0.28,
        )
      }
      bars.forEach((b, idx) => {
        tl.fromTo(
          b.node,
          { scaleX: 0 },
          { scaleX: b.target, duration: 0.6, ease: 'power4.out', transformOrigin: 'left center' },
          0.42 + idx * 0.075,
        )
      })
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced) return null
      return gsap.fromTo(
        gradientEl,
        { yPercent: -2.5, scale: 1.04 },
        { yPercent: 2.5, scale: 1.08, duration: 14, yoyo: true, repeat: -1, ease: 'sine.inOut' },
      )
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
    setTrackGradient(cssGradient: string): void {
      if (cssGradient) {
        gradientEl.style.background = cssGradient
      }
    },
  }
}
