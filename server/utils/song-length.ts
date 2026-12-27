import { libraryConnection } from '../database'
import type { YouTubeSong } from '../../shared/types/music'
import { isDoubledLength } from '../../shared/utils/song-length'

/** Replaces a doubled length with the one of the downloaded file or, without a file, the one already saved. */
export function withRealLength<T extends YouTubeSong>(song: T, previous?: YouTubeSong | null): T {
  const file = libraryConnection().prepare('SELECT duration FROM youtube_audio WHERE video_id=?').get(song.videoId) as { duration: number } | undefined
  const known = [file?.duration, previous?.duration].find(seconds => isDoubledLength(song.duration, seconds))
  return known === undefined || known === null ? song : { ...song, duration: known }
}
