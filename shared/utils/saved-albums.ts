import type { SavedAlbum, SavedAlbumRecord, YouTubeAlbumDetail, YouTubeSong } from '../types/music'

// Pinned by tests/fixtures/saved-albums-contract.json together with the C#, Kotlin and Swift versions.

/** Songs of a stored album always carry the album they belong to, whatever the provider omitted. */
export function albumSnapshot(album: Pick<YouTubeAlbumDetail, 'id' | 'title' | 'artists' | 'artwork' | 'year' | 'songs'>): Omit<SavedAlbum, 'savedAt'> {
  const songs = new Map<string, YouTubeSong>()
  for (const song of album.songs) if (!songs.has(song.videoId)) songs.set(song.videoId, {
    ...song, album: song.album || album.title, albumId: song.albumId || album.id, artwork: song.artwork || album.artwork,
  })
  return { id: album.id, title: album.title, artists: album.artists, artwork: album.artwork, year: album.year, songs: [...songs.values()] }
}

/** Always newer than the stored change, so a device with a slow clock can still edit it. */
export function nextAlbumStamp(now: number, stored?: number) { return stored === undefined ? now : Math.max(now, stored + 1) }

/** The last change wins; a tie keeps what is stored. */
export function acceptsAlbumChange(stored: number | undefined, incoming: number) { return stored === undefined || incoming > stored }

/** A library group is the same album when every one of its songs belongs to the saved one. */
export function coversAlbumGroup(album: { id: string; videoIds: ReadonlySet<string> }, songs: { source: string; videoId?: string; albumId?: string | null }[]) {
  return songs.length > 0 && songs.every(song => song.source === 'youtube'
    && (song.albumId === album.id || (!!song.videoId && album.videoIds.has(song.videoId))))
}

export function newestAlbumsFirst(a: Pick<SavedAlbumRecord, 'id' | 'savedAt'>, b: Pick<SavedAlbumRecord, 'id' | 'savedAt'>) {
  return b.savedAt - a.savedAt || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
}
