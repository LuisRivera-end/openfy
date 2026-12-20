import gsap from 'gsap'
import { formatMinutes, formatMinutesText, formatPeriodLower, minutesFromMs } from '../core/format'
import {
  appendArtwork,
  buildDefaultExit,
  buildHead,
  createMotionVideoSlot,
  el,
  type SceneContext,
  type SceneHandle,
} from './types'

export function createTopTrackScene(ctx: SceneContext): SceneHandle {
  const { summary, i18n, locale } = ctx
  const track = summary.top.tracks[0] ?? null
  const root = el('section', 'rc-scene rc-scene-top-track')

  if (!track) {
    const { head } = buildHead(i18n.t('recap.story.topTrackTitle'))
    root.appendChild(head)
    return {
      root,
      buildEnter: () => {},
      applySettled: () => gsap.set(root, { autoAlpha: 1 }),
    }
  }

  const periodLower = formatPeriodLower(summary.periodId, locale)
  const subText = track.plays > 0
    ? i18n.t('recap.story.topTrackSubPlays', {
      plays: i18n.tp('recap.meta.playFull', track.plays, { count: track.plays.toLocaleString(locale) }),
      period: periodLower,
    })
    : i18n.t('recap.story.topTrackSubMinutes', {
      minutes: formatMinutesText(minutesFromMs(track.listenedMs), locale, i18n.tp),
      period: periodLower,
    })

  const { head, title, sub } = buildHead(i18n.t('recap.story.topTrackTitle'), subText)

  // Hero artwork frame with floating #1 seal badge and Motion Art video slot.
  const artWrap = el('div', 'rc-top-track-wrap')
  const artHalo = el('div', 'rc-top-track-halo')
  artHalo.setAttribute('aria-hidden', 'true')
  const artFrame = el('div', 'rc-top-track-art')
  appendArtwork(artFrame, ctx, track.artwork, track.title, 512)
  const seal = el('span', 'rc-rank-seal', i18n.t('recap.meta.rankBadge', { rank: 1 }))
  artWrap.append(artHalo, artFrame, seal)

  const motionSlot = createMotionVideoSlot(artFrame, ctx.reduced)

  // Editorial masked title and metadata ribbon.
  const meta = el('div', 'rc-top-track-meta')
  const trackTitleWrap = el('div', 'rc-mask-line')
  const trackTitle = el('h2', 'rc-top-track-title', track.title)
  trackTitleWrap.appendChild(trackTitle)

  const artistEl = el('p', 'rc-top-track-artist', track.artist)
  const ribbon = el('div', 'rc-top-track-ribbon')
  const albumLabel = track.album
    ? i18n.t('recap.meta.albumPrefix', { album: track.album })
    : i18n.t('recap.meta.singleLabel')
  const albumSpan = el('span', 'rc-top-track-album', albumLabel)
  const minsStrong = el('strong', 'rc-top-track-mins', i18n.t('recap.meta.minuteShort', { count: formatMinutes(track.listenedMs, locale) }))
  ribbon.append(albumSpan, minsStrong)

  meta.append(trackTitleWrap, artistEl, ribbon)
  root.append(head, artWrap, meta)

  const trackKey = track.key
  let didSettle = false
  let motionRequested = false

  function notifySettled(animated: boolean): void {
    if (didSettle) return
    didSettle = true
    motionSlot.reveal(animated)
    ctx.onAction('settled', { slideId: 'topTrack', trackKey })
    if (!ctx.reduced && ctx.capabilities.motionArt && !motionRequested) {
      motionRequested = true
      ctx.onAction('requestMotionArt', { slideId: 'topTrack', trackKey })
    }
  }

  function applySettled(): void {
    gsap.set(root, { autoAlpha: 1, y: 0, scale: 1 })
    gsap.set(title, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    if (sub) gsap.set(sub, { autoAlpha: 1, y: 0 })
    gsap.set(artHalo, { autoAlpha: 0.65, scale: 1 })
    gsap.set(artFrame, { autoAlpha: 1, scale: 1, y: 0, clipPath: 'inset(0% round 24px)' })
    gsap.set(seal, { autoAlpha: 1, scale: 1, rotation: -6 })
    gsap.set(meta, { autoAlpha: 1, y: 0 })
    gsap.set(trackTitle, { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)' })
    gsap.set(artistEl, { autoAlpha: 1, y: 0 })
    gsap.set(ribbon, { autoAlpha: 1, y: 0 })
    notifySettled(false)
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
        tl.fromTo(sub, { autoAlpha: 0, y: 10 }, { autoAlpha: 1, y: 0, duration: 0.4, ease: 'power2.out' }, 0.1)
      }
      tl.fromTo(
        artHalo,
        { autoAlpha: 0, scale: 0.65 },
        { autoAlpha: 0.65, scale: 1, duration: 0.85, ease: 'power3.out' },
        0.08,
      )
      tl.fromTo(
        artFrame,
        { autoAlpha: 0, scale: 1.12, y: 20, clipPath: 'inset(10% round 28px)' },
        { autoAlpha: 1, scale: 1, y: 0, clipPath: 'inset(0% round 24px)', duration: 0.72, ease: 'expo.out' },
        0.08,
      )
      tl.fromTo(
        seal,
        { autoAlpha: 0, scale: 0.4, rotation: -32 },
        { autoAlpha: 1, scale: 1, rotation: -6, duration: 0.5, ease: 'back.out(1.7)' },
        0.38,
      )
      tl.fromTo(
        meta,
        { autoAlpha: 0, y: 18 },
        { autoAlpha: 1, y: 0, duration: 0.48, ease: 'power3.out' },
        0.32,
      )
      tl.fromTo(
        trackTitle,
        { autoAlpha: 0, y: 18, clipPath: 'inset(0% 0% 100% 0%)' },
        { autoAlpha: 1, y: 0, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.52, ease: 'power3.out' },
        0.38,
      )
      tl.fromTo(artistEl, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.36, ease: 'power2.out' }, 0.48)
      tl.fromTo(ribbon, { autoAlpha: 0, y: 8 }, { autoAlpha: 1, y: 0, duration: 0.38, ease: 'power2.out' }, 0.56)
      tl.eventCallback('onComplete', () => {
        notifySettled(true)
      })
    },
    buildAmbient(): gsap.core.Animation | null {
      if (ctx.reduced) return null
      const amb = gsap.timeline({ repeat: -1, yoyo: true })
      amb.to(artHalo, { scale: 1.09, autoAlpha: 0.85, duration: 3.1, ease: 'sine.inOut' }, 0)
      amb.to(seal, { rotation: -2, y: -3, duration: 2.6, ease: 'sine.inOut' }, 0)
      return amb
    },
    buildExit(tl: gsap.core.Timeline): void {
      buildDefaultExit(root, tl)
    },
    applySettled,
    setMotionArt(url: string | null): void {
      motionSlot.setUrl(url)
      if (didSettle && url) {
        motionSlot.reveal(!ctx.reduced)
      }
    },
    setPlaying(playing: boolean): void {
      motionSlot.setPlaying(playing)
    },
    dispose(): void {
      motionSlot.dispose()
    },
  }
}
