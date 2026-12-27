import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { crc32, deflateRawSync } from 'node:zlib'
import { expect, test, type APIRequestContext, type Page, type TestInfo } from '@playwright/test'

const shots = join(process.cwd(), 'output', 'e2e-spotify')
mkdirSync(shots, { recursive: true })

/** Minimal stored zip with deflated entries, as Spotify's "Download your data" archive. */
function buildZip(entries: { name: string; data: Buffer }[]) {
  const locals: Buffer[] = [], centrals: Buffer[] = []
  let offset = 0
  for (const entry of entries) {
    const name = Buffer.from(entry.name, 'utf8')
    const compressed = deflateRawSync(entry.data)
    const crc = crc32(entry.data)
    const local = Buffer.alloc(30)
    local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(0x0800, 6); local.writeUInt16LE(8, 8)
    local.writeUInt32LE(crc, 14); local.writeUInt32LE(compressed.length, 18); local.writeUInt32LE(entry.data.length, 22); local.writeUInt16LE(name.length, 26)
    locals.push(local, name, compressed)
    const central = Buffer.alloc(46)
    central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(20, 4); central.writeUInt16LE(20, 6); central.writeUInt16LE(0x0800, 8); central.writeUInt16LE(8, 10)
    central.writeUInt32LE(crc, 16); central.writeUInt32LE(compressed.length, 20); central.writeUInt32LE(entry.data.length, 24)
    central.writeUInt16LE(name.length, 28); central.writeUInt32LE(offset, 42)
    centrals.push(central, name)
    offset += 30 + name.length + compressed.length
  }
  const directory = Buffer.concat(centrals)
  const end = Buffer.alloc(22)
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10)
  end.writeUInt32LE(directory.length, 12); end.writeUInt32LE(offset, 16)
  return Buffer.concat([...locals, directory, end])
}

// Three saved tracks; the playlist holds two of them. Alfa matches, Beta has two candidates (review),
// Gamma has no catalog entry (missing).
const uri = (id: string) => `spotify:track:${id}`
const libraryExport = {
  tracks: [
    { trackName: 'Alfa Sol', artistName: 'Artista Uno', albumName: 'Disco Uno', trackUri: uri('Alfa00001'), durationMs: 200_000, addedAt: '2026-01-01T00:00:00Z' },
    { trackName: 'Beta Luna', artistName: 'Artista Dos', albumName: 'Disco Dos', trackUri: uri('Beta00002'), durationMs: 200_000, addedAt: '2026-01-02T00:00:00Z' },
    { trackName: 'Gamma Nube', artistName: 'Artista Tres', albumName: 'Disco Tres', trackUri: uri('Gamma0003'), durationMs: 180_000, addedAt: '2026-01-03T00:00:00Z' },
  ],
}
const playlist = {
  playlists: [{
    name: 'Mezcla Spotify E2E',
    items: [
      { track: { trackName: 'Alfa Sol', artistName: 'Artista Uno', albumName: 'Disco Uno', trackUri: uri('Alfa00001') } },
      { track: { trackName: 'Beta Luna', artistName: 'Artista Dos', albumName: 'Disco Dos', trackUri: uri('Beta00002') } },
    ],
  }],
}

// Catalog answers for the YouTube Music search the matcher runs on the server.
const catalog = [
  { videoId: 'Alfa0000001', title: 'Alfa Sol', artists: ['Artista Uno'], album: 'Disco Uno', artwork: null, duration: 200 },
  // Two same-title recordings, both about 60 s off the Spotify duration: nothing is confident, so both go to review.
  { videoId: 'BetaA00001X', title: 'Beta Luna', artists: ['Artista Dos'], album: null, artwork: null, duration: 260 },
  { videoId: 'BetaB00002Y', title: 'Beta Luna', artists: ['Artista Dos'], album: null, artwork: null, duration: 262 },
]

async function shot(page: Page, info: TestInfo, name: string) {
  await page.screenshot({ path: join(shots, `${info.project.name}-${name}.png`), fullPage: true })
}

async function registerCatalog(request: APIRequestContext) {
  expect((await request.post('/__test/music-catalog', { data: { songs: catalog } })).ok()).toBe(true)
}

