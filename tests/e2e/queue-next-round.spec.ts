import { test, expect, type Page } from '@playwright/test'

const songs = ['Uno', 'Dos', 'Tres', 'Cuatro'].map((title, i) => ({
  source: 'youtube', queueId: 'round-' + i,
  song: { videoId: String(i + 1).padStart(11, '0'), title, artists: ['Openfy'], album: null, artwork: null, duration: 120 },
}))

async function seed(page: Page, repeat: 'off' | 'all', shuffle: boolean) {
  // The app creates its IndexedDB stores; seed them from another tab while this one stays alive.
  await page.goto('/settings/playback')
  await expect(page.getByTestId('audio-engine')).toBeAttached()
  const tab = await page.context().newPage()
  await tab.goto('/api/status')
  await tab.evaluate(async ({ queue, repeat, shuffle }) => {
    const db = await new Promise<IDBDatabase>((resolve, reject) => {
      const req = indexedDB.open('openfy'); req.onsuccess = () => resolve(req.result); req.onerror = () => reject(req.error)
    })
    const tx = db.transaction('snapshots', 'readwrite')
    tx.objectStore('snapshots').put({ key: 'playback', value: { version: 3, queue, originalOrder: queue.map(e => e.queueId), index: 2, position: 0, volume: .4, repeat, shuffle, shuffleMode: shuffle ? 'shuffle' : 'off' } })
    await new Promise<void>((resolve, reject) => { tx.oncomplete = () => resolve(); tx.onerror = () => reject(tx.error) }); db.close()
  }, { queue: songs, repeat, shuffle })
  await tab.goto('/')
  await expect(tab.getByTestId('audio-engine')).toBeAttached()
  const queue = tab.getByRole('complementary', { name: 'Cola de reproducción' }).or(tab.getByRole('dialog', { name: 'Cola de reproducción' }))
  await openQueue(tab)
  return { tab, queue }
}

async function openQueue(tab: Page) {
  const direct = tab.getByRole('button', { name: 'Mostrar cola', exact: true })
  const fromPlayer = tab.getByRole('button', { name: 'Abrir cola desde reproductor ampliado' })
  if (await fromPlayer.isVisible()) await fromPlayer.click()
  else if (await direct.isVisible()) await direct.click()
  else { await tab.getByRole('button', { name: 'Abrir reproductor ampliado' }).click(); await tab.getByRole('button', { name: 'Abrir cola desde reproductor ampliado' }).click() }
}

test('repeat-all lists the next round after the pending songs and can play from it', async ({ page }) => {
  const { tab, queue } = await seed(page, 'all', true)
  await expect(queue.getByText('1 canción pendiente')).toBeVisible()
  const round = queue.getByTestId('queue-next-round')
  await expect(round.getByText('Siguiente vuelta · 4 canciones')).toBeVisible()
  const titles = await round.locator('.queue-song strong').allTextContents()
  expect([...titles].sort()).toEqual(['Cuatro', 'Dos', 'Tres', 'Uno'])
  // The round never starts with the song that ends the current one.
  expect(titles[0]).not.toBe('Cuatro')
  // Playing the second song of the next round adopts that order: the rest of it becomes the pending list.
  await round.getByRole('button', { name: `Escuchar ${titles[1]}` }).click()
  // Choosing a song may close the queue (phones return to the player); reopen it to read the new order.
  if (!await queue.isVisible()) await openQueue(tab)
  await expect(queue.getByText('2 canciones pendientes')).toBeVisible()
  await expect(queue.locator('[data-queue-id] .queue-song strong')).toHaveText(titles.slice(2))
})

test('without repeat-all the queue ends with the pending songs', async ({ page }) => {
  const { queue } = await seed(page, 'off', false)
  await expect(queue.getByText('1 canción pendiente')).toBeVisible()
  await expect(queue.getByTestId('queue-next-round')).toHaveCount(0)
})

test('repeat-all without shuffle shows the queue again in order', async ({ page }) => {
  const { queue } = await seed(page, 'all', false)
  const round = queue.getByTestId('queue-next-round')
  await expect(round.locator('.queue-song strong')).toHaveText(['Uno', 'Dos', 'Tres', 'Cuatro'])
})
