import type { YouTubeSong } from '../../shared/types/music'

export type Anthem = YouTubeSong & { start?: number }
export const clipSeconds = 30
export const maxStart = (song: YouTubeSong) => Math.max(0, Math.floor(song.duration ?? 0) - clipSeconds)
export function startOf(song: Anthem) {
  return Math.min(maxStart(song), Math.max(0, Math.floor(song.start || 0)))
}
export function clipLength(song: YouTubeSong) {
  return Math.min(song.duration || clipSeconds, clipSeconds)
}
