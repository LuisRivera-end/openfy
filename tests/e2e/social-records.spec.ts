import { test, expect } from '@playwright/test'
import { build } from 'esbuild'

// The apps open this page once to move the records of accounts created before Friends was native.
const bundle = async (stdin: string) => (await build({ stdin: { contents: stdin, resolveDir: process.cwd(), loader: 'ts' },
  bundle: true, write: false, format: 'iife', platform: 'browser', define: { 'import.meta.env.VITE_OPENFY_SOCIAL_ORIGIN': '""' } })).outputFiles[0]!.text

test('hands over the former records once and only then removes them', async ({ page }) => {
  const [storage, former] = await Promise.all([
    bundle(`import * as storage from './social/client/storage'; Object.assign(window, { storage })`), bundle(`import './social/native/main'`)])
  await page.route('https://social.openfy.invalid/**', route => route.fulfill({ contentType: 'text/html', body: '<!doctype html><title>Amigos</title>' }))
  await page.goto('https://social.openfy.invalid/index.html')
  await page.addScriptTag({ content: storage })
  const result = await page.evaluate(async former => {
    const { storage } = window as unknown as { storage: typeof import('../../social/client/storage') }
    const scope = 'https://social.test/' + 'a'.repeat(32)
    const records = { 'library-owner': 'a', ['account:' + scope]: { rev: 3 }, ['pending:' + scope]: { issued: { id: 'b' } },
      'active-session': { origin: 'https://social.test', login: { owner: 'a'.repeat(32) } } }
    for (const [name, value] of Object.entries(records)) await storage.writeSecure(name, value)
    await storage.writeSecure('media:one', 'x')
    const script = document.createElement('script')
    script.textContent = former
    document.body.append(script)
    const { port1, port2 } = new MessageChannel()
    const moved: Record<string, unknown> = {}
    let kept = true
    const end = await new Promise<string>(resolve => {
      port1.onmessage = async ({ data }) => {
        const m = JSON.parse(data)
        if (m.action === 'ready') port1.postMessage(JSON.stringify({ v: 1, action: 'migrate' }))
        else if (m.action === 'import') {
          moved[m.name] = m.value
          kept &&= await storage.readSecure(m.name) !== undefined
          port1.postMessage(JSON.stringify({ v: 1, action: 'reply', id: m.id }))
        } else resolve(m.action)
      }
      window.postMessage('openfy-social', '*', [port2])
    })
    const left = await Promise.all([...Object.keys(records), 'media:one'].map(name => storage.readSecure(name)))
    return { end, kept, moved, records, left }
  }, former)
  expect(result.end).toBe('imported')
  expect(result.kept).toBe(true)
  expect(result.moved).toEqual(result.records)
  expect(result.left.every(value => value == null)).toBe(true)
})
