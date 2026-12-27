import type { RecapSummary } from '../../../shared/types/recap'
import { albumDominant } from '../../../shared/utils/album-tint'
import { artworkUrl, type ArtworkSize } from '../../../shared/utils/artwork'
import {
  buildStorySlides,
  capitalizeFirst,
  formatDateRange,
  formatDayMonth,
  formatHourLabel,
  formatHoursMinutesParts,
  formatMinutes,
  formatMinutesText,
  formatPeriodLabel,
  formatPeriodLower,
  formatStreakSpan,
  minutesFromMs,
  normalizeTrackGradientColor,
  parsePeriodParts,
  peakHourWindow,
  streakCalendarMonth,
  type RecapSlideKind,
} from '../core/format'
import { TONE_PALETTES, type TonePalette } from '../engine/palettes'

export type RecapTranslator = (key: string, params?: Record<string, string | number>) => string
export type RecapPluralTranslator = (baseKey: string, count: number, params?: Record<string, string | number>) => string
export type ArtworkResolver = (raw: string, size: 128 | 512 | 1024) => string

export interface RecapCardContext {
  locale: string
  t: RecapTranslator
  tp: RecapPluralTranslator
}

const DISPLAY_FONT_STACK = '"Rubik", "Inter", system-ui, -apple-system, BlinkMacSystemFont, sans-serif'
const SANS_FONT_STACK = '"Inter", "Rubik", system-ui, -apple-system, BlinkMacSystemFont, sans-serif'
const BRAND_FONT_STACK = '"Nunito", "Rubik", "Inter", system-ui, sans-serif'

const isBrowser = () => typeof window !== 'undefined' && typeof document !== 'undefined'

function displayFont(weight: number, px: number): string {
  return `${weight} ${px}px ${DISPLAY_FONT_STACK}`
}

function sansFont(weight: number, px: number): string {
  return `${weight} ${px}px ${SANS_FONT_STACK}`
}

function brandFont(weight: number, px: number): string {
  return `${weight} ${px}px ${BRAND_FONT_STACK}`
}

let cachedGrainPattern: CanvasPattern | null | undefined

function getGrainPattern(ctx: CanvasRenderingContext2D): CanvasPattern | null {
  if (!isBrowser()) return null
  if (cachedGrainPattern !== undefined) return cachedGrainPattern
  try {
    const size = 128
    const grain = document.createElement('canvas')
    grain.width = size
    grain.height = size
    const gctx = grain.getContext('2d')
    if (!gctx) {
      cachedGrainPattern = null
      return null
    }
    const img = gctx.createImageData(size, size)
    let seed = 20260417
    for (let i = 0; i < img.data.length; i += 4) {
      seed = (seed * 1664525 + 1013904223) >>> 0
      const v = (seed >>> 24) & 0xff
      img.data[i] = v
      img.data[i + 1] = v
      img.data[i + 2] = v
      img.data[i + 3] = 10
    }
    gctx.putImageData(img, 0, 0)
    cachedGrainPattern = ctx.createPattern(grain, 'repeat')
    return cachedGrainPattern
  } catch {
    cachedGrainPattern = null
    return null
  }
}

function roundRectPath(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  const radius = Math.min(r, w / 2, h / 2)
  ctx.beginPath()
  ctx.moveTo(x + radius, y)
  ctx.lineTo(x + w - radius, y)
  ctx.quadraticCurveTo(x + w, y, x + w, y + radius)
  ctx.lineTo(x + w, y + h - radius)
  ctx.quadraticCurveTo(x + w, y + h, x + w - radius, y + h)
  ctx.lineTo(x + radius, y + h)
  ctx.quadraticCurveTo(x, y + h, x, y + h - radius)
  ctx.lineTo(x, y + radius)
  ctx.quadraticCurveTo(x, y, x + radius, y)
  ctx.closePath()
}

function fillRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
  fill: string | CanvasGradient | CanvasPattern,
  stroke?: { color: string; width: number },
) {
  roundRectPath(ctx, x, y, w, h, r)
  ctx.fillStyle = fill
  ctx.fill()
  if (stroke) {
    ctx.strokeStyle = stroke.color
    ctx.lineWidth = stroke.width
    ctx.stroke()
  }
}

function drawFittedSubText(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, maxWidth: number) {
  if (!text) return
  for (const px of [22, 20, 19, 18, 17]) {
    ctx.font = sansFont(600, px)
    if (ctx.measureText(text).width <= maxWidth) {
      ctx.fillText(text, x, y + (22 - px) * 0.5)
      return
    }
  }
  ctx.font = sansFont(600, 17)
  drawTextEllipsis(ctx, text, x, y + 2.5, maxWidth)
}

function drawTextEllipsis(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, maxWidth: number) {
  if (!text) return
  if (ctx.measureText(text).width <= maxWidth) {
    ctx.fillText(text, x, y)
    return
  }
  let lo = 0
  let hi = text.length
  while (lo < hi) {
    const mid = Math.ceil((lo + hi) / 2)
    if (ctx.measureText(text.slice(0, mid) + '…').width <= maxWidth) lo = mid
    else hi = mid - 1
  }
  ctx.fillText(text.slice(0, Math.max(1, lo)) + '…', x, y)
}

function wrapLines(ctx: CanvasRenderingContext2D, text: string, maxWidth: number, maxLines = 2): string[] {
  const words = text.trim().split(/\s+/).filter(Boolean)
  if (!words.length) return []
  const lines: string[] = []
  let current = words[0]!
  for (let i = 1; i < words.length; i++) {
    const next = `${current} ${words[i]}`
    if (ctx.measureText(next).width <= maxWidth) {
      current = next
    } else {
      lines.push(current)
      current = words[i]!
      if (lines.length === maxLines - 1) {
        const remaining = words.slice(i).join(' ')
        let clipped = remaining
        while (clipped.length > 1 && ctx.measureText(clipped + '…').width > maxWidth) {
          clipped = clipped.slice(0, -1)
        }
        lines.push(ctx.measureText(remaining).width <= maxWidth ? remaining : clipped + '…')
        return lines
      }
    }
  }
  lines.push(current)
  return lines
}

function drawRadialGlow(ctx: CanvasRenderingContext2D, cx: number, cy: number, radius: number, color: string, alpha = 1) {
  ctx.save()
  ctx.globalAlpha = alpha
  const grad = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius)
  grad.addColorStop(0, color)
  grad.addColorStop(0.62, color + '33')
  grad.addColorStop(1, 'rgba(0,0,0,0)')
  ctx.fillStyle = grad
  ctx.fillRect(cx - radius, cy - radius, radius * 2, radius * 2)
  ctx.restore()
}

function drawGrainAndVignette(ctx: CanvasRenderingContext2D, w: number, h: number) {
  const pattern = getGrainPattern(ctx)
  if (pattern) {
    ctx.save()
    ctx.fillStyle = pattern
    ctx.fillRect(0, 0, w, h)
    ctx.restore()
  }

  const vignette = ctx.createRadialGradient(w * 0.5, h * 0.45, Math.min(w, h) * 0.25, w * 0.5, h * 0.5, Math.max(w, h) * 0.78)
  vignette.addColorStop(0, 'rgba(9,9,11,0)')
  vignette.addColorStop(1, 'rgba(9,9,11,0.52)')
  ctx.fillStyle = vignette
  ctx.fillRect(0, 0, w, h)

  // Outer specular hairline frame matching the 2026 cinema stage.
  ctx.save()
  roundRectPath(ctx, 20, 20, w - 40, h - 40, 44)
  ctx.strokeStyle = 'rgba(255,255,255,0.12)'
  ctx.lineWidth = 2
  ctx.stroke()
  ctx.restore()
}

