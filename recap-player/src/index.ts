import './styles/fonts-web.css'
import './styles/recap-cinema.css'

export {
  mountRecapPlayer,
  type RecapPlayerController,
  type RecapPlayerState,
} from './engine/director'

export {
  createRecapI18n,
  isRecapLocale,
  type RecapI18n,
  type RecapLocale,
  type RecapTranslationParams,
} from './core/i18n'

export {
  RECAP_BRIDGE_PROTOCOL,
  isHostMessage,
  isPlayerMessage,
  type RecapArtworkSize,
  type RecapCapabilities,
  type RecapCloseReason,
  type RecapCommand,
  type RecapHostAdapter,
  type RecapHostToPlayerMessage,
  type RecapInitPayload,
  type RecapPauseReason,
  type RecapPlatform,
  type RecapPlayerToHostMessage,
  type RecapSafeAreaInsets,
} from './bridge/protocol'

export {
  blobToBase64,
  renderStorySlideCardBlob,
  renderSummaryCardBlob,
  shareOrDownloadPng,
  type ArtworkResolver,
  type RecapCardContext,
  type RecapPluralTranslator,
  type RecapTranslator,
} from './share/card-renderer'

export {
  buildStorySlides,
  capitalizeFirst,
  clampGradientColor,
  collectCoverUrls,
  contiguousTrackDwellMs,
  daysInMonth,
  formatDateRange,
  formatDayMonth,
  formatHourLabel,
  formatHoursMinutes,
  formatHoursMinutesParts,
  formatMinutes,
  formatMinutesText,
  formatPeriodLabel,
  formatPeriodLower,
  formatPeriodReadySubject,
  formatStreakSpan,
  hasDiscoveries,
  isFirstHistoryPeriod,
  isHomePeriodEligible,
  minutesFromMs,
  monthName,
  normalizeTrackGradientColor,
  parsePeriodParts,
  peakHourWindow,
  seenStorageKey,
  streakCalendarMonth,
  type RecapSlideKind,
  type RecapSlideSpec,
  type StoryTone,
} from './core/format'
