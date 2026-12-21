import { describe, expect, it, vi } from 'vitest'
import { recognizeMatch } from '../../android/provider-js/recognize'

const track = { title: 'Horizonte', artists: ['Luna del Sur'], isrc: 'MXABC2600001' }
const song = { videoId: 'abc', title: track.title, artists: track.artists, duration: 230, album: null, artwork: null }
describe('microphone recognition catalog match', () => {
  it('accepts a single confident song and reviews ambiguous recordings', async () => {
    expect((await recognizeMatch(track, async () => [song])).song).toEqual(song)
    const review = await recognizeMatch(track, async () => [song, { ...song, videoId: 'xyz' }])
    expect(review.status).toBe('review')
    expect(review.candidates).toHaveLength(2)
  })
  it('can find candidates by ISRC without trusting unrelated results', async () => {
    const search = vi.fn(async (q: string) => q === track.isrc ? [song] : [])
    expect((await recognizeMatch(track, search)).status).toBe('matched')
    expect(search).toHaveBeenLastCalledWith(track.isrc)
    expect((await recognizeMatch(track, async () => [{ ...song, artists: ['Otro'] }])).status).toBe('missing')
  })
})
