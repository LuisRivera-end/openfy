import { albumDominant } from '../../shared/utils/album-tint'
import { loadArtwork } from './useArtwork'

const SIZE = 64
const LIMIT = 128
const cache = new Map<string, string | null>()
const pending = new Map<string, Promise<string | null>>()

async function extract(source: string): Promise<string | null> {
  const image = await loadArtwork(source, 128)
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = SIZE
  const ctx = canvas.getContext('2d', { willReadFrequently: true })
  if (!ctx) return null
  ctx.drawImage(image, 0, 0, SIZE, SIZE)
  return albumDominant(ctx.getImageData(0, 0, SIZE, SIZE).data, SIZE, SIZE, 4)
}

function remember(source: string, color: string | null) {
  cache.delete(source)
  cache.set(source, color)
  if (cache.size > LIMIT) cache.delete(cache.keys().next().value!)
}

/**
 * Dominant colour sampled from the cover's own pixels, like the Windows client does for its
 * featured cards. Catalog songs carry a fixed placeholder palette, so it cannot be trusted here.
 * Returns null until the colour is known (or when the cover cannot be read).
 */
export function useArtworkTint(src: () => string | null | undefined, enabled: () => boolean = () => true) {
  const tint = ref<string | null>(null)
  let generation = 0
  watch([src, enabled], async ([source, on]) => {
    const own = ++generation
    if (!on || !source || !import.meta.client) { tint.value = null; return }
    if (cache.has(source)) { tint.value = cache.get(source)!; return }
    tint.value = null
    let work = pending.get(source)
    if (!work) {
      work = extract(source).catch(() => null)
      pending.set(source, work)
      void work.then(color => { remember(source, color); pending.delete(source) })
    }
    const color = await work
    if (own === generation) tint.value = color
  }, { immediate: true })
  onBeforeUnmount(() => { generation++ })
  return tint
}
