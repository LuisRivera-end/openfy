// The browser can only reach its own isolated Nitro instance. Provider requests never leave this process.
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { expect } from '@playwright/test'
import { withSocialPreview, button, field } from './social-test-runtime.mjs'

export async function verifyBrowserIdentity({ service, origin, provider, mobile }) {
  const handle = mobile ? 'brisa_verde' : 'ola_verde'
  await withSocialPreview({ headless: true, mobile }, async ({ openLibrary }) => {
    const email = 'cuenta@example.test', password = randomUUID()
    const mails = [], authorizations = [], actions = []
    const failure = []
    let verified = false, created = false, deny = true
    const send = async (route, url) => {
      const request = route.request()
      if (url.origin === origin) {
        const headers = await request.allHeaders()
        const body = request.postData()
        const action = url.pathname.slice(4)
        if (body) {
          assert.ok(!body.includes(password) && !body.includes(email), 'Credentials must be sent only to the identity provider')
          actions.push(action)
        }
        const result = await service.dispatchFetch(url.href, { method: request.method(),
          headers: { 'content-type': headers['content-type'] || 'application/json', 'cf-connecting-ip': mobile ? '192.0.2.249' : '192.0.2.248',
            ...(headers.authorization && { authorization: headers.authorization }),
            ...(headers['x-openfy-operation'] && { 'x-openfy-operation': headers['x-openfy-operation'] }) },
          ...(body && { body }) })
        return route.fulfill({ status: result.status, headers: Object.fromEntries(result.headers), body: Buffer.from(await result.arrayBuffer()) })
      }
      if (url.origin === 'https://identitytoolkit.googleapis.com') {
        assert.equal(request.method(), 'POST')
        assert.equal(url.searchParams.get('key'), 'fixture')
        const input = request.postDataJSON()
        const reply = json => route.fulfill({ json, headers: { 'access-control-allow-origin': '*' } })
        if (url.pathname === '/v1/accounts:sendOobCode') {
          if (input.requestType === 'VERIFY_EMAIL') assert.ok(input.idToken && !input.password)
          else {
            assert.equal(input.requestType, 'PASSWORD_RESET')
            assert.equal(input.email, email)
          }
          mails.push(input.requestType)
          return reply({})
        }
        assert.equal(input.email, email)
        assert.equal(input.password, password)
        assert.equal(input.returnSecureToken, true)
        if (!created) assert.equal(url.pathname, '/v1/accounts:signUp')
        else assert.equal(url.pathname, '/v1/accounts:signInWithPassword')
        created = true
        return reply({ idToken: provider(verified ? 'browser-' + handle : 'unverified') })
      }
      if (url.origin === 'https://accounts.google.com') {
        assert.equal(url.pathname, '/o/oauth2/v2/auth')
        const params = url.searchParams
        assert.equal(params.get('client_id'), 'mock-client')
        assert.equal(params.get('redirect_uri'), origin + '/v1/google/return')
        assert.equal(params.get('response_type'), 'code')
        assert.equal(params.get('scope'), 'openid email')
        const state = params.get('state')
        assert.ok(state && !authorizations.includes(state))
        authorizations.push(state)
        const callback = new URL(params.get('redirect_uri'))
        callback.search = new URLSearchParams(deny ? { error: 'access_denied', state } : { code: 'synthetic', state })
        // A client-side navigation makes the callback subject to the same network isolation as the initial popup.
        return route.fulfill({ contentType: 'text/html', body: '<script>location.replace(' + JSON.stringify(callback.href) + ')</script>' })
      }
      return route.abort('blockedbyclient')
    }
    const { page } = await openLibrary(origin, async (route, url) => {
      try { await send(route, url) } catch (e) {
        failure.push(e)
        await route.abort('failed').catch(() => {})
      }
    })
    const popups = []
    page.context().on('page', popup => popups.push(popup))
    page.on('pageerror', e => failure.push(e))
    const click = name => button(page, name).click()
    const submit = async (label, fillPassword = true) => {
      await field(page, 'Correo electrónico').fill(email)
      if (fillPassword) await field(page, 'Contraseña').fill(password)
      await click(label)
    }
    const profile = async () => {
      await field(page, 'Nombre de usuario').fill(handle)
      await field(page, 'Nombre visible').fill('Olivia')
      await field(page, 'Acepto las normas de la comunidad').check()
    }
    try {
      await page.goto('/friends')
      await click('Iniciar sesión')
      await expect(button(page, 'Continuar con Google')).toBeVisible()
      await click('Crear cuenta de Openfy')
      await expect(field(page, 'Nombre de usuario')).toHaveCount(0)
      await submit('Enviar verificación')
      await expect(page.getByText(/Confirma el enlace del correo/)).toBeVisible()
      assert.deepEqual(mails, ['VERIFY_EMAIL'])
      await submit('Entrar en Openfy')
      await expect(page.getByRole('alert')).toContainText('Confirma tu correo')
      await expect(button(page, 'Mi perfil')).toHaveCount(0)
      assert.ok(!actions.some(action => action.startsWith('library/')))
      await click('Reenviar verificación')
      await submit('Enviar correo')
      await expect(button(page, 'Entrar en Openfy')).toBeVisible()
      await click('Olvidé mi contraseña')
      await submit('Enviar correo', false)
      await expect(page.getByText(/Revisa tu correo para recuperar/)).toBeVisible()
      assert.deepEqual(mails, ['VERIFY_EMAIL', 'VERIFY_EMAIL', 'PASSWORD_RESET'])
      verified = true
      await submit('Entrar en Openfy')
      await expect(page.getByRole('heading', { name: 'Crea tu perfil' })).toBeVisible()
      await profile()
      await click('Crear perfil')
      await expect(button(page, 'Mi perfil')).toBeVisible()
      await click('Mi perfil')
      await click('Cuenta')
      await click('Vincular Google')
      await expect(page.getByRole('alert')).toContainText('Se canceló el acceso con Google.', { timeout: 15000 })
      assert.ok(!actions.includes('link'))
      deny = false
      await click('Vincular Google')
      await expect(page.getByText(/Acceso vinculado/)).toBeVisible({ timeout: 15000 })
      await expect(button(page, 'Vincular Google')).toHaveCount(0)
      await expect(page.getByText('Google vinculado', { exact: true })).toBeVisible()
      await click('Cerrar sesión')
      await page.getByRole('dialog').getByRole('button', { name: 'Cerrar sesión' }).click()
      await click('Iniciar sesión')
      await click('Continuar con Google')
      await expect(button(page, 'Mi perfil')).toBeVisible({ timeout: 15000 })
      await click('Mi perfil')
      await expect(page.getByRole('heading', { name: 'Olivia' })).toBeVisible()
      await expect(page.locator('.of-social')).toContainText('@' + handle)
      await click('Cuenta')
      await expect(button(page, 'Vincular Google')).toHaveCount(0)
      await expect(page.getByText('Google vinculado', { exact: true })).toBeVisible()
      await page.reload()
      await click('Mi perfil')
      await click('Cuenta')
      await expect(button(page, 'Vincular Google')).toHaveCount(0)
      await expect(page.getByText('Google vinculado', { exact: true })).toBeVisible()
      assert.equal(authorizations.length, 3)
      assert.equal(popups.length, 3)
      await expect.poll(() => popups.filter(p => !p.isClosed()).length).toBe(0)
      assert.ok(actions.includes('link') && actions.includes('google/poll') && actions.includes('library/save'))
      console.log((mobile ? 'WebKit móvil' : 'Chromium') + ' + D1 local. Se comprobaron el registro, el correo obligatorio, el reenvío, la recuperación, la vinculación y el acceso con Google simulado.')
    } finally {
      if (failure.length) throw failure[0]
    }
  })
}
