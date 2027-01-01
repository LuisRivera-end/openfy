import type { VisibleProfile } from './policy'
import { checksum } from './vault'

// Only cosmetic fields can be retained. All viewer-dependent state, including
// the absence of a field, is reconstructed from a fresh authorized projection.
const cosmetics = ['name', 'handle', 'bio', 'mood', 'avatar', 'banner', 'anthem'] as const
type Field = typeof cosmetics[number]
export type ProfileDelta = { profile: Partial<VisibleProfile>, reuse: Field[], base: number }
export async function profileTags(p: VisibleProfile) {
  return Promise.all(cosmetics.map(async field => {
    const value = p[field]
    return value === undefined ? '' : (await checksum(JSON.stringify(value))).slice(0, 24)
  }))
}
export async function delta(p: VisibleProfile, base: unknown, tags: unknown) {
  if (typeof base !== 'number' || !Number.isSafeInteger(base) || base <= 0 || base > p.version ||
    !Array.isArray(tags) || tags.length !== cosmetics.length) return p
  const current = await profileTags(p)
  const profile: Partial<VisibleProfile> = { ...p }
  const reuse = cosmetics.filter((key, i) => {
    if (!current[i] || tags[i] !== current[i]) return false
    delete profile[key]
    return true
  })
  return { profile, reuse, base }
}
export function mergeProfile(id: string, data: VisibleProfile | ProfileDelta, previous?: VisibleProfile) {
  if (!('reuse' in data)) {
    if (data.id !== id) throw Error('El perfil cambió.')
    return data
  }
  if (data.profile.id !== id || !previous || data.base !== previous.version || previous.id !== id ||
    !data.profile.version || data.profile.version < previous.version) throw Error('El perfil cambió.')
  const next = { ...data.profile }
  for (const key of data.reuse) {
    if (!cosmetics.includes(key) || previous[key] === undefined) throw Error('El perfil cambió.')
    Object.assign(next, { [key]: previous[key] })
  }
  return next as VisibleProfile
}
