import { readFileSync } from 'node:fs'
import { expect, test } from 'vitest'
import { execFileSync } from 'node:child_process'
import { verifyPublicService } from '../../scripts/configure-social.mjs'

const template = readFileSync('social/wrangler.example.toml', 'utf8')
const values = {
  OPENFY_SOCIAL_ORIGIN: 'https://openfy-social.piloto.workers.dev',
  FIREBASE_PROJECT_ID: 'openfy-pruebas',
  OPENFY_SOCIAL_D1_ID: '01234567-89ab-cdef-0123-456789abcdef',
  GOOGLE_CLIENT_SECRET: 'must-not-appear', FIREBASE_API_KEY: 'must-not-appear',
}
function run(env: Record<string,string>) {
  return execFileSync(process.execPath, ['scripts/configure-social.mjs', '--check'], {
    env: { ...process.env, ...env }, encoding: 'utf8', windowsHide: true, stdio: 'pipe',
  })
}
test('the social setup validates public identifiers and never includes secrets in output or the template', () => {
  expect(run(values)).toContain('formato válido')
  expect(run(values)).not.toContain('must-not-appear')
  expect(template).not.toMatch(/FIREBASE_API_KEY|GOOGLE_CLIENT_SECRET|MODERATOR_FIREBASE_UID/)
  expect(template).toContain('preview_urls = false')
  expect(template).toContain('enabled = false')
  expect(template).not.toMatch(/r2_buckets|kv_namespaces|images|routes =|workers_ai/)
  for (const OPENFY_SOCIAL_ORIGIN of ['', 'http://openfy-social.demo.workers.dev', values.OPENFY_SOCIAL_ORIGIN + '/private',
    values.OPENFY_SOCIAL_ORIGIN + '\n', 'https://openfy-social.demo.workers.dev.example.test']) {
    expect(() => run({ ...values, OPENFY_SOCIAL_ORIGIN })).toThrow('OPENFY_SOCIAL_ORIGIN')
  }
  expect(() => run({ ...values, OPENFY_SOCIAL_D1_ID: 'not-a-real-id' })).toThrow('OPENFY_SOCIAL_D1_ID')
  expect(() => run({ ...values, FIREBASE_PROJECT_ID: 'REPLACE' })).toThrow('FIREBASE_PROJECT_ID')
})

test('the public service check uses only the configuration and the neutral landing page', async () => {
  const origin = values.OPENFY_SOCIAL_ORIGIN
  const calls: string[] = []
  const check = async (url: RequestInfo | URL, init?: RequestInit) => {
    calls.push(init?.method + ' ' + url)
    expect(init?.credentials).toBe('omit')
    expect(init?.redirect).toBe('error')
    expect(new Headers(init?.headers).has('authorization')).toBe(false)
    expect(init?.body).toBe(init?.method === 'POST' ? '{}' : undefined)
    if (init?.method === 'OPTIONS') return new Response(null, { status: 204, headers: {
      'access-control-allow-headers': 'Content-Type, Authorization, X-Openfy-Operation',
      'access-control-allow-methods': 'POST,OPTIONS', 'access-control-allow-origin': '*',
    } })
    if (init?.method === 'POST') return Response.json({ version: 1, local: false, google: true, firebase: 'test-only' },
      { headers: { 'cache-control': 'private, no-store', 'access-control-allow-origin': '*' } })
    return new Response('noindex openfy-social://', { headers: {
      'content-type': 'text/html', 'cache-control': 'no-store', 'referrer-policy': 'no-referrer',
      'content-security-policy': "default-src 'none'; frame-ancestors 'none'",
    } })
  }
  await verifyPublicService(origin, check)
  expect(calls).toEqual(['OPTIONS ' + origin + '/v1/config', 'POST ' + origin + '/v1/config', 'GET ' + origin + '/open'])
  for (const step of ['OPTIONS', 'POST', 'GET']) {
    const invalid = (url: RequestInfo | URL, init?: RequestInit) => init?.method === step
      ? Promise.resolve(new Response('must-not-appear', { status: 403 })) : check(url, init)
    await expect(verifyPublicService(origin, invalid)).rejects.toThrow(/CORS|configuración|enlaces/)
  }
  const local = (url: RequestInfo | URL, init?: RequestInit) => init?.method === 'POST'
    ? Promise.resolve(Response.json({ version: 1, local: true, firebase: 'test-only', google: true },
      { headers: { 'cache-control': 'no-store', 'access-control-allow-origin': '*' } })) : check(url, init)
  await expect(verifyPublicService(origin, local)).rejects.toThrow('producción')
  await expect(verifyPublicService(origin, async () => { throw new Error('must-not-appear') })).rejects.toThrow('sin redirecciones')
})
