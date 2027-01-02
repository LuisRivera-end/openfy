// Run the built app twice with separate, disposable libraries and the local-only social service.
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { expect } from '@playwright/test'
import { withSocialPreview, post, field, button } from './social-test-runtime.mjs'

const args = process.argv.slice(2)
if (!args.includes('--test') || args.some(x => !['--test', '--check'].includes(x))) {
  console.error('Usa node scripts/preview-social.mjs --test para abrir la prueba local con datos ficticios.')
  process.exit(1)
}
const check = args.includes('--check')
async function participant(openLibrary, api, name, list, titles, bio, color, effect) {
  const { page, origin, stopPlayer } = await openLibrary(api)
  const songs = titles.map((title, i) => ({ videoId: 'test' + name.toLowerCase() + '0' + i,
    title, artists: ['Artista de prueba'], duration: 165, album: null, artwork: null }))
  const trackIds = songs.map(song => 'youtube:' + song.videoId)
  await post(origin + '/api/library-backup', { songs, favorites: [trackIds[0]], playlists: [{ id: randomUUID(), name: list, trackIds }] })
  await page.goto(origin + '/friends')
  await button(page, 'Iniciar sesión').click()
  await expect(page.getByText('Entorno local de pruebas. Usa datos ficticios.')).toBeVisible()
  await button(page, 'Crear cuenta de Openfy').click()
  const handle = name.toLowerCase() + '_prueba'
  const email = handle + '@example.test', password = randomUUID()
  await field(page, 'Correo electrónico').fill(email)
  await field(page, 'Contraseña').fill(password)
  await field(page, 'Nombre de usuario').fill(handle)
  await field(page, 'Nombre visible').fill(name)
  await button(page, 'Pública').click()
  await field(page, 'Acepto las normas de la comunidad').check()
  const [login] = await Promise.all([
    page.waitForResponse(r => r.url() === api + '/v1/login' && r.request().method() === 'POST'),
    button(page, 'Crear perfil').click(),
  ])
  expect(login.ok()).toBe(true)
  const { owner, session } = await login.json()
  await button(page, 'Mi perfil').click()
  await button(page, 'Compartir playlist').click()
  await page.locator('.of-row').filter({ hasText: list }).click()
  await page.locator('[data-audience="friends"]').click()
  await page.locator('.of-extra > summary').click()
  await field(page, 'Mostrar en mi perfil').check()
  await field(page, 'Permitir que la sigan').check()
  await page.locator('.of-sheet-collection').getByRole('button', { name: 'Compartir playlist', exact: true }).click()
  await expect(page.locator('.of-social').getByText('2 canciones · Actualización automática')).toBeVisible()
  await button(page, 'Cerrar selector de playlists').click()
  const me = await post(api + '/v1/me', {}, session)
  await post(api + '/v1/profile/update', {
    version: me.version, home: true, bio, mood: { color, effect, intensity: 85, speed: 1 },
    privacy: { ...me.privacy, last: { audience: 'friends', selected: [] } },
  }, session)
  // Only a simulated last listen is shared. No audio or external catalog request is needed.
  const activity = await post(api + '/v1/activity', { epoch: me.epoch, event: randomUUID().replaceAll('-', ''),
    playing: true, manual: true, sequence: 1, boot: login.request().postDataJSON().data.boot, song: songs[0] }, session)
  expect(activity.ignored).toBeUndefined()
  const enterAgain = async device => {
    await device.goto('/friends')
    await button(device, 'Iniciar sesión').click()
    await field(device, 'Correo electrónico').fill(email)
    await field(device, 'Contraseña').fill(password)
    await button(device, 'Entrar en Openfy').click()
    await expect(button(device, 'Mi perfil')).toBeVisible()
  }
  return { name, page, owner, session, list, recent: songs[0].title, stopPlayer, enterAgain }
}

