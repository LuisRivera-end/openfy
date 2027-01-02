import type { YouTubeSong } from '../../shared/types/music'
import type { Catalog } from '../shared/catalog'

export type Playback = { position?: number, song?: YouTubeSong | null, playing: boolean, manual?: boolean, event?: string }
export type NativeStatus = { private: boolean, epoch: number, enabled: boolean, ready: boolean, expires: number, summary: string[], signed: boolean }
export type PreviewControl = (() => void) & { scrub?: (start?: number) => void }
export interface Host {
  platform: 'Android'|'iPhone'|'Windows'|'Mac'|'Web'
  export(): Promise<Catalog>
  save(c: Catalog): Promise<void>
  searchSongs?(query: string, cursor?: string): Promise<{ songs: YouTubeSong[], nextCursor?: string | null }>
  preview?(song: YouTubeSong, start: number, done: (failed?: boolean) => void, progress?: (elapsed: number) => void): PreviewControl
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
export const copyTimeoutMs = 1500
export const shareTimeoutMs = 5000
// These platform prompts can stay pending for the entire lifetime of a WebView.
// Bound only the local UI, and never queue a second OS action after a timeout.
async function promptResult(action: () => Promise<void>, ms: number) {
  let timer: ReturnType<typeof setTimeout> | undefined
  try {
    return await Promise.race([
      action().then(() => 'ok' as const),
      new Promise<'timeout'>(resolve => { timer = setTimeout(() => resolve('timeout'), ms) }),
    ])
  } catch (err) {
    return err instanceof DOMException && err.name === 'AbortError' ? 'cancelled' : 'failed'
  } finally { clearTimeout(timer) }
}
export async function copyText(text: string) {
  return await promptResult(() => navigator.clipboard.writeText(text), copyTimeoutMs) === 'ok'
}
export async function systemShare(text: string, title = 'Openfy') {
  const result = await promptResult(() => navigator.share({ title, text }), shareTimeoutMs)
  return result === 'ok' ? 'shared' : result
}
export async function shareOrCopy(text: string, title = 'Openfy'): Promise<'shared'|'copied'|'manual'> {
  if (typeof navigator.share === 'function') {
    const result = await systemShare(text, title)
    if (result === 'shared' || result === 'cancelled') return 'shared'
    if (result === 'timeout') return 'manual'
  }
  return await copyText(text) ? 'copied' : 'manual'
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
