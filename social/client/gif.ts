// Split an animated GIF into bounded, standalone frames for the browser decoder.
// drawImage(HTMLImageElement) alone normally draws the first GIF frame, even when
// the source element is visibly animating. Compose disposal and offsets ourselves.
interface Patch {
  x: number, y: number, w: number, h: number, end: number, disposal: number, blob: Blob
}
export function gifTimeline(data: ArrayBuffer) {
  const b = new Uint8Array(data)
  const invalid = () => new Error('El GIF no es válido o supera el límite de tamaño.')
  const requireBytes = (n: number) => { if (n < 0 || n > b.length) throw invalid() }
  const u16 = (i: number) => b[i]! + 256 * b[i + 1]!
  const colors = (flags: number) => flags & 128 ? 6 << (flags & 7) : 0
  requireBytes(13)
  if (!/^GIF8[79]a$/.test(String.fromCharCode(...b.subarray(0, 6)))) throw invalid()
  const width = u16(6), height = u16(8), headerSize = 13 + colors(b[10]!)
  if (!width || !height || width * height > 12_000_000) throw invalid()
  requireBytes(headerSize)
  const patches: Patch[] = []
  let pos = headerSize, duration = 0, pixels = 0
  let control: Uint8Array<ArrayBuffer> | undefined
  function skipSubblocks() {
    for (;;) {
      requireBytes(pos + 1)
      const count = b[pos++]!
      if (!count) return
      pos += count
      requireBytes(pos)
    }
  }
  while (pos < b.length && duration < 6000) {
    const tag = b[pos++]
    if (tag === 0x3b) break
    if (tag === 0x21) {
      const label = b[pos++]
      const start = pos - 2
      skipSubblocks()
      if (label === 0xf9) {
        if (pos !== start + 8 || b[start + 2] !== 4) throw invalid()
        control = b.slice(start, pos)
      }
      continue
    }
    if (tag !== 0x2c) throw invalid()
    requireBytes(pos + 9)
    const start = pos - 1, x = u16(pos), y = u16(pos + 2), w = u16(pos + 4), h = u16(pos + 6)
    pixels += w * h
    if (!w || !h || x + w > width || y + h > height || pixels > 160_000_000 || patches.length >= 300) throw invalid()
    pos += 10 + colors(b[pos + 8]!)
    skipSubblocks()
    const header = b.slice(0, headerSize)
    header.set(b.subarray(start + 5, start + 9), 6)
    const image = b.slice(start, pos)
    image.fill(0, 1, 5)
    const disposal = control ? (control[3]! >>> 2) & 7 : 0
    const delay = control ? (control[4]! + 256 * control[5]!) * 10 : 0
    duration += delay < 20 ? 100 : delay
    const blob = new Blob([header, ...(control ? [control] : []), image, new Uint8Array([0x3b])], { type: 'image/gif' })
    patches.push({ x, y, w, h, disposal, end: duration, blob })
    control = undefined
  }
  if (!patches.length) throw invalid()
  return { width, height, duration: Math.min(6000, duration), patches }
}
async function draw(canvas: CanvasRenderingContext2D, patch: Patch) {
  const url = URL.createObjectURL(patch.blob)
  const img = new Image()
  try {
    await new Promise<void>((resolve, reject) => {
      img.onload = () => resolve()
      img.onerror = () => reject(new Error('No se ha podido abrir un fotograma del GIF.'))
      img.src = url
    })
    canvas.drawImage(img, patch.x, patch.y)
  } finally { URL.revokeObjectURL(url) }
}
export async function openGif(file: File) {
  const raw = await new Response(file).arrayBuffer()
  const { width, height, duration, patches } = gifTimeline(raw)
  const surface = document.createElement('canvas')
  surface.width = width
  surface.height = height
  const context = surface.getContext('2d', { willReadFrequently: true })!
  let next = 0, previous: Patch | undefined, restore: ImageData | undefined
  async function seek(ms: number) {
    while (next < patches.length && (!previous || previous.end <= ms)) {
      if (previous?.disposal === 2) context.clearRect(previous.x, previous.y, previous.w, previous.h)
      if (previous?.disposal === 3 && restore) context.putImageData(restore, previous.x, previous.y)
      const p = patches[next++]!
      restore = p.disposal === 3 ? context.getImageData(p.x, p.y, p.w, p.h) : undefined
      await draw(context, p)
      previous = p
    }
  }
  await seek(0)
  return { surface, duration, animated: patches.length > 1, seek }
}
