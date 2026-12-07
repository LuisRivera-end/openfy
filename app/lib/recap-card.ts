import type { RecapSummary } from '../../shared/types/recap'
import { albumDominant } from '../../shared/utils/album-tint'
import { artworkUrl, largeArtworkUrl, type ArtworkSize } from '../../shared/utils/artwork'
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
  type StoryTone,
} from './recap-format'

export type RecapTranslator = (key: string, params?: Record<string, string | number>) => string
export type RecapPluralTranslator = (baseKey: string, count: number, params?: Record<string, string | number>) => string

export interface RecapCardContext {
  locale: string
  t: RecapTranslator
  tp: RecapPluralTranslator
}

interface TonePalette {
  bgTop: string
  bgMid: string
  bgBot: string
  bgOrb: string
  surface: string
  surfaceRaised: string
  border: string
  hairline: string
  text: string
  textMuted: string
  accent: string
  accentAlt: string
  barMuted: string
  onAccent: string
}

const TONE_PALETTES: Record<StoryTone, TonePalette> = {
  emerald: {
    bgTop: '#166b5b',
    bgMid: '#0c3d38',
    bgBot: '#081c22',
    bgOrb: '#472882',
    surface: '#0f3b37',
    surfaceRaised: '#15524c',
    border: '#6ee7c8',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#dcf7ef',
    accent: '#6cf5ba',
    accentAlt: '#d5c4ff',
    barMuted: '#76c9b4',
    onAccent: '#062216',
  },
  violet: {
    bgTop: '#5829a8',
    bgMid: '#2d1666',
    bgBot: '#11092b',
    bgOrb: '#14635c',
    surface: '#281557',
    surfaceRaised: '#391f78',
    border: '#b99eff',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#ebe3ff',
    accent: '#6cf5ba',
    accentAlt: '#d9c8ff',
    barMuted: '#b4a1f5',
    onAccent: '#0a1f15',
  },
  indigo: {
    bgTop: '#2841b8',
    bgMid: '#16246e',
    bgBot: '#090f33',
    bgOrb: '#4d228f',
    surface: '#172469',
    surfaceRaised: '#203187',
    border: '#8cb2ff',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#e0ebff',
    accent: '#8ce5ff',
    accentAlt: '#d5c4ff',
    barMuted: '#80a5ff',
    onAccent: '#081c29',
  },
  crimson: {
    bgTop: '#912147',
    bgMid: '#4f1128',
    bgBot: '#1d0610',
    bgOrb: '#5e1966',
    surface: '#451124',
    surfaceRaised: '#611833',
    border: '#ff9bb8',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#ffe0e8',
    accent: '#ffb8a1',
    accentAlt: '#ffd6e4',
    barMuted: '#f58cb0',
    onAccent: '#29090d',
  },
  forest: {
    bgTop: '#1b6b33',
    bgMid: '#0f3d1e',
    bgBot: '#061a0d',
    bgOrb: '#124c5c',
    surface: '#113b1e',
    surfaceRaised: '#185229',
    border: '#7ee695',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#dffae5',
    accent: '#c2f768',
    accentAlt: '#78f5ad',
    barMuted: '#72cf89',
    onAccent: '#0c2105',
  },
  amber: {
    bgTop: '#943c14',
    bgMid: '#542009',
    bgBot: '#210b03',
    bgOrb: '#701f3b',
    surface: '#471c09',
    surfaceRaised: '#66280d',
    border: '#ffab73',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#ffe5d4',
    accent: '#ffcb77',
    accentAlt: '#ffe2b3',
    barMuted: '#f29a63',
    onAccent: '#291403',
  },
  ocean: {
    bgTop: '#106482',
    bgMid: '#0c3852',
    bgBot: '#181445',
    bgOrb: '#4e2a8c',
    surface: '#0d384f',
    surfaceRaised: '#144d6b',
    border: '#73d7f5',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#dcf4fc',
    accent: '#5ef2cb',
    accentAlt: '#d0bfff',
    barMuted: '#7cc4eb',
    onAccent: '#05241c',
  },
  signature: {
    bgTop: '#166b5b',
    bgMid: '#103242',
    bgBot: '#1b1140',
    bgOrb: '#5528a3',
    surface: '#123e42',
    surfaceRaised: '#164f4d',
    border: '#78f0c8',
    hairline: 'rgba(255,255,255,0.2)',
    text: '#ffffff',
    textMuted: '#dcf7ef',
    accent: '#6cf5ba',
    accentAlt: '#d5c4ff',
    barMuted: '#76c9b4',
    onAccent: '#062216',
  },
}

const FONT_STACK = '"Segoe UI Variable Display", "Segoe UI Variable", "Segoe UI", -apple-system, BlinkMacSystemFont, system-ui, sans-serif'

function fontSpec(weight: number, px: number): string {
  return `${weight} ${px}px ${FONT_STACK}`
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

function drawRadialGlow(ctx: CanvasRenderingContext2D, cx: number, cy: number, radius: number, color: string) {
  const grad = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius)
  grad.addColorStop(0, color)
  grad.addColorStop(1, 'rgba(0,0,0,0)')
  ctx.fillStyle = grad
  ctx.fillRect(cx - radius, cy - radius, radius * 2, radius * 2)
}

