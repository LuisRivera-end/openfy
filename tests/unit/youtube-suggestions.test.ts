import { beforeEach, describe, expect, it, vi } from 'vitest'

const getSearchSuggestions = vi.hoisted(() => vi.fn())
const createInnertube = vi.hoisted(() => vi.fn())

vi.mock('youtubei.js', () => ({
  Innertube: { create: createInnertube },
  Log: { setLevel: vi.fn(), Level: { ERROR: 0 } },
  Platform: { shim: {} },
  YTMusic: { Search: class {} },
  YTNodes: { MusicShelf: class {} },
}))

import { getYouTubeMusicSuggestions } from '../../server/utils/youtube-music'

const textItem = (text: string) => ({ suggestion: { toString: () => text } })

beforeEach(() => {
  vi.resetAllMocks()
  createInnertube.mockResolvedValue({ music: { getSearchSuggestions } })
})

describe('getYouTubeMusicSuggestions', () => {
  it('returns an empty list without calling the provider for empty or whitespace queries', async () => {
    expect(await getYouTubeMusicSuggestions('')).toEqual([])
    expect(await getYouTubeMusicSuggestions('   \t  ')).toEqual([])
    expect(createInnertube).not.toHaveBeenCalled()
    expect(getSearchSuggestions).not.toHaveBeenCalled()
  })

  it('collects suggestions across sections, trims, skips empties, dedupes case-insensitively and caps at 6', async () => {
    getSearchSuggestions.mockResolvedValue([
      {
        contents: [
          textItem('  Daft Punk  '),
          textItem(''),
          textItem('   '),
          { suggestion: null },
          {},
          textItem('daft punk'),
          textItem('Daft Punk live'),
          textItem('Daft Punk remix'),
        ],
      },
      {
        contents: [
          textItem('DAFT PUNK LIVE'),
          textItem('Daft Punk discovery'),
          textItem('Daft Punk homework'),
          textItem('Daft Punk alive'),
          textItem('Daft Punk seventh'),
        ],
      },
    ])

    expect(await getYouTubeMusicSuggestions('  daft  ')).toEqual([
      'Daft Punk',
      'Daft Punk live',
      'Daft Punk remix',
      'Daft Punk discovery',
      'Daft Punk homework',
      'Daft Punk alive',
    ])
    expect(getSearchSuggestions).toHaveBeenCalledWith('daft')
  })

  it('returns an empty list when the provider throws', async () => {
    getSearchSuggestions.mockRejectedValue(new Error('upstream timeout'))
    expect(await getYouTubeMusicSuggestions('daft')).toEqual([])
  })
})
