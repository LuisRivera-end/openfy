import gsap from 'gsap'
import { formatHourLabel, formatMinutes, formatPeriodLabel, formatPeriodLower } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  collectRawCovers,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createSummaryScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-summary')

  const periodLower = formatPeriodLower(summary.periodId, locale)
  const periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, i18n.t)
  const { head, title, sub } = buildHead(
    i18n.t('recap.story.summaryTitle', { period: periodLower }),
    i18n.t('recap.story.summarySub'),
  )

  const card = el('article', 'rc-poster-card')
  card.setAttribute('aria-label', i18n.t('recap.story.summaryCardTitle'))

  // Diagonal GPU specular sheen passing over the collectible poster card.
  const sheen = el('div', 'rc-poster-sheen')
  sheen.setAttribute('aria-hidden', 'true')
  card.appendChild(sheen)

  const top = el('div', 'rc-poster-top')
  const totalWrap = el('div', 'rc-poster-total')
  totalWrap.append(
    el('strong', undefined, formatMinutes(summary.totals.listenedMs, locale)),
    el('span', undefined, i18n.t('recap.sections.minutesListened')),
  )

  const coversGrid = el('div', 'rc-poster-covers')
  coversGrid.setAttribute('aria-hidden', 'true')
  const rawPool = collectRawCovers(summary, 4)
  for (let i = 0; i < 4; i++) {
    const item = el('div', 'rc-poster-cover-item')
    appendArtwork(item, ctx, rawPool[i] ?? null, '', 128)
    coversGrid.appendChild(item)
  }
  top.append(totalWrap, coversGrid)

  const topTrack = summary.top.tracks[0] ?? null
  const topGenre = summary.top.genres[0] ?? null
  const topAlbum = summary.top.albums[0] ?? null

  const kvGrid = el('div', 'rc-poster-grid')
  const kvPairs: Array<{ label: string; value: string; tabular?: boolean }> = [
    { label: i18n.t('recap.story.summaryTopTrack'), value: topTrack?.title ?? '—' },
    { label: i18n.t('recap.story.summaryTopArtist'), value: summary.top.artists[0]?.name ?? '—' },
    {
      label: topGenre ? i18n.t('recap.story.summaryTopGenre') : i18n.t('recap.story.summaryTopAlbum'),
      value: topGenre?.name ?? topAlbum?.name ?? '—',
    },
    {
      label: i18n.t('recap.story.summaryFavHour'),
      value: summary.habits.favoriteHour !== null ? formatHourLabel(summary.habits.favoriteHour) : '—',
      tabular: true,
    },
    {
      label: i18n.t('recap.story.summaryStreak'),
      value: i18n.tp('recap.meta.day', summary.habits.longestStreak?.days ?? 0),
      tabular: true,
    },
    {
      label: i18n.t('recap.story.summaryNewTracks'),
      value: summary.discoveries.newTracks.toLocaleString(locale),
      tabular: true,
    },
  ]

  kvPairs.forEach((entry) => {
    const kv = el('div', 'rc-poster-kv')
    kv.append(
      el('span', undefined, entry.label),
      el('strong', entry.tabular ? 'rc-tabular' : undefined, entry.value),
    )
    kvGrid.appendChild(kv)
  })

  const footer = el('div', 'rc-poster-footer')
  footer.append(el('strong', 'rc-poster-brand', 'Openfy'), el('span', undefined, periodLabel))

  card.append(top, kvGrid, footer)

  // Action buttons stack wired to host actions.
  const actions = el('div', 'rc-actions-stack')
  const shareBtn = el('button', 'rc-btn rc-btn-primary rc-summary-share-btn', i18n.t('recap.actions.share'))
  shareBtn.type = 'button'
  shareBtn.dataset.rcAction = 'share'
  shareBtn.addEventListener('click', (e) => {
    e.stopPropagation()
    ctx.onAction('share')
  })

  const doneBtn = el('button', 'rc-btn rc-btn-secondary rc-summary-done-btn', i18n.t('recap.actions.viewSummary'))
  doneBtn.type = 'button'
  doneBtn.dataset.rcAction = 'done'
  doneBtn.addEventListener('click', (e) => {
    e.stopPropagation()
    ctx.onAction('done')
  })

  actions.append(shareBtn, doneBtn)
  root.append(head, card, actions)

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(card, { autoAlpha: 1, scale: 1, y: 0, rotationX: 0 })
    gsap.set(sheen, { autoAlpha: 0, xPercent: 180 })
    gsap.set([shareBtn, doneBtn], { autoAlpha: 1, y: 0 })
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
      tl.fromTo(
        card,
        { autoAlpha: 0, scale: 0.92, y: 24, rotationX: 8 },
        { autoAlpha: 1, scale: 1, y: 0, rotationX: 0, duration: 0.64, ease: 'expo.out' },
        0.1,
      )
      // Single tasteful GPU specular sweep over the poster card.
      tl.fromTo(
        sheen,
        { xPercent: -140, autoAlpha: 0.55 },
        { xPercent: 180, autoAlpha: 0, duration: 1.05, ease: 'power2.inOut' },
        0.48,
      )
      tl.fromTo(
        [shareBtn, doneBtn],
        { autoAlpha: 0, y: 14 },
        { autoAlpha: 1, y: 0, duration: 0.4, stagger: 0.08, ease: 'power3.out' },
        0.38,
      )
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
