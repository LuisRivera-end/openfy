import type { RecapTrack } from '../../../shared/types/recap'
import { albumDominant } from '../../../shared/utils/album-tint'
import type { RecapArtworkSize } from '../bridge/protocol'
import { normalizeTrackGradientColor } from './format'

export const TRACK_GRADIENT_FALLBACKS = ['#166b5b', '#4d228f', '#7a5210', '#2b4f6e', '#106482'] as const

export type ArtworkResolver = (raw: string, size: RecapArtworkSize) => string
export type ArtworkImageLoader = (raw: string, size: RecapArtworkSize) => Promise<HTMLImageElement>

export interface TopTracksGradientResult {
  cssGradient: string
  colors: string[]
}

export interface CreateArtworkElementOptions {
  circle?: boolean
  fallbackInitial?: string
  resolveUrl?: ArtworkResolver
  className?: string
  loading?: 'eager' | 'lazy'
  decoding?: 'async' | 'sync' | 'auto'
}

const SAMPLE_SIZE = 64
const SVG_NS = 'http://www.w3.org/2000/svg'

function isCrossOriginUrl(url: string): boolean {
  if (typeof window === 'undefined' || !url) return false
  if (!/^https?:/i.test(url)) return false
  try {
    return new URL(url, window.location.href).origin !== window.location.origin
  } catch {
    return false
  }
}

export function loadImageElement(url: string, allowAnonymousCors = true): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.decoding = 'async'
    if (allowAnonymousCors && isCrossOriginUrl(url)) {
      img.crossOrigin = 'anonymous'
    }
    img.onload = async () => {
      if (typeof img.decode === 'function') {
        await img.decode().catch(() => {})
      }
      resolve(img)
    }
    img.onerror = () => reject(new Error(`Artwork failed to load: ${url}`))
    img.src = url
  })
}

export async function extractDominantColor(
  source: string,
  resolveUrl: ArtworkResolver,
  loader?: ArtworkImageLoader,
): Promise<string | null> {
  if (!source || typeof document === 'undefined') return null
  try {
    const image = loader
      ? await loader(source, 128)
      : await loadImageElement(resolveUrl(source, 128))
    const canvas = document.createElement('canvas')
    canvas.width = SAMPLE_SIZE
    canvas.height = SAMPLE_SIZE
    const ctx = canvas.getContext('2d', { willReadFrequently: true })
    if (!ctx) return null
    ctx.drawImage(image, 0, 0, SAMPLE_SIZE, SAMPLE_SIZE)
    const pixels = ctx.getImageData(0, 0, SAMPLE_SIZE, SAMPLE_SIZE).data
    return albumDominant(pixels, SAMPLE_SIZE, SAMPLE_SIZE, 4)
  } catch {
    return null
  }
}

export async function resolveTopTracksGradient(
  tracks: readonly Pick<RecapTrack, 'artwork'>[],
  resolveUrl: ArtworkResolver,
  loader?: ArtworkImageLoader,
): Promise<TopTracksGradientResult> {
  const topFive = tracks.slice(0, 5)
  if (topFive.length === 0) {
    return { cssGradient: '', colors: [] }
  }

  const colors = await Promise.all(
    topFive.map(async (track, idx) => {
      const fallback = TRACK_GRADIENT_FALLBACKS[idx % TRACK_GRADIENT_FALLBACKS.length]!
      const dominant = track.artwork
        ? await extractDominantColor(track.artwork, resolveUrl, loader)
        : null
      return normalizeTrackGradientColor(dominant ?? fallback)
    }),
  )

  if (colors.length === 1) {
    return { cssGradient: colors[0]!, colors }
  }

  // Align each color stop with its row inside the -8% inset gradient layer (hero at ~32%, row 5 at ~82%).
  const stops = colors.map((color, idx) => {
    const pct = 32 + (idx / (colors.length - 1)) * 50
    return `${color} ${pct.toFixed(1)}%`
  })
  return {
    cssGradient: `linear-gradient(180deg, ${colors[0]} 0%, ${stops.join(', ')}, ${colors[colors.length - 1]} 100%)`,
    colors,
  }
}

export async function preloadArtwork(urls: readonly string[]): Promise<void> {
  if (typeof Image === 'undefined') return
  const unique = Array.from(new Set(urls.filter(url => typeof url === 'string' && url.length > 0)))
  if (unique.length === 0) return
  await Promise.allSettled(unique.map(url => loadImageElement(url, false)))
}

function createDiscIcon(size: number): SVGSVGElement {
  const px = Math.max(18, Math.round(size * 0.14))
  const svg = document.createElementNS(SVG_NS, 'svg')
  svg.setAttribute('viewBox', '0 0 24 24')
  svg.setAttribute('width', String(px))
  svg.setAttribute('height', String(px))
  svg.setAttribute('fill', 'none')
  svg.setAttribute('stroke', 'currentColor')
  svg.setAttribute('stroke-width', '1.8')
  svg.setAttribute('stroke-linecap', 'round')
  svg.setAttribute('stroke-linejoin', 'round')
  svg.setAttribute('aria-hidden', 'true')

  const outer = document.createElementNS(SVG_NS, 'circle')
  outer.setAttribute('cx', '12')
  outer.setAttribute('cy', '12')
  outer.setAttribute('r', '9')
  svg.appendChild(outer)

  const inner = document.createElementNS(SVG_NS, 'circle')
  inner.setAttribute('cx', '12')
  inner.setAttribute('cy', '12')
  inner.setAttribute('r', '2.5')
  svg.appendChild(inner)

  return svg
}

function createFallbackElement(size: RecapArtworkSize, fallbackInitial: string): HTMLDivElement {
  const initialChar = fallbackInitial.trim().charAt(0).toLocaleUpperCase()
  const fallback = document.createElement('div')
  fallback.className = initialChar ? 'recap-art-fallback is-initial' : 'recap-art-fallback'
  fallback.setAttribute('aria-hidden', 'true')

  if (initialChar) {
    const span = document.createElement('span')
    span.className = 'recap-art-initial'
    span.textContent = initialChar
    fallback.appendChild(span)
  } else {
    fallback.appendChild(createDiscIcon(size))
  }
  return fallback
}

/** Creates a resilient artwork container that swaps to an initial/gradient fallback without leaving a broken <img>. */
export function createArtworkElement(
  src: string | null | undefined,
  alt: string,
  size: RecapArtworkSize,
  options: CreateArtworkElementOptions = {},
): HTMLElement {
  const box = document.createElement('div')
  box.className = 'recap-art-box'
  if (options.circle) box.classList.add('is-circle')
  if (options.className) {
    for (const token of options.className.split(/\s+/)) {
      if (token) box.classList.add(token)
    }
  }

  const raw = typeof src === 'string' ? src.trim() : ''
  const resolvedUrl = raw ? (options.resolveUrl ? options.resolveUrl(raw, size) : raw) : ''
  const fallbackInitial = options.fallbackInitial ?? ''

  const showFallback = () => {
    box.replaceChildren(createFallbackElement(size, fallbackInitial))
  }

  if (!resolvedUrl) {
    showFallback()
    return box
  }

  const img = document.createElement('img')
  img.alt = alt
  img.decoding = options.decoding ?? 'async'
  if (options.loading) img.loading = options.loading

  img.addEventListener('error', () => {
    if (img.parentNode === box) showFallback()
  }, { once: true })

  img.src = resolvedUrl
  if (img.complete && img.naturalWidth === 0) {
    showFallback()
    return box
  }

  box.appendChild(img)
  return box
}
