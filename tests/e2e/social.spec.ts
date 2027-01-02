/// <reference path="../../recap-player/src/share/gifenc.d.ts" />
import { test, expect, type Page, type Request as PageRequest } from '@playwright/test'
import { createRequire } from 'node:module'
import { spawn, type ChildProcess } from 'node:child_process'
import { once } from 'node:events'
import { randomUUID } from 'node:crypto'
import { createServer } from 'node:net'
import QRCode from 'qrcode'
import sharp from 'sharp'
import sample from '../fixtures/social-contract.json' with { type: 'json' }
import { catalog } from '../../social/shared/catalog'

test.use({ serviceWorkers: 'block' })
const { GIFEncoder } = createRequire(import.meta.url)('gifenc') as typeof import('gifenc')
let api: ChildProcess
let address: string
// An isolated database and rate-limit window per scenario. A shared loopback IP would make
// the outcome depend on which minute the mobile browser starts in.
test.beforeEach(async () => {
  const socket = createServer().listen(0, '127.0.0.1')
  await once(socket, 'listening')
  const port = (socket.address() as { port: number }).port
  await new Promise<void>(resolve => socket.close(() => resolve()))
  address = 'http://127.0.0.1:' + port
  api = spawn(process.execPath, ['scripts/social-local.mjs', '--test', '--memory'], {
    env: { ...process.env, OPENFY_SOCIAL_PORT: String(port) }, windowsHide: true, stdio: ['ignore','pipe','inherit'] })
  await Promise.race([once(api.stdout!, 'data'), once(api, 'exit').then(() => { throw Error('Loopback failed') })])
})
test.afterEach(async () => {
  if (api && api.exitCode === null && api.signalCode === null) {
    const exited = once(api, 'exit')
    if (api.kill()) await exited
  }
})
const field = (page: Page, name: string) => page.locator('.of-social').getByLabel(name, { exact: true })
const button = (page: Page, name: string) => page.locator('.of-social').getByRole('button', { name, exact: true })
// The session travels next to the data in a plain-text body, never in the URL.
const sent = (request: PageRequest) => request.postDataJSON().data
const publishButton = (page: Page) => page.locator('.of-sheet-collection').getByRole('button', { name: 'Compartir playlist', exact: true })
const username = () => 'user_' + randomUUID().slice(0, 8)
const id = () => randomUUID().replaceAll('-', '')
async function service(page: Page, action: string, fields = {}, session?: string) {
  const res = await page.request.post(address + '/v1/' + action, { data: fields, headers: session ? { Authorization: 'Bearer ' + session } : {} })
  expect(res.status(), action + ' ' + res.status()).toBe(200)
  return res.json()
}
async function account(page: Page, handle: string, visibility = 'public') {
  const boot = id()
  const result = await service(page, 'login', { handle, boot, email: handle + '@example.test', password: 'Solo-para-pruebas', name: handle,
    terms: true, visibility, register: true })
  return { ...result, boot }
}
async function inspect(page: Page, name: string) {
  if (process.env.OPENFY_SOCIAL_SHOTS) await page.screenshot({ path: 'output/social/' + test.info().project.name + '-' + name + '.png', scale: 'css' })
}
async function lookup(page: Page, query: string) {
  await page.locator('.of-head').getByRole('button', { name: 'Buscar personas' }).click()
  await field(page, 'Buscar por nombre, @usuario o referencia').fill('@' + query)
  await button(page, 'Buscar').click()
  await page.locator('.of-person').filter({ hasText: query }).click()
  await expect(page.locator('.of-drawer')).toHaveCount(0)
}
async function visit(page: Page, seed = catalog(sample.library)) {
  // Each participant has an independent local library, even in a shared Playwright worker.
  await page.addInitScript(origin => localStorage.setItem('openfy-social-origin', origin), address)
  await page.route('https://openfy-social.openfy.workers.dev/**', route => route.abort('blockedbyclient'))
  await page.route('**/api/library', route => route.fulfill({ json: {
    tracks: [], playlists: seed.playlists.map(p => ({ ...p, revision: 1, updatedAt: 1 })), savedAlbums: [],
    youtubeSongs: seed.songs.map(song => ({ song, favorite: seed.favorites.includes('youtube:' + song.videoId), savedAt: 1 })),
  } }))
  await page.goto('/friends')
  await expect(button(page, 'Iniciar sesión')).toBeVisible()
  await inspect(page, 'inicio')
  await expect(page.locator('.of-social')).not.toContainText('Cambiar servidor')
  await button(page, 'Iniciar sesión').click()
  await expect(button(page, 'Entrar en Openfy')).toBeVisible()
  await expect(page.locator('.of-social input[type=url]')).toHaveCount(0)
  await expect(page.locator('.of-social')).not.toContainText(address)
}
test('Google login stays visible across the compact breakpoint when enabled', async ({ page }) => {
  await page.route(address + '/v1/config', route => route.fulfill({
    json: { version: 1, local: true, google: true }, headers: { 'access-control-allow-origin': '*' },
  }))
  await page.setViewportSize({ width: 375, height: 812 })
  await visit(page)
  const google = button(page, 'Continuar con Google')
  for (const width of [375, 390, 760, 761]) {
    await page.setViewportSize({ width, height: 812 })
    await expect(google).toBeInViewport()
    await expect(google).toBeEnabled()
    await google.click({ trial: true })
  }
  await button(page, 'Crear cuenta de Openfy').click()
  await expect(google).toHaveCount(0)
})

