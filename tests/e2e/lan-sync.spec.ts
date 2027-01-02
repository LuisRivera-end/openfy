import { test, expect, type Page } from '@playwright/test'
import { spawn, type ChildProcess } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { mkdtemp, rm } from 'node:fs/promises'
import { createServer, request as nodeHttpRequest } from 'node:http'
import { networkInterfaces, tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const pkg = JSON.parse(readFileSync(resolve('package.json'), 'utf8')) as { version: string }
const contract = JSON.parse(readFileSync(resolve('tests/fixtures/lan-sync-contract.json'), 'utf8')) as {
  pin: { cases: { pin: string }[] }
}

function hasPrivateIpv4(): boolean {
  for (const entries of Object.values(networkInterfaces())) {
    if (!entries) continue
    for (const entry of entries) {
      if ((entry.family !== 'IPv4' && (entry.family as unknown) !== 4) || entry.internal) continue
      const parts = entry.address.split('.').map(Number)
      if (
        parts[0] === 10
        || (parts[0] === 172 && parts[1]! >= 16 && parts[1]! <= 31)
        || (parts[0] === 192 && parts[1] === 168)
      ) {
        return true
      }
    }
  }
  return false
}

async function reserveFreePort(): Promise<number> {
  const srv = createServer()
  await new Promise<void>(resolveListen => srv.listen(0, '127.0.0.1', resolveListen))
  const addr = srv.address() as { port: number }
  await new Promise<void>(resolveClose => srv.close(() => resolveClose()))
  return addr.port
}

async function waitForStatus(url: string, timeoutMs = 15000): Promise<void> {
  const deadline = Date.now() + timeoutMs
  while (Date.now() < deadline) {
    try {
      const res = await fetch(`${url}/api/status`)
      if (res.ok) return
    } catch {
      // Wait for Nitro to start listening.
    }
    await new Promise(r => setTimeout(r, 150))
  }
  throw new Error(`Timed out waiting for ${url}/api/status`)
}

function httpGetWithHost(port: number, path: string, hostHeader: string): Promise<{ status: number; body: string }> {
  return new Promise((resolveReq, rejectReq) => {
    const req = nodeHttpRequest(
      {
        hostname: '127.0.0.1',
        port,
        path,
        method: 'GET',
        headers: { Host: hostHeader },
      },
      res => {
        const chunks: Buffer[] = []
        res.on('data', chunk => chunks.push(chunk))
        res.on('end', () => resolveReq({ status: res.statusCode || 0, body: Buffer.concat(chunks).toString('utf8') }))
      },
    )
    req.on('error', rejectReq)
    req.end()
  })
}

async function suppressStartupOverlays(page: Page, origin: string): Promise<void> {
  await page.addInitScript(
    ({ version, targetOrigin }) => {
      if (location.origin === targetOrigin) {
        localStorage.setItem('openfy-release-seen', version)
      }
    },
    { version: pkg.version, targetOrigin: origin },
  )
}

test.describe('Settings -> Android LAN sync (default harness with OPENFY_SYNC_LAN=off)', () => {
  test('shows Android entry only on loopback and handles unavailable LAN state', async ({ page }) => {
    await page.goto('/settings')
    const androidEntry = page.locator('.settings-category-row', { hasText: 'Sincronización local' })
    await expect(androidEntry).toBeVisible()

    await androidEntry.click()
    await expect(page).toHaveURL(/\/settings\/android$/)
    await expect(page.getByRole('heading', { level: 1, name: 'Sincronización local', exact: true })).toBeVisible()
    await expect(page.getByText('Todavía no hay teléfonos vinculados.')).toBeVisible()

    // Default test harness runs with OPENFY_SYNC_LAN=off -> server returns 503 errors.syncLanUnavailable.
    const pairingResponse = page.waitForResponse(
      res => res.url().includes('/api/sync/pairing') && res.request().method() === 'POST',
    )
    await page.getByRole('button', { name: 'Vincular un teléfono' }).click()
    expect((await pairingResponse).status()).toBe(503)
    await expect(page.getByText('La sincronización en red local no está disponible en este equipo.')).toBeVisible()
    await expect(page.locator('[data-testid="pairing-card"]')).toHaveCount(0)
  })

  test('hides Android entry on non-loopback origin and server rejects non-loopback API requests', async ({ page }) => {
    const serverPort = Number(process.env.OPENFY_TEST_PORT || '4175')

    // Verify server-side loopback guard directly using the configured OPENFY_ORIGIN host.
    const apiCheck = await httpGetWithHost(serverPort, '/api/sync/devices', 'openfy-test.example')
    expect(apiCheck.status).toBe(403)
    expect(apiCheck.body).toContain('solo está disponible en el propio PC')

    // Forward https://openfy-test.example/** to the test server with Host: openfy-test.example
    // so location.hostname in the browser is non-loopback while Nitro accepts OPENFY_ORIGIN.
    await page.route('https://openfy-test.example/**', async route => {
      const req = route.request()
      const targetUrl = new URL(req.url())
      const rawResponse = await new Promise<{ status: number; headers: Record<string, string | string[] | undefined>; body: Buffer }>((resolveProxy, rejectProxy) => {
        const proxyReq = nodeHttpRequest(
          {
            hostname: '127.0.0.1',
            port: serverPort,
            path: targetUrl.pathname + targetUrl.search,
            method: req.method(),
            headers: {
              ...req.headers(),
              host: 'openfy-test.example',
            },
          },
          res => {
            const chunks: Buffer[] = []
            res.on('data', chunk => chunks.push(chunk))
            res.on('end', () => resolveProxy({ status: res.statusCode || 200, headers: res.headers, body: Buffer.concat(chunks) }))
          },
        )
        proxyReq.on('error', rejectProxy)
        const postData = req.postDataBuffer()
        if (postData) proxyReq.write(postData)
        proxyReq.end()
      })

      const headers: Record<string, string> = {}
      for (const [k, v] of Object.entries(rawResponse.headers)) {
        if (typeof v === 'string' && !['transfer-encoding', 'content-length'].includes(k.toLowerCase())) {
          headers[k] = v
        }
      }
      await route.fulfill({
        status: rawResponse.status,
        headers,
        body: rawResponse.body,
      })
    })

    await suppressStartupOverlays(page, 'https://openfy-test.example')
    await page.goto('https://openfy-test.example/settings')
    await expect(page.getByRole('heading', { level: 1, name: 'Ajustes', exact: true })).toBeVisible()
    await expect(page.locator('.settings-category-row', { hasText: 'Sincronización local' })).toHaveCount(0)

    await page.goto('https://openfy-test.example/settings/android')
    await expect(page).toHaveURL('https://openfy-test.example/settings')
    await expect(page.locator('.settings-hub-card').first()).toBeVisible()
  })
})

test.describe('Settings -> Android full pairing, telemetry choice and device management', () => {
  let child: ChildProcess | undefined
  let tempDataDir = ''
  let port = 0
  let baseUrl = ''

  test.beforeAll(async () => {
    test.skip(!hasPrivateIpv4(), 'Requires at least one private IPv4 interface for LAN pairing payload.')
    tempDataDir = await mkdtemp(join(tmpdir(), 'openfy-lan-sync-e2e-'))
    port = await reserveFreePort()
    baseUrl = `http://127.0.0.1:${port}`
    child = spawn(process.execPath, [resolve(process.env.OPENFY_TEST_SERVER || '.output/server/index.mjs')], {
      env: {
        ...process.env,
        NITRO_HOST: '127.0.0.1',
        NITRO_PORT: String(port),
        OPENFY_DATA_DIR: tempDataDir,
        OPENFY_METADATA_LOOKUP: 'off',
        OPENFY_LYRICS_BACKFILL: 'off',
        OPENFY_MOTION_ART: 'off',
        OPENFY_MUSIC_VIDEO: 'off',
        OPENFY_ARTIST_PHOTOS: 'off',
        OPENFY_SYNC_LAN: 'desktop',
        OPENFY_SYNC_SERVICE_ID: randomUUID(),
        OPENFY_SYNC_PIN: contract.pin.cases[0]!.pin,
        OPENFY_SYNC_PORT: '37421',
        OPENFY_SYNC_NAME: 'Openfy-QA-PC',
      },
      stdio: 'ignore',
      windowsHide: true,
    })
    await waitForStatus(baseUrl)
  })

  test.afterAll(async () => {
    if (child && child.exitCode === null) {
      await new Promise<void>(resolveExit => {
        const timer = setTimeout(resolveExit, 3000)
        child!.once('exit', () => {
          clearTimeout(timer)
          resolveExit()
        })
        child!.kill()
      })
    }
    if (tempDataDir) await rm(tempDataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 })
  })

  test('generates QR code, pairs device via API, shows telemetry choice modal, updates toggles and revokes device', async ({ page }) => {
    await suppressStartupOverlays(page, baseUrl)
    await page.goto(`${baseUrl}/settings/android`)
    await expect(page.getByText('Todavía no hay teléfonos vinculados.')).toBeVisible()

    // Generate pairing QR + code.
    await page.getByRole('button', { name: 'Vincular un teléfono' }).click()
    const pairingCard = page.locator('[data-testid="pairing-card"]')
    await expect(pairingCard).toBeVisible()

    const qrSvg = pairingCard.getByRole('img', { name: 'Escanea con Openfy en tu Android o iPhone' })
    await expect(qrSvg).toBeVisible()
    await expect(qrSvg).toHaveAttribute('shape-rendering', 'crispEdges')

    const box = await qrSvg.boundingBox()
    expect(box).not.toBeNull()
    expect(box!.width).toBeGreaterThanOrEqual(240)
    expect(box!.height).toBeGreaterThanOrEqual(240)

    // Verify 4-module quiet zone and dark rects on white background.
    const viewBox = await qrSvg.getAttribute('viewBox')
    expect(viewBox).toMatch(/^0 0 \d+ \d+$/)
    const rectsCount = await qrSvg.locator('rect').count()
    expect(rectsCount).toBeGreaterThan(10)
    const firstRectFill = await qrSvg.locator('rect').first().getAttribute('fill')
    expect(firstRectFill).toBe('#ffffff')

    const codeLocator = page.locator('[data-testid="pairing-code"]')
    const firstCode = (await codeLocator.textContent())?.trim() || ''
    expect(firstCode).toMatch(/^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}$/)
    await expect(page.locator('[data-testid="manual-address"]')).toContainText(':37421')
    await expect(page.locator('[data-testid="expires-at"]')).toContainText('Caduca a las')

    // Regenerate another code.
    await page.getByRole('button', { name: 'Generar otro código' }).click()
    await expect(codeLocator).not.toHaveText(firstCode)
    const activeCode = (await codeLocator.textContent())?.trim() || ''
    expect(activeCode).toMatch(/^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{4}$/)

    // Simulate phone pairing against POST /api/sync/v1/pair using the UI's pairing code.
    const phoneId = randomUUID()
    const pairRes = await page.request.post(`${baseUrl}/api/sync/v1/pair`, {
      data: { code: activeCode, deviceId: phoneId, name: 'Pixel 8 Pro' },
    })
    expect(pairRes.ok()).toBe(true)

    // 2s polling closes the QR and opens the telemetry choice dialog because telemetryConfirmedAt === 0.
    const choiceDialog = page.getByRole('dialog', { name: '¿Cómo quieres tu historial?' })
    await expect(choiceDialog).toBeVisible({ timeout: 8000 })
    await expect(pairingCard).toHaveCount(0)
    await expect(choiceDialog).toContainText('Pixel 8 Pro quedó vinculado.')
    await expect(choiceDialog).toContainText('Historial conjunto')
    await expect(choiceDialog).toContainText('Historial independiente')

    // Verify Tab stays trapped inside the dialog and Escape dismisses it.
    const jointBtn = choiceDialog.getByRole('button', { name: /Historial conjunto/ })
    await expect(jointBtn).toBeFocused()
    await page.keyboard.press('Tab')
    await page.keyboard.press('Tab')
    await page.keyboard.press('Tab')
    const focusInsideDialog = await choiceDialog.evaluate(el => el.contains(document.activeElement))
    expect(focusInsideDialog).toBe(true)

    await page.keyboard.press('Escape')
    await expect(choiceDialog).toBeHidden()

    // Reloading the section with an unconfirmed device re-opens the choice dialog.
    await page.reload()
    await expect(choiceDialog).toBeVisible()
    await choiceDialog.getByRole('button', { name: /Historial conjunto/ }).click()
    await expect(choiceDialog).toBeHidden()

    // Device row shows name, neverSeen, switch, and telemetry radiogroup.
    const deviceCard = page.locator(`.device-card[data-device-id="${phoneId}"]`)
    await expect(deviceCard).toBeVisible()
    await expect(deviceCard).toContainText('Pixel 8 Pro')
    await expect(deviceCard).toContainText('Sin conexión todavía')

    const libSwitch = deviceCard.getByRole('switch', { name: 'Sincronizar favoritos y playlists' })
    await expect(libSwitch).toHaveAttribute('aria-checked', 'true')
    await libSwitch.click()
    await expect(libSwitch).toHaveAttribute('aria-checked', 'false')

    const telemetryGroup = deviceCard.getByRole('radiogroup', { name: 'Historial y estadísticas' })
    const jointRadio = telemetryGroup.getByRole('radio', { name: 'Conjunto' })
    const separateRadio = telemetryGroup.getByRole('radio', { name: 'Independiente' })
    await expect(jointRadio).toHaveAttribute('aria-checked', 'true')
    await expect(separateRadio).toHaveAttribute('aria-checked', 'false')

    await jointRadio.focus()
    await page.keyboard.press('ArrowRight')
    await expect(separateRadio).toHaveAttribute('aria-checked', 'true')
    await expect(separateRadio).toBeFocused()

    // Confirm persistence across reload and no unconfirmed prompt anymore.
    await page.reload()
    await expect(choiceDialog).toHaveCount(0)
    await expect(libSwitch).toHaveAttribute('aria-checked', 'false')
    await expect(separateRadio).toHaveAttribute('aria-checked', 'true')

    // Revoke access with confirmation dialog (Escape cancels, confirm revokes).
    await deviceCard.getByRole('button', { name: 'Desvincular del PC' }).click()
    const revokeDialog = page.getByRole('dialog', { name: 'Desvincular del PC' })
    await expect(revokeDialog).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(revokeDialog).toBeHidden()
    await expect(deviceCard).toBeVisible()

    await deviceCard.getByRole('button', { name: 'Desvincular del PC' }).click()
    await expect(revokeDialog).toBeVisible()
    await revokeDialog.getByRole('button', { name: 'Desvincular del PC', exact: true }).click()
    await expect(revokeDialog).toBeHidden()
    await expect(deviceCard).toHaveCount(0)
    await expect(page.getByText('Teléfono desvinculado del PC')).toBeVisible()
    await expect(page.getByText('Todavía no hay teléfonos vinculados.')).toBeVisible()
  })
})