function drawStageBackground(ctx: CanvasRenderingContext2D, w: number, h: number, pal: TonePalette) {
  ctx.fillStyle = '#09090b'
  ctx.fillRect(0, 0, w, h)

  const base = ctx.createLinearGradient(0, 0, w * 0.22, h)
  base.addColorStop(0, pal.bgMid)
  base.addColorStop(0.55, pal.bgBot)
  base.addColorStop(1, '#09090b')
  ctx.fillStyle = base
  ctx.fillRect(0, 0, w, h)

  drawRadialGlow(ctx, w * 0.14, h * 0.08, w * 0.92, pal.bgTop, 0.92)
  drawRadialGlow(ctx, w * 0.88, h * 0.92, w * 0.86, pal.bgOrb, 0.85)
  drawRadialGlow(ctx, w * 0.76, h * 0.34, w * 0.54, pal.accent, 0.12)

  // Concentric acoustic arcs.
  ctx.save()
  ctx.lineWidth = 2.5
  ctx.strokeStyle = pal.accent
  ctx.globalAlpha = 0.2
  ctx.beginPath()
  ctx.arc(w * 0.88, h * 0.14, w * 0.34, 0, Math.PI * 2)
  ctx.stroke()

  ctx.lineWidth = 1.5
  ctx.strokeStyle = '#ffffff'
  ctx.globalAlpha = 0.11
  ctx.beginPath()
  ctx.arc(w * 0.88, h * 0.14, w * 0.51, 0, Math.PI * 2)
  ctx.stroke()

  ctx.lineWidth = 2.5
  ctx.strokeStyle = pal.accentAlt
  ctx.globalAlpha = 0.18
  ctx.beginPath()
  ctx.arc(w * 0.1, h * 0.88, w * 0.44, 0, Math.PI * 2)
  ctx.stroke()
  ctx.restore()

  drawGrainAndVignette(ctx, w, h)
}

function drawBrandMark(ctx: CanvasRenderingContext2D, x: number, y: number, size: number, accent: string) {
  ctx.save()
  const r = (112 / 512) * size
  fillRoundedRect(ctx, x, y, size, size, r, '#09090b', { color: 'rgba(255,255,255,0.16)', width: 1.5 })
  const cx = x + size / 2
  const cy = y + size / 2
  ctx.fillStyle = accent
  ctx.beginPath()
  ctx.arc(cx, cy, (155 / 512) * size, 0, Math.PI * 2)
  ctx.fill()

  ctx.strokeStyle = '#09090b'
  ctx.lineWidth = (18 / 512) * size
  ctx.beginPath()
  ctx.arc(cx, cy, (91 / 512) * size, 0, Math.PI * 2)
  ctx.stroke()

  ctx.fillStyle = '#09090b'
  ctx.beginPath()
  ctx.arc(cx, cy, (29 / 512) * size, 0, Math.PI * 2)
  ctx.fill()

  ctx.strokeStyle = accent
  ctx.lineWidth = (33 / 512) * size
  ctx.lineCap = 'round'
  ctx.beginPath()
  ctx.moveTo(x + (304 / 512) * size, y + (161 / 512) * size)
  ctx.lineTo(x + (304 / 512) * size, y + (272 / 512) * size)
  ctx.stroke()
  ctx.restore()
}

function drawFooter(
  ctx: CanvasRenderingContext2D,
  w: number,
  y: number,
  pal: TonePalette,
  rightText: string,
) {
  const padX = 76
  ctx.save()
  ctx.strokeStyle = 'rgba(255,255,255,0.18)'
  ctx.lineWidth = 2
  ctx.beginPath()
  ctx.moveTo(padX, y)
  ctx.lineTo(w - padX, y)
  ctx.stroke()

  drawBrandMark(ctx, padX, y + 26, 54, '#1ed760')
  ctx.fillStyle = '#ffffff'
  ctx.font = brandFont(900, 36)
  ctx.textBaseline = 'middle'
  ctx.textAlign = 'left'
  ctx.fillText('Openfy', padX + 72, y + 53)

  ctx.fillStyle = pal.textMuted
  ctx.font = sansFont(600, 26)
  ctx.textAlign = 'right'
  drawTextEllipsis(ctx, rightText, w - padX, y + 53, w - padX * 2 - 260)
  ctx.restore()
}

function resolveCanvasArtworkUrl(
  rawSource: string,
  size: 128 | 512 | 1024,
  resolver?: ArtworkResolver,
): string | null {
  if (resolver) {
    const out = resolver(rawSource, size)
    return out || null
  }
  return artworkUrl(rawSource, size as ArtworkSize) ?? null
}

async function loadSafeCanvasImage(
  rawSource: string | null | undefined,
  size: 128 | 512 | 1024 = 512,
  resolver?: ArtworkResolver,
): Promise<HTMLImageElement | null> {
  if (!rawSource || !isBrowser()) return null
  const url = resolveCanvasArtworkUrl(rawSource, size, resolver)
  if (!url) return null
  return await new Promise<HTMLImageElement | null>((resolve) => {
    const img = new Image()
    if (!url.startsWith('data:') && !url.startsWith('blob:')) {
      img.crossOrigin = 'anonymous'
    }
    const timer = window.setTimeout(() => resolve(null), 4500)
    img.onload = () => {
      window.clearTimeout(timer)
      try {
        const probe = document.createElement('canvas')
        probe.width = probe.height = 1
        const pctx = probe.getContext('2d')
        if (!pctx) {
          resolve(null)
          return
        }
        pctx.drawImage(img, 0, 0, 1, 1)
        pctx.getImageData(0, 0, 1, 1)
        resolve(img)
      } catch {
        resolve(null)
      }
    }
    img.onerror = () => {
      window.clearTimeout(timer)
      resolve(null)
    }
    img.src = url
  })
}

function drawArtworkBox(
  ctx: CanvasRenderingContext2D,
  img: HTMLImageElement | null,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
  pal: TonePalette,
  circle = false,
  stroke?: { color: string; width: number },
  fallbackInitial?: string,
) {
  ctx.save()
  if (circle) {
    ctx.beginPath()
    ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) / 2, 0, Math.PI * 2)
    ctx.closePath()
  } else {
    roundRectPath(ctx, x, y, w, h, r)
  }
  ctx.clip()

  if (img && img.naturalWidth > 0 && img.naturalHeight > 0) {
    const scale = Math.max(w / img.naturalWidth, h / img.naturalHeight)
    const dw = img.naturalWidth * scale
    const dh = img.naturalHeight * scale
    ctx.drawImage(img, x + (w - dw) / 2, y + (h - dh) / 2, dw, dh)
  } else {
    const grad = ctx.createLinearGradient(x, y, x + w, y + h)
    grad.addColorStop(0, pal.bgTop)
    grad.addColorStop(0.55, pal.surfaceRaised)
    grad.addColorStop(1, pal.bgOrb)
    ctx.fillStyle = grad
    ctx.fillRect(x, y, w, h)

    const initial = fallbackInitial?.trim().charAt(0).toLocaleUpperCase()
    if (initial) {
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, Math.round(Math.min(w, h) * 0.44))
      ctx.textAlign = 'center'
      ctx.textBaseline = 'middle'
      ctx.fillText(initial, x + w / 2, y + h / 2 + Math.min(w, h) * 0.03)
    } else {
      ctx.strokeStyle = pal.accent
      ctx.globalAlpha = 0.4
      ctx.lineWidth = Math.max(2, w * 0.024)
      ctx.beginPath()
      ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) * 0.28, 0, Math.PI * 2)
      ctx.stroke()
      ctx.beginPath()
      ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) * 0.08, 0, Math.PI * 2)
      ctx.fillStyle = pal.accent
      ctx.fill()
    }
  }
  ctx.restore()

  if (stroke) {
    ctx.save()
    if (circle) {
      ctx.beginPath()
      ctx.arc(x + w / 2, y + h / 2, Math.min(w, h) / 2, 0, Math.PI * 2)
      ctx.closePath()
    } else {
      roundRectPath(ctx, x, y, w, h, r)
    }
    ctx.strokeStyle = stroke.color
    ctx.lineWidth = stroke.width
    ctx.stroke()
    ctx.restore()
  }
}

