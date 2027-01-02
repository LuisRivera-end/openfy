// Isolated Nitro and browser contexts for Social preview and identity-provider tests.
import { once } from 'node:events'
import { spawn } from 'node:child_process'
import { access, mkdtemp, readFile, rm } from 'node:fs/promises'
import { createServer } from 'node:net'
import { tmpdir } from 'node:os'
import { basename, dirname, join, resolve } from 'node:path'
import { setTimeout as delay } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'
import { chromium, webkit, devices } from '@playwright/test'

const root = fileURLToPath(new URL('../', import.meta.url))
const server = resolve(root, process.env.OPENFY_TEST_SERVER || '.output/server/index.mjs')
const { version } = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'))
const parent = resolve(tmpdir()), prefix = 'openfy-social-preview-'
const address = port => 'http://127.0.0.1:' + port
export const button = (p, name) => p.locator('.of-social').getByRole('button', { name, exact: true })
export const field = (p, name) => p.locator('.of-social').getByLabel(name, { exact: true })
export async function post(url, body, session) {
  const response = await fetch(url, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(4000),
    headers: { 'Content-Type': 'application/json', ...(session && { authorization: 'Bearer ' + session }) },
    body: JSON.stringify(body) })
  if (!response.ok) throw new Error('No se pudo preparar la prueba local de ' + new URL(url).pathname + ' (' + response.status + ').')
  return response.json()
}
export async function withSocialPreview({ headless, mobile = false }, task) {
  await access(server).catch(() => { throw new Error('Compila la web primero con npm run build.') })
  const workspace = await mkdtemp(join(parent, prefix))
  const children = []
  const ports = new Set()
  let browser, closing

  async function freePort() {
    const probe = createServer().listen(0, '127.0.0.1')
    await once(probe, 'listening')
    const port = probe.address().port
    await new Promise(resolve => probe.close(resolve))
    if (ports.has(port)) return freePort()
    ports.add(port)
    return port
  }
  async function start(entry, args, overrides, ping) {
    // Pass only the environment needed by the local runtime. In particular, never reuse the installed data or log paths.
    const base = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
      /^(path|systemroot|windir|comspec|pathext|userprofile|home|temp|tmp|lang|localappdata|appdata)$/i.test(key)))
    const proc = spawn(process.execPath, [entry, ...args], { env: { ...base, ...overrides }, cwd: root, windowsHide: true, stdio: ['ignore', 'ignore', 'inherit'] })
    children.push(proc)
    let error
    proc.on('error', e => { error = e })
    for (let i = 0; i < 160; i++) {
      if (error) throw error
      if (proc.exitCode !== null || proc.signalCode) break
      if (await ping().catch(() => false)) return proc
      await delay(125)
    }
    throw new Error('No se pudo iniciar ' + basename(entry) + ' en este equipo.')
  }
  async function stop(proc) {
    if (proc.exitCode !== null || proc.signalCode || !proc.pid) return
    const exited = once(proc, 'exit').catch(() => {})
    proc.kill()
    await exited
  }
  function close() {
    return closing ??= (async () => {
      await browser?.close().catch(() => {})
      await Promise.all(children.map(stop))
      if (dirname(workspace) === parent && basename(workspace).startsWith(prefix)) {
        await rm(workspace, { recursive: true, force: true, maxRetries: 6, retryDelay: 200 })
      }
    })()
  }
  async function localService() {
    const port = await freePort(), api = address(port)
    await start('scripts/social-local.mjs', ['--test', '--memory'], { OPENFY_SOCIAL_PORT: String(port) },
      async () => (await post(api + '/v1/config', {})).local === true)
    return api
  }
  async function openLibrary(api, providerRoute) {
    const port = await freePort(), origin = address(port)
    const data = join(workspace, String(port))
    const player = await start(server, [], { NITRO_HOST: '127.0.0.1', NITRO_PORT: String(port), OPENFY_DATA_DIR: data,
      OPENFY_STATE_DIR: join(data, 'state'), OPENFY_ORIGIN: origin, NUXT_PUBLIC_SOCIAL_ORIGIN: api,
      OPENFY_METADATA_LOOKUP: 'off', OPENFY_LYRICS_BACKFILL: 'off', OPENFY_MOTION_ART: 'off',
      OPENFY_MUSIC_VIDEO: 'off', OPENFY_ARTIST_PHOTOS: 'off' },
      async () => (await fetch(origin + '/api/status', { signal: AbortSignal.timeout(1000) })).ok)
    const page = await browser.newPage({ ...(mobile && devices['iPhone 13']), baseURL: origin, locale: 'es-MX', serviceWorkers: 'block',
      storageState: { cookies: [], origins: [{ origin, localStorage: [{ name: 'openfy-release-seen', value: version }] }] } })
    page.setDefaultTimeout(15000)
    await page.context().route('**/*', route => {
      const url = new URL(route.request().url())
      if (url.origin === origin && !/^\/api\/(?:music|youtube|stream|downloads|lyrics)(?:\/|$)/.test(url.pathname)) return route.continue()
      if (providerRoute) return providerRoute(route, url)
      if (url.origin === api && url.hostname === '127.0.0.1') return route.continue()
      return route.abort('blockedbyclient')
    })
    return { page, origin, stopPlayer: () => stop(player) }
  }
  const shutdown = () => { void close().then(() => process.exit(0)) }
  process.once('SIGINT', shutdown)
  process.once('SIGTERM', shutdown)
  try {
    browser = await (mobile ? webkit : chromium).launch({ headless, handleSIGINT: false, handleSIGTERM: false })
    await task({ openLibrary, localService })
  } finally {
    await close()
    process.off('SIGINT', shutdown)
    process.off('SIGTERM', shutdown)
  }
}
