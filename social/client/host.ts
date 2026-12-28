import type { YouTubeSong } from '../../shared/types/music'
import type { Catalog } from '../shared/catalog'

export type Playback = { song?: YouTubeSong | null, playing: boolean, manual?: boolean, event?: string }
export type NativeStatus = { private: boolean, epoch: number, enabled: boolean, ready: boolean, expires: number, summary: string[], signed: boolean }
export interface Host {
  platform: 'Android'|'iPhone'|'Windows'|'Web'
  export(): Promise<Catalog>
  save(c: Catalog): Promise<void>
  play(songs: YouTubeSong[], start: number): void
  external(url: string): void
  status(state: NativeStatus): void
  exportFile(c: Catalog): Promise<void>
  near?(id: string): void
  scan?(): void
  close?(): void
  pick?(kind: 'avatar'|'banner'): void
}
export const parseInvite = (text: string) => /^openfy-social:v1:([a-f0-9]{32})$/.exec(text.trim())?.[1]
export const formatInvite = (id: string) => 'openfy-social:v1:' + id
export async function shareOrCopy(text: string, title = 'Openfy'): Promise<'shared'|'copied'|'manual'> {
  if (navigator.share) {
    try { await navigator.share({ title, text }); return 'shared' }
    catch (e) { if (e instanceof DOMException && e.name === 'AbortError') return 'shared' }
  }
  try { await navigator.clipboard.writeText(text); return 'copied' }
  catch { return 'manual' }
}
export const errorMessage = (err: unknown) => err instanceof Error ? err.message : 'No se pudo completar la acción.'
export function saveFile(c: Catalog) {
  const blob = new Blob([JSON.stringify({ version: 1, library: c })], { type: 'application/json' })
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob)
  a.download = 'openfy-biblioteca.json'
  a.click()
  setTimeout(() => URL.revokeObjectURL(a.href), 30000)
}