test.describe('Importar de Spotify', () => {
  // Other specs must keep the real YouTube Music search: the fake catalog is switched off afterwards.
  test.afterEach(async ({ request }) => {
    await request.post('/__test/music-catalog', { data: { songs: null } })
  })

  test('imports a Spotify export: preview, matching, review, missing, playlist and favorites', async ({ page, request }, info) => {
    // The data directory is shared by the whole run: drop a job left by an earlier project, and clear playback
    // activity other specs left behind (the importer pauses while any client reports playing).
    const previousText = await (await request.get('/api/spotify-import')).text()
    const previous = previousText ? JSON.parse(previousText) as { id: string } : null
    if (previous) expect((await request.delete(`/api/spotify-import/${previous.id}`)).ok()).toBe(true)
    expect((await request.post('/api/conversions')).ok()).toBe(true)
    await registerCatalog(request)
    const zip = buildZip([
      { name: 'YourLibrary.json', data: Buffer.from(JSON.stringify(libraryExport)) },
      { name: 'Playlist1.json', data: Buffer.from(JSON.stringify(playlist)) },
    ])

    // Settings hub → subpage.
    await page.goto('/settings')
    await page.locator('.settings-category-row', { hasText: 'Importar de Spotify' }).click()
    await expect(page).toHaveURL(/\/settings\/spotify-import$/)
    await expect(page.getByRole('heading', { level: 1, name: 'Importar de Spotify', exact: true })).toBeVisible()
    await shot(page, info, '01-choose')

    // Upload the synthetic zip through the hidden file input.
    await page.locator('.spotify-import input[type="file"]').setInputFiles({ name: 'my_spotify_data.zip', mimeType: 'application/zip', buffer: zip })

    // Preview: 3 tracks, 3 saved, 1 playlist.
    const stat = (label: string) => page.locator('.spotify-stats > div', { has: page.locator('dt', { hasText: label }) }).locator('dd')
    await expect(stat('Canciones')).toHaveText('3')
    await expect(stat('Guardadas')).toHaveText('3')
    await expect(stat('Listas')).toHaveText('1')
    await shot(page, info, '02-preview')

    // Start and wait for completion (3 searches spaced 700 ms each, plus polling).
    await page.getByRole('button', { name: 'Empezar', exact: true }).click()
    await expect(page.getByRole('heading', { level: 3, name: 'Importación terminada', exact: true })).toBeVisible({ timeout: 30_000 })
    await shot(page, info, '03-complete-review')

    // Review: Beta Luna has two candidates; Gamma Nube is listed as missing.
    const beta = page.locator('li.spotify-entry', { hasText: 'Beta Luna' })
    await expect(beta.getByRole('button', { name: 'Elegir Beta Luna de Artista Dos', exact: false })).toHaveCount(2)
    await expect(page.locator('.spotify-list').filter({ hasText: 'Gamma Nube' }).first()).toBeVisible()
    await expect(page.getByText('1 canción por revisar', { exact: true })).toBeVisible()

    // Pick the first candidate of Beta Luna.
    await beta.getByRole('button', { name: 'Elegir Beta Luna de Artista Dos' }).first().click()
    await expect(page.locator('li.spotify-entry', { hasText: 'Beta Luna' })).toHaveCount(0)
    await expect(page.getByText('No quedan canciones por revisar.', { exact: true })).toBeVisible()
    await shot(page, info, '04-review-resolved')

    // Data: the matched and chosen songs are favorites; the missing one was never saved; the playlist exists.
    const library = await (await request.get('/api/library')).json() as {
      youtubeSongs: { song: { videoId: string }; favorite: boolean }[]
      playlists: { name: string; trackIds: string[] }[]
    }
    const favorites = library.youtubeSongs.filter(row => row.favorite).map(row => row.song.videoId)
    const chosen = favorites.filter(id => id.startsWith('Beta'))
    expect(favorites).toContain('Alfa0000001')
    expect(chosen).toHaveLength(1)
    expect(favorites.some(id => id.startsWith('Gamma'))).toBe(false)
    const created = library.playlists.find(row => row.name === 'Mezcla Spotify E2E')
    expect(created, 'playlist created from the export').toBeTruthy()
    expect(created!.trackIds).toEqual(expect.arrayContaining(['youtube:Alfa0000001', `youtube:${chosen[0]}`]))

    // The song is visible in favorites on the web app.
    await page.goto('/favorites')
    await expect(page.getByText('Abriendo tu música', { exact: false })).toHaveCount(0, { timeout: 15_000 })
    await expect(page.getByText('Alfa Sol', { exact: true }).first()).toBeVisible()
    await shot(page, info, '05-favorites')
  })
})
