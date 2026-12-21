import type { YouTubeSong } from '../../shared/types/music'
import { matchSpotifyTrack, type SpotifyMatchTrack } from '../../server/utils/music-spotify-match'
import { searchYouTubeMusic } from '../../server/utils/youtube-music'

/** No audio or fingerprints cross the provider bridge. An ISRC search is just
 * another source of candidates. A recording still has to pass the metadata checks. */
export async function recognizeMatch(
  track: SpotifyMatchTrack,
  search: (query: string) => Promise<YouTubeSong[]> = async q => (await searchYouTubeMusic(q)).songs,
) {
  const first = await matchSpotifyTrack(track, search)
  if (first.status !== 'missing' || !track.isrc || !/^[A-Z]{2}[A-Z0-9]{3}\d{7}$/i.test(track.isrc)) return first
  const songs = await search(track.isrc)
  return matchSpotifyTrack({ ...track, album: undefined }, async () => songs)
}
