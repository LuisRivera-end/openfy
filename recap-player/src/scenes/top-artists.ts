import gsap from 'gsap'
import { formatMinutes } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  buildRankRow,
  el,
  svgEl,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createTopArtistsScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-top-artists rc-ranked-scene')

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.topArtistsTitleYear'),
    i18n.t('recap.story.topArtistsSub', {
      total: summary.totals.distinctArtists.toLocaleString(locale),
      count: summary.top.artists.length,
    }),
  )

  const lead = summary.top.artists[0] ?? null
  const maxMs = Math.max(1, ...summary.top.artists.slice(0, 5).map(a => a.listenedMs))

  let heroCard: HTMLElement | null = null
  let haloRing: SVGSVGElement | null = null
  if (lead) {
    heroCard = el('div', 'rc-hero-card rc-artist-hero')
    const picWrap = el('div', 'rc-artist-hero-wrap')
    const halo = svgEl('svg', { viewBox: '0 0 120 120', class: 'rc-artist-halo' })
    halo.setAttribute('aria-hidden', 'true')
    halo.append(
      svgEl('circle', { cx: 60, cy: 60, r: 56, class: 'rc-halo-dash' }),
      svgEl('circle', { cx: 60, cy: 60, r: 50, class: 'rc-halo-solid' }),
    )
    haloRing = halo

    const pic = el('div', 'rc-artist-hero-pic')
    appendArtwork(pic, ctx, lead.artwork, lead.name, 512, { circle: true, fallbackInitial: lead.name })
    picWrap.append(halo, pic)

    const info = el('div', 'rc-hero-card-info')
    info.append(
      el('span', 'rc-hero-rank-badge', i18n.t('recap.meta.rankBadge', { rank: 1 })),
      el('h2', undefined, lead.name),
      el(
        'span',
        'rc-hero-card-metric',
        `${i18n.t('recap.meta.minuteShort', { count: formatMinutes(lead.listenedMs, locale) })} · ${i18n.t('recap.meta.playShort', { count: lead.plays.toLocaleString(locale) })}`,
      ),
    )
    heroCard.append(picWrap, info)
  }

  const list = el('ol', 'rc-rank-list')
  list.setAttribute('start', '2')
  const items: HTMLLIElement[] = []
  const bars: Array<{ node: HTMLElement; target: number }> = []

  summary.top.artists.slice(1, 5).forEach((artist, idx) => {
    const row = buildRankRow(ctx, {
      rank: idx + 2,
      artwork: artist.artwork,
      title: artist.name,
      subtitle: i18n.t('recap.meta.playShort', { count: artist.plays.toLocaleString(locale) }),
      valueTop: i18n.t('recap.meta.minuteShort', { count: formatMinutes(artist.listenedMs, locale) }),
      ratio: artist.listenedMs / maxMs,
      circle: true,
      fallbackInitial: artist.name,
    })
    list.appendChild(row.item)
    items.push(row.item)
    if (row.barFill) {
      bars.push({ node: row.barFill, target: Number(row.barFill.dataset.targetScale ?? 1) })
    }
  })

  root.appendChild(head)
  if (heroCard) root.appendChild(heroCard)
  root.appendChild(list)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    if (heroCard) gsap.set(heroCard, { autoAlpha: 1, scale: 1, y: 0 })
    if (haloRing) gsap.set(haloRing, { autoAlpha: 0.85, scale: 1 })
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
          { autoAlpha: 1, scale: 1, y: 0, duration: 0.52, ease: 'power3.out' },
          0.12,
        )
      }
      if (haloRing) {
        tl.fromTo(
          haloRing,
          { autoAlpha: 0, scale: 0.72 },
          { autoAlpha: 0.85, scale: 1, duration: 0.65, ease: 'expo.out' },
          0.22,
        )
      }
      if (items.length) {
        tl.fromTo(
          items,
          { autoAlpha: 0, x: -16, y: 10 },
          { autoAlpha: 1, x: 0, y: 0, duration: 0.42, stagger: 0.075, ease: 'power3.out' },
          0.28,
        )
      }
      bars.forEach((b, idx) => {
        tl.fromTo(
          b.node,
          { scaleX: 0 },
          { scaleX: b.target, duration: 0.58, ease: 'power4.out', transformOrigin: 'left center' },
          0.42 + idx * 0.075,
        )
      })
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced || !haloRing) return null
      return gsap.to(haloRing, { rotation: 360, duration: 24, repeat: -1, ease: 'none', transformOrigin: '50% 50%' })
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
