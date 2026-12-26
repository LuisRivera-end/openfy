import type { StudioArtwork } from '../scenes-palette'
import type { MeshPart } from '../scenes-3d/pass'
import { spatialArtwork } from './artwork'
import { skies } from './skies'
import { models } from './models'

export function composition(name: StudioArtwork) {
  const sets: Partial<Record<StudioArtwork, MeshPart[]>> = models
  const views: Partial<Record<StudioArtwork, string>> = skies
  return { sky: spatialArtwork(name, views[name]), meshes: sets[name] }
}