async function register(page: Page, user: string, advanced = false) {
  await visit(page)
  await button(page, 'Crear cuenta de Openfy').click()
  const controls = page.locator('.of-login input:not([type=checkbox]),.of-login select')
  await expect(controls).toHaveCount(5)
  expect(await controls.evaluateAll(rows => rows.every(control =>
    getComputedStyle(control.parentElement!).display === 'grid' && control.getBoundingClientRect().height >= 44 &&
    getComputedStyle(control).backgroundColor !== 'rgba(0, 0, 0, 0)' &&
    control.getBoundingClientRect().right <= window.innerWidth + 1))).toBe(true)
  if (advanced) await inspect(page, 'registro')
  await field(page, 'Correo electrónico').fill(user + '@example.test')
  await field(page, 'Contraseña').fill('Solo-para-pruebas')
  await field(page, 'Nombre de usuario').fill(user)
  await field(page, 'Nombre visible').fill('Aurora')
  await button(page, 'Pública').click()
  if (advanced) await page.locator('.of-login select').selectOption('advanced')
  await field(page, 'Acepto las normas de la comunidad').check()
  await button(page, 'Crear perfil').click()
  await expect(button(page, 'Mi perfil')).toBeVisible()
}
for (const style of sample.friendsPanel.styles.filter(name => name !== 'classic')) {
  test('the friends drawer uses the active style over a profile · ' + style, async ({ page }, info) => {
    await page.addInitScript(value => {
      localStorage.setItem('openfy-theme', value)
      if (value === 'glass') localStorage.setItem('openfy-transparency', 'on')
    }, style)
    await register(page, username())
    await button(page, 'Mi perfil').click()
    await expect(page.locator('.of-profile .of-hero')).toBeVisible()
    await button(page, 'Amigos').click()
    const panel = page.locator('.of-drawer')
    await expect(panel.locator('.of-tabs')).toBeVisible()
    await expect(page.locator('html')).toHaveAttribute('data-theme', style)
    // Check the resting bounds after the drawer has slid into place.
    await expect.poll(() => panel.evaluate(el => el.getBoundingClientRect().right <= innerWidth + 1)).toBe(true)
    const material = await panel.evaluate(el => {
      const p = getComputedStyle(el)
      const action = getComputedStyle(el.querySelector('.of-chip')!)
      return {
        blur: p.getPropertyValue('backdrop-filter') || p.getPropertyValue('-webkit-backdrop-filter'),
        shadow: p.boxShadow, curve: p.borderTopLeftRadius, button: action.boxShadow,
        palette: p.getPropertyValue('--of-drawer-end') === getComputedStyle(document.querySelector('.of-profile')!).getPropertyValue('--of-bg'),
        fits: el.scrollWidth <= el.clientWidth + 1 && el.getBoundingClientRect().right <= innerWidth + 1
      }
    })
    expect(material.palette).toBe(true)
    expect(material.fits).toBe(true)
    if (style === 'glass') expect(material.blur).toContain('blur(')
    if (style === 'clay') expect(material.button).toContain('inset')
    if (style === 'minimal') expect([material.shadow, material.curve]).toEqual(['none', '0px'])
    await page.screenshot({ path: info.outputPath('friends-' + style + '.png'), animations: 'disabled' })
    if (style === 'glass') {
      await page.locator('html').evaluate(el => el.classList.add('transparency-off'))
      await expect.poll(() => panel.evaluate(el => {
        const p = getComputedStyle(el)
        return p.getPropertyValue('backdrop-filter') || p.getPropertyValue('-webkit-backdrop-filter')
      })).toBe('none')
    }
    await button(page, 'Cerrar Amigos').click()
    await expect(page.locator('.of-profile .of-hero')).toBeVisible()
    await button(page, 'Cuenta').click()
    await button(page, 'Cerrar sesión').click()
    const dialog = page.getByRole('dialog', { name: '¿Cerrar sesión?' })
    await expect(dialog).toBeVisible()
    const cancel = dialog.getByRole('button', { name: 'Cancelar' })
    const leave = dialog.getByRole('button', { name: 'Cerrar sesión' })
    await expect(leave).not.toHaveCSS('background-color', await cancel.evaluate(el => getComputedStyle(el).backgroundColor))
    await cancel.click()
    await expect(dialog).toBeHidden()
  })
}
test('the friends drawer preserves the open page and sharing stays over the profile', async ({ page }) => {
  await register(page, username())
  await page.goto('/favorites')
  await expect(page.getByTestId('startup-screen')).toBeHidden()
  const toggle = page.locator('.topbar .open-friends')
  const drawer = page.getByRole('complementary', { name: 'Amigos' })
  await toggle.click()
  await expect(drawer).toBeVisible()
  await expect(page).toHaveURL('/favorites')
  const contract = sample.friendsPanel
  expect(contract.side).toBe('right')
  await expect.poll(() => drawer.evaluate(el => Math.round(el.getBoundingClientRect().right))).toBe(page.viewportSize()!.width)
  expect((await drawer.boundingBox())!.width).toBeLessThanOrEqual(contract.width)
  await expect(button(page, 'Tu música')).toHaveCount(Number(contract.musicShortcut))
  await expect(button(page, 'Sesión privada')).toBeVisible()
  for (const label of ['Solicitudes', 'Seguidores', 'Siguiendo', 'Amigos']) {
    const tab = drawer.locator('.of-tabs').getByRole('button', { name: label })
    await tab.click()
    await expect(tab).toHaveAttribute('aria-pressed', 'true')
  }
  await inspect(page, 'panel-amigos')
  await button(page, 'Cerrar Amigos').click()
  await expect(drawer).toHaveCount(0)
  await expect(page).toHaveURL('/favorites')
  await toggle.click()
  await button(page, 'Mi perfil').click()
  const profile = page.locator('.of-profile .of-hero')
  await expect(profile).toBeVisible()
  const hero = await profile.elementHandle()
  await button(page, 'Amigos').click()
  await expect(drawer).toBeVisible()
  expect(await hero!.evaluate(el => el.isConnected)).toBe(contract.keepsPage)
  await expect.poll(() => drawer.evaluate(el => {
    const panel = getComputedStyle(el)
    const profile = getComputedStyle(document.querySelector('.of-profile')!)
    return panel.backgroundImage.includes('gradient') &&
      panel.getPropertyValue('--of-drawer-end') === profile.getPropertyValue('--of-bg') &&
      panel.getPropertyValue('--of-surface') === profile.getPropertyValue('--of-top') &&
      panel.getPropertyValue('--of-accent') === profile.getPropertyValue('--text')
  })).toBe(contract.profilePalette)
  await drawer.locator('.of-head').getByRole('button', { name: 'Buscar personas' }).click()
  await expect(drawer.locator('input[type=search]')).toBeFocused()
  await page.keyboard.press('Escape')
  await expect(drawer.locator('.of-tabs')).toBeVisible()
  await button(page, 'Cerrar Amigos').click()
  await expect(drawer).toHaveCount(0)
  expect(await hero!.evaluate(el => el.isConnected)).toBe(true)
  await button(page, 'Editar perfil').click()
  const bio = page.locator('textarea[maxlength]').first()
  await bio.fill('Un borrador sin guardar')
  await toggle.click()
  await expect(drawer).toBeVisible()
  await button(page, 'Cerrar Amigos').last().click()
  await expect(bio).toHaveValue('Un borrador sin guardar')
  await button(page, 'Volver').click()
  const share = button(page, 'Compartir playlist')
  await share.click()
  const popup = page.getByRole('dialog', { name: 'Compartir playlist' })
  await expect(popup).toHaveCount(Number(contract.profilePlaylistDialog))
  await expect(popup).toContainText('Viaje')
  await expect(profile).toBeAttached()
  await inspect(page, 'selector-playlists')
  await page.keyboard.press('Escape')
  await expect(popup).toHaveCount(0)
  await expect(share).toBeFocused()
  await expect(page).toHaveURL('/favorites')
})
test('a stalled share sheet, denied clipboard or cancelled share cannot block playlist actions', async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'share', { configurable: true, value: () => new Promise(() => {}) })
    Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: () => new Promise(() => {}) } })
  })
  await register(page, username())
  await button(page, 'Compartir perfil').click()
  await expect(field(page, 'Enlace de Openfy')).toHaveValue(/^openfy-profile:v1:[0-9a-f]{32}$/)
  await inspect(page, 'enlace')
  await button(page, 'Compartir con…').click()
  await expect(page.locator('.of-progress')).toHaveCount(0)
  await button(page, 'Cerrar').click()
  await button(page, 'Compartir playlist').click()
  const row = page.locator('.of-sheet-collection .of-row').filter({ hasText: 'Viaje' })
  await row.click()
  await expect(page.locator('[data-audience="' + sample.sharing.defaultAudience + '"] input')).toBeChecked()
  await page.locator('[data-audience="selected"]').click()
  await expect(publishButton(page)).toBeDisabled()
  await page.locator('[data-audience="friends"]').click()
  await publishButton(page).click()
  await expect(button(page, 'Copiar enlace')).toBeVisible()
  await inspect(page, 'publicada')
  await button(page, 'Copiar enlace').click()
  await expect(page.locator('.of-progress')).toHaveCount(0)
  const link = field(page, 'Enlace de Openfy')
  await expect(link).toHaveValue(/^openfy-playlist:v1:[0-9a-f]{32}$/, { timeout: sample.sharing.copyTimeoutMs + 3000 })
  const text = await link.inputValue()
  await expect(page.locator('.of-dialog:not(:has(.of-sheet-collection)) [role=status]')).toContainText('cópialo')
  await button(page, 'Cerrar').click()
  const calls: string[] = []
  page.on('request', request => {
    if (request.method() === 'POST' && request.url().startsWith(address + '/v1/')) calls.push(request.url().slice(address.length + 4))
  })
  await page.evaluate(() => {
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (value: string) => { document.documentElement.dataset.clip = value } } })
  })
  await button(page, 'Mis playlists').click()
  await page.locator('.of-sheet-collection').getByRole('button', { name: 'Copiar enlace de Viaje' }).click()
  await expect(page.locator('html')).toHaveAttribute('data-clip', text)
  await row.click()
  await button(page, 'Permisos').click()
  await expect(page.getByRole('radio', { name: 'Amigos', exact: true })).toBeChecked()
  await page.locator('[data-audience="everyone"]').click()
  await button(page, 'Volver').click()
  await button(page, 'Permisos').click()
  await expect(page.getByRole('radio', { name: 'Amigos', exact: true })).toBeChecked()
  expect(calls.filter(k => ['playlist', 'subscriptions', 'playlist/publish'].includes(k))).toEqual([])
  await page.locator('[data-audience="onlyMe"]').click()
  await button(page, 'Dejar de compartir').click()
  await expect(button(page, 'Confirmar')).toBeVisible()
  await button(page, 'Cancelar').click()
  await button(page, 'Volver').click()
  await expect(button(page, 'Copiar enlace')).toBeVisible()
})
test('both cameras use a live crop, keep the source local until confirmation and hide effects on a custom banner', async ({ page }) => {
  test.setTimeout(80000)
  page.setDefaultTimeout(10000)
  await register(page, 'moderador')
  await button(page, 'Editar perfil').click()
  const uploads: {kind: string, parts: string[], poster?: string}[] = []
  let rereads = 0
  page.on('request', r => {
    if (r.method() !== 'POST') return
    if (r.url() === address + '/v1/media/upload') uploads.push(sent(r))
    if (r.url() === address + '/v1/media') rereads++
  })
  const editor = page.locator('.of-editor')
  await expect(button(page, 'Elegir foto')).toHaveCount(0)
  await expect(button(page, 'Elegir banner')).toHaveCount(0)
  await page.getByRole('combobox', { name: 'Efecto', exact: true }).selectOption('still')
  await expect(field(page, 'Velocidad')).toHaveCount(0)
  await expect(field(page, 'Intensidad')).toHaveCount(0)
  for (const effect of ['aurora', 'drift', 'pulse', 'waves']) {
    await page.getByRole('combobox', { name: 'Efecto', exact: true }).selectOption(effect)
    await expect.poll(() => editor.locator('.of-art').evaluate(node => node.getAnimations({ subtree: true }).length)).toBeGreaterThan(0)
  }
  const file = await sharp({ create: { width: 960, height: 320, channels: 3, background: '#205ab0' } })
    .composite([{ input: { create: { width: 320, height: 320, channels: 3, background: '#db3947' } }, top: 0, left: 0 },
      { input: { create: { width: 320, height: 320, channels: 3, background: '#00d38a' } }, top: 0, left: 320 }]).png().toBuffer()
  const surface = page.locator('.of-crop-view')
  const transform = () => surface.locator('img').evaluate(el => el.style.transform)
  for (const banner of [false,true]) {
    const name = banner ? 'banner' : 'foto'
    const camera = button(page, banner ? 'Cambiar banner' : 'Cambiar foto de perfil')
    await camera.click()
    await expect(button(page, 'Ver ' + name)).toBeDisabled()
    await expect(button(page, 'Quitar ' + name)).toBeDisabled()
    const [chooser] = await Promise.all([page.waitForEvent('filechooser'), button(page, 'Elegir ' + name).click()])
    await chooser.setFiles({ name: 'muestra.png', mimeType: 'image/png', buffer: file })
    const save = button(page, 'Guardar ' + name)
    await expect(save).toBeEnabled()
    const bounds = (await surface.boundingBox())!
    expect(bounds.width / bounds.height).toBeCloseTo(banner ? sample.sharing.bannerRatio : 1, 1)
    const original = await transform()
    await button(page, 'Acercar').click()
    await expect.poll(transform).not.toBe(original)
    await button(page, 'Restablecer').click()
    await expect.poll(transform).toBe(original)
    if (banner) await field(page, 'Acercamiento').fill('2')
    const before = await transform()
    await page.mouse.move(bounds.x + .15 * bounds.width, bounds.y + bounds.height / 2)
    await page.mouse.down()
    await page.mouse.move(bounds.x + .85 * bounds.width, bounds.y + bounds.height / 2, { steps: 4 })
    await expect.poll(transform).not.toBe(before)
    await inspect(page, 'recorte-' + name)
    await page.mouse.up()
    expect(uploads.length).toBe(banner ? 1 : 0)
    await save.click()
    await expect(editor.locator((banner ? '.of-art' : '.of-avatar') + ' img')).toBeVisible()
    const upload = uploads.at(-1)!
    expect(upload.kind).toBe(banner ? 'banner' : 'avatar')
    if (!banner) {
      expect(upload.poster).toBeUndefined()
      const center = await sharp(Buffer.from(upload.parts[0]!, 'base64')).extract({ left: 128, top: 128, width: 1, height: 1 }).raw().toBuffer()
      expect(center[0]).toBeGreaterThan(190)
      expect(center[1]).toBeLessThan(85)
    }
    await camera.click()
    await expect(button(page, 'Quitar ' + name)).toBeEnabled()
    await inspect(page, 'menu-' + name)
    await button(page, 'Ver ' + name).click()
    await expect(page.locator('.of-media-view img')).toBeVisible()
    await button(page, 'Cerrar').click()
  }
  expect(rereads).toBe(0)
  await expect(page.getByRole('combobox', { name: 'Efecto', exact: true })).toHaveCount(0)
  await expect(editor.locator('.of-art-light,.of-orbits,.of-motion')).toHaveCount(0)
  await button(page, 'Cambiar banner').click()
  await button(page, 'Quitar banner').click()
  await button(page, 'Cancelar').click()
  await expect(editor.locator('.of-art img')).toBeVisible()
  await button(page, 'Cambiar banner').click()
  await button(page, 'Quitar banner').click()
  await button(page, 'Quitar banner').click()
  await expect(page.getByRole('combobox', { name: 'Efecto', exact: true })).toHaveValue('waves')
})
test('the profile song is opt-in, searchable, removable and never starts on a visit', async ({ page }) => {
  const covers = await sharp({ create: { width: 72, height: 72, channels: 3, background: '#5f479d' } }).jpeg().toBuffer()
  await page.route('https://i.ytimg.com/**', r => r.fulfill({ body: covers, contentType: 'image/jpeg' }))
  await register(page, username())
  await button(page, 'Editar perfil').click()
  await button(page, 'Elegir canción').click()
  await expect(page.locator('.of-dialog')).not.toContainText('PERSONAL')
  const dialog = page.locator('.of-sheet-song')
  await expect(dialog).toContainText('Tus favoritas')
  await expect(dialog).toContainText('Viaje')
  await inspect(page, 'selector-colecciones')
  await dialog.locator('.of-row').filter({ hasText: 'Viaje' }).click()
  await expect(dialog.locator('.of-row')).toHaveCount(2)
  await page.route('**/api/music/search?**', r => r.fulfill({ json: { songs: Array.from({ length: 44 }, (_, n) => ({
    videoId: 'mockSong' + String(n).padStart(3, '0'), title: 'Fuera de la biblioteca ' + n, artists: ['Prueba'], duration: 18,
  })) } }))
  await field(page, 'Buscar en tu música').fill('Prueba')
  await expect(dialog).toContainText('Fuera de la biblioteca')
  const more = button(page, 'Ver más canciones')
  await more.scrollIntoViewIfNeeded()
  await expect(dialog.getByRole('button', { name: 'Cerrar', exact: true })).toBeInViewport()
  await expect(field(page, 'Buscar en tu música')).toBeInViewport()
  await more.click()
  await expect(dialog).toContainText('Fuera de la biblioteca 43')
  await dialog.locator('.of-row').last().click()
  await expect(dialog).toContainText('0:00 – 0:18')
  await expect(field(page, 'Inicio del fragmento')).toBeDisabled()
  await button(page, 'Volver a las canciones').click()
  await field(page, 'Buscar en tu música').fill('Eva')
  await page.locator('.of-dialog .of-row').filter({ hasText: 'Río' }).click()
  const slider = field(page, 'Inicio del fragmento')
  await expect(slider).toHaveAttribute('max', '164')
  await slider.fill(String(sample.profileSong.start))
  await expect(dialog).toContainText('0:42 – 1:12')
  await inspect(page, 'selector-fragmento')
  await page.evaluate(() => {
    Object.defineProperty(window, 'Audio', { value: class {
      volume = 1; currentTime = 0; src = ''
      onplaying?: () => void
      play() {
        document.body.dataset.preview = [this.currentTime, this.src.split('#')[1]].join('/')
        document.body.dataset.stopped = 'false'
        this.onplaying?.()
        this.currentTime += 9
        return Promise.resolve()
      }
      pause() { document.body.dataset.stopped = 'true' }
      removeAttribute() {}
      load() {}
    } })
  })
  await button(page, 'Escuchar fragmento').click()
  await expect(dialog.locator('.of-playing-time')).toHaveText('0:51 / 1:12')
  await expect(dialog.locator('.of-playhead')).toHaveAttribute('style', /30%/)
  await inspect(page, 'fragmento-progreso')
  const bounds = (await slider.boundingBox())!
  await page.mouse.move(bounds.x + bounds.width * 0.25, bounds.y + 15)
  await page.mouse.down()
  await page.mouse.move(bounds.x + bounds.width * 0.65, bounds.y + 15, { steps: 8 })
  await expect(page.locator('body')).toHaveAttribute('data-stopped', 'true')
  await expect(dialog.locator('.of-playhead')).toHaveAttribute('style', /width: 0%/)
  await page.mouse.up()
  const cue = Number(await slider.inputValue())
  expect(cue).toBeGreaterThan(60)
  await expect(page.locator('body')).toHaveAttribute('data-preview', cue + '/t=' + cue + ',' + (cue + 30))
  await expect(page.locator('body')).toHaveAttribute('data-stopped', 'false')
  await expect(dialog.locator('.of-timeline')).toHaveCSS('outline-style', 'none')
  await button(page, 'Detener fragmento').click()
  await slider.press('ArrowLeft')
  await expect(dialog.locator('.of-timeline')).toHaveCSS('outline-style', 'solid')
  await slider.fill(String(sample.profileSong.start))
  await expect(page.locator('body')).toHaveAttribute('data-stopped', 'true')
  await button(page, 'Usar fragmento').click()
  await button(page, 'Guardar perfil').click()
  await expect(button(page, 'Reproducir canción de perfil: Río')).toBeVisible()
  await expect(page.locator('.of-anthem img')).toHaveAttribute('src', sample.profileSong.cover)
  await expect(page.locator('.of-anthem')).toContainText('Eva')
  await expect(page.locator('.of-anthem')).toContainText('30 s')
  const pill = page.locator('.player-bar')
  const old = await pill.textContent()
  await button(page, 'Reproducir canción de perfil: Río').click()
  await expect(page.locator('body')).toHaveAttribute('data-preview', '42/t=42,72')
  await button(page, 'Detener fragmento: Río').click()
  await expect(page.locator('body')).toHaveAttribute('data-stopped', 'true')
  expect(await pill.textContent()).toEqual(old)
  await expect(page.locator('.of-social')).toHaveClass(/of-profile/)
  expect(await page.locator('audio').evaluateAll(els => els.every(e => (e as HTMLAudioElement).paused))).toBe(true)
  const root = page.locator('html')
  await expect(root).toHaveClass(/page-chrome/)
  const tint = () => page.locator('.of-profile').evaluate(node => {
    const css = getComputedStyle(node)
    return css.getPropertyValue('--chrome-background').trim() === css.getPropertyValue('--of-top').trim()
  })
  expect(await tint()).toBe(true)
  await page.evaluate(async () => { await Promise.all(document.getAnimations().filter(a => a.effect?.getTiming().iterations === 1).map(a => a.finished.catch(() => {}))) })
  await expect(page.locator('.app-shell')).toHaveClass(/artist-chrome/)
  await expect(page.locator('.of-head .of-title')).toHaveCount(0)
  await expect(page.locator('.topbar-back')).toBeVisible()
  const aligned = () => page.evaluate(() => {
    const bar = document.querySelector('.topbar')!.getBoundingClientRect()
    const hero = document.querySelector('.of-hero .of-art')!.getBoundingClientRect()
    return Math.abs(hero.y - bar.y) < 2 && Math.abs(hero.x - bar.x) < 2 && hero.bottom > bar.bottom
  })
  expect(await aligned()).toBe(true)
  await inspect(page, 'cancion-perfil')
  await page.locator('.of-profile').evaluate(el => { (el as HTMLElement).style.minHeight = '210vh' })
  await page.locator('.of-id h2').evaluate(el => window.scrollTo(0, el.getBoundingClientRect().bottom - 48))
  await expect(page.locator('.topbar-artist-mini.visible')).toContainText('Aurora')
  await expect(page.locator('.topbar-artist-play')).toBeEnabled()
  await page.evaluate(async () => { await Promise.all(document.getAnimations().filter(a => a.effect?.getTiming().iterations === 1).map(a => a.finished.catch(() => {}))) })
  await inspect(page, 'perfil-compacto')
  await page.evaluate(() => window.scrollTo(0, 0))
  await expect(page.locator('.topbar-artist-mini.visible')).toHaveCount(0)
  await page.locator('.of-profile').evaluate(el => { (el as HTMLElement).style.removeProperty('min-height') })
  await button(page, 'Editar perfil').click()
  await expect(root).not.toHaveClass(/page-chrome/)
  await field(page, 'Color del perfil').fill('#ffffff')
  await button(page, 'Guardar perfil').click()
  await expect(page.locator('.of-bright')).toBeVisible()
  expect(await tint()).toBe(true)
  await expect(page.locator('.of-id h2')).toHaveCSS('color', 'rgb(0, 0, 0)')
  await page.evaluate(async () => { await Promise.all(document.getAnimations().filter(a => a.effect?.getTiming().iterations === 1).map(a => a.finished.catch(() => {}))) })
  if (await page.locator('.sidebar').isVisible()) {
    await expect(page.locator('.sidebar .brand')).toHaveCSS('color', 'rgb(0, 0, 0)')
    await expect(page.locator('.player-bar .now-playing-open strong')).toHaveCSS('color', 'rgb(0, 0, 0)')
  }
  await inspect(page, 'perfil-claro')
  await button(page, 'Editar perfil').click()
  await button(page, 'Quitar canción de perfil').click()
  await button(page, 'Guardar perfil').click()
  await expect(button(page, 'Editar perfil')).toBeVisible()
  await expect(page.locator('.of-anthem')).toHaveCount(0)
  await page.locator('.topbar-back').click()
  await expect(root).not.toHaveClass(/page-chrome/)
  await expect(page.locator('.topbar-artist-mini')).toHaveCount(0)
})
test('Clay keeps a bright profile frame and switches its ink even in dark mode', async ({ page }, info) => {
  await page.addInitScript(() => {
    localStorage.setItem('openfy-theme', 'clay')
    localStorage.setItem('openfy-theme-mode', 'dark')
  })
  const person = await account(page, 'moderador')
  const image = await sharp({ create: { width: 960, height: 320, channels: 3, background: '#F8ECB6' } }).jpeg().toBuffer()
  await service(page, 'media/upload', { kind: 'banner', parts: [image.toString('base64')], fps: 1 }, person.session)
  await visit(page)
  await page.goto('/friends?profile=' + person.owner)
  await expect(page.locator('.of-profile.of-bright')).toBeVisible()
  const ink = sample.friendsPanel.contrast.lightInk
  await expect.poll(() => page.locator('.of-profile').evaluate(el => {
    const css = getComputedStyle(el)
    const value = (key: string) => css.getPropertyValue(key).trim().toUpperCase()
    return [value('--of-top') === value('--clay-tint-slab'), value('--clay-tint-text'), value('--text')]
  })).toEqual([true, ink, ink])
  await expect(page.locator('.of-profile .of-head .of-chip')).toHaveCSS('color', 'rgb(0, 0, 0)')
  await page.screenshot({ path: info.outputPath('bright-clay.png'), animations: 'disabled' })
  await page.locator('.topbar-back').click()
  await expect(page.locator('html')).not.toHaveClass(/page-chrome/)
  expect(await page.locator('html').evaluate(el => el.style.getPropertyValue('--clay-tint-slab'))).toBe('')
})

