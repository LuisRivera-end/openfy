import { test, expect } from '@playwright/test'
import sharp from 'sharp'
import type { YouTubeAlbumDetail } from '../../shared/types/music'
import { importButton } from '../helpers/ui'

test.use({ serviceWorkers: 'block' })

const album: YouTubeAlbumDetail = {
  id: 'MPREb_savedalbum', title: 'Disco para guardar', artists: [{ id: 'UCsaved', name: 'Artista guardado' }],
  artwork: 'https://lh3.googleusercontent.com/saved-album', year: 2024,
  songs: ['savedalbum1', 'savedalbum2', 'savedalbum3'].map((videoId, index) => ({
    videoId, title: `Pista guardada ${index + 1}`, artists: ['Artista guardado'], album: null, artwork: null, duration: 180, albumId: null,
  })),
}

test('saves a whole album without adding loose songs, and removes it', async ({ page, request }) => {
  await request.delete(`/api/music/saved-albums/${album.id}`)
  const cover = await sharp({ create: { width: 64, height: 64, channels: 3, background: '#335577' } }).png().toBuffer()
  let online = true
  await page.route('**/api/artwork/remote?*', route => route.fulfill({ contentType: 'image/png', body: cover }))
  await page.route('**/api/albums/presentation', route => route.fulfill({ json: {} }))
  await page.route(`**/api/music/albums/${album.id}*`, route => online ? route.fulfill({ json: album }) : route.abort())

  await page.goto(`/music/album/${album.id}`)
  await expect(importButton(page)).toBeEnabled()
  await page.getByRole('button', { name: 'Guardar en tu biblioteca' }).click()
  await expect(page.getByRole('button', { name: 'Quitar de tu biblioteca' })).toBeVisible()

  await page.goto('/library')
  await expect(importButton(page)).toBeEnabled()
  await expect(page.getByText('Pista guardada 1')).toHaveCount(0)
  await page.getByRole('button', { name: 'Álbumes', exact: true }).click()
  const card = page.locator('.album-grid').getByRole('link', { name: /Disco para guardar/ })
  await expect(card).toHaveCount(1)

  // The stored tracks open even when YouTube Music does not answer.
  online = false
  await card.click()
  await expect(page).toHaveURL(new RegExp(`/music/album/${album.id}$`))
  await expect(page.getByText('Pista guardada 3')).toBeVisible()

  await page.getByRole('button', { name: 'Quitar de tu biblioteca' }).click()
  await expect(page.getByRole('button', { name: 'Guardar en tu biblioteca' })).toBeVisible()
  await page.goto('/library')
  await page.getByRole('button', { name: 'Álbumes', exact: true }).click()
  await expect(card).toHaveCount(0)
})
