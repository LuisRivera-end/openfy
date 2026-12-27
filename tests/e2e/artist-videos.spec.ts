import { test, expect, type Page } from '@playwright/test'
import type { YouTubeArtistProfile, YouTubeVideo } from '../../shared/types/music'
import { importButton } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })
const artistId = 'UCvideosfixture000000000'
const video: YouTubeVideo = {
  videoId: 'artistomv0001', title: 'Horizonte remoto — video oficial', artists: ['Openfy'], album: null,
  artwork: null, duration: 180, videoType: 'OMV', views: '1 M vistas',
}
const profile = (videos: YouTubeVideo[], expandable: boolean): YouTubeArtistProfile => ({
  id: artistId, name: 'Openfy', artwork: null, banner: null, description: null, similar: [], topSongs: [], albums: [], singles: [], videos,
  expandable: { songs: false, albums: false, singles: false, videos: expandable },
})
async function boot(page: Page) {
  await page.goto(`/music/artist/${artistId}`)
  await expect(importButton(page)).toBeEnabled()
  await expect(page.getByRole('heading', { level: 1, name: 'Openfy', exact: true })).toBeVisible()
}

test('shows artist music videos and loads the expanded release collection', async ({ page }, info) => {
  const calls: string[] = []
  await page.route(`**/api/music/artists/${artistId}`, route => route.fulfill({ json: profile([video], true) }))
  await page.route(`**/api/music/artists/${artistId}/releases*`, route => {
    calls.push(new URL(route.request().url()).search)
    return route.fulfill({ json: { videos: [video], nextCursor: null } })
  })
  await boot(page)
  const shelf = page.locator('.artist-videos-shelf')
  await expect(shelf.locator('h2')).toHaveText('V\u00eddeos musicales')
  await expect(shelf.locator('.video-card')).toHaveCount(1)
  if (info.project.name === 'chromium') await page.screenshot({ path: 'output/playwright/music-videos/artist-videos-desktop.png', fullPage: true })
  if (info.project.name === 'mobile-webkit') await page.screenshot({ path: 'output/playwright/music-videos/artist-videos-mobile.png', fullPage: true })
  await shelf.getByRole('button', { name: 'Ver todos', exact: true }).click()
  await expect.poll(() => calls).toContain('?kind=videos')
})

test('omits the artist video shelf when the profile has no videos', async ({ page }) => {
  await page.route(`**/api/music/artists/${artistId}`, route => route.fulfill({ json: profile([], false) }))
  await boot(page)
  await expect(page.locator('.artist-videos-shelf')).toHaveCount(0)
  await expect(page.getByRole('heading', { name: 'V\u00eddeos musicales', exact: true })).toHaveCount(0)
})