test('an approved banner colors the full frame and tapping a changed song rechecks the profile before playback', async ({ page }) => {
  const person = await account(page, 'moderador')
  const art = async (name: string, width: number, height: number) =>
    (await sharp('public/scenes/3d-' + name + '.webp').resize(width, height).jpeg({ quality: 76 }).toBuffer()).toString('base64')
  await service(page, 'media/upload', { kind: 'avatar', parts: [await art('solar-highway', 200, 200)], fps: 1 }, person.session)
  await service(page, 'media/upload', { kind: 'banner', parts: [await art('aurora', 960, 320)], fps: 1 }, person.session)
  const songs = catalog(sample.library).songs
  const song = songs.find(s => s.videoId === sample.profileSong.videoId)!
  const update = async (anthem: typeof song | null) => {
    const me = await service(page, 'me', {}, person.session)
    await service(page, 'profile/update', { version: me.version, name: 'Aurora Ríos', bio: 'Entre sintetizadores y rutas por la costa.', anthem }, person.session)
  }
  await update(song)
  await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id, name: 'En el camino', songs,
    rule: { audience: 'everyone', selected: [], listed: true, copy: 'readers', follow: true } }, person.session)
  await page.route('https://i.ytimg.com/**', r => r.fulfill({ path: 'public/scenes/3d-solar-highway.webp', contentType: 'image/webp' }))
  await visit(page)
  await page.goto('/friends?profile=' + person.owner)
  const play = button(page, 'Reproducir canción de perfil: Río')
  await expect(play).toBeVisible()
  await expect(page.locator('.of-hero .of-art img')).toBeVisible()
  await expect(page.locator('.of-profile-list')).toContainText('En el camino')
  await expect(page.locator('.app-shell')).toHaveClass(/artist-chrome/)
  await page.evaluate(async () => {
    await Promise.all(Array.from(document.images, img => img.decode().catch(() => {})))
    await Promise.all(document.getAnimations().filter(a => a.effect?.getTiming().iterations === 1).map(a => a.finished.catch(() => {})))
  })
  await inspect(page, 'perfil-visitante')
  await update(null)
  const validated = page.waitForResponse(r => r.url() === address + '/v1/profile' && r.request().method() === 'POST')
  await play.click()
  expect((await validated).ok()).toBe(true)
  await expect(play).toHaveCount(0)
  await expect(page.locator('.of-social [role=alert]')).toContainText('La canción de perfil ha cambiado')
  expect(await page.locator('audio').evaluateAll(elements => elements.every(audio => (audio as HTMLAudioElement).paused))).toBe(true)
})
test('publishes filtered catalog entries, keeps visibility decisions and locks the saved session', async ({ page }) => {
  const user = username()
  const errors: string[] = []
  page.on('pageerror', error => errors.push(error.message))
  await register(page, user)
  await expect(button(page, 'Editar perfil')).toBeVisible()
  await button(page, 'Editar perfil').click()
  await field(page, 'Biografía').fill('Música para el camino')
  await button(page, 'Guardar perfil').click()
  await expect(page.getByText('Música para el camino')).toBeVisible()
  await inspect(page, 'perfil')
  await button(page, 'Privacidad').click()
  await inspect(page, 'privacidad')
  await field(page, 'Escuchando ahora').selectOption('friends')
  await page.locator('.of-access summary').click()
  const viewer = (label: string) => page.locator('.of-access tbody tr').filter({ hasText: label })
  await expect(viewer('Amigo').getByLabel('Sí', { exact: true })).toHaveCount(1)
  await expect(viewer('Seguidor').getByLabel('Sí', { exact: true })).toHaveCount(0)
  await expect(viewer('Invitado').getByLabel('Sí', { exact: true })).toHaveCount(0)
  await button(page, 'Guardar privacidad').click()
  await button(page, 'Compartir playlist').click()
  await page.locator('.of-row').filter({ hasText: 'Viaje' }).click()
  await expect(publishButton(page)).toBeDisabled()
  await expect(field(page, 'Solo yo')).toBeChecked()
  await page.locator('[data-audience="everyone"]').click()
  await expect(page.locator('.of-track')).toHaveCount(0)
  // A floating player or the mobile tab bar can intercept clicks even when
  // the button passes toBeVisible(). Check both edges before any auto-scroll.
  await expect.poll(() => publishButton(page).evaluate(node => {
    const box = node.getBoundingClientRect()
    return [box.top + 3, box.bottom - 3].every(y =>
      node.contains(document.elementFromPoint(box.left + box.width / 2, y)))
  })).toBe(true)
  await inspect(page, 'compartir-playlist')
  await page.locator('.of-extra > summary').click()
  await page.locator('.of-access summary').click()
  await expect(viewer('Invitado').getByLabel('Sí', { exact: true })).toHaveCount(2)
  await expect(viewer('Con cuenta').getByLabel('Sí', { exact: true })).toHaveCount(3)
  await field(page, 'Mostrar en mi perfil').uncheck()
  await expect(viewer('Invitado').getByLabel('Sí', { exact: true })).toHaveCount(1)
  await field(page, 'Mostrar en mi perfil').check()
  await expect(page.locator('.of-access')).toBeInViewport()
  await publishButton(page).evaluate(el => el.scrollIntoView({ block: 'center', behavior: 'instant' }))
  await inspect(page, 'permisos')
  await publishButton(page).click()
  await expect(page.locator('.of-social').getByText('2 canciones · Actualización automática')).toBeVisible()
  await expect(page.locator('.of-social')).not.toContainText('PERSONAL')
  await button(page, 'Cerrar selector de playlists').click()
  await button(page, 'Amigos').click()
  await button(page, 'Sesión privada').click()
  await expect(page.getByRole('button', { name: /^Privada · \d+ min$/ })).toBeVisible()
  await expect(page.getByText(/Tu actividad está oculta/)).toBeVisible()
  // Discord belongs to the Windows client, so phones do not mention it.
  await expect(page.getByText('y en Discord', { exact: true })).toBeVisible({ visible: page.viewportSize()!.width > 760 })
  const second = await page.context().newPage()
  await second.goto('/friends')
  await expect(second.getByRole('button', { name: /^Privada · \d+ min$/ })).toBeVisible()
  // Keep a tab open so a reload belongs to the same browser run.
  await page.bringToFront()
  await page.reload()
  await expect(button(page, 'Mi perfil')).toBeVisible()
  await expect(page.locator('.of-drawer').getByRole('button', { name: /^Privada · \d+ min$/ })).toHaveAttribute('aria-pressed', 'true')
  await second.close()
  // Release the last shared lock before starting a new browser run.
  await page.goto('/api/status')
  await page.goto('/friends')
  await expect(button(page, 'Sesión privada')).toHaveAttribute('aria-pressed', 'false')
  await button(page, 'Mi perfil').click()
  await expect(page.getByText('Música para el camino')).toBeVisible()
  await button(page, 'Cuenta').click()
  await expect(page.getByRole('heading', { name: 'Sesiones abiertas' })).toBeVisible()
  await expect(page.getByText(/Inicio de sesión ·/).first()).toBeVisible()
  await expect(page.getByRole('checkbox', { name: 'Compartir actividad' }).first()).toBeVisible()
  const signedIn = await page.context().newPage()
  await signedIn.goto('/friends')
  await expect(button(signedIn, 'Mi perfil')).toBeVisible()
  await page.bringToFront()
  await button(page, 'Cerrar sesión').click()
  const leaving = page.getByRole('dialog', { name: '¿Cerrar sesión?' })
  await leaving.getByRole('button', { name: 'Cancelar' }).click()
  await expect(leaving).toHaveCount(0)
  await expect(button(signedIn, 'Mi perfil')).toBeVisible()
  await button(page, 'Cerrar sesión').click()
  await leaving.getByRole('button', { name: 'Cerrar sesión' }).click()
  await expect(button(page, 'Iniciar sesión')).toBeVisible()
  await expect(button(signedIn, 'Iniciar sesión')).toBeVisible()
  await signedIn.close()
  await button(page, 'Explorar perfiles').click()
  await field(page, 'Buscar por nombre, @usuario o referencia').fill('@' + user)
  await button(page, 'Buscar').click()
  await page.locator('.of-person').filter({ hasText: 'Aurora' }).click()
  await expect(page.locator('.of-social').getByText('Viaje')).toBeVisible()
  await expect(page.getByText('Editar perfil')).not.toBeVisible()
  expect(errors).toEqual([])
})
test('advanced protection requires a saved recovery code before uploading and unlocks on the same device', async ({ page }) => {
  await register(page, username(), true)
  await expect(page.locator('.of-code')).toBeVisible()
  await expect(button(page, 'Confirmar protección')).toBeDisabled()
  await field(page, 'Guardé el código en un lugar seguro').check()
  await button(page, 'Confirmar protección').click()
  await expect(page.getByText('Biblioteca sincronizada.')).toBeVisible()
  await expect(page.locator('.of-social')).toContainText(/[1-9]\d* favoritos?/)
  await page.reload()
  await button(page, 'Mi perfil').click()
  await button(page, 'Biblioteca privada').click()
  await expect(button(page, 'Mostrar código')).toBeVisible()
  await expect(page.locator('.of-social')).toContainText('Versión 1')
})
test('a fresh device cannot see a protected library until the recovery code is confirmed', async ({ page, browser }) => {
  const user = username()
  await register(page, user, true)
  const code = await page.locator('.of-code').innerText()
  await field(page, 'Guardé el código en un lugar seguro').check()
  await button(page, 'Confirmar protección').click()
  await expect(page.getByText('Biblioteca sincronizada.')).toBeVisible()
  const fresh = await browser.newPage()
  try {
    await visit(fresh, catalog({}))
    await field(fresh, 'Correo electrónico').fill(user + '@example.test')
    await field(fresh, 'Contraseña').fill('Solo-para-pruebas')
    await button(fresh, 'Entrar en Openfy').click()
    await expect(fresh.locator('.of-social')).toContainText('Bloqueada')
    await field(fresh, 'Código de recuperación').fill('0'.repeat(64))
    await button(fresh, 'Desbloquear').click()
    await expect(fresh.locator('.of-social')).toContainText('No se pudo abrir la copia')
    await expect(fresh.locator('.of-social')).not.toContainText('Viaje')
    await field(fresh, 'Código de recuperación').fill(code)
    await button(fresh, 'Desbloquear').click()
    await expect(button(fresh, 'Mostrar código')).toBeVisible()
    await button(fresh, 'Mi perfil').click()
    await button(fresh, 'Compartir playlist').click()
    await expect(fresh.locator('.of-social')).toContainText('En tu cuenta')
    await expect(fresh.locator('.of-row').filter({ hasText: 'Viaje' })).toHaveCount(1)
    await fresh.reload()
    await button(fresh, 'Mi perfil').click()
    await button(fresh, 'Compartir playlist').click()
    await expect(fresh.locator('.of-row').filter({ hasText: 'Viaje' })).toHaveCount(1)
  } finally { await fresh.close() }
})
test('guest references preserve privacy in a neutral preview and access is checked on each open', async ({ page }) => {
  const handle = username(), person = await account(page, handle)
  const rule = { audience: 'everyone', selected: [], listed: false, copy: 'none', follow: false }
  const list = await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id, name: 'Plan en común',
    songs: sample.library.songs.slice(0, 2), rule }, person.session)
  const landing = await page.context().newPage()
  let leaks = 0
  try {
    landing.on('request', r => { if (r.url().includes('/v1/') || r.url().includes(list.id)) leaks++ })
    await landing.goto(address + '/open#openfy-playlist:v1:' + list.id)
    await expect(landing.getByRole('link', { name: 'Abrir en Openfy' })).toHaveAttribute('href', 'openfy-social://playlist/' + list.id)
    await expect(landing.locator('body')).not.toContainText('Plan en común')
    expect(leaks).toBe(0)
  } finally { await landing.close() }
  await visit(page)
  await page.goto('/friends#openfy-profile:v1:' + person.owner)
  await expect(page.locator('.of-social')).toContainText('@' + handle)
  await expect(page.locator('.of-social')).not.toContainText('Plan en común')
  await page.goto('/friends#openfy-playlist:v1:' + list.id)
  await expect(page.locator('.of-social h2')).toHaveText('Plan en común')
  await expect(button(page, 'Guardar copia')).toHaveCount(0)
  await service(page, 'playlist/withdraw', { id: list.id, version: list.version }, person.session)
  await page.reload()
  await expect(page.locator('.of-social [role=alert]')).toContainText('no está disponible')
  await expect(page.locator('.of-social')).not.toContainText('Plan en común')
})
test('the reader validates each play, reuses metadata by version, stops when hidden and discards a revoked list', async ({ page }) => {
  await page.route('https://i.ytimg.com/**', r => r.fulfill({ path: r.request().url().includes('cat111') ? 'public/scenes/3d-aurora.webp' : 'public/scenes/3d-solar-highway.webp', contentType: 'image/webp' }))
  await page.clock.install()
  let pongs = 0
  page.on('websocket', ws => ws.on('framereceived', e => { if (e.payload === 'pong') pongs++ }))
  // Deliver transport replies between virtual time jumps. A single jump
  // past the silent-disconnect deadline deliberately expires the session.
  const advance = async (ms: number) => {
    while (ms > 0) {
      const step = Math.min(10_000, ms)
      await page.clock.fastForward(step)
      ms -= step
    }
  }
  const person = await account(page, username())
  const rule = { audience: 'everyone', selected: [], listed: true, copy: 'readers', follow: true }
  const list = await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id, name: 'Control de lectura',
    songs: sample.library.songs.slice(0, 2), rule }, person.session)
  await register(page, username())
  const query = () => field(page, 'Buscar por nombre, @usuario o referencia')
  const open = async () => {
    await page.locator('.of-head').getByRole('button', { name: 'Buscar personas' }).click()
    await query().fill('openfy-playlist:v1:' + list.id)
    await button(page, 'Buscar').click()
  }
  const endpoint = address + '/v1/playlist'
  const payloads: unknown[] = []
  page.on('request', req => {
    if (req.url() === endpoint && req.method() === 'POST') payloads.push(sent(req))
  })
  const response = () => page.waitForResponse(res => res.url() === endpoint && res.request().method() === 'POST')
  const [first] = await Promise.all([response(), open()])
  expect((await first.json()).songs).toHaveLength(2)
  await expect(page.locator('.of-track')).toHaveCount(2)
  await expect(page.locator('.of-track').first()).toContainText('3:14')
  await expect(page.locator('.of-track').last()).toContainText('Sol')
  await expect(button(page, 'Aleatorio')).toBeVisible()
  await expect(page.locator('.of-album-head')).toContainText('7 min')
  await inspect(page, 'coleccion-compartida')
  await field(page, 'Buscar en esta colección').fill('Sol')
  await expect(page.locator('.of-track')).toHaveCount(1)
  await expect(page.locator('.of-track')).toContainText('Sur')
  await button(page, 'Amigos').click()
  await advance(65_000)
  await expect.poll(() => pongs).toBeGreaterThan(0)
  expect(payloads).toHaveLength(1)
  const [reopened] = await Promise.all([response(), open()])
  expect(payloads[1]).toMatchObject({ ifVersion: list.version })
  expect(await reopened.json()).toMatchObject({ unchanged: true })
  await expect(page.locator('.of-track')).toHaveCount(2)
  const hidden = async (value: boolean) => page.evaluate(hidden => {
    Object.defineProperty(document, 'hidden', { value: hidden, configurable: true })
    document.dispatchEvent(new Event('visibilitychange'))
  }, value)
  await hidden(true)
  await expect(page.locator('.of-track')).toHaveCount(0)
  await page.clock.fastForward(100_000)
  expect(payloads).toHaveLength(2)
  const [restored] = await Promise.all([response(), hidden(false)])
  expect((await restored.json()).songs).toBeUndefined()
  await expect(page.locator('.of-track')).toHaveCount(2)
  await page.clock.fastForward(22_000)
  expect(payloads).toHaveLength(3)
  const changed = response()
  const newer = await service(page, 'playlist/publish', { ...list, name: 'Orden nuevo',
    songs: [sample.library.songs[1]!.videoId, sample.library.songs[0]!.videoId] }, person.session)
  const update = await changed
  expect(await update.json()).toMatchObject({ order: sample.playlistCache.order, songs: [] })
  await expect(page.locator('.of-track').first()).toContainText('Sur')
  const denial = response()
  await service(page, 'playlist/withdraw', { id: list.id, version: newer.version }, person.session)
  const denied = await denial
  expect(denied.status()).toBe(404)
  expect(sent(denied.request())).toMatchObject({ ifVersion: newer.version })
  await expect(page.locator('.of-track')).toHaveCount(0)
  await expect(page.locator('.of-social')).not.toContainText('Orden nuevo')
  await expect(button(page, 'Volver a comprobar')).toBeVisible()
  await advance(90_000)
  expect(payloads).toHaveLength(5)
})
test('an open playlist refreshes without reusing a pending copy approval after a change or withdrawal', async ({ page }) => {
  await page.clock.install()
  const person = await account(page, username())
  const rule = { audience: 'everyone', selected: [], listed: true, copy: 'readers', follow: true }
  const list = await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id,
    name: 'De camino', songs: sample.library.songs.slice(0, 2), rule }, person.session)
  await visit(page)
  await page.goto('/friends#openfy-playlist:v1:' + list.id)
  await expect(page.locator('.of-social h2')).toHaveText('De camino')
  await button(page, 'Guardar copia').click()
  await expect(button(page, 'Confirmar')).toBeVisible()
  const updated = await service(page, 'playlist/publish', { ...list, name: 'Vuelta a casa',
    songs: sample.library.songs.slice(1, 2), rule }, person.session)
  await expect(page.locator('.of-social h2')).toHaveText('Vuelta a casa')
  await expect(button(page, 'Confirmar')).toHaveCount(0)
  await expect(page.locator('.of-track')).toHaveCount(1)
  await button(page, 'Guardar copia').click()
  await expect(button(page, 'Confirmar')).toBeVisible()
  await service(page, 'playlist/withdraw', { id: list.id, version: updated.version }, person.session)
  await expect(button(page, 'Volver a comprobar')).toBeVisible()
  await expect(button(page, 'Confirmar')).toHaveCount(0)
  await expect(page.locator('.of-track')).toHaveCount(0)
  await expect(page.locator('.of-social')).not.toContainText('Vuelta a casa')
})
test('QR reader decodes on device after camera denial and refuses player pairing codes', async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'mediaDevices', { configurable: true, value: {
      getUserMedia: () => Promise.reject(new DOMException('Permission denied', 'NotAllowedError')),
    } })
  })
  const author = await account(page, username())
  const { id } = await service(page, 'invite/create', {}, author.session)
  await register(page, username())
  await page.locator('.of-head [aria-label="Conectar cerca"]').click()
  await button(page, 'Escanear QR').click()
  await expect(page.getByText(/No se pudo abrir la cámara/)).toBeVisible()
  const posted: string[] = []
  page.on('request', req => {
    if (req.url().startsWith(address)) posted.push(req.postData() || '')
  })
  const read = async (value: string) => field(page, 'Imagen de la invitación').setInputFiles({
    name: 'invitacion.png', mimeType: 'image/png', buffer: await QRCode.toBuffer(value, { width: 410 }),
  })
  await read('openfy://pair/private-test-only')
  await expect(page.getByText(/Ese QR no es una invitación de Amigos/)).toBeVisible()
  await read('openfy-social:v1:' + id)
  await expect(button(page, 'Seguir')).toBeVisible()
  expect(posted.some(payload => payload.includes(id))).toBe(true)
  expect(posted.some(payload => /private-test-only|data:image|iVBORw0KGgo/.test(payload))).toBe(false)
  await expect(page.locator('.of-camera')).toHaveCount(0)
})
test('an invitation created offline can be held until registration, and a consumed code does not reopen', async ({ page }) => {
  const author = await account(page, username())
  const secret = id() + id()
  const qr = await import('node:crypto').then(({ createHash }) => createHash('sha256').update('of-qr-1:' + secret).digest('hex').slice(0, 32))
  await register(page, username())
  await page.locator('.of-head [aria-label="Conectar cerca"]').click()
  await field(page, 'Invitación').fill('openfy-social:v1:' + qr)
  await button(page, 'Abrir invitación').click()
  await button(page, 'Guardar invitación').click()
  await expect(page.getByText('Encuentros pendientes')).toBeVisible()
  await service(page, 'invite/register', { secret, created: Date.now() }, author.session)
  await page.getByRole('button', { name: /Comprobar ·/ }).click()
  await expect(button(page, 'Seguir')).toBeVisible()
  await page.locator('.of-head [aria-label="Conectar cerca"]').click()
  await expect(page.getByText('Encuentros pendientes')).toHaveCount(0)
  await field(page, 'Invitación').fill('openfy-social:v1:' + qr)
  await button(page, 'Abrir invitación').click()
  await expect(page.getByText(/La invitación no está disponible/)).toBeVisible()
})
test('account removal can export the portable library, cancel safely and invalidate other devices', async ({ page }) => {
  const name = username()
  await register(page, name)
  const other = await service(page, 'login', { email: name + '@example.test', password: 'Solo-para-pruebas', boot: id() })
  await button(page, 'Cuenta').click()
  await button(page, 'Eliminar cuenta').click()
  await expect(page.locator('.of-social h2')).toHaveText('Eliminar cuenta')
  await button(page, 'Volver').click()
  await button(page, 'Eliminar cuenta').click()
  await field(page, 'En este dispositivo').selectOption('export')
  await expect(button(page, 'Eliminar definitivamente')).toBeDisabled()
  await field(page, 'Escribe ' + name + ' para confirmar').fill(name)
  await field(page, 'Correo').fill(name + '@example.test')
  await field(page, 'Contraseña').fill('Solo-para-pruebas')
  const download = page.waitForEvent('download')
  await button(page, 'Exportar biblioteca').click()
  const { readFile } = await import('node:fs/promises')
  const value = JSON.parse(await readFile(await (await download).path(), 'utf8'))
  expect(value.library).toEqual(catalog(sample.library))
  await expect(button(page, 'Eliminar definitivamente')).toBeDisabled()
  await field(page, 'Comprobé que se guardó el archivo').check()
  await button(page, 'Eliminar definitivamente').click()
  await expect(button(page, 'Iniciar sesión')).toBeVisible()
  const revoked = await page.request.post(address + '/v1/me', { data: {}, headers: { Authorization: 'Bearer ' + other.session } })
  expect(revoked.status()).toBe(401)
  expect(await service(page, 'people', { query: name })).toEqual([])
})
test('animated banner survives moderation, changes frames, is reused after authorization and disappears after a block', async ({ page }) => {
  test.setTimeout(75000)
  const owner = username()
  const mod = await account(page, 'moderador')
  await register(page, owner)
  await button(page, 'Editar perfil').click()
  const encoder = GIFEncoder()
  const palette = [[28, 48, 194], [239, 91, 93], [24, 221, 141]]
  for (const index of [0,1,2]) encoder.writeFrame(new Uint8Array(48 * 16).fill(index), 48, 16, { palette, delay: 200, repeat: 0 })
  encoder.finish()
  await page.locator('input[type=file][accept*=video]').setInputFiles({ name: 'colores.gif', mimeType: 'image/gif', buffer: Buffer.from(encoder.bytes()) })
  const preview = page.locator('.of-crop-view img')
  await expect(preview).toBeVisible()
  await expect(button(page, 'Pausar vista previa')).toBeVisible()
  await button(page, 'Pausar vista previa').click()
  await expect(page.locator('.of-crop-view canvas')).toBeVisible()
  await button(page, 'Reproducir vista previa').click()
  await expect(preview).toBeVisible()
  await inspect(page, 'editor')
  await button(page, 'Enviar a revisión').click()
  await expect(page.locator('.of-social')).toContainText('Hay contenido pendiente de revisión')
  const review = (await service(page, 'moderation', {}, mod.session)).find((r: { text: string }) => r.text === '@' + owner)
  expect(review.automatic).toBe(true)
  const clip = await service(page, 'moderation/evidence', { id: review.id }, mod.session)
  expect(new Set(clip.parts).size).toBe(3)
  await service(page, 'moderation/resolve', { id: review.id, decision: 'approved', reason: 'Colores de prueba' }, mod.session)
  const login = await service(page, 'login', { email: owner + '@example.test', password: 'Solo-para-pruebas', boot: id() })
  await button(page, 'Volver').click()
  // Mi perfil offers sign-out directly, without opening Cuenta.
  await expect(button(page, 'Cuenta')).toBeVisible()
  await button(page, 'Cerrar sesión').click()
  await page.getByRole('dialog', { name: '¿Cerrar sesión?' }).getByRole('button', { name: 'Cerrar sesión' }).click()
  await button(page, 'Iniciar sesión').click()
  const visitor = username()
  const viewer = await account(page, visitor)
  await field(page, 'Correo electrónico').fill(visitor + '@example.test')
  await field(page, 'Contraseña').fill('Solo-para-pruebas')
  await button(page, 'Entrar en Openfy').click()
  await expect(button(page, 'Mi perfil')).toBeVisible()
  const access: boolean[] = []
  page.on('request', req => {
    if (req.url() === address + '/v1/media' && req.method() === 'POST') access.push(sent(req).cached)
  })
  await lookup(page, owner)
  await expect(page.locator('.of-art img')).toBeVisible()
  await inspect(page, 'banner')
  await button(page, 'Mi perfil').click()
  await expect(button(page, 'Editar perfil')).toBeVisible()
  await lookup(page, owner)
  await expect(page.locator('.of-art img')).toBeVisible()
  // The second profile response authorizes the same image, so nothing asks for it again.
  expect(access).toEqual([false])
  await service(page, 'relationship', { id: viewer.owner, change: 'block' }, login.session)
  await page.reload()
  await page.locator('.of-head').getByRole('button', { name: 'Buscar personas' }).click()
  await field(page, 'Buscar por nombre, @usuario o referencia').fill('@' + owner)
  await button(page, 'Buscar').click()
  await expect(page.locator('.of-social')).toContainText('Sin coincidencias')
  await expect(page.locator('.of-art img')).toHaveCount(0)
})
test('a private profile requires approval, mutual follows and copy permission are checked independently', async ({ page }) => {
  const accountName = username()
  const person = await account(page, accountName, 'private')
  const rule = { audience: 'friends', selected: [], listed: true, follow: true, copy: 'none' }
  const published = await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id, name: 'Ruta de tarde',
    songs: sample.library.songs.slice(0, 2), rule }, person.session)
  const me = username()
  await register(page, me)
  await lookup(page, accountName)
  await expect(page.locator('.of-profile')).toContainText('Esta cuenta es privada')
  await expect(page.locator('.of-social')).not.toContainText('Ruta de tarde')
  await button(page, 'Solicitar seguimiento').click()
  await expect(button(page, 'Cancelar solicitud')).toBeVisible()
  const [request] = await service(page, 'people', { group: 'incoming' }, person.session)
  await service(page, 'relationship', { change: 'accept', id: request.id }, person.session)
  await lookup(page, accountName)
  await expect(button(page, 'Dejar de seguir')).toBeVisible()
  await expect(page.locator('.of-social')).not.toContainText('Ruta de tarde')
  await service(page, 'relationship', { change: 'follow', id: request.id }, person.session)
  await lookup(page, accountName)
  await expect(page.locator('.of-metrics')).toContainText('Amigos')
  await page.locator('.of-row').filter({ hasText: 'Ruta de tarde' }).click()
  await button(page, 'Seguir playlist').click()
  await expect(button(page, 'Dejar de seguir')).toBeVisible()
  await expect(button(page, 'Guardar copia')).toHaveCount(0)
  await service(page, 'playlist/publish', { ...published, name: 'Ruta del día', songs: sample.library.songs.slice(0, 1),
    rule: { ...rule, copy: 'members' } }, person.session)
  await button(page, 'Mi perfil').click()
  await button(page, 'Compartir playlist').click()
  await page.locator('.of-sheet-collection .of-row').filter({ hasText: 'Ruta del día' }).click()
  await expect(button(page, 'Guardar copia')).toBeVisible()
  await lookup(page, accountName)
  await button(page, 'Opciones de perfil').click()
  await button(page, 'Bloquear').click()
  await button(page, 'Confirmar bloqueo').click()
  await expect(page.locator('.of-social')).toContainText('Cuenta bloqueada')
  await button(page, 'Mi perfil').click()
  await button(page, 'Compartir playlist').click()
  await expect(page.locator('.of-social')).not.toContainText('Ruta del día')
})
test('closing a profile keeps followers and reopening requires a decision on every request', async ({ page }) => {
  const owner = username(), follower = username(), candidate = username(), rejected = username()
  await register(page, owner)
  await expect(button(page, 'Privacidad')).toBeVisible()
  const [profile] = await service(page, 'people', { query: '@' + owner })
  const follow = async (handle: string) => {
    const who = await account(page, handle)
    await service(page, 'relationship', { change: 'follow', id: profile.id }, who.session)
    return who
  }
  const openSettings = async () => {
    await page.reload()
    await button(page, 'Mi perfil').click()
    await button(page, 'Privacidad').click()
  }
  const existing = await follow(follower)
  await openSettings()
  await button(page, 'Privada').click()
  await button(page, 'Revisar seguidores').click()
  await expect(page.locator('.of-line').filter({ hasText: '@' + follower })).toBeVisible()
  await button(page, 'Guardar privacidad').click()
  await expect(button(page, 'Editar perfil')).toBeVisible()
  const read = (session?: string) => service(page, 'profile', { id: profile.id }, session)
  expect((await read(existing.session)).rel.follower).toBe(true)
  const first = await follow(candidate), second = await follow(rejected)
  await openSettings()
  await button(page, 'Pública').click()
  await button(page, 'Revisar antes de abrir').click()
  await expect(page.getByText('Antes de abrir tu cuenta', { exact: true })).toBeVisible()
  const confirm = button(page, 'Confirmar cuenta pública')
  const decision = (name: string) => page.locator('label.of-line').filter({ hasText: '@' + name }).locator('select')
  await expect(confirm).toBeDisabled()
  await decision(candidate).selectOption('accept')
  await expect(confirm).toBeDisabled()
  await decision(rejected).selectOption('reject')
  await expect(confirm).toBeEnabled()
  expect((await read()).visibility).toBe('private')
  expect((await read(first.session)).rel.follower).toBe(false)
  await confirm.evaluate(el => el.scrollIntoView({ block: 'center', behavior: 'instant' }))
  await inspect(page, 'revision')
  await confirm.click()
  await expect(button(page, 'Editar perfil')).toBeVisible()
  expect((await read()).visibility).toBe('public')
  expect((await read(first.session)).rel.follower).toBe(true)
  expect((await read(existing.session)).rel.follower).toBe(true)
  expect((await read(second.session)).rel).toMatchObject({ requested: false, follower: false })
})
test('the private catalog remains available after an offline relaunch and a pending private session closes access on reconnect', async ({ page }) => {
  const user = username()
  await register(page, user)
  await expect(button(page, 'Editar perfil')).toBeVisible()
  const observer = await service(page, 'login', { email: user + '@example.test', password: 'Solo-para-pruebas', boot: id() })
  await page.route(address + '/**', route => route.abort('internetdisconnected'))
  await page.reload()
  await button(page, 'Activar sesión privada').click()
  await expect(button(page, 'Sesión privada pendiente de conexión')).toBeVisible()
  await button(page, 'Abrir biblioteca sin conexión').click()
  await expect(page.locator('.of-social')).toContainText('Viaje')
  await expect(page.locator('.of-social')).not.toContainText('PERSONAL')
  await page.locator('.of-row').filter({ hasText: 'Viaje' }).click()
  await expect(button(page, 'Compartir playlist')).toHaveCount(0)
  await button(page, 'Amigos').click()
  await page.unroute(address + '/**')
  await button(page, 'Reintentar').click()
  await expect(page.getByRole('button', { name: /^Privada · \d+ min$/ })).toBeVisible()
  await expect.poll(async () => (await service(page, 'status', {}, observer.session)).mayShowDiscord).toBe(false)
})

