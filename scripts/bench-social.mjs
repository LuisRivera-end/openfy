// Measure JSON bodies on the loopback API only. No credentials, library
// contents or user media from the running player are read or logged.
import assert from 'node:assert/strict'
import { expect } from '@playwright/test'
import { withSocialPreview, post, field, button } from './social-test-runtime.mjs'

const flags = process.argv.slice(2)
if (!flags.includes('--test') || flags.some(f => f !== '--test' && f !== '--legacy'))
  throw new Error('Usa node scripts/bench-social.mjs --test con la web compilada. Añade --legacy solo para la interfaz anterior.')
const legacy = flags.includes('--legacy')
const sum = xs => xs.reduce((a, b) => a + b, 0)

async function samplePicture(page) {
  const data = await page.evaluate(() => {
    const canvas = document.createElement('canvas')
    canvas.width = 1260
    canvas.height = 712
    const ctx = canvas.getContext('2d')
    const g = ctx.createLinearGradient(0, 0, canvas.width, canvas.height)
    g.addColorStop(0, '#203040')
    g.addColorStop(.5, '#738419')
    g.addColorStop(1, '#58b963')
    ctx.fillStyle = g
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.fillStyle = '#ba53f3'
    for (let x = 0; x < canvas.width; x += 64) for (let y = 0; y < canvas.height; y += 68) {
      ctx.beginPath()
      ctx.arc(x, y, (x + y) % 19 + 4, 0, Math.PI * 2)
      ctx.fill()
    }
    return canvas.toDataURL().split(',')[1]
  })
  return { name: 'ficticia.png', mimeType: 'image/png', buffer: Buffer.from(data, 'base64') }
}

await withSocialPreview({ headless: true }, async ({ openLibrary, localService }) => {
  const api = await localService()
  const { page, origin } = await openLibrary(api)
  const songs = Array.from({ length: 80 }, (_, i) => ({
    videoId: 'test' + String(i).padStart(7, '0'), title: 'Canción ' + i, artists: ['Grupo de prueba'],
    duration: 175, album: null, artwork: null,
  }))
  const trackIds = songs.map(song => 'youtube:' + song.videoId)
  await post(origin + '/api/library-backup', { songs, favorites: [], playlists: [
    { id: '09311197-c389-4c0e-881b-ce350b450100', name: 'Entrenamiento', trackIds },
  ] })
  const requests = []
  const errors = []
  page.on('pageerror', e => errors.push(e.name))
  page.on('request', request => {
    if (request.url().startsWith(api + '/v1/') && request.method() === 'POST') requests.push(request)
  })
  const click = name => button(page, name).click()
  await page.goto(origin + '/friends')
  await click('Iniciar sesión')
  await click('Crear cuenta de Openfy')
  await field(page, 'Correo electrónico').fill('moderador@example.test')
  await field(page, 'Contraseña').fill('Ejemplo-Ficticio-123')
  await field(page, 'Nombre de usuario').fill('moderador')
  await field(page, 'Nombre visible').fill('Valeria')
  await field(page, 'Acepto las normas de la comunidad').check()
  await click('Crear perfil')
  await click('Editar perfil')
  const file = await samplePicture(page)
  for (const banner of [false, true]) {
    const accept = banner ? '[accept*=video]' : ':not([accept*=video])'
    await page.locator('.of-social input[type=file]' + accept).setInputFiles(file)
    await Promise.all([
      page.waitForResponse(r => r.url() === api + '/v1/media/upload' && r.request().method() === 'POST'),
      click(legacy ? 'Enviar a revisión' : banner ? 'Guardar banner' : 'Guardar foto'),
    ])
    await page.locator('.of-progress').waitFor({ state: 'hidden' })
    await expect(page.locator('.of-editor ' + (banner ? '.of-art' : '.of-avatar') + ' img')).toBeVisible()
  }
  await field(page, 'Biografía').fill('Música para el camino')
  await click('Guardar perfil')
  await click('Privacidad')
  await click('Pública')
  await click('Revisar antes de abrir')
  await click('Confirmar cuenta pública')
  await click('Compartir playlist')
  const row = page.locator(legacy ? '.of-row' : '.of-sheet-collection .of-row').filter({ hasText: 'Entrenamiento' }).first()
  await row.click()
  if (legacy) await field(page, 'Quién puede abrirla').selectOption('everyone')
  else await page.locator('[data-audience="everyone"]').click()
  if (legacy) await click('Compartir playlist')
  else await page.locator('.of-sheet-collection').getByRole('button', { name: 'Compartir playlist', exact: true }).click()
  await expect(page.locator('.of-social').getByText('80 canciones · Actualización automática')).toBeVisible()
  if (legacy) await click('Tu música')
  else {
    await click('Cerrar selector de playlists')
    await click('Compartir playlist')
  }
  await row.click()
  await button(page, legacy ? 'Guardar permisos' : 'Permisos').waitFor()
  // The open channel keeps the account current, so this view no longer reads it again.
  const profileRead = legacy && page.waitForResponse(r => r.url() === api + '/v1/me' && r.request().method() === 'POST')
  if (legacy) await click('Mi perfil')
  else await click('Cerrar selector de playlists')
  await profileRead
  await expect(page.locator('.of-banner img, .of-art img').first()).toBeVisible()
  const counts = {}
  // Freeze the request set at this point and wait for every body in it.
  const samples = await Promise.all(requests.map(async request => {
    const route = request.url().slice(api.length + 4)
    counts[route] = (counts[route] || 0) + 1
    const response = await request.response()
    assert.ok(response?.ok(), 'Respuesta no válida de ' + route)
    return [request.postDataBuffer().length, (await response.body()).length]
  }))
  assert.deepEqual(errors, [])
  assert.equal(counts['media/upload'], 2)
  assert.equal(counts['playlist/publish'], 1)
  const posted = sum(samples.map(r => r[0]))
  const received = sum(samples.map(r => r[1]))
  console.log(JSON.stringify({ requests: samples.length, posted, received, total: posted + received, counts }))
})
