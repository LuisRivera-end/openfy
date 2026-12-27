import gsap from 'gsap'
import { formatMinutes, formatPeriodLower } from '../core/format'
import {
  addCounterTween,
  buildCounterText,
  buildDefaultExit,
  buildHead,
  buildRankRow,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createDiscoveriesScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const root = el('section', 'rc-scene rc-scene-discoveries')
  const periodLower = formatPeriodLower(summary.periodId, locale)

  const { head, title, sub } = buildHead(
    i18n.t('recap.story.discoveriesTitle'),
    i18n.t('recap.story.discoveriesSub', { period: periodLower }),
  )

  const pair = el('div', 'rc-discovery-pair')
  const newTracksText = summary.discoveries.newTracks.toLocaleString(locale)
  const newArtistsText = summary.discoveries.newArtists.toLocaleString(locale)

  const tracksBox = el('div', 'rc-discovery-box')
  const tracksStrong = el('strong')
  const tracksCounter = buildCounterText(newTracksText, newTracksText)
  tracksStrong.appendChild(tracksCounter.wrapper)
  tracksBox.append(tracksStrong, el('span', undefined, i18n.t('recap.story.discoveriesNewSongs')))

  const artistsBox = el('div', 'rc-discovery-box')
  const artistsStrong = el('strong')
  const artistsCounter = buildCounterText(newArtistsText, newArtistsText)
  artistsStrong.appendChild(artistsCounter.wrapper)
  artistsBox.append(artistsStrong, el('span', undefined, i18n.t('recap.story.discoveriesNewArtists')))

  pair.append(tracksBox, artistsBox)
  root.append(head, pair)

  const topNew = summary.discoveries.topNew.slice(0, 3)
  let listWrap: HTMLElement | null = null
  const items: HTMLLIElement[] = []

  if (topNew.length) {
    listWrap = el('div', 'rc-discovery-list-wrap')
    listWrap.appendChild(
      el('p', 'rc-discovery-list-title', i18n.t('recap.story.discoveriesTopHeading', { count: summary.discoveries.topNew.length })),
    )
    const list = el('ol', 'rc-rank-list')
    topNew.forEach((track, idx) => {
      const row = buildRankRow(ctx, {
        rank: idx + 1,
        artwork: track.artwork,
        title: track.title,
        subtitle: track.artist,
        valueTop: i18n.t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, locale) }),
        valueSub: i18n.t('recap.meta.playShort', { count: track.plays.toLocaleString(locale) }),
        isFirst: idx === 0,
      })
      list.appendChild(row.item)
      items.push(row.item)
    })
    listWrap.appendChild(list)
    root.appendChild(listWrap)
  }

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set([tracksBox, artistsBox], { autoAlpha: 1, y: 0, scale: 1 })
    tracksCounter.anim.textContent = newTracksText
    artistsCounter.anim.textContent = newArtistsText
    if (listWrap) gsap.set(listWrap, { autoAlpha: 1, y: 0 })
    if (items.length) gsap.set(items, { autoAlpha: 1, x: 0, y: 0 })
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
        [tracksBox, artistsBox],
        { autoAlpha: 0, y: 18, scale: 0.94 },
        { autoAlpha: 1, y: 0, scale: 1, duration: 0.48, stagger: 0.09, ease: 'power3.out' },
        0.12,
      )
      addCounterTween(
        tl,
        tracksCounter.anim,
        summary.discoveries.newTracks,
        v => v.toLocaleString(locale),
        0.72,
        0.16,
        { ease: 'power4.out' },
      )
      addCounterTween(
        tl,
        artistsCounter.anim,
        summary.discoveries.newArtists,
        v => v.toLocaleString(locale),
        0.64,
        0.24,
        { ease: 'power4.out' },
      )
      if (listWrap) {
        tl.fromTo(listWrap, { autoAlpha: 0, y: 12 }, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power2.out' }, 0.34)
      }
      if (items.length) {
        tl.fromTo(
          items,
          { autoAlpha: 0, x: -16, y: 8 },
          { autoAlpha: 1, x: 0, y: 0, duration: 0.42, stagger: 0.085, ease: 'power3.out' },
          0.4,
        )
      }
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
  }
}