test('an invitation cancelled offline stays pending until the service confirms it and cannot be redeemed', async ({ page }) => {
  const visitor = await account(page, username())
  await register(page, username())
  await page.locator('.of-head [aria-label="Conectar cerca"]').click()
  await button(page, 'Mostrar mi QR').click()
  const code = await page.locator('.of-qr code').innerText()
  expect(code).toMatch(/^openfy-social:v1:[a-f0-9]{32}$/)
  await page.context().setOffline(true)
  try {
    await button(page, 'Cancelar invitación').click()
    await expect(page.getByText(/Cancelación pendiente/)).toBeVisible()
    await expect(page.locator('.of-qr code')).toHaveCount(0)
  } finally { await page.context().setOffline(false) }
  await expect(page.getByText('Reintentar cancelación', { exact: false })).toHaveCount(0)
  await expect(page.getByText(/Cancelación pendiente/)).toHaveCount(0)
  const res = await page.request.post(address + '/v1/invite/redeem', {
    data: { id: code.split(':').pop() }, headers: { Authorization: 'Bearer ' + visitor.session },
  })
  expect(res.status()).toBe(404)
})

test('home shows up to four authorized friends only after opt-in, expires hidden activity and opens Friends', async ({ page }) => {
  test.setTimeout(75000)
  await page.clock.install()
  await page.route('**/api/music/recommendations**', route => route.fulfill({ json: {
    songs: [], releases: [], algorithmVersion: 2, generatedAt: Date.now(), stale: false, error: null,
  } }))
  const name = username()
  await register(page, name)
  await button(page, 'Privacidad').click()
  const home = field(page, 'Mostrar a mis amigos en Inicio')
  await expect(home).not.toBeChecked()
  await home.check()
  await button(page, 'Guardar privacidad').click()
  await expect(button(page, 'Editar perfil')).toBeVisible()
  const reader = await service(page, 'login', { email: name + '@example.test', password: 'Solo-para-pruebas', boot: id() })
  const rows = new Map<string, string>()
  const rule = { audience: 'friends', selected: [] }
  const presets = [
    ['Nadia', 'Luces de junio'], ['Diego', 'Niebla junto al mar'], ['Leo', 'Café de madrugada'],
    ['Dana', 'Bajo el almendro'], ['Alma', 'Brisa del valle'],
  ] as const
  for (const [displayName, title] of presets) {
    const handle = username()
    const friend = await account(page, handle)
    const profile = await service(page, 'me', {}, friend.session)
    await service(page, 'profile/update', { version: profile.version, name: displayName,
      privacy: { online: rule, now: rule, last: rule } }, friend.session)
    await service(page, 'relationship', { id: friend.owner, change: 'follow' }, reader.session)
    await service(page, 'relationship', { id: reader.owner, change: 'follow' }, friend.session)
    await service(page, 'activity', { epoch: 1, event: id(), playing: true, manual: true,
      sequence: 1, boot: friend.boot, song: { ...sample.library.songs[1], title } }, friend.session)
    rows.set(displayName, friend.session)
  }
  await page.goto('/')
  const summary = page.locator('.social-home')
  await expect(page.getByTestId('startup-screen')).toBeHidden()
  // The initial list is available before the library sync finishes and installs the refresh timer.
  await expect(summary).toHaveAttribute('aria-busy', 'false')
  await expect(summary.locator('strong')).toHaveCount(4)
  await expect(summary).not.toContainText('PERSONAL')
  await expect(summary).toContainText('Luces de junio')
  await inspect(page, 'amistades')
  const first = await summary.locator('strong').first().innerText()
  await service(page, 'private', { enabled: true, epoch: 1 }, rows.get(first))
  // An authorized notification hides the old song without advancing the clock.
  await expect(summary).not.toContainText(first)
  await expect(summary).not.toContainText('Luces de junio')
  await expect(summary).toContainText('Brisa del valle')
  await expect(summary.locator('strong')).toHaveCount(4)
  await summary.locator('strong').first().click()
  await expect(page).toHaveURL('/')
  await expect(page.locator('.of-person')).toHaveCount(5)
  await expect(page.locator('.of-social [aria-label="Escuchar canción"]')).toHaveCount(4)
  await expect(page.locator('.of-drawer')).toHaveCSS('opacity', '1')
  await expect(page.locator('.of-drawer .of-person').first()).toBeInViewport()
  await inspect(page, 'actividad')
})

