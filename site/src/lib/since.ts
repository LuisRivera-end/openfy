import { t } from './i18n'
import { loadRelease } from './releases'

/** True when `version` is newer than `than` (`major.minor.patch`). */
export function isNewer(version: string, than: string): boolean {
  const a = version.split('.').map(Number), b = than.split('.').map(Number)
  for (let i = 0; i < 3; i++) if ((a[i] ?? 0) !== (b[i] ?? 0)) return (a[i] ?? 0) > (b[i] ?? 0)
  return false
}

/** "Next version" tag for something added in `version`; it only shows while the public release is older. */
export const since = (version: string) => `<span class="since" data-since="${version}" hidden>${t('nextVersion')}</span>`

export async function revealPending(root: ParentNode): Promise<void> {
  const release = await loadRelease()
  if (!release) return
  for (const tag of root.querySelectorAll<HTMLElement>('[data-since]')) tag.hidden = !isNewer(tag.dataset.since!, release.version)
}