async function visitFriend(reader, author, visible) {
  const page = reader.page
  await page.bringToFront()
  await page.goto('/friends?profile=' + author.owner)
  await expect(page.locator('.of-social').getByRole('heading', { name: author.name, exact: true })).toBeVisible()
  const list = page.locator('.of-row').filter({ hasText: author.list })
  if (visible) {
    await expect(page.locator('.of-social')).toContainText(author.recent)
    if (check) {
      const profile = await page.locator('.of-profile .of-hero').elementHandle()
      const drawer = page.locator('.of-drawer')
      await button(page, 'Amigos').click()
      await expect(drawer.locator('.of-person').filter({ hasText: author.name })).toBeVisible()
      await expect.poll(() => drawer.evaluate(el => {
        const end = getComputedStyle(el).getPropertyValue('--of-drawer-end')
        const base = document.querySelector('.of-profile')
        return !!end && !!base && end === getComputedStyle(base).getPropertyValue('--of-bg')
      })).toBe(true)
      await button(page, 'Cerrar Amigos').click()
      await expect(drawer).toHaveCount(0)
      expect(await profile.evaluate(el => el.isConnected)).toBe(true)
    }
    await list.click()
    await expect(button(page, 'Seguir playlist')).toBeVisible()
    await expect(button(page, 'Guardar copia')).toHaveCount(0)
  } else {
    await expect(page.locator('.of-social')).not.toContainText(author.recent)
    await expect(page.getByText('Todavía no hay playlists para mostrar.')).toBeVisible()
    await expect(list).toHaveCount(0)
  }
}

async function verifyEditing(author, reader, api) {
  const updated = author.list + ' en invierno'
  const page = author.page
  await reader.page.bringToFront()
  await button(reader.page, 'Seguir playlist').click()
  await expect(button(reader.page, 'Dejar de seguir')).toBeVisible()
  await page.bringToFront()
  await page.locator('a[href^="/playlist/"]').filter({ hasText: author.list }).first().click()
  await page.getByRole('button', { name: 'Editar nombre', exact: true }).click()
  await page.getByRole('textbox', { name: 'Nombre', exact: true }).fill(updated)
  const [publication] = await Promise.all([
    page.waitForResponse(r => r.url() === api + '/v1/playlist/publish' && r.request().method() === 'POST'),
    page.getByRole('button', { name: 'Guardar nombre', exact: true }).click(),
  ])
  await expect(page.getByRole('heading', { name: updated, exact: true })).toBeVisible()
  expect(publication.ok()).toBe(true)
  const automatic = publication.request().postDataJSON().data
  expect(automatic.automatic).toBe(true)
  expect(automatic.songs.every(id => typeof id === 'string' && /^[\w-]{11}$/.test(id))).toBe(true)
  await reader.page.bringToFront()
  await expect(reader.page.locator('.of-social').getByRole('heading', { name: updated, exact: true })).toBeVisible({ timeout: 30000 })
  await expect(button(reader.page, 'Dejar de seguir')).toBeVisible()
  await expect(reader.page.locator('a[href^="/playlist/"]').filter({ hasText: updated })).toHaveCount(0)
  author.list = updated
  console.log('El nombre se actualizó en la playlist seguida sin crear una copia local.')
}