function drawStageBackground(ctx: CanvasRenderingContext2D, w: number, h: number, pal: TonePalette) {
  const base = ctx.createLinearGradient(0, 0, w * 0.15, h)
  base.addColorStop(0, pal.bgMid)
  base.addColorStop(1, pal.bgBot)
  ctx.fillStyle = base
  ctx.fillRect(0, 0, w, h)

  drawRadialGlow(ctx, w * 0.16, h * 0.1, w * 0.85, pal.bgTop)
  drawRadialGlow(ctx, w * 0.88, h * 0.9, w * 0.8, pal.bgOrb)

  // Signature acoustic arcs
  ctx.save()
  ctx.lineWidth = 3
  ctx.strokeStyle = pal.accent
  ctx.globalAlpha = 0.18
  ctx.beginPath()
  ctx.arc(w * 0.85, h * 0.14, w * 0.36, 0, Math.PI * 2)
  ctx.stroke()

  ctx.lineWidth = 2
  ctx.strokeStyle = '#ffffff'
  ctx.globalAlpha = 0.1
  ctx.beginPath()
  ctx.arc(w * 0.85, h * 0.14, w * 0.52, 0, Math.PI * 2)
  ctx.stroke()

  ctx.lineWidth = 3
  ctx.strokeStyle = pal.accentAlt
  ctx.globalAlpha = 0.18
  ctx.beginPath()
  ctx.arc(w * 0.14, h * 0.9, w * 0.42, 0, Math.PI * 2)
  ctx.stroke()
  ctx.restore()
}

function drawBrandMark(ctx: CanvasRenderingContext2D, x: number, y: number, size: number, accent: string) {
  ctx.save()
  const r = (112 / 512) * size
  fillRoundedRect(ctx, x, y, size, size, r, '#09090b')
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
  ctx.strokeStyle = 'rgba(255,255,255,0.22)'
  ctx.lineWidth = 2
  ctx.beginPath()
  ctx.moveTo(padX, y)
  ctx.lineTo(w - padX, y)
  ctx.stroke()

  drawBrandMark(ctx, padX, y + 26, 52, pal.accent)
  ctx.fillStyle = '#ffffff'
  ctx.font = fontSpec(800, 34)
  ctx.textBaseline = 'middle'
  ctx.textAlign = 'left'
  ctx.fillText('Openfy', padX + 70, y + 52)

  ctx.fillStyle = pal.textMuted
  ctx.font = fontSpec(700, 28)
  ctx.textAlign = 'right'
  drawTextEllipsis(ctx, rightText, w - padX, y + 52, w - padX * 2 - 260)
  ctx.restore()
}

