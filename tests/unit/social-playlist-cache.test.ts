import { expect, test } from 'vitest'
import { PlaylistCache } from '../../social/client/playlist-cache'
import { catalog, playlistTracks } from '../../social/shared/catalog'
import { PLAYLIST_CACHE_ENTRIES, PLAYLIST_CACHE_TRACKS, PLAYLIST_CHECK_MS, type PlaylistResponse } from '../../social/shared/policy'
import fixture from '../fixtures/social-contract.json'

const contract = fixture.playlistCache
const library = catalog(fixture.library)
const songs = playlistTracks(library, library.playlists[0]!)
const first = { id: 'abc', owner: 'author', version: 1, following: false, name: 'Viaje', canCopy: true,
  canFollow: false, count: 2, songs }
const same = { ...first, unchanged: true, songs: undefined }
test('the playlist cache accepts only ordered catalog metadata and applies fresh viewer permissions', async () => {
  expect([PLAYLIST_CACHE_ENTRIES, PLAYLIST_CACHE_TRACKS, PLAYLIST_CHECK_MS]).toEqual(
    [contract.maxEntries, contract.maxTracks, contract.accessCheckMs])
  expect(songs.map(song => song.videoId)).toEqual(contract.order)
  const cache = new PlaylistCache()
  const a = await cache.read('alice', first.id, async version => {
    expect(version).toBeUndefined()
    return first
  })
  const b = await cache.read('alice', first.id, async version => {
    expect(version).toBe(1)
    return { ...same, following: true, canCopy: false, name: 'Camino', version: 2 }
  })
  expect(b.songs).toBe(a.songs)
  expect(b).toMatchObject({ following: true, canCopy: false, name: 'Camino' })
  const added = { ...songs[0]!, videoId: 'new11111111', title: 'Nueva' }
  const change = await cache.read('alice', first.id, async version => {
    expect(version).toBe(2)
    return { ...first, version: 4, order: [added.videoId, songs[1]!.videoId], songs: [added] }
  })
  expect(change.songs).toEqual([added, songs[1]])
  await expect(cache.read('alice', first.id, async () => { throw Error('revoked') })).rejects.toThrow('revoked')
  await expect(cache.read('alice', first.id, async version => {
    expect(version).toBeUndefined()
    return same
  })).rejects.toThrow()
})
test('a slow response cannot restore a revoked or logged-out playlist, even with a matching version', async () => {
  const cache = new PlaylistCache()
  const start = () => {
    let release!: (p: PlaylistResponse) => void
    const stale = cache.read('viewer', first.id, () => new Promise(resolve => { release = resolve }))
    return { stale, release }
  }
  for (const reason of ['logout', 'revocation', 'different user']) {
    await cache.read('viewer', first.id, async () => first)
    const { stale, release } = start()
    if (reason === 'logout') cache.clear()
    if (reason === 'revocation') await expect(cache.read('viewer', first.id, async () => { throw Error('404') })).rejects.toThrow('404')
    if (reason === 'different user') await expect(cache.read('other', first.id, async () => same)).rejects.toThrow()
    release(first)
    await expect(stale).rejects.toThrow()
    await expect(cache.read('viewer', first.id, async () => same)).rejects.toThrow()
  }
})
test('untrusted deltas cannot invent local tracks, drop a row or mix identities and revisions', async () => {
  const cache = new PlaylistCache()
  for (const bad of [{ ...same, owner: 'different' }, { ...same, count: 1 }, { ...same, id: 'different' },
    { ...first, order: ['local:files', songs[0]!.videoId] }, { ...first, songs: [songs[0]!, songs[0]!] },
    { ...first, order: contract.order, songs: [{ ...songs[0]!, source: 'local' }] }]) {
    await cache.read('viewer', first.id, async () => first)
    await expect(cache.read('viewer', first.id, async () => bad)).rejects.toThrow()
  }
  for (let n = 0; n <= contract.maxEntries; n++)
    await cache.read('viewer', String(n), async () => ({ ...first, id: String(n) }))
  await expect(cache.read('viewer', '0', async () => ({ ...same, id: '0' }))).rejects.toThrow()
  expect((await cache.read('viewer', '1', async () => ({ ...same, id: '1' }))).songs).toEqual(songs)
})
