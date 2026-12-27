export type UpdateChannel = 'stable' | 'beta'
export interface InstalledRelease { version: string; build: number; channel: UpdateChannel }
export interface ReleaseCandidate { tag: string; draft: boolean; prerelease: boolean }

/** Decides which releases a build is offered. Pinned by `tests/fixtures/update-channel-contract.json`. */
export function offersRelease(installed: InstalledRelease, candidate: ReleaseCandidate): boolean {
  if (candidate.draft || (candidate.prerelease && installed.channel !== 'beta')) return false
  const match = /^v(\d{1,9})\.(\d{1,9})\.(\d{1,9})-build\.(\d{1,15})$/.exec(candidate.tag)
  const version = /^(\d{1,9})\.(\d{1,9})\.(\d{1,9})$/.exec(installed.version)
  if (!match || !version) return false
  const mine = [...version.slice(1).map(Number), installed.build]
  const theirs = match.slice(1).map(Number)
  const index = theirs.findIndex((value, position) => value !== mine[position])
  return index >= 0 && theirs[index]! > mine[index]!
}