async function loadSafeCanvasImage(rawSource: string | null | undefined, size: ArtworkSize = 512): Promise<HTMLImageElement | null> {
  if (!rawSource || !import.meta.client) return null
  const url = artworkUrl(rawSource, size)
  if (!url) return null
  return await new Promise<HTMLImageElement | null>((resolve) => {
    const img = new Image()
    img.crossOrigin = 'anonymous'
    const timer = window.setTimeout(() => resolve(null), 4000)
    img.onload = () => {
      window.clearTimeout(timer)
      try {
        const probe = document.createElement('canvas')
        probe.width = probe.height = 1
        const pctx = probe.getContext('2d')
        if (!pctx) { resolve(null); return }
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

  if (img) {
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
      ctx.font = fontSpec(850, Math.round(Math.min(w, h) * 0.44))
      ctx.textAlign = 'center'
      ctx.textBaseline = 'middle'
      ctx.fillText(initial, x + w / 2, y + h / 2 + Math.min(w, h) * 0.03)
    } else {
      // Subtle decorative vinyl disc inside fallback gradient
      ctx.strokeStyle = pal.accent
      ctx.globalAlpha = 0.35
      ctx.lineWidth = Math.max(2, w * 0.025)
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
  if (!img || !import.meta.client) return null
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

async function prepareFontReady() {
  if (import.meta.client && document.fonts?.ready) {
    await document.fonts.ready.catch(() => {})
  }
}

export async function renderSummaryCardBlob(summary: RecapSummary, ctxInfo: RecapCardContext): Promise<Blob> {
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
  const loadedCovers = await Promise.all(coverSources.map(src => loadSafeCanvasImage(src)))

  // Top section
  ctx.textAlign = 'left'
  ctx.textBaseline = 'top'
  ctx.fillStyle = pal.accent
  ctx.font = fontSpec(800, 32)
  ctx.fillText(periodLabel, padX, 78)

  ctx.fillStyle = '#ffffff'
  ctx.font = fontSpec(900, 70)
  const titleLines = wrapLines(ctx, t('recap.story.summaryCardTitle'), W - padX * 2 - 424, 2)
  let titleY = 128
  for (const line of titleLines) {
    ctx.fillText(line, padX, titleY)
    titleY += 74
  }

  ctx.fillStyle = '#ffffff'
  ctx.font = fontSpec(900, 138)
  ctx.fillText(formatMinutes(summary.totals.listenedMs, locale), padX, Math.max(276, titleY + 18))

  ctx.fillStyle = pal.accent
  ctx.font = fontSpec(800, 34)
  ctx.fillText(t('recap.sections.minutesListened'), padX, Math.max(418, titleY + 160))

  // 2x2 Mosaic
  const mx = W - padX - 384
  const my = 78
  fillRoundedRect(ctx, mx, my, 384, 384, 36, pal.surfaceRaised, { color: pal.accent, width: 3 })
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

  // 2x3 Grid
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

  const cells: Array<{ label: string; value: string; sub: string; style: 'highlight' | 'lila' | 'default' }> = [
    {
      label: t('recap.story.summaryTopTrack'),
      value: topTrack?.title ?? '—',
      sub: topTrack ? `${topTrack.artist} · ${tp('recap.meta.playFull', topTrack.plays)}` : '',
      style: 'highlight',
    },
    {
      label: t('recap.story.summaryTopArtist'),
      value: topArtist?.name ?? '—',
      sub: topArtist ? `${formatMinutes(topArtist.listenedMs, locale)} min · ${tp('recap.meta.playFull', topArtist.plays)}` : '',
      style: 'lila',
    },
    {
      label: t('recap.story.summaryTopAlbum'),
      value: topAlbum?.name ?? (topTrack?.album ?? t('recap.meta.singleLabel')),
      sub: topAlbum ? `${topAlbum.subtitle} · ${tp('recap.meta.minuteFull', minutesFromMs(topAlbum.listenedMs))}` : '',
      style: 'default',
    },
    {
      label: topGenre ? t('recap.story.summaryTopGenre') : t('recap.sections.distinctTracks'),
      value: topGenre ? topGenre.name : summary.totals.distinctTracks.toLocaleString(locale),
      sub: topGenre
        ? `${formatMinutes(topGenre.listenedMs, locale)} ${t('recap.sections.minutesShort')}`
        : `${summary.totals.distinctArtists.toLocaleString(locale)} ${t('recap.sections.distinctArtists')}`,
      style: 'default',
    },
    {
      label: t('recap.story.summaryHoursAndDay'),
      value: `${favHour} · ${favWeekday}`,
      sub: `${favHourMins} min · ${favWeekdayMins} min`,
      style: 'default',
    },
    {
      label: t('recap.story.summaryStreakAndNew'),
      value: `${tp('recap.meta.day', streakDays)} · ${summary.discoveries.newTracks.toLocaleString(locale)}`,
      sub: summary.discoveries.newTracks > 0 || summary.discoveries.newArtists > 0
        ? `${summary.discoveries.newTracks.toLocaleString(locale)} ${t('recap.story.discoveriesNewSongs')} · ${summary.discoveries.newArtists.toLocaleString(locale)} ${t('recap.story.discoveriesNewArtists')}`
        : tp('recap.meta.activeDay', summary.totals.activeDays),
      style: 'default',
    },
  ]

  const gridTop = 526
  const cellW = (W - padX * 2 - 22) / 2
  const cellH = 196
  const cellGap = 22
  cells.forEach((cell, idx) => {
    const col = idx % 2
    const row = Math.floor(idx / 2)
    const cx = padX + col * (cellW + cellGap)
    const cy = gridTop + row * (cellH + cellGap)
    const bg = cell.style === 'highlight' ? '#16524d' : cell.style === 'lila' ? '#2b185e' : '#103b40'
    const borderColor = cell.style === 'highlight' ? '#6cf5ba' : cell.style === 'lila' ? '#d5c4ff' : '#6ee7c8'
    const borderWidth = cell.style === 'default' ? 2 : 3
    fillRoundedRect(ctx, cx, cy, cellW, cellH, 28, bg, { color: borderColor, width: borderWidth })

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = cell.style === 'lila' ? '#ebe3ff' : '#dcf7ef'
    ctx.font = fontSpec(700, 24)
    drawTextEllipsis(ctx, cell.label, cx + 30, cy + 26, cellW - 60)

    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 40)
    drawTextEllipsis(ctx, cell.value, cx + 30, cy + 72, cellW - 60)

    ctx.fillStyle = cell.style === 'lila' ? '#d5c4ff' : '#6cf5ba'
    ctx.font = fontSpec(600, 23)
    drawTextEllipsis(ctx, cell.sub, cx + 30, cy + 136, cellW - 60)
  })

  const footMeta = `${tp('recap.meta.playFull', summary.totals.plays)} · ${tp('counts.song', summary.totals.distinctTracks)}`
  drawFooter(ctx, W, H - 152, pal, footMeta)

  return canvasToBlob(canvas)
}

export async function renderStorySlideCardBlob(
  summary: RecapSummary,
  slideId: RecapSlideKind,
  ctxInfo: RecapCardContext,
): Promise<Blob> {
  if (slideId === 'summary') {
    return renderSummaryCardBlob(summary, ctxInfo)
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

  // Spotlight slides (final state) & topTracks use cover-derived backgrounds instead of static stage tones.
  if (slideId === 'topArtist') {
    const artist = summary.top.artists[0]
    let artistSource = artist?.artwork ?? null
    if (artistSource) {
      try { artistSource = largeArtworkUrl(artistSource) } catch { /* keep raw source */ }
    }
    const img = await loadSafeCanvasImage(artistSource, 1024)
    const dominant = extractCanvasDominantColor(img)

    ctx.fillStyle = pal.bgBot
    ctx.fillRect(0, 0, W, H)
    drawRadialGlow(ctx, W * 0.5, H * 0.38, W * 0.9, dominant ?? pal.bgTop)
    drawRadialGlow(ctx, W * 0.2, H * 0.78, W * 0.7, pal.bgOrb)

    const scrim = ctx.createLinearGradient(0, 0, 0, H)
    scrim.addColorStop(0, 'rgba(6, 9, 16, 0.54)')
    scrim.addColorStop(0.45, 'rgba(6, 9, 16, 0.36)')
    scrim.addColorStop(0.82, 'rgba(6, 9, 16, 0.78)')
    scrim.addColorStop(1, 'rgba(6, 9, 16, 0.94)')
    ctx.fillStyle = scrim
    ctx.fillRect(0, 0, W, H)

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(800, 34)
    ctx.fillText(periodLabel, padX, 104)

    const artSize = 700
    const artX = (W - artSize) / 2
    const artY = 360
    ctx.save()
    ctx.shadowColor = 'rgba(0, 0, 0, 0.58)'
    ctx.shadowBlur = 64
    ctx.shadowOffsetY = 22
    drawArtworkBox(
      ctx,
      img,
      artX,
      artY,
      artSize,
      artSize,
      84,
      pal,
      false,
      { color: 'rgba(255,255,255,0.26)', width: 4 },
      artist?.name,
    )
    ctx.restore()

    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(700, 38)
    ctx.fillText(t('recap.story.topArtistTitle'), padX, 1190)

    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 96)
    const nameLines = wrapLines(ctx, artist?.name ?? '', W - padX * 2, 2)
    let ny = 1252
    for (const line of nameLines) {
      ctx.fillText(line, padX, ny)
      ny += 104
    }

    if (artist) {
      const meta = `${t('recap.meta.minuteShort', { count: formatMinutes(artist.listenedMs, locale) })} · ${t('recap.meta.playShort', { count: artist.plays.toLocaleString(locale) })}`
      ctx.fillStyle = pal.textMuted
      ctx.font = fontSpec(700, 36)
      drawTextEllipsis(ctx, meta, padX, Math.min(1560, ny + 18), W - padX * 2)
    }

    drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
    return canvasToBlob(canvas)
  }

  if (slideId === 'topAlbum') {
    const album = summary.top.albums[0]
    const img = await loadSafeCanvasImage(album?.artwork)
    const dominant = extractCanvasDominantColor(img)

    ctx.fillStyle = pal.bgBot
    ctx.fillRect(0, 0, W, H)
    drawRadialGlow(ctx, W * 0.5, H * 0.38, W * 0.9, dominant ?? pal.bgTop)
    drawRadialGlow(ctx, W * 0.2, H * 0.78, W * 0.7, pal.bgOrb)

    const scrim = ctx.createLinearGradient(0, 0, 0, H)
    scrim.addColorStop(0, 'rgba(6, 9, 16, 0.54)')
    scrim.addColorStop(0.45, 'rgba(6, 9, 16, 0.36)')
    scrim.addColorStop(0.82, 'rgba(6, 9, 16, 0.78)')
    scrim.addColorStop(1, 'rgba(6, 9, 16, 0.94)')
    ctx.fillStyle = scrim
    ctx.fillRect(0, 0, W, H)

    ctx.textAlign = 'left'
    ctx.textBaseline = 'top'
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(800, 34)
    ctx.fillText(periodLabel, padX, 104)

    const artSize = 720
    const artX = (W - artSize) / 2
    const artY = 380
    ctx.save()
    ctx.shadowColor = 'rgba(0, 0, 0, 0.65)'
    ctx.shadowBlur = 64
    ctx.shadowOffsetY = 24
    drawArtworkBox(ctx, img, artX, artY, artSize, artSize, 48, pal, false, { color: 'rgba(255,255,255,0.3)', width: 4 })
    ctx.restore()

    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(600, 38)
    ctx.fillText(t('recap.story.topAlbumTitle'), padX, 1210)

    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 82)
    const albumLines = wrapLines(ctx, album?.name ?? '', W - padX * 2, 2)
    let ay = 1268
    for (const line of albumLines) {
      ctx.fillText(line, padX, ay)
      ay += 90
    }

    if (album) {
      const meta = `${album.subtitle ? `${album.subtitle} · ` : ''}${formatMinutes(album.listenedMs, locale)} min · ${t('recap.meta.playShort', { count: album.plays.toLocaleString(locale) })}`
      ctx.fillStyle = pal.accent
      ctx.font = fontSpec(700, 36)
      drawTextEllipsis(ctx, meta, padX, Math.min(1560, ay + 18), W - padX * 2)
    }

    drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
    return canvasToBlob(canvas)
  }

  let preloadedTrackImgs: Array<HTMLImageElement | null> | null = null
  if (slideId === 'topTracks') {
    const fallbacks = ['#166b5b', '#4d228f', '#7a5210', '#2b4f6e', '#106482']
    const topFive = summary.top.tracks.slice(0, 5)
    preloadedTrackImgs = await Promise.all(topFive.map(tr => loadSafeCanvasImage(tr.artwork)))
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
    veil.addColorStop(0, 'rgba(6, 9, 16, 0.48)')
    veil.addColorStop(0.2, 'rgba(6, 9, 16, 0.46)')
    veil.addColorStop(0.36, 'rgba(6, 9, 16, 0.22)')
    veil.addColorStop(0.82, 'rgba(6, 9, 16, 0.22)')
    veil.addColorStop(0.92, 'rgba(6, 9, 16, 0.48)')
    veil.addColorStop(1, 'rgba(6, 9, 16, 0.54)')
    ctx.fillStyle = veil
    ctx.fillRect(0, 0, W, H)
  } else {
    drawStageBackground(ctx, W, H, pal)
  }

  // Determine slide heading & subtitle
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

  // Header block
  ctx.textAlign = 'left'
  ctx.textBaseline = 'top'
  ctx.fillStyle = pal.accent
  ctx.font = fontSpec(800, 34)
  ctx.fillText(periodLabel, padX, 104)

  ctx.fillStyle = '#ffffff'
  ctx.font = fontSpec(900, 86)
  const headLines = wrapLines(ctx, title, W - padX * 2, 2)
  let yCursor = 160
  for (const line of headLines) {
    ctx.fillText(line, padX, yCursor)
    yCursor += 92
  }

  if (subtitle) {
    yCursor += 10
    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(500, 34)
    const subLines = wrapLines(ctx, subtitle, W - padX * 2, 2)
    for (const line of subLines) {
      ctx.fillText(line, padX, yCursor)
      yCursor += 44
    }
  }

  const contentTop = Math.max(390, yCursor + 34)
  const contentBottom = 1690

  // Draw slide body
  if (slideId === 'intro') {
    const sources = [
      summary.top.tracks[0]?.artwork,
      summary.top.tracks[1]?.artwork ?? summary.top.albums[0]?.artwork,
      summary.top.tracks[2]?.artwork ?? summary.top.artists[0]?.artwork,
    ]
    const imgs = await Promise.all(sources.map(src => loadSafeCanvasImage(src)))
    const stageY = contentTop + 30
    drawArtworkBox(ctx, imgs[1] ?? imgs[0] ?? null, W - padX - 360, stageY, 360, 360, 44, pal, false, { color: pal.accentAlt, width: 4 })
    drawArtworkBox(ctx, imgs[0] ?? null, padX, stageY + 80, 520, 520, 48, pal, false, { color: pal.accent, width: 5 })
    drawArtworkBox(ctx, imgs[2] ?? imgs[0] ?? null, W - padX - 330, stageY + 420, 330, 330, 40, pal, false, { color: pal.border, width: 4 })

    const stripY = contentBottom - 90
    ctx.strokeStyle = pal.hairline
    ctx.lineWidth = 2
    ctx.beginPath()
    ctx.moveTo(padX, stripY)
    ctx.lineTo(W - padX, stripY)
    ctx.stroke()

    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(700, 32)
    ctx.textAlign = 'left'
    ctx.fillText(formatDateRange(summary.from, summary.to, locale), padX, stripY + 26)
    ctx.textAlign = 'right'
    ctx.fillText(tp('recap.meta.activeDay', summary.totals.activeDays), W - padX, stripY + 26)
  } else if (slideId === 'minutes') {
    const cardY = contentTop + 40
    const cardH = 540
    fillRoundedRect(ctx, padX, cardY, W - padX * 2, cardH, 44, pal.surface, { color: pal.border, width: 4 })
    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 196)
    ctx.textAlign = 'left'
    ctx.fillText(formatMinutes(summary.totals.listenedMs, locale), padX + 52, cardY + 96)
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(800, 48)
    ctx.fillText(t('recap.sections.minutesListened'), padX + 52, cardY + 340)

    const stats = [
      { v: summary.totals.plays.toLocaleString(locale), l: t('recap.sections.plays') },
      { v: summary.totals.distinctTracks.toLocaleString(locale), l: t('recap.sections.tracksShort') },
      { v: summary.totals.distinctArtists.toLocaleString(locale), l: t('recap.sections.artistsShort') },
    ]
    const boxY = cardY + cardH + 40
    const boxW = (W - padX * 2 - 32) / 3
    stats.forEach((st, idx) => {
      const bx = padX + idx * (boxW + 16)
      fillRoundedRect(ctx, bx, boxY, boxW, 240, 32, pal.surface, { color: pal.border, width: 3 })
      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(900, 62)
      drawTextEllipsis(ctx, st.v, bx + 28, boxY + 46, boxW - 56)
      ctx.fillStyle = pal.textMuted
      ctx.font = fontSpec(600, 30)
      drawTextEllipsis(ctx, st.l, bx + 28, boxY + 148, boxW - 56)
    })
  } else if (slideId === 'topTrack') {
    const top = summary.top.tracks[0]!
    const img = await loadSafeCanvasImage(top.artwork)
    const artSize = 680
    const artX = (W - artSize) / 2
    const artY = contentTop + 20
    drawArtworkBox(ctx, img, artX, artY, artSize, artSize, 48, pal, false, { color: pal.accent, width: 6 })

    const metaY = artY + artSize + 48
    const metaH = contentBottom - metaY - 20
    fillRoundedRect(ctx, padX, metaY, W - padX * 2, Math.max(300, metaH), 40, pal.surfaceRaised, { color: pal.border, width: 3 })
    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 66)
    drawTextEllipsis(ctx, top.title, padX + 42, metaY + 42, W - padX * 2 - 84)
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(800, 38)
    drawTextEllipsis(ctx, top.artist, padX + 42, metaY + 132, W - padX * 2 - 84)

    ctx.strokeStyle = pal.hairline
    ctx.lineWidth = 2
    ctx.beginPath()
    ctx.moveTo(padX + 42, metaY + 210)
    ctx.lineTo(W - padX - 42, metaY + 210)
    ctx.stroke()

    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(600, 32)
    const albumLabel = top.album ? t('recap.meta.albumPrefix', { album: top.album }) : t('recap.meta.singleLabel')
    drawTextEllipsis(ctx, albumLabel, padX + 42, metaY + 236, W - padX * 2 - 280)
    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(800, 38)
    ctx.textAlign = 'right'
    ctx.fillText(t('recap.meta.minuteShort', { count: formatMinutes(top.listenedMs, locale) }), W - padX - 42, metaY + 232)
  } else if (slideId === 'topTracks' || slideId === 'topArtists' || slideId === 'topAlbums') {
    const entries = slideId === 'topTracks'
      ? summary.top.tracks.map(tr => ({ name: tr.title, sub: tr.artist, artwork: tr.artwork, listenedMs: tr.listenedMs, plays: tr.plays }))
      : slideId === 'topArtists'
        ? summary.top.artists.map(ar => ({ name: ar.name, sub: tp('recap.meta.playFull', ar.plays), artwork: ar.artwork, listenedMs: ar.listenedMs, plays: ar.plays }))
        : summary.top.albums.map(al => ({ name: al.name, sub: al.subtitle, artwork: al.artwork, listenedMs: al.listenedMs, plays: al.plays }))

    const isArtist = slideId === 'topArtists'
    const isTracksGradient = slideId === 'topTracks'
    const imgs = preloadedTrackImgs ?? await Promise.all(entries.map(e => loadSafeCanvasImage(e.artwork)))
    const wrapRankedTitle = (text: string, maxWidth: number): string[] => {
      const wrapped = wrapLines(ctx, text, maxWidth, 2)
      if (wrapped.length === 1 && ctx.measureText(wrapped[0]!).width > maxWidth) {
        const raw = wrapped[0]!
        let split = raw.length
        while (split > 1 && ctx.measureText(raw.slice(0, split)).width > maxWidth) split--
        const first = raw.slice(0, Math.max(1, split))
        let rest = raw.slice(first.length)
        if (ctx.measureText(rest).width > maxWidth) {
          while (rest.length > 1 && ctx.measureText(rest + '…').width > maxWidth) rest = rest.slice(0, -1)
          rest += '…'
        }
        return rest ? [first, rest] : [first]
      }
      return wrapped
    }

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
        isTracksGradient ? 'rgba(8, 12, 22, 0.78)' : pal.surfaceRaised,
        { color: pal.accent, width: 3 },
      )
      drawArtworkBox(ctx, imgs[0] ?? null, padX + 36, heroY + 38, 236, 236, 26, pal, isArtist, { color: pal.accent, width: 3 }, isArtist ? hero.name : undefined)

      const mx = padX + 308
      const maxHeroTextW = W - padX - mx - 36
      const badgeLabel = t('recap.meta.rankBadge', { rank: 1 })
      ctx.font = fontSpec(800, 28)
      const bw = Math.max(130, ctx.measureText(badgeLabel).width + 44)
      fillRoundedRect(ctx, mx, heroY + 28, bw, 44, 22, pal.accent)
      ctx.fillStyle = pal.onAccent
      ctx.textAlign = 'left'
      ctx.fillText(badgeLabel, mx + 22, heroY + 35)

      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(900, 46)
      const heroLines = wrapRankedTitle(hero.name, maxHeroTextW)
      let hy = heroY + 86
      for (const line of heroLines) {
        drawTextEllipsis(ctx, line, mx, hy, maxHeroTextW)
        hy += 52
      }

      const subY = heroLines.length > 1 ? heroY + 196 : heroY + 154
      const statY = heroLines.length > 1 ? heroY + 240 : heroY + 206
      ctx.fillStyle = pal.textMuted
      ctx.font = fontSpec(600, 30)
      drawTextEllipsis(ctx, hero.sub, mx, subY, maxHeroTextW)

      ctx.fillStyle = pal.accent
      ctx.font = fontSpec(800, 30)
      const statLine = isArtist
        ? `${formatMinutes(hero.listenedMs, locale)} min`
        : `${formatMinutes(hero.listenedMs, locale)} min · ${tp('recap.meta.playFull', hero.plays)}`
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
        isTracksGradient ? 'rgba(8, 12, 22, 0.76)' : pal.surface,
        { color: isTracksGradient ? 'rgba(255, 255, 255, 0.24)' : pal.border, width: 2 },
      )

      ctx.fillStyle = pal.accentAlt
      ctx.font = fontSpec(900, 48)
      ctx.textAlign = 'center'
      ctx.fillText(String(i + 2), padX + 58, ry + 78)

      drawArtworkBox(ctx, imgs[i + 1] ?? null, padX + 114, ry + 40, 132, 132, 20, pal, isArtist, { color: pal.border, width: 2 }, isArtist ? entry.name : undefined)

      const tx = padX + 274
      const valSpace = 210
      const maxRowTextW = W - padX - tx - valSpace
      ctx.textAlign = 'left'
      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(800, 35)
      const titleLines = wrapRankedTitle(entry.name, maxRowTextW)
      let ty = titleLines.length > 1 ? ry + 24 : ry + 34
      for (const line of titleLines) {
        drawTextEllipsis(ctx, line, tx, ty, maxRowTextW)
        ty += 42
      }

      const subY = titleLines.length > 1 ? ry + 116 : ry + 88
      const barY = titleLines.length > 1 ? ry + 162 : ry + 144
      ctx.fillStyle = pal.textMuted
      ctx.font = fontSpec(600, 27)
      drawTextEllipsis(ctx, entry.sub, tx, subY, maxRowTextW)

      // Progress bar
      const barW = maxRowTextW - 10
      const ratio = Math.max(0.08, entry.listenedMs / maxMs)
      fillRoundedRect(ctx, tx, barY, barW, 14, 7, '#071f22', { color: pal.border, width: 1.5 })
      fillRoundedRect(ctx, tx, barY, barW * ratio, 14, 7, pal.accentAlt)

      ctx.textAlign = 'right'
      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(800, 36)
      ctx.fillText(`${formatMinutes(entry.listenedMs, locale)} min`, W - padX - 32, ry + 62)
      if (!isArtist) {
        ctx.fillStyle = pal.accent
        ctx.font = fontSpec(700, 26)
        ctx.fillText(t('recap.meta.playShort', { count: entry.plays.toLocaleString(locale) }), W - padX - 32, ry + 114)
      }
    })
  } else if (slideId === 'topGenres') {
    const cardH = contentBottom - contentTop - 40
    fillRoundedRect(ctx, padX, contentTop, W - padX * 2, cardH, 40, pal.surface, { color: pal.border, width: 3 })
    const genres = summary.top.genres.slice(0, 5)
    const maxMs = Math.max(1, genres[0]?.listenedMs || 1)
    const step = (cardH - 80) / Math.max(1, genres.length)
    genres.forEach((g, idx) => {
      const gy = contentTop + 56 + idx * step
      ctx.textAlign = 'left'
      ctx.fillStyle = idx === 0 ? pal.accent : '#ffffff'
      ctx.font = fontSpec(800, idx === 0 ? 44 : 36)
      drawTextEllipsis(ctx, `${idx + 1}. ${g.name}`, padX + 44, gy, W - padX * 2 - 260)

      ctx.textAlign = 'right'
      ctx.fillStyle = pal.textMuted
      ctx.font = fontSpec(700, 32)
      ctx.fillText(`${formatMinutes(g.listenedMs, locale)} min`, W - padX - 44, gy + 4)

      const barY = gy + 66
      const barH = idx === 0 ? 38 : 28
      const barW = W - padX * 2 - 88
      fillRoundedRect(ctx, padX + 44, barY, barW, barH, barH / 2, pal.bgBot, { color: pal.border, width: 2 })
      fillRoundedRect(ctx, padX + 44, barY, Math.max(barH, barW * (g.listenedMs / maxMs)), barH, barH / 2, idx === 0 ? pal.accent : pal.accentAlt)
    })
  } else if (slideId === 'hour') {
    const fav = summary.habits.favoriteHour ?? 0
    const mins = summary.habits.hours[fav] || 0
    ctx.textAlign = 'left'
    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 160)
    ctx.fillText(formatHourLabel(fav), padX, contentTop + 10)
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(800, 42)
    ctx.fillText(t('recap.story.hourUnit', { minutes: formatMinutesText(mins, locale, tp) }), padX, contentTop + 190)

    const chartY = contentTop + 290
    const chartH = contentBottom - chartY - 40
    fillRoundedRect(ctx, padX, chartY, W - padX * 2, chartH, 40, pal.surface, { color: pal.border, width: 3 })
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
    ctx.font = fontSpec(700, 28)
    const labels = [0, 6, 12, 18, 20, 23]
    labels.forEach((h, idx) => {
      ctx.textAlign = idx === 0 ? 'left' : idx === labels.length - 1 ? 'right' : 'center'
      const lx = padX + 36 + (h / 23) * innerW
      ctx.fillText(`${h} h`, lx, baseLineY + 28)
    })
  } else if (slideId === 'weekday') {
    const fav = summary.habits.favoriteWeekday ?? 0
    const chartH = contentBottom - contentTop - 40
    fillRoundedRect(ctx, padX, contentTop, W - padX * 2, chartH, 40, pal.surface, { color: pal.border, width: 3 })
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
      ctx.font = fontSpec(800, 30)
      ctx.fillText(m.toLocaleString(locale), bx + barW / 2, baseLineY - bh - 48)
      ctx.fillStyle = isPeak ? '#ffffff' : pal.textMuted
      ctx.font = fontSpec(isPeak ? 800 : 700, 32)
      ctx.fillText(t(`recap.weekdays.short${d}`), bx + barW / 2, baseLineY + 28)
    }
  } else if (slideId === 'streak') {
    const streak = summary.habits.longestStreak
    const days = streak?.days ?? 0
    ctx.textAlign = 'left'
    ctx.fillStyle = '#ffffff'
    ctx.font = fontSpec(900, 144)
    ctx.fillText(tp('recap.meta.day', days), padX, contentTop)

    // Calendar card
    const calY = contentTop + 210
    const calH = 680
    fillRoundedRect(ctx, padX, calY, W - padX * 2, calH, 40, pal.surface, { color: pal.border, width: 3 })
    const { year: calYear, month: calMonth, count: totalDays } = streakCalendarMonth(summary)
    const calTitle = capitalizeFirst(formatPeriodLabel(`${calYear}-${String(calMonth).padStart(2, '0')}`, false, locale, t), locale)

    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(700, 30)
    ctx.textAlign = 'left'
    ctx.fillText(calTitle, padX + 38, calY + 34)
    ctx.textAlign = 'right'
    const rightCal = summary.kind === 'month'
      ? t('recap.meta.ofTotalDays', { active: summary.totals.activeDays, total: totalDays })
      : tp('recap.meta.activeDay', summary.totals.activeDays)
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
        inStreak ? pal.accent : 'rgba(255,255,255,0.09)',
        isBiggest ? { color: '#ffffff', width: 5 } : { color: inStreak ? pal.accent : 'rgba(255,255,255,0.16)', width: 2 },
      )
      ctx.textAlign = 'center'
      ctx.fillStyle = inStreak ? pal.onAccent : pal.textMuted
      ctx.font = fontSpec(inStreak ? 800 : 700, 32)
      ctx.fillText(String(day), cx + cellW / 2, cy + 26)
    }

    if (summary.habits.biggestDay) {
      const bandY = calY + calH + 34
      fillRoundedRect(ctx, padX, bandY, W - padX * 2, 166, 36, pal.surfaceRaised, { color: pal.accent, width: 4 })
      ctx.textAlign = 'left'
      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(800, 36)
      drawTextEllipsis(
        ctx,
        t('recap.story.streakBiggestTitle', { date: formatDayMonth(summary.habits.biggestDay.day, locale) }),
        padX + 36,
        bandY + 42,
        W - padX * 2 - 260,
      )
      ctx.fillStyle = pal.accent
      ctx.font = fontSpec(900, 52)
      ctx.textAlign = 'right'
      ctx.fillText(`${formatMinutes(summary.habits.biggestDay.listenedMs, locale)} min`, W - padX - 36, bandY + 52)
    }
  } else if (slideId === 'discoveries') {
    const boxW = (W - padX * 2 - 28) / 2
    const boxY = contentTop
    fillRoundedRect(ctx, padX, boxY, boxW, 280, 36, pal.surfaceRaised, { color: pal.border, width: 3 })
    fillRoundedRect(ctx, padX + boxW + 28, boxY, boxW, 280, 36, pal.surfaceRaised, { color: pal.border, width: 3 })
    ctx.textAlign = 'left'
    ctx.fillStyle = pal.accent
    ctx.font = fontSpec(900, 120)
    ctx.fillText(summary.discoveries.newTracks.toLocaleString(locale), padX + 36, boxY + 44)
    ctx.fillText(summary.discoveries.newArtists.toLocaleString(locale), padX + boxW + 64, boxY + 44)
    ctx.fillStyle = pal.textMuted
    ctx.font = fontSpec(700, 32)
    ctx.fillText(t('recap.story.discoveriesNewSongs'), padX + 36, boxY + 196)
    ctx.fillText(t('recap.story.discoveriesNewArtists'), padX + boxW + 64, boxY + 196)

    const topNew = summary.discoveries.topNew.slice(0, 3)
    const imgs = await Promise.all(topNew.map(tr => loadSafeCanvasImage(tr.artwork)))
    if (topNew.length) {
      ctx.fillStyle = '#ffffff'
      ctx.font = fontSpec(800, 36)
      ctx.fillText(t('recap.story.discoveriesTopHeading', { count: topNew.length }), padX, boxY + 340)
      topNew.forEach((tr, i) => {
        const ry = boxY + 410 + i * 228
        fillRoundedRect(ctx, padX, ry, W - padX * 2, 200, 32, i === 0 ? pal.surfaceRaised : pal.surface, { color: i === 0 ? pal.accent : pal.border, width: i === 0 ? 4 : 2 })
        ctx.fillStyle = pal.accent
        ctx.font = fontSpec(900, 48)
        ctx.textAlign = 'center'
        ctx.fillText(String(i + 1), padX + 58, ry + 72)
        drawArtworkBox(ctx, imgs[i] ?? null, padX + 114, ry + 34, 132, 132, 20, pal, false, { color: pal.border, width: 2 })
        ctx.textAlign = 'left'
        ctx.fillStyle = '#ffffff'
        ctx.font = fontSpec(800, 38)
        drawTextEllipsis(ctx, tr.title, padX + 276, ry + 50, W - padX - (padX + 276) - 220)
        ctx.fillStyle = pal.textMuted
        ctx.font = fontSpec(600, 28)
        drawTextEllipsis(ctx, tr.artist, padX + 276, ry + 106, W - padX - (padX + 276) - 220)
        ctx.textAlign = 'right'
        ctx.fillStyle = '#ffffff'
        ctx.font = fontSpec(800, 36)
        ctx.fillText(`${formatMinutes(tr.listenedMs, locale)} min`, W - padX - 32, ry + 56)
        ctx.fillStyle = pal.accent
        ctx.font = fontSpec(700, 26)
        ctx.fillText(t('recap.meta.playShort', { count: tr.plays.toLocaleString(locale) }), W - padX - 32, ry + 110)
      })
    }
  }

  drawFooter(ctx, W, H - 170, pal, `${t('recap.title')} · ${periodLabel}`)
  return canvasToBlob(canvas)
}

export async function shareOrDownloadPng(blob: Blob, filename: string, title: string): Promise<'shared' | 'downloaded' | 'cancelled'> {
  if (!import.meta.client) return 'downloaded'
  const file = new File([blob], filename, { type: 'image/png' })
  try {
    if (typeof navigator !== 'undefined' && navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file], title })
      return 'shared'
    }
  } catch (err: unknown) {
    if (err instanceof Error && err.name === 'AbortError') return 'cancelled'
    // Fall through to anchor download if share fails for non-abort reasons.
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
