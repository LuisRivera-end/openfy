import type { RecapSummary } from '../../../shared/types/recap'
import {
  formatDateRange,
  formatHourLabel,
  formatMinutesText,
  formatPeriodLower,
  minutesFromMs,
  parsePeriodParts,
  type RecapSlideSpec,
} from '../core/format'
import { createDiscoveriesScene } from './discoveries'
import { createHourScene } from './hour'
import { createIntroScene } from './intro'
import { createMinutesScene } from './minutes'
import { createSpotlightScene } from './spotlight'
import { createSummaryScene } from './summary'
import { createStreakScene } from './streak'
import { createTopAlbumsScene } from './top-albums'
import { createTopArtistsScene } from './top-artists'
import { createTopGenresScene } from './top-genres'
import { createTopTrackScene } from './top-track'
import { createTopTracksScene } from './top-tracks'
import { createWeekdayScene } from './weekday'
import type { SceneContext, SceneFactory, SceneHandle, SceneI18n } from './types'

export type { SceneContext, SceneFactory, SceneHandle, SceneI18n } from './types'

const SCENE_FACTORIES: Record<RecapSlideSpec['id'], SceneFactory> = {
  intro: createIntroScene,
  minutes: createMinutesScene,
  topTrack: createTopTrackScene,
  topTracks: createTopTracksScene,
  topArtist: createSpotlightScene,
  topArtists: createTopArtistsScene,
  topAlbum: createSpotlightScene,
  topAlbums: createTopAlbumsScene,
  topGenres: createTopGenresScene,
  hour: createHourScene,
  weekday: createWeekdayScene,
  streak: createStreakScene,
  discoveries: createDiscoveriesScene,
  summary: createSummaryScene,
}

/** Instantiates the cinematic scene matching `ctx.slide.id`. */
export function createScene(ctx: SceneContext): SceneHandle {
  const factory = SCENE_FACTORIES[ctx.slide.id] ?? createIntroScene
  return factory(ctx)
}

/** Builds the localized live-region announcement text for screen readers. */
export function buildSlideAnnouncement(
  summary: RecapSummary,
  slide: RecapSlideSpec,
  i18n: SceneI18n & { locale?: 'es-MX' | 'en-US' },
): string {
  const locale = i18n.locale ?? 'es-MX'
  const { t, tp } = i18n
  const id = slide.id
  const topTrack = summary.top.tracks[0] ?? null
  const topGenre = summary.top.genres[0] ?? null

  if (id === 'intro') {
    const parts = parsePeriodParts(summary.periodId)
    const introTitle = summary.partial
      ? t('recap.story.introTitleYearPartial', { year: parts.year })
      : t('recap.story.introTitleYear', { year: parts.year })
    return `${introTitle}. ${formatDateRange(summary.from, summary.to, locale)}`
  }
  if (id === 'minutes') {
    return `${t('recap.story.minutesTitle')}: ${formatMinutesText(minutesFromMs(summary.totals.listenedMs), locale, tp)}`
  }
  if (id === 'topTrack' && topTrack) {
    return `${t('recap.story.topTrackTitle')}: ${topTrack.title}, ${topTrack.artist}`
  }
  if (id === 'topTracks') {
    return `${t('recap.story.topTracksTitle', { count: summary.top.tracks.length })}: ${topTrack?.title ?? ''}`
  }
  if (id === 'topArtist') {
    return `${t('recap.story.topArtistTitle')}: ${summary.top.artists[0]?.name ?? ''}`
  }
  if (id === 'topArtists') {
    return `${t('recap.story.topArtistsTitleYear')}: ${summary.top.artists[0]?.name ?? ''}`
  }
  if (id === 'topAlbum') {
    return `${t('recap.story.topAlbumTitle')}: ${summary.top.albums[0]?.name ?? ''}`
  }
  if (id === 'topAlbums') {
    return `${t('recap.story.topAlbumsTitle')}: ${summary.top.albums[0]?.name ?? ''}`
  }
  if (id === 'topGenres' && topGenre) {
    return t('recap.story.topGenresTitle', { genre: topGenre.name })
  }
  if (id === 'hour') {
    return `${t('recap.story.hourTitle')}: ${formatHourLabel(summary.habits.favoriteHour ?? 0)}`
  }
  if (id === 'weekday') {
    return t('recap.story.weekdayTitle', { weekday: t(`recap.weekdays.plural${summary.habits.favoriteWeekday ?? 0}`) })
  }
  if (id === 'streak') {
    return `${t('recap.story.streakTitle')}: ${tp('recap.meta.day', summary.habits.longestStreak?.days ?? 0)}`
  }
  if (id === 'discoveries') {
    const h = summary.highlight
    if (h) {
      const song = h.track.title + ' · ' + h.track.artist
      if (h.kind === 'loop') return locale === 'en-US'
        ? 'On repeat · ' + song + ' · ' + h.plays + ' times in a row'
        : 'Tu canción en bucle · ' + song + ' · ' + h.plays + ' veces seguidas'
      return locale === 'en-US'
        ? 'Your biggest obsession · ' + song + ' · From ' + h.previousPlays + ' to ' + h.plays + ' plays in a week'
        : 'Tu mayor obsesión · ' + song + ' · De ' + h.previousPlays + ' a ' + h.plays + ' reproducciones en una semana'
    }
    const count = summary.discoveries.newTracks
    const unit = count === 1 ? (locale === 'en-US' ? 'new song' : 'canción nueva') : t('recap.story.discoveriesNewSongs')
    const title = t('recap.story.discoveriesTitle')
    return title + ' · ' + count + ' ' + unit
  }
  return t('recap.story.summaryTitle', { period: formatPeriodLower(summary.periodId, locale) })
}