function extractCanvasDominantColor(img: HTMLImageElement | null): string | null {
  if (!img || !isBrowser()) return null
  try {
    const size = 64
    const probe = document.createElement('canvas')
    probe.width = probe.height = size
    const pctx = probe.getContext('2d', { willReadFrequently: true })
    if (!pctx) return null
    pctx.drawImage(img, 0, 0, size, size)
    return albumDominant(pctx.getImageData(0, 0, size, size).data, size, size, 4)
  } catch {
    return null
  }
}

function canvasToBlob(canvas: HTMLCanvasElement): Promise<Blob> {
  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => {
      if (blob) resolve(blob)
      else reject(new Error('Failed to encode PNG'))
    }, 'image/png')
  })
}

function upgradeSquareArtworkParam(value: string): string {
  if (!value.startsWith('https://')) return value
  try {
    const parsed = new URL(value)
    if (/(^|\.)(googleusercontent\.com|ggpht\.com)$/.test(parsed.hostname)) {
      const box = /=w(\d+)-h(\d+)(?=-|$)/.exec(value)
      if (box && Number(box[1]) >= Number(box[2]) * 1.5) {
        return value.replace(box[0], `=w2048-h${Math.round(2048 * Number(box[2]) / Number(box[1]))}`)
      }
      return value.replace(/=w\d+-h\d+(?=-|$)/, '=w1024-h1024').replace(/=s\d+(?=-|$)/, '=s1024')
    }
  } catch {
    return value
  }
  return value
}
async function prepareFontReady() {
  if (isBrowser() && document.fonts?.ready) {
    await document.fonts.ready.catch(() => {})
  }
}

function drawSpotlightBackdrop(ctx: CanvasRenderingContext2D, w: number, h: number, pal: TonePalette, dominant: string | null) {
  ctx.fillStyle = '#09090b'
  ctx.fillRect(0, 0, w, h)
  drawRadialGlow(ctx, w * 0.5, h * 0.36, w * 0.96, dominant ?? pal.bgTop, 0.94)
  drawRadialGlow(ctx, w * 0.18, h * 0.8, w * 0.72, pal.bgOrb, 0.76)

  const scrim = ctx.createLinearGradient(0, 0, 0, h)
  scrim.addColorStop(0, 'rgba(9, 9, 11, 0.52)')
  scrim.addColorStop(0.45, 'rgba(9, 9, 11, 0.28)')
  scrim.addColorStop(0.78, 'rgba(9, 9, 11, 0.76)')
  scrim.addColorStop(1, 'rgba(9, 9, 11, 0.95)')
  ctx.fillStyle = scrim
  ctx.fillRect(0, 0, w, h)

  drawGrainAndVignette(ctx, w, h)
}

export async function renderSummaryCardBlob(
  summary: RecapSummary,
  ctxInfo: RecapCardContext,
  artworkResolver?: ArtworkResolver,
): Promise<Blob> {
  await prepareFontReady()
  const { locale, t, tp } = ctxInfo
  const W = 1080
  const H = 1350
  const canvas = document.createElement('canvas')
  canvas.width = W
  canvas.height = H
  const ctx = canvas.getContext('2d')!
  const pal = TONE_PALETTES.signature

  drawStageBackground(ctx, W, H, pal)

  const padX = 76
  const periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, t)
  const coverSources = [
    ...summary.top.tracks.map(tr => tr.artwork),
    ...summary.top.albums.map(al => al.artwork),
    ...summary.top.artists.map(ar => ar.artwork),
  ].filter((v, idx, arr): v is string => Boolean(v) && arr.indexOf(v) === idx).slice(0, 4)
  const loadedCovers = await Promise.all(coverSources.map(src => loadSafeCanvasImage(src, 512, artworkResolver)))

  ctx.textAlign = 'left'
  ctx.textBaseline = 'top'
  ctx.fillStyle = pal.accent
  ctx.font = sansFont(700, 30)
  ctx.fillText(periodLabel, padX, 78)

  ctx.fillStyle = '#ffffff'
  ctx.font = displayFont(900, 68)
  const titleLines = wrapLines(ctx, t('recap.story.summaryCardTitle'), W - padX * 2 - 424, 2)
  let titleY = 126
  for (const line of titleLines) {
    ctx.fillText(line, padX, titleY)
    titleY += 72
  }

  ctx.fillStyle = '#ffffff'
  ctx.font = displayFont(900, 134)
  ctx.fillText(formatMinutes(summary.totals.listenedMs, locale), padX, Math.max(274, titleY + 18))

  ctx.fillStyle = pal.accent
  ctx.font = sansFont(700, 32)
  ctx.fillText(t('recap.sections.minutesListened'), padX, Math.max(414, titleY + 158))

  const mx = W - padX - 384
  const my = 78
  fillRoundedRect(ctx, mx, my, 384, 384, 36, 'rgba(12, 24, 28, 0.72)', { color: 'rgba(255,255,255,0.18)', width: 2.5 })
  const tile = 171
  const gap = 14
  for (let i = 0; i < 4; i++) {
    const col = i % 2
    const row = Math.floor(i / 2)
    drawArtworkBox(
      ctx,
      loadedCovers[i] ?? loadedCovers[0] ?? null,
      mx + 14 + col * (tile + gap),
      my + 14 + row * (tile + gap),
      tile,
      tile,
      18,
      pal,
    )
  }

  const topTrack = summary.top.tracks[0]
  const topArtist = summary.top.artists[0]
  const topAlbum = summary.top.albums[0]
  const topGenre = summary.top.genres[0]
  const favHour = summary.habits.favoriteHour !== null ? formatHourLabel(summary.habits.favoriteHour) : '—'
  const favHourMins = summary.habits.favoriteHour !== null ? (summary.habits.hours[summary.habits.favoriteHour] || 0) : 0
  const favWeekday = summary.habits.favoriteWeekday !== null
    ? capitalizeFirst(t(`recap.weekdays.full${summary.habits.favoriteWeekday}`), locale)
    : '—'
  const favWeekdayMins = summary.habits.favoriteWeekday !== null
    ? minutesFromMs(summary.habits.weekdays[summary.habits.favoriteWeekday] || 0)
    : 0
  const streakDays = summary.habits.longestStreak?.days || 0

  const formatCount = (value: number) => value.toLocaleString(locale)
  const topAlbumMins = topAlbum ? minutesFromMs(topAlbum.listenedMs) : 0
  const cells: Array<{ label: string; value: string; sub: string; style: 'highlight' | 'lila' | 'default' }> = [
    {
      label: t('recap.story.summaryTopTrack'),
      value: topTrack?.title ?? '—',
      sub: topTrack ? `${topTrack.artist} · ${tp('recap.meta.playFull', topTrack.plays, { count: formatCount(topTrack.plays) })}` : '',
      style: 'highlight',
    },
    {
      label: t('recap.story.summaryTopArtist'),
      value: topArtist?.name ?? '—',
      sub: topArtist ? `${formatMinutes(topArtist.listenedMs, locale)} min · ${tp('recap.meta.playFull', topArtist.plays, { count: formatCount(topArtist.plays) })}` : '',
      style: 'lila',
    },
    {
      label: t('recap.story.summaryTopAlbum'),
      value: topAlbum?.name ?? (topTrack?.album ?? t('recap.meta.singleLabel')),
      sub: topAlbum ? `${topAlbum.subtitle} · ${tp('recap.meta.minuteFull', topAlbumMins, { count: formatCount(topAlbumMins) })}` : '',
      style: 'default',
    },
    {
      label: topGenre ? t('recap.story.summaryTopGenre') : t('recap.sections.distinctTracks'),
      value: topGenre ? topGenre.name : formatCount(summary.totals.distinctTracks),
      sub: topGenre
        ? `${formatMinutes(topGenre.listenedMs, locale)} ${t('recap.sections.minutesShort')}`
        : `${formatCount(summary.totals.distinctArtists)} ${t('recap.sections.distinctArtists')}`,
      style: 'default',
    },
    {
      label: t('recap.story.summaryHoursAndDay'),
      value: `${favHour} · ${favWeekday}`,
      sub: `${formatCount(favHourMins)} min · ${formatCount(favWeekdayMins)} min`,
      style: 'default',
    },
    {
      label: t('recap.story.summaryStreakAndNew'),
      value: `${tp('recap.meta.day', streakDays, { count: formatCount(streakDays) })} · ${formatCount(summary.discoveries.newTracks)}`,
      sub: summary.discoveries.newTracks > 0 || summary.discoveries.newArtists > 0
        ? `${formatCount(summary.discoveries.newTracks)} ${t('recap.story.discoveriesNewSongs')} · ${formatCount(summary.discoveries.newArtists)} ${t('recap.story.discoveriesNewArtists')}`
        : tp('recap.meta.activeDay', summary.totals.activeDays, { count: formatCount(summary.totals.activeDays) }),
      style: 'default',
    },
  ]

  const gridTop = 524
  const cellW = (W - padX * 2 - 22) / 2
  const cellH = 198
  const cellGap = 22
  cells.forEach((cell, idx) => {
    const col = idx % 2
    const row = Math.floor(idx / 2)
    const cx = padX + col * (cellW + cellGap)
    const cy = gridTop + row * (cellH + cellGap)
    const bg = cell.style === 'highlight'
      ? 'rgba(20, 78, 69, 0.72)'
      : cell.style === 'lila'
        ? 'rgba(46, 25, 96, 0.72)'
        : 'rgba(13, 39, 44, 0.68)'
    const borderColor = cell.style === 'highlight'
      ? '#6cf5ba'
      : cell.style === 'lila'
        ? '#d5c4ff'
        : 'rgba(255,255,255,0.18)'
    const borderWidth = cell.style === 'default' ? 2 : 2.5
    fillRoundedRect(ctx, cx, cy, cellW, cellH, 28, bg, { color: borderColor, width: borderWidth })

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = cell.style === 'lila' ? '#ebe3ff' : '#dcf7ef'
    ctx.font = sansFont(600, 23)
    drawTextEllipsis(ctx, cell.label, cx + 30, cy + 28, cellW - 60)

    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(800, 38)
    drawTextEllipsis(ctx, cell.value, cx + 30, cy + 72, cellW - 60)

    ctx.fillStyle = cell.style === 'lila' ? '#d5c4ff' : '#6cf5ba'
    drawFittedSubText(ctx, cell.sub, cx + 30, cy + 138, cellW - 60)
  })

  const footMeta = `${tp('recap.meta.playFull', summary.totals.plays, { count: formatCount(summary.totals.plays) })} · ${tp('counts.song', summary.totals.distinctTracks, { count: formatCount(summary.totals.distinctTracks) })}`
  drawFooter(ctx, W, H - 152, pal, footMeta)

  return canvasToBlob(canvas)
}

