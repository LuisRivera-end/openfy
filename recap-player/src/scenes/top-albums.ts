import gsap from 'gsap'
import { formatMinutes } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  buildRankRow,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createTopAlbumsScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-top-albums rc-ranked-scene')

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.topAlbumsTitle'),
    i18n.t('recap.story.topAlbumsSub'),
  )

  const lead = summary.top.albums[0] ?? null
  const maxMs = Math.max(1, ...summary.top.albums.slice(0, 5).map(a => a.listenedMs))

  let heroCard: HTMLElement | null = null
  let discTrack: HTMLElement | null = null
  let discSpinner: HTMLElement | null = null

  if (lead) {
    heroCard = el('div', 'rc-hero-card rc-album-hero')
    const sleeveWrap = el('div', 'rc-album-sleeve-wrap')

    // Separate slide wrapper (`x`) from spinning vinyl (`rotation`) so ambient rotation never conflicts with entrance.
    discTrack = el('div', 'rc-album-disc-track')
    discTrack.setAttribute('aria-hidden', 'true')
    discSpinner = el('div', 'rc-album-disc')
    discSpinner.appendChild(el('span', 'rc-vinyl-label rc-vinyl-label-sm'))
    discTrack.appendChild(discSpinner)

    const sleeve = el('div', 'rc-album-sleeve')
    appendArtwork(sleeve, ctx, lead.artwork, lead.name, 512)
    sleeveWrap.append(discTrack, sleeve)

    const info = el('div', 'rc-hero-card-info')
    info.append(
      el('span', 'rc-hero-rank-badge', i18n.t('recap.meta.rankBadge', { rank: 1 })),
      el('h2', undefined, lead.name),
      el('p', undefined, lead.subtitle),
      el(
        'span',
        'rc-hero-card-metric',
        `${i18n.t('recap.meta.minuteShort', { count: formatMinutes(lead.listenedMs, locale) })} · ${i18n.t('recap.meta.playShort', { count: lead.plays.toLocaleString(locale) })}`,
      ),
    )
    heroCard.append(sleeveWrap, info)
  }

  const list = el('ol', 'rc-rank-list')
  list.setAttribute('start', '2')
  const items: HTMLLIElement[] = []
  const bars: Array<{ node: HTMLElement; target: number }> = []

  summary.top.albums.slice(1, 5).forEach((album, idx) => {
    const row = buildRankRow(ctx, {
      rank: idx + 2,
      artwork: album.artwork,
      title: album.name,
      subtitle: album.subtitle,
      valueTop: i18n.t('recap.meta.minuteShort', { count: formatMinutes(album.listenedMs, locale) }),
      valueSub: i18n.t('recap.meta.playShort', { count: album.plays.toLocaleString(locale) }),
      ratio: album.listenedMs / maxMs,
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
    if (discTrack) gsap.set(discTrack, { x: 0, autoAlpha: 1 })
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
          { autoAlpha: 1, scale: 1, y: 0, duration: 0.5, ease: 'power3.out' },
          0.12,
        )
      }
      if (discTrack) {
        tl.fromTo(
          discTrack,
          { x: -34, autoAlpha: 0 },
          { x: 0, autoAlpha: 1, duration: 0.68, ease: 'expo.out' },
          0.26,
        )
      }
      if (items.length) {
        tl.fromTo(
          items,
          { autoAlpha: 0, x: -16, y: 10 },
          { autoAlpha: 1, x: 0, y: 0, duration: 0.42, stagger: 0.075, ease: 'power3.out' },
          0.32,
        )
      }
      bars.forEach((b, idx) => {
        tl.fromTo(
          b.node,
          { scaleX: 0 },
          { scaleX: b.target, duration: 0.58, ease: 'power4.out', transformOrigin: 'left center' },
          0.44 + idx * 0.075,
        )
      })
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced || !discSpinner) return null
      return gsap.to(discSpinner, { rotation: 360, duration: 12, repeat: -1, ease: 'none' })
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