async function verifyRecovery(author, reader, api, openLibrary) {
  await author.page.bringToFront()
  await button(author.page, 'Sesión privada').click()
  await expect(author.page.getByText(/Tu actividad está oculta/)).toBeVisible()
  await author.page.close()
  await author.stopPlayer()

  const playlist = page => page.locator('.of-social .of-row').filter({ hasText: author.list })
  const page = reader.page
  await page.bringToFront()
  const profile = '/friends?profile=' + author.owner
  await page.goto(profile)
  await expect(playlist(page)).toBeVisible()
  await expect(page.locator('.of-social')).not.toContainText(author.recent)
  await playlist(page).click()
  await expect(button(page, 'Dejar de seguir')).toBeVisible()
  await expect(page.locator('.of-track')).toHaveCount(2)
  console.log('Con el reproductor de Nadia apagado, Diego conserva la playlist y no ve su última escucha.')

  // A third installation starts with an empty library and no account credentials.
  const { page: fresh } = await openLibrary(api)
  await fresh.goto(profile)
  await expect(fresh.locator('.of-social').getByRole('heading', { name: author.name, exact: true })).toBeVisible()
  await expect(playlist(fresh)).toHaveCount(0)
  await expect(fresh.locator('.of-social')).not.toContainText(author.recent)
  await author.enterAgain(fresh)
  await button(fresh, 'Mi perfil').click()
  await button(fresh, 'Compartir playlist').click()
  await expect(fresh.locator('.of-sheet-collection .of-row').filter({ hasText: author.list })).toBeVisible()
  await button(fresh, 'Cerrar selector de playlists').click()
  await playlist(fresh).click()
  await button(fresh, 'Retirar').click()
  const [response] = await Promise.all([
    fresh.waitForResponse(r => r.url() === api + '/v1/playlist/withdraw' && r.request().method() === 'POST'),
    button(fresh, 'Confirmar').click(),
  ])
  expect(response.ok()).toBe(true)
  await page.bringToFront()
  await expect(button(page, 'Volver a comprobar')).toBeVisible({ timeout: 30000 })
  await expect(page.locator('.of-track')).toHaveCount(0)
  await expect(page.locator('.of-social')).not.toContainText(author.list)
  await expect(page.locator('a[href^="/playlist/"]').filter({ hasText: author.list })).toHaveCount(0)
  await fresh.bringToFront()
  await button(fresh, 'Mi perfil').click()
  await button(fresh, 'Compartir playlist').click()
  await expect(fresh.locator('.of-sheet-collection .of-row').filter({ hasText: author.list })).toBeVisible()
  console.log('El invitado no vio la lista. Nadia la recuperó en otro equipo y pudo retirarla sin perder la copia privada.')
  await fresh.close()
}

async function run({ openLibrary, localService }) {
  const api = await localService()
  console.log('Preparando dos perfiles de prueba. Se utilizan títulos ficticios sin audio.')
  const a = await participant(openLibrary, api, 'Nadia', 'Tardes de lluvia', ['Luces de junio', 'Niebla junto al mar'],
    'Hago playlists para los días de lluvia.', '#8a5bc1', 'waves')
  const b = await participant(openLibrary, api, 'Diego', 'A la deriva', ['Café de madrugada', 'Brisa del valle'],
    'Mi banda sonora para volver a casa.', '#008471', 'aurora')
  const follow = (reader, author) => post(api + '/v1/relationship', { change: 'follow', id: author.owner }, reader.session)
  await follow(b, a)
  await visitFriend(b, a, false)
  await follow(a, b)
  await visitFriend(b, a, true)
  await visitFriend(a, b, true)
  console.log('Permisos comprobados en ambas direcciones. Solo una amistad puede seguir estas playlists.')
  if (check) await verifyEditing(a, b, api)
  for (const [user, friend] of [[a, b], [b, a]]) {
    await user.page.bringToFront()
    await user.page.goto('/friends')
    await expect(user.page.locator('.of-person').filter({ hasText: friend.name })).toContainText(friend.recent)
  }
  await a.page.bringToFront()
  const closed = page => page.isClosed() ? undefined : once(page, 'close')
  const finished = Promise.all([closed(a.page), closed(b.page)])
  if (check) {
    await verifyRecovery(a, b, api, openLibrary)
    await b.page.close()
  } else {
    console.log('Nadia y Diego ya son amigos. Usa «Mi perfil» en una ventana y abre ese perfil en la otra.')
    console.log('No uses datos reales. Cierra ambas ventanas o pulsa Ctrl+C para descartar la prueba.')
  }
  await finished
}
try {
  await withSocialPreview({ headless: check }, run)
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
