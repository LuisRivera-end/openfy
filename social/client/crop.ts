export type Crop = { x: number, y: number, zoom: number }
export type Point = { x: number, y: number }
export const maxZoom = 3
export const centered = (): Crop => ({ x: 50, y: 50, zoom: 1 })
const clamp = (n: number, min: number, max: number) => Math.max(min, Math.min(max, n))

// Both the CSS preview and each encoded frame use this exact cover rectangle.
export function cropRect(w: number, h: number, width: number, height: number, crop: Crop) {
  const scale = Math.max(width / w, height / h) * clamp(crop.zoom, 1, maxZoom)
  return {
    x: (width - w * scale) * clamp(crop.x, 0, 100) / 100,
    y: (height - h * scale) * clamp(crop.y, 0, 100) / 100,
    width: w * scale, height: h * scale,
  }
}
export function moveCrop(w: number, h: number, width: number, height: number,
  crop: Crop, requested: number, from: Point, to: Point = from): Crop {
  const before = cropRect(w, h, width, height, crop)
  const zoom = clamp(requested, 1, maxZoom)
  const ratio = zoom / crop.zoom
  const position = (space: number, offset: number) => space < 1e-6 ? 50 : clamp(-offset * 100 / space, 0, 100)
  // Hold the point under the cursor or the pinch midpoint in the same place.
  return {
    x: position(before.width * ratio - width, to.x - (from.x - before.x) * ratio),
    y: position(before.height * ratio - height, to.y - (from.y - before.y) * ratio),
    zoom,
  }
}