test('a shared socket survives navigation, skips cosmetic pushes and drops withdrawn content after a connection loss', async ({ page }) => {
  const actor = await account(page, username())
  const rule = { audience: 'everyone', selected: [], listed: true, copy: 'readers', follow: true }
  const list = await service(page, 'playlist/publish', { source: sample.library.playlists[0]!.id, name: 'Cerca de ti',
    songs: sample.library.songs.slice(0, 2), rule }, actor.session)
  await page.addInitScript(() => {
    const sockets: WebSocket[] = []
    Object.assign(window, { sockets })
    window.WebSocket = class extends WebSocket {
      constructor(url: string | URL, protocols?: string | string[]) {
        super(url, protocols)
        if (String(url).endsWith('/v1/events')) sockets.push(this)
      }
    }
  })
  await register(page, username())
  const openCount = () => page.evaluate(() => (window as any).sockets.filter((s: WebSocket) => s.readyState === 1).length)
  await expect.poll(openCount).toBe(1)
  const me = await service(page, 'me', {}, actor.session)
  await lookup(page, me.handle)
  await expect(page.locator('.of-hero h2')).toHaveText(me.name)
  await service(page, 'profile/update', { version: me.version, name: 'Novedad' }, actor.session)
  await expect(page.locator('.of-hero h2')).toHaveText(me.name)
  await button(page, 'Actualizar perfil').click()
  await expect(page.locator('.of-hero h2')).toHaveText('Novedad')
  await page.locator('.of-social').getByText('Cerca de ti', { exact: true }).first().click()
  await expect(page.locator('.of-track')).toHaveCount(2)
  expect(await page.evaluate(() => (window as any).sockets.length)).toBe(1)
  await page.evaluate(() => (window as any).sockets[0].close())
  await expect(page.locator('.of-track')).toHaveCount(0)
  await service(page, 'playlist/withdraw', { id: list.id, version: list.version }, actor.session)
  await expect.poll(openCount).toBe(1)
  await expect(button(page, 'Volver a comprobar')).toBeVisible()
  await expect(page.locator('.of-track')).toHaveCount(0)
})