export async function renderStorySlideCardBlob(
  summary: RecapSummary,
  slideId: RecapSlideKind,
  ctxInfo: RecapCardContext,
  artworkResolver?: ArtworkResolver,
): Promise<Blob> {
  if (slideId === 'summary') {
    return renderSummaryCardBlob(summary, ctxInfo, artworkResolver)
  }
  await prepareFontReady()
  const { locale, t, tp } = ctxInfo
  const slideSpec = buildStorySlides(summary).find(s => s.id === slideId)
  const pal = TONE_PALETTES[slideSpec?.tone ?? 'emerald']

  const W = 1080
  const H = 1920
  const canvas = document.createElement('canvas')
  canvas.width = W
  canvas.height = H
  const ctx = canvas.getContext('2d')!
  const padX = 76
  const periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, t)
  const periodLower = formatPeriodLower(summary.periodId, locale)

  if (slideId === 'topArtist') {
    const artist = summary.top.artists[0]
    const artistSource = artist?.artwork ? upgradeSquareArtworkParam(artist.artwork) : null
    const img = await loadSafeCanvasImage(artistSource, 1024, artworkResolver)
    const dominant = extractCanvasDominantColor(img)
    drawSpotlightBackdrop(ctx, W, H, pal, dominant)

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = pal.accent
    ctx.font = sansFont(700, 32)
    ctx.fillText(periodLabel, padX, 106)

    const artSize = 700
    const artX = (W - artSize) / 2
    const artY = 360
    ctx.save()
    ctx.shadowColor = 'rgba(0, 0, 0, 0.62)'
    ctx.shadowBlur = 72
    ctx.shadowOffsetY = 26
    drawArtworkBox(
      ctx,
      img,
      artX,
      artY,
      artSize,
      artSize,
      72,
      pal,
      false,
      { color: 'rgba(255,255,255,0.22)', width: 3 },
      artist?.name,
    )
    ctx.restore()

    ctx.fillStyle = pal.accent
    ctx.font = sansFont(700, 36)
    ctx.fillText(t('recap.story.topArtistTitle'), padX, 1188)

    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(900, 94)
    const nameLines = wrapLines(ctx, artist?.name ?? '', W - padX * 2, 2)
    let ny = 1248
    for (const line of nameLines) {
      ctx.fillText(line, padX, ny)
      ny += 102
    }

    if (artist) {
      const meta = `${t('recap.meta.minuteShort', { count: formatMinutes(artist.listenedMs, locale) })} · ${t('recap.meta.playShort', { count: artist.plays.toLocaleString(locale) })}`
      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(600, 34)
      drawTextEllipsis(ctx, meta, padX, Math.min(1560, ny + 20), W - padX * 2)
    }

    drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
    return canvasToBlob(canvas)
  }

  if (slideId === 'topAlbum') {
    const album = summary.top.albums[0]
    const img = await loadSafeCanvasImage(album?.artwork, 1024, artworkResolver)
    const dominant = extractCanvasDominantColor(img)
    drawSpotlightBackdrop(ctx, W, H, pal, dominant)

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = pal.accent
    ctx.font = sansFont(700, 32)
    ctx.fillText(periodLabel, padX, 106)

    const artSize = 720
    const artX = (W - artSize) / 2
    const artY = 380
    ctx.save()
    ctx.shadowColor = 'rgba(0, 0, 0, 0.68)'
    ctx.shadowBlur = 72
    ctx.shadowOffsetY = 28
    drawArtworkBox(
      ctx,
      img,
      artX,
      artY,
      artSize,
      artSize,
      44,
      pal,
      false,
      { color: 'rgba(255,255,255,0.24)', width: 3 },
      album?.name,
    )
    ctx.restore()

    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(600, 36)
    ctx.fillText(t('recap.story.topAlbumTitle'), padX, 1210)

    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(900, 80)
    const albumLines = wrapLines(ctx, album?.name ?? '', W - padX * 2, 2)
    let ay = 1266
    for (const line of albumLines) {
      ctx.fillText(line, padX, ay)
      ay += 88
    }

    if (album) {
      const meta = `${album.subtitle ? `${album.subtitle} · ` : ''}${formatMinutes(album.listenedMs, locale)} min · ${t('recap.meta.playShort', { count: album.plays.toLocaleString(locale) })}`
      ctx.fillStyle = pal.accent
      ctx.font = sansFont(700, 34)
      drawTextEllipsis(ctx, meta, padX, Math.min(1560, ay + 20), W - padX * 2)
    }

    drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
    return canvasToBlob(canvas)
  }

  let preloadedTrackImgs: Array<HTMLImageElement | null> | null = null
  if (slideId === 'topTracks') {
    const fallbacks = ['#166b5b', '#4d228f', '#7a5210', '#2b4f6e', '#106482']
    const topFive = summary.top.tracks.slice(0, 5)
    preloadedTrackImgs = await Promise.all(topFive.map(tr => loadSafeCanvasImage(tr.artwork, 512, artworkResolver)))
    const colors = preloadedTrackImgs.map((img, idx) =>
      normalizeTrackGradientColor(extractCanvasDominantColor(img) ?? fallbacks[idx % fallbacks.length]!),
    )
    const grad = ctx.createLinearGradient(0, 0, 0, H)
    if (colors.length <= 1) {
      grad.addColorStop(0, colors[0] ?? fallbacks[0]!)
      grad.addColorStop(1, colors[0] ?? fallbacks[0]!)
    } else {
      grad.addColorStop(0, colors[0]!)
      colors.forEach((c, idx) => {
        const stop = 0.28 + (idx / (colors.length - 1)) * 0.5
        grad.addColorStop(stop, c)
      })
      grad.addColorStop(1, colors[colors.length - 1]!)
    }
    ctx.fillStyle = grad
    ctx.fillRect(0, 0, W, H)

    const veil = ctx.createLinearGradient(0, 0, 0, H)
    veil.addColorStop(0, 'rgba(9, 9, 11, 0.54)')
    veil.addColorStop(0.24, 'rgba(9, 9, 11, 0.42)')
    veil.addColorStop(0.56, 'rgba(9, 9, 11, 0.24)')
    veil.addColorStop(1, 'rgba(9, 9, 11, 0.62)')
    ctx.fillStyle = veil
    ctx.fillRect(0, 0, W, H)
    drawGrainAndVignette(ctx, W, H)
  } else {
    drawStageBackground(ctx, W, H, pal)
  }

  let title = ''
  let subtitle = ''
  if (slideId === 'intro') {
    const parts = parsePeriodParts(summary.periodId)
    title = summary.partial ? t('recap.story.introTitleYearPartial', { year: parts.year }) : t('recap.story.introTitleYear', { year: parts.year })
    subtitle = t('recap.story.introSub')
  } else if (slideId === 'minutes') {
    const hm = formatHoursMinutesParts(summary.totals.listenedMs, locale, tp)
    title = t('recap.story.minutesTitle')
    subtitle = hm.hasHours
      ? t('recap.story.minutesSubHours', { hours: hm.hoursText, minutes: hm.minutesText })
      : t('recap.story.minutesSubShort', { minutes: hm.minutesText })
  } else if (slideId === 'topTrack') {
    const top = summary.top.tracks[0]
    title = t('recap.story.topTrackTitle')
    subtitle = top
      ? (top.plays > 0
          ? t('recap.story.topTrackSubPlays', { plays: tp('recap.meta.playFull', top.plays, { count: top.plays.toLocaleString(locale) }), period: periodLower })
          : t('recap.story.topTrackSubMinutes', { minutes: formatMinutesText(minutesFromMs(top.listenedMs), locale, tp), period: periodLower }))
      : ''
  } else if (slideId === 'topTracks') {
    title = t('recap.story.topTracksTitle', { count: summary.top.tracks.length })
    subtitle = t('recap.story.topTracksSub', { period: periodLower })
  } else if (slideId === 'topArtists') {
    title = t('recap.story.topArtistsTitleYear')
    subtitle = t('recap.story.topArtistsSub', { total: summary.totals.distinctArtists.toLocaleString(locale), count: summary.top.artists.length })
  } else if (slideId === 'topAlbums') {
    title = t('recap.story.topAlbumsTitle')
    subtitle = t('recap.story.topAlbumsSub')
  } else if (slideId === 'topGenres') {
    const topGenre = summary.top.genres[0]
    const genreSum = summary.top.genres.reduce((s, g) => s + g.listenedMs, 0)
    const pct = topGenre && genreSum > 0 ? Math.round((topGenre.listenedMs / genreSum) * 100) : 0
    title = t('recap.story.topGenresTitle', { genre: topGenre?.name ?? '' })
    subtitle = t('recap.story.topGenresSub', { pct })
  } else if (slideId === 'hour') {
    const fav = summary.habits.favoriteHour ?? 0
    const win = peakHourWindow(summary.habits.hours, fav)
    title = t('recap.story.hourTitle')
    subtitle = t('recap.story.hourSub', { start: win.start, end: win.end, minutes: formatMinutesText(win.minutes, locale, tp) })
  } else if (slideId === 'weekday') {
    const fav = summary.habits.favoriteWeekday ?? 0
    const sorted = summary.habits.weekdays.map((ms, idx) => ({ idx, ms })).sort((a, b) => b.ms - a.ms)
    const second = sorted[1]
    const favMins = minutesFromMs(summary.habits.weekdays[fav] || 0)
    title = t('recap.story.weekdayTitle', { weekday: t(`recap.weekdays.plural${fav}`) })
    subtitle = second && second.ms > 0
      ? t('recap.story.weekdaySub', {
          minutes: formatMinutesText(favMins, locale, tp),
          weekday: t(`recap.weekdays.full${fav}`),
          second: t(`recap.weekdays.full${second.idx}`),
        })
      : t('recap.story.weekdaySubSingle', {
          minutes: formatMinutesText(favMins, locale, tp),
          weekday: t(`recap.weekdays.full${fav}`),
        })
  } else if (slideId === 'streak') {
    const streak = summary.habits.longestStreak
    title = t('recap.story.streakTitle')
    if (streak) {
      const span = formatStreakSpan(streak.from, streak.to, locale)
      subtitle = t('recap.story.streakSub', { from: span.from, to: span.to })
    }
  } else if (slideId === 'discoveries') {
    title = t('recap.story.discoveriesTitle')
    subtitle = t('recap.story.discoveriesSub', { period: periodLower })
  }

  ctx.textAlign = 'left'
  ctx.textBaseline = 'top'
  ctx.fillStyle = pal.accent
  ctx.font = sansFont(700, 32)
  ctx.fillText(periodLabel, padX, 106)

  ctx.fillStyle = '#ffffff'
  ctx.font = displayFont(900, 84)
  const headLines = wrapLines(ctx, title, W - padX * 2, 2)
  let yCursor = 160
  for (const line of headLines) {
    ctx.fillText(line, padX, yCursor)
    yCursor += 90
  }

  if (subtitle) {
    yCursor += 12
    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(500, 32)
    const subLines = wrapLines(ctx, subtitle, W - padX * 2, 2)
    for (const line of subLines) {
      ctx.fillText(line, padX, yCursor)
      yCursor += 42
    }
  }

  const contentTop = Math.max(390, yCursor + 34)
  const contentBottom = 1690

  if (slideId === 'intro') {
    const sources = [
      summary.top.tracks[0]?.artwork,
      summary.top.tracks[1]?.artwork ?? summary.top.albums[0]?.artwork,
      summary.top.tracks[2]?.artwork ?? summary.top.artists[0]?.artwork,
    ]
    const imgs = await Promise.all(sources.map(src => loadSafeCanvasImage(src, 512, artworkResolver)))
    const stageY = contentTop + 28
    ctx.save()
    ctx.font = displayFont(900, 320)
    ctx.fillStyle = 'rgba(255,255,255,0.06)'
    ctx.textAlign = 'center'
    ctx.fillText(String(parsePeriodParts(summary.periodId).year), W / 2, stageY + 120)
    ctx.restore()

    drawArtworkBox(ctx, imgs[1] ?? imgs[0] ?? null, W - padX - 360, stageY + 30, 360, 360, 44, pal, false, { color: pal.accentAlt, width: 3 })
    drawArtworkBox(ctx, imgs[0] ?? null, padX, stageY + 110, 520, 520, 48, pal, false, { color: pal.accent, width: 4 })
    drawArtworkBox(ctx, imgs[2] ?? imgs[0] ?? null, W - padX - 330, stageY + 450, 330, 330, 40, pal, false, { color: 'rgba(255,255,255,0.28)', width: 3 })

    const stripY = contentBottom - 90
    ctx.strokeStyle = 'rgba(255,255,255,0.18)'
    ctx.lineWidth = 2
    ctx.beginPath()
    ctx.moveTo(padX, stripY)
    ctx.lineTo(W - padX, stripY)
    ctx.stroke()

    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(600, 30)
    ctx.textAlign = 'left'
    ctx.fillText(formatDateRange(summary.from, summary.to, locale), padX, stripY + 26)
    ctx.textAlign = 'right'
    ctx.fillText(tp('recap.meta.activeDay', summary.totals.activeDays, { count: summary.totals.activeDays.toLocaleString(locale) }), W - padX, stripY + 26)
  } else if (slideId === 'minutes') {
    const cardY = contentTop + 40
    const cardH = 540
    fillRoundedRect(ctx, padX, cardY, W - padX * 2, cardH, 44, 'rgba(15, 22, 34, 0.72)', { color: 'rgba(255,255,255,0.18)', width: 2.5 })
    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(900, 192)
    ctx.textAlign = 'left'
    ctx.fillText(formatMinutes(summary.totals.listenedMs, locale), padX + 52, cardY + 96)
    ctx.fillStyle = pal.accent
    ctx.font = sansFont(700, 44)
    ctx.fillText(t('recap.sections.minutesListened'), padX + 52, cardY + 338)

    const stats = [
      { v: summary.totals.plays.toLocaleString(locale), l: t('recap.sections.plays') },
      { v: summary.totals.distinctTracks.toLocaleString(locale), l: t('recap.sections.tracksShort') },
      { v: summary.totals.distinctArtists.toLocaleString(locale), l: t('recap.sections.artistsShort') },
    ]
    const boxY = cardY + cardH + 40
    const boxW = (W - padX * 2 - 32) / 3
    stats.forEach((st, idx) => {
      const bx = padX + idx * (boxW + 16)
      fillRoundedRect(ctx, bx, boxY, boxW, 240, 32, 'rgba(15, 22, 34, 0.68)', { color: 'rgba(255,255,255,0.16)', width: 2 })
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(900, 60)
      drawTextEllipsis(ctx, st.v, bx + 28, boxY + 48, boxW - 56)
      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(600, 28)
      drawTextEllipsis(ctx, st.l, bx + 28, boxY + 148, boxW - 56)
    })
  } else if (slideId === 'topTrack') {
    const top = summary.top.tracks[0]
    if (top) {
      const img = await loadSafeCanvasImage(top.artwork, 1024, artworkResolver)
      const artSize = 680
      const artX = (W - artSize) / 2
      const artY = contentTop + 20
      ctx.save()
      ctx.shadowColor = 'rgba(0,0,0,0.58)'
      ctx.shadowBlur = 64
      ctx.shadowOffsetY = 24
      drawArtworkBox(ctx, img, artX, artY, artSize, artSize, 44, pal, false, { color: pal.accent, width: 4 }, top.title)
      ctx.restore()

      const metaY = artY + artSize + 48
      const metaH = contentBottom - metaY - 20
      fillRoundedRect(ctx, padX, metaY, W - padX * 2, Math.max(300, metaH), 40, 'rgba(9, 13, 20, 0.78)', { color: 'rgba(255,255,255,0.18)', width: 2.5 })
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(900, 64)
      drawTextEllipsis(ctx, top.title, padX + 42, metaY + 44, W - padX * 2 - 84)
      ctx.fillStyle = pal.accent
      ctx.font = sansFont(700, 36)
      drawTextEllipsis(ctx, top.artist, padX + 42, metaY + 132, W - padX * 2 - 84)

      ctx.strokeStyle = 'rgba(255,255,255,0.16)'
      ctx.lineWidth = 2
      ctx.beginPath()
      ctx.moveTo(padX + 42, metaY + 210)
      ctx.lineTo(W - padX - 42, metaY + 210)
      ctx.stroke()

      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(500, 30)
      const albumLabel = top.album ? t('recap.meta.albumPrefix', { album: top.album }) : t('recap.meta.singleLabel')
      drawTextEllipsis(ctx, albumLabel, padX + 42, metaY + 236, W - padX * 2 - 280)
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, 36)
      ctx.textAlign = 'right'
      ctx.fillText(t('recap.meta.minuteShort', { count: formatMinutes(top.listenedMs, locale) }), W - padX - 42, metaY + 232)
    }
  } else if (slideId === 'topTracks' || slideId === 'topArtists' || slideId === 'topAlbums') {
    const entries = slideId === 'topTracks'
      ? summary.top.tracks.map(tr => ({ name: tr.title, sub: tr.artist, artwork: tr.artwork, listenedMs: tr.listenedMs, plays: tr.plays }))
      : slideId === 'topArtists'
        ? summary.top.artists.map(ar => ({ name: ar.name, sub: tp('recap.meta.playFull', ar.plays, { count: ar.plays.toLocaleString(locale) }), artwork: ar.artwork, listenedMs: ar.listenedMs, plays: ar.plays }))
        : summary.top.albums.map(al => ({ name: al.name, sub: al.subtitle, artwork: al.artwork, listenedMs: al.listenedMs, plays: al.plays }))

    const isArtist = slideId === 'topArtists'
    const imgs = preloadedTrackImgs ?? await Promise.all(entries.map(e => loadSafeCanvasImage(e.artwork, 512, artworkResolver)))

    const hero = entries[0]
    if (hero) {
      const heroY = contentTop
      const heroH = 312
      fillRoundedRect(
        ctx,
        padX,
        heroY,
        W - padX * 2,
        heroH,
        40,
        'rgba(9, 12, 20, 0.78)',
        { color: pal.accent, width: 2.5 },
      )
      drawArtworkBox(ctx, imgs[0] ?? null, padX + 36, heroY + 38, 236, 236, 26, pal, isArtist, { color: pal.accent, width: 3 }, isArtist ? hero.name : undefined)

      const mx = padX + 308
      const maxHeroTextW = W - padX - mx - 36
      const badgeLabel = t('recap.meta.rankBadge', { rank: 1 })
      ctx.font = sansFont(700, 26)
      const bw = Math.max(130, ctx.measureText(badgeLabel).width + 44)
      fillRoundedRect(ctx, mx, heroY + 28, bw, 44, 22, pal.accent)
      ctx.fillStyle = pal.onAccent
      ctx.textAlign = 'left'
      ctx.fillText(badgeLabel, mx + 22, heroY + 37)

      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(900, 44)
      const heroLines = wrapLines(ctx, hero.name, maxHeroTextW, 2)
      let hy = heroY + 86
      for (const line of heroLines) {
        drawTextEllipsis(ctx, line, mx, hy, maxHeroTextW)
        hy += 50
      }

      const subY = heroLines.length > 1 ? heroY + 196 : heroY + 154
      const statY = heroLines.length > 1 ? heroY + 240 : heroY + 206
      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(600, 28)
      drawTextEllipsis(ctx, hero.sub, mx, subY, maxHeroTextW)

      ctx.fillStyle = pal.accent
      ctx.font = sansFont(700, 28)
      const statLine = isArtist
        ? `${formatMinutes(hero.listenedMs, locale)} min`
        : `${formatMinutes(hero.listenedMs, locale)} min · ${tp('recap.meta.playFull', hero.plays, { count: hero.plays.toLocaleString(locale) })}`
      drawTextEllipsis(ctx, statLine, mx, statY, maxHeroTextW)
    }

    const listTop = contentTop + 344
    const maxMs = Math.max(1, hero?.listenedMs || 1)
    const rowH = 212
    const rowGap = 20
    entries.slice(1, 5).forEach((entry, i) => {
      const ry = listTop + i * (rowH + rowGap)
      fillRoundedRect(
        ctx,
        padX,
        ry,
        W - padX * 2,
        rowH,
        32,
        'rgba(9, 12, 20, 0.72)',
        { color: 'rgba(255, 255, 255, 0.16)', width: 2 },
      )

      ctx.fillStyle = pal.accentAlt
      ctx.font = displayFont(900, 46)
      ctx.textAlign = 'center'
      ctx.fillText(String(i + 2), padX + 58, ry + 78)

      drawArtworkBox(ctx, imgs[i + 1] ?? null, padX + 114, ry + 40, 132, 132, 20, pal, isArtist, { color: 'rgba(255,255,255,0.2)', width: 2 }, isArtist ? entry.name : undefined)

      const tx = padX + 274
      const valSpace = 210
      const maxRowTextW = W - padX - tx - valSpace
      ctx.textAlign = 'left'
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, 34)
      const titleLines = wrapLines(ctx, entry.name, maxRowTextW, 2)
      let ty = titleLines.length > 1 ? ry + 26 : ry + 36
      for (const line of titleLines) {
        drawTextEllipsis(ctx, line, tx, ty, maxRowTextW)
        ty += 42
      }

      const subY = titleLines.length > 1 ? ry + 116 : ry + 88
      const barY = titleLines.length > 1 ? ry + 162 : ry + 144
      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(500, 26)
      drawTextEllipsis(ctx, entry.sub, tx, subY, maxRowTextW)

      const barW = maxRowTextW - 10
      const ratio = Math.max(0.08, entry.listenedMs / maxMs)
      fillRoundedRect(ctx, tx, barY, barW, 14, 7, 'rgba(255,255,255,0.12)')
      fillRoundedRect(ctx, tx, barY, barW * ratio, 14, 7, pal.accentAlt)

      ctx.textAlign = 'right'
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, 34)
      ctx.fillText(`${formatMinutes(entry.listenedMs, locale)} min`, W - padX - 32, ry + 62)
      if (!isArtist) {
        ctx.fillStyle = pal.accent
        ctx.font = sansFont(600, 25)
        ctx.fillText(t('recap.meta.playShort', { count: entry.plays.toLocaleString(locale) }), W - padX - 32, ry + 114)
      }
    })
  } else if (slideId === 'topGenres') {
    const cardH = contentBottom - contentTop - 40
    fillRoundedRect(ctx, padX, contentTop, W - padX * 2, cardH, 40, 'rgba(9, 18, 14, 0.72)', { color: 'rgba(255,255,255,0.16)', width: 2 })
    const genres = summary.top.genres.slice(0, 5)
    const maxMs = Math.max(1, genres[0]?.listenedMs || 1)
    const step = (cardH - 80) / Math.max(1, genres.length)
    genres.forEach((g, idx) => {
      const gy = contentTop + 56 + idx * step
      ctx.textAlign = 'left'
      ctx.fillStyle = idx === 0 ? pal.accent : '#ffffff'
      ctx.font = displayFont(800, idx === 0 ? 44 : 36)
      drawTextEllipsis(ctx, `${idx + 1}. ${g.name}`, padX + 44, gy, W - padX * 2 - 260)

      ctx.textAlign = 'right'
      ctx.fillStyle = pal.textMuted
      ctx.font = sansFont(700, 30)
      ctx.fillText(`${formatMinutes(g.listenedMs, locale)} min`, W - padX - 44, gy + 4)

      const barY = gy + 66
      const barH = idx === 0 ? 38 : 28
      const barW = W - padX * 2 - 88
      fillRoundedRect(ctx, padX + 44, barY, barW, barH, barH / 2, 'rgba(255,255,255,0.1)')
      fillRoundedRect(ctx, padX + 44, barY, Math.max(barH, barW * (g.listenedMs / maxMs)), barH, barH / 2, idx === 0 ? pal.accent : pal.accentAlt)
    })
  } else if (slideId === 'hour') {
    const fav = summary.habits.favoriteHour ?? 0
    const mins = summary.habits.hours[fav] || 0
    ctx.textAlign = 'left'
    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(900, 156)
    ctx.fillText(formatHourLabel(fav), padX, contentTop + 10)
    ctx.fillStyle = pal.accent
    ctx.font = sansFont(700, 38)
    ctx.fillText(t('recap.story.hourUnit', { minutes: formatMinutesText(mins, locale, tp) }), padX, contentTop + 188)

    const chartY = contentTop + 286
    const chartH = contentBottom - chartY - 40
    fillRoundedRect(ctx, padX, chartY, W - padX * 2, chartH, 40, 'rgba(18, 12, 34, 0.72)', { color: 'rgba(255,255,255,0.16)', width: 2 })
    const maxH = Math.max(1, ...summary.habits.hours)
    const innerW = W - padX * 2 - 72
    const barGap = 8
    const barW = (innerW - barGap * 23) / 24
    const maxBarH = chartH - 170
    const baseLineY = chartY + chartH - 96
    for (let h = 0; h < 24; h++) {
      const val = summary.habits.hours[h] || 0
      const bh = Math.max(12, (val / maxH) * maxBarH)
      const bx = padX + 36 + h * (barW + barGap)
      fillRoundedRect(ctx, bx, baseLineY - bh, barW, bh, 8, h === fav ? pal.accent : pal.barMuted)
    }
    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(600, 26)
    const labels = [0, 6, 12, 18, 20, 23]
    labels.forEach((h, idx) => {
      ctx.textAlign = idx === 0 ? 'left' : idx === labels.length - 1 ? 'right' : 'center'
      const lx = padX + 36 + (h / 23) * innerW
      ctx.fillText(`${h} h`, lx, baseLineY + 28)
    })
  } else if (slideId === 'weekday') {
    const fav = summary.habits.favoriteWeekday ?? 0
    const chartH = contentBottom - contentTop - 40
    fillRoundedRect(ctx, padX, contentTop, W - padX * 2, chartH, 40, 'rgba(12, 18, 42, 0.72)', { color: 'rgba(255,255,255,0.16)', width: 2 })
    const minsList = summary.habits.weekdays.map(ms => minutesFromMs(ms))
    const maxW = Math.max(1, ...minsList)
    const innerW = W - padX * 2 - 72
    const barGap = 18
    const barW = (innerW - barGap * 6) / 7
    const baseLineY = contentTop + chartH - 108
    const maxBarH = chartH - 240
    for (let d = 0; d < 7; d++) {
      const m = minsList[d] || 0
      const bh = Math.max(20, (m / maxW) * maxBarH)
      const bx = padX + 36 + d * (barW + barGap)
      const isPeak = d === fav
      fillRoundedRect(ctx, bx, baseLineY - bh, barW, bh, 18, isPeak ? pal.accent : pal.barMuted)
      ctx.textAlign = 'center'
      ctx.fillStyle = isPeak ? pal.accent : pal.textMuted
      ctx.font = displayFont(800, 28)
      ctx.fillText(m.toLocaleString(locale), bx + barW / 2, baseLineY - bh - 48)
      ctx.fillStyle = isPeak ? '#ffffff' : pal.textMuted
      ctx.font = sansFont(isPeak ? 700 : 600, 30)
      ctx.fillText(t(`recap.weekdays.short${d}`), bx + barW / 2, baseLineY + 28)
    }
  } else if (slideId === 'streak') {
    const streak = summary.habits.longestStreak
    const days = streak?.days ?? 0
    ctx.textAlign = 'left'
    ctx.fillStyle = '#ffffff'
    ctx.font = displayFont(900, 140)
    ctx.fillText(tp('recap.meta.day', days, { count: days.toLocaleString(locale) }), padX, contentTop)

    const calY = contentTop + 210
    const calH = 680
    fillRoundedRect(ctx, padX, calY, W - padX * 2, calH, 40, 'rgba(9, 24, 16, 0.72)', { color: 'rgba(255,255,255,0.16)', width: 2 })
    const { year: calYear, month: calMonth, count: totalDays } = streakCalendarMonth(summary)
    const calTitle = capitalizeFirst(formatPeriodLabel(`${calYear}-${String(calMonth).padStart(2, '0')}`, false, locale, t), locale)

    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(600, 28)
    ctx.textAlign = 'left'
    ctx.fillText(calTitle, padX + 38, calY + 34)
    ctx.textAlign = 'right'
    const rightCal = summary.kind === 'month'
      ? t('recap.meta.ofTotalDays', { active: summary.totals.activeDays, total: totalDays })
      : tp('recap.meta.activeDay', summary.totals.activeDays, { count: summary.totals.activeDays.toLocaleString(locale) })
    ctx.fillText(rightCal, W - padX - 38, calY + 34)

    const cellGap = 14
    const cellW = (W - padX * 2 - 76 - cellGap * 6) / 7
    const cellH = 88
    for (let day = 1; day <= totalDays; day++) {
      const idx = day - 1
      const col = idx % 7
      const row = Math.floor(idx / 7)
      const cx = padX + 38 + col * (cellW + cellGap)
      const cy = calY + 100 + row * (cellH + cellGap)
      const iso = `${calYear}-${String(calMonth).padStart(2, '0')}-${String(day).padStart(2, '0')}`
      const inStreak = Boolean(streak && iso >= streak.from && iso <= streak.to)
      const isBiggest = summary.habits.biggestDay?.day === iso
      fillRoundedRect(
        ctx,
        cx,
        cy,
        cellW,
        cellH,
        18,
        inStreak ? pal.accent : 'rgba(255,255,255,0.08)',
        isBiggest ? { color: '#ffffff', width: 5 } : { color: inStreak ? pal.accent : 'rgba(255,255,255,0.14)', width: 1.5 },
      )
      ctx.textAlign = 'center'
      ctx.fillStyle = inStreak ? pal.onAccent : pal.textMuted
      ctx.font = displayFont(inStreak ? 800 : 600, 30)
      ctx.fillText(String(day), cx + cellW / 2, cy + 28)
    }

    if (summary.habits.biggestDay) {
      const bandY = calY + calH + 34
      fillRoundedRect(ctx, padX, bandY, W - padX * 2, 166, 36, 'rgba(15, 36, 24, 0.82)', { color: pal.accent, width: 2.5 })
      ctx.textAlign = 'left'
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, 34)
      drawTextEllipsis(
        ctx,
        t('recap.story.streakBiggestTitle', { date: formatDayMonth(summary.habits.biggestDay.day, locale) }),
        padX + 36,
        bandY + 44,
        W - padX * 2 - 260,
      )
      ctx.fillStyle = pal.accent
      ctx.font = displayFont(900, 50)
      ctx.textAlign = 'right'
      ctx.fillText(`${formatMinutes(summary.habits.biggestDay.listenedMs, locale)} min`, W - padX - 36, bandY + 52)
    }
  } else if (slideId === 'discoveries') {
    const boxW = (W - padX * 2 - 28) / 2
    const boxY = contentTop
    fillRoundedRect(ctx, padX, boxY, boxW, 280, 36, 'rgba(40, 18, 8, 0.76)', { color: 'rgba(255,255,255,0.18)', width: 2 })
    fillRoundedRect(ctx, padX + boxW + 28, boxY, boxW, 280, 36, 'rgba(40, 18, 8, 0.76)', { color: 'rgba(255,255,255,0.18)', width: 2 })
    ctx.textAlign = 'left'
    ctx.fillStyle = pal.accent
    ctx.font = displayFont(900, 118)
    ctx.fillText(summary.discoveries.newTracks.toLocaleString(locale), padX + 36, boxY + 44)
    ctx.fillText(summary.discoveries.newArtists.toLocaleString(locale), padX + boxW + 64, boxY + 44)
    ctx.fillStyle = pal.textMuted
    ctx.font = sansFont(600, 30)
    ctx.fillText(t('recap.story.discoveriesNewSongs'), padX + 36, boxY + 196)
    ctx.fillText(t('recap.story.discoveriesNewArtists'), padX + boxW + 64, boxY + 196)

    const topNew = summary.discoveries.topNew.slice(0, 3)
    const imgs = await Promise.all(topNew.map(tr => loadSafeCanvasImage(tr.artwork, 512, artworkResolver)))
    if (topNew.length) {
      ctx.fillStyle = '#ffffff'
      ctx.font = displayFont(800, 34)
      ctx.fillText(t('recap.story.discoveriesTopHeading', { count: topNew.length }), padX, boxY + 340)
      topNew.forEach((tr, i) => {
        const ry = boxY + 410 + i * 228
        fillRoundedRect(ctx, padX, ry, W - padX * 2, 200, 32, 'rgba(30, 14, 8, 0.78)', { color: i === 0 ? pal.accent : 'rgba(255,255,255,0.16)', width: i === 0 ? 3 : 2 })
        ctx.fillStyle = pal.accent
        ctx.font = displayFont(900, 46)
        ctx.textAlign = 'center'
        ctx.fillText(String(i + 1), padX + 58, ry + 72)
        drawArtworkBox(ctx, imgs[i] ?? null, padX + 114, ry + 34, 132, 132, 20, pal, false, { color: 'rgba(255,255,255,0.2)', width: 2 }, tr.title)
        ctx.textAlign = 'left'
        ctx.fillStyle = '#ffffff'
        ctx.font = displayFont(800, 36)
        drawTextEllipsis(ctx, tr.title, padX + 276, ry + 50, W - padX - (padX + 276) - 220)
        ctx.fillStyle = pal.textMuted
        ctx.font = sansFont(500, 26)
        drawTextEllipsis(ctx, tr.artist, padX + 276, ry + 106, W - padX - (padX + 276) - 220)
        ctx.textAlign = 'right'
        ctx.fillStyle = '#ffffff'
        ctx.font = displayFont(800, 34)
        ctx.fillText(`${formatMinutes(tr.listenedMs, locale)} min`, W - padX - 32, ry + 56)
        ctx.fillStyle = pal.accent
        ctx.font = sansFont(600, 25)
        ctx.fillText(t('recap.meta.playShort', { count: tr.plays.toLocaleString(locale) }), W - padX - 32, ry + 110)
      })
    }
  }

  drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
  return canvasToBlob(canvas)
}

export async function blobToBase64(blob: Blob): Promise<string> {
  const buffer = await blob.arrayBuffer()
  const bytes = new Uint8Array(buffer)
  const chunkSize = 0x8000
  let binary = ''
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const chunk = bytes.subarray(i, i + chunkSize)
    binary += String.fromCharCode(...chunk)
  }
  return btoa(binary)
}

export async function shareOrDownloadPng(blob: Blob, filename: string, title: string): Promise<'shared' | 'downloaded' | 'cancelled'> {
  if (!isBrowser()) return 'downloaded'
  const file = new File([blob], filename, { type: 'image/png' })
  try {
    if (typeof navigator !== 'undefined' && navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file], title })
      return 'shared'
    }
  } catch (err: unknown) {
    if (err instanceof Error && err.name === 'AbortError') return 'cancelled'
  }

  const url = URL.createObjectURL(blob)
  const anchor = document.createElement('a')
  anchor.href = url
  anchor.download = filename
  document.body.appendChild(anchor)
  anchor.click()
  anchor.remove()
  window.setTimeout(() => URL.revokeObjectURL(url), 30000)
  return 'downloaded'
}
