import { ARTIST_THEME_SAMPLE, artistTheme } from '../../shared/utils/artist-theme'
import { contrastInk } from '../../shared/utils/clay-tint'

export function profileTheme(pixels: ArrayLike<number>) {
  const t = artistTheme(pixels, 4)
  let r = 0, g = 0, b = 0, light = 0
  const n = pixels.length / 4
  for (let i = 0; i < pixels.length; i += 4) {
    const x = pixels[i]!, y = pixels[i + 1]!, z = pixels[i + 2]!
    r += x; g += y; b += z
    if (.2126 * x + .7152 * y + .0722 * z >= 200) light++
  }
  const bright = light >= n * .6
  const wash = (tone: number, amount: number) => '#' + [r,g,b].map(v =>
    Math.round(tone + (v / n - tone) * amount).toString(16).padStart(2, '0')).join('')
  const top = bright ? wash(240, .68) : t.neutral ? wash(15,.32) : t.base
  const ink = contrastInk(top)
  return { '--of-bg': bright ? wash(255, .32) : t.deep, '--of-top': top,
    '--of-surface': bright ? '#ffffff' : t.secondary, '--of-lift': bright ? wash(217, .4) : t.surface,
    '--text': ink, '--of-muted': bright ? '#494e55' : '#c1c4ca',
    '--of-hair': bright ? '#00000022' : '#ffffff20', '--of-accent': bright ? '#07683b' : '#39df83',
    '--of-ink': bright ? '#fff' : '#081712', colorScheme: ink === '#000000' ? 'light' : 'dark' }
}
export type ProfilePalette = ReturnType<typeof profileTheme>

export function sampleBanner(img: HTMLImageElement) {
  const canvas = document.createElement('canvas')
  const n = canvas.width = canvas.height = ARTIST_THEME_SAMPLE
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  ctx.drawImage(img, 0, 0, n, n)
  return profileTheme(ctx.getImageData(0, 0, n, n).data)
}
export function fallbackTheme(hex: string) {
  if (!/^#[a-f0-9]{6}$/i.test(hex)) return
  const color = Number.parseInt(hex.slice(1), 16)
  const pixel = [color >> 16, color >> 8 & 255, color & 255, 255]
  return profileTheme(Array(ARTIST_THEME_SAMPLE ** 2).fill(pixel).flat())
}