test('returning to the app confirms friends and their photos in one message and a song leaves through the open channel', async ({ page }) => {
  await page.addInitScript(() => {
    const messages: string[] = []
    Object.assign(window, { messages })
    window.WebSocket = class extends WebSocket {
      override send(data: string) {
        if (this.url.endsWith('/v1/events')) messages.push(data)
        super.send(data)
      }
    }
  })
  const person = await account(page, 'moderador')
  const photo = await sharp({ create: { width: 64, height: 64, channels: 3, background: 'teal' } }).jpeg().toBuffer()
  await service(page, 'media/upload', { kind: 'avatar', parts: [photo.toString('base64')], fps: 1 }, person.session)
  const name = username()
  await register(page, name)
  const reader = await service(page, 'login', { email: name + '@example.test', password: 'Solo-para-pruebas', boot: id() })
  await service(page, 'relationship', { id: person.owner, change: 'follow' }, reader.session)
  await service(page, 'relationship', { id: reader.owner, change: 'follow' }, person.session)
  await button(page, 'Amigos').first().click()
  const image = page.locator('.of-person .of-avatar img')
  await expect(image).toBeVisible()
  const calls: string[] = []
  page.on('request', r => { if (r.url().startsWith(address + '/v1/')) calls.push(r.method() + ' ' + r.url().slice(address.length + 4)) })
  const hidden = async (value: boolean) => page.evaluate(hidden => {
    Object.defineProperty(document, 'hidden', { value: hidden, configurable: true })
    document.dispatchEvent(new Event('visibilitychange'))
  }, value)
  const messages = () => page.evaluate(() => (window as any).messages.filter((m: string) => m !== 'ping').map((m: string) => JSON.parse(m)))
  for (let visit = 0; visit < 3; visit++) {
    await hidden(true)
    await expect(image).toHaveCount(0)
    await hidden(false)
    await expect(image).toBeVisible({ timeout: 3000 })
  }
  expect(calls).toEqual([])
  const all = { audience: 'friends', selected: [] }
  const me = await service(page, 'me', {}, reader.session)
  await service(page, 'profile/update', { version: me.version, privacy: { now: all, last: all, online: all } }, reader.session)
  await expect.poll(() => calls.includes('POST status')).toBe(true)
  await page.waitForLoadState('networkidle')
  calls.length = 0
  await page.evaluate(song => {
    const app = (document.querySelector('#__nuxt') as any).__vue_app__
    const player = app.config.globalProperties.$pinia._s.get('player')
    player.$patch({ queue: [{ source: 'youtube', song, queueId: 'prueba' }], index: 0, playing: true })
  }, sample.library.songs[0])
  const seen = async () => (await service(page, 'profile', { id: reader.owner }, person.session)).now?.title
  await expect.poll(seen).toBe(sample.library.songs[0]!.title)
  const sent = await messages()
  expect(sent.filter((m: { type: string }) => m.type === 'activity')).toHaveLength(1)
  expect(calls.filter(call => call.includes('activity') || call.startsWith('OPTIONS'))).toEqual([])
  // Losing access while the app is hidden removes the row and the cached photo at once.
  await hidden(true)
  await service(page, 'relationship', { id: reader.owner, change: 'block' }, person.session)
  await hidden(false)
  await expect(page.locator('.of-person')).toHaveCount(0)
  await expect(image).toHaveCount(0)
})
