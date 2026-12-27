import { execFileSync } from 'node:child_process'
import { createHash, randomBytes, randomUUID } from 'node:crypto'
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import vm from 'node:vm'
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest'

const root = resolve(__dirname, '../..')

const PROVIDER_METHODS = [
  'probe',
  'probeAudio',
  'search',
  'searchVideos',
  'artistVideos',
  'resolveMusicVideo',
  'resolve',
  'resolveVideo',
  'prepareVideo',
  'artist',
  'album',
  'artistSongs',
  'artistReleases',
  'recommendations',
  'lyrics',
  'spotifyMatch',
  'recognizeMatch',
] as const

describe('iOS provider bundle', () => {
  let tmpDir = ''
  let bundle = ''
  let polyfills = ''
  let iosPolyfills = ''
  let notice = ''

  beforeAll(() => {
    tmpDir = mkdtempSync(join(tmpdir(), 'openfy-ios-provider-'))
    execFileSync(process.execPath, [resolve(root, 'scripts/build-ios-provider.mjs'), tmpDir], {
      cwd: root,
      stdio: 'pipe',
    })
    bundle = readFileSync(join(tmpDir, 'openfy-provider.js'), 'utf8')
    polyfills = readFileSync(join(tmpDir, 'polyfills.js'), 'utf8')
    iosPolyfills = readFileSync(join(tmpDir, 'ios-polyfills.js'), 'utf8')
    notice = readFileSync(join(tmpDir, 'NOTICE.txt'), 'utf8')
  })

  afterAll(() => {
    if (tmpDir) rmSync(tmpDir, { recursive: true, force: true })
  })

  it('outputs all required bundle, polyfill, and license files', () => {
    for (const file of [
      'openfy-provider.js',
      'polyfills.js',
      'ios-polyfills.js',
      'LICENSE-youtubei.txt',
      'NOTICE.txt',
    ]) {
      expect(existsSync(join(tmpDir, file))).toBe(true)
    }
  })

  it('includes all 16 provider methods and strips process.env.OPENFY_MUSIC_VIDEO', () => {
    for (const method of PROVIDER_METHODS) {
      expect(bundle).toContain(method)
    }
    expect(bundle).not.toContain('process.env.OPENFY_MUSIC_VIDEO')
  })

  it('generates an iOS NOTICE.txt with quickjs-ng and without Android-only components', () => {
    expect(notice.startsWith('Openfy para iOS')).toBe(true)
    expect(notice).toContain('SongRec')
    expect(notice).toContain('GNU GENERAL PUBLIC LICENSE')
    expect(notice).toContain('quickjs-ng v0.18.0')
    expect(notice).not.toContain('quickjs-kt')
    expect(notice).not.toContain('Nunito')
    expect(notice).not.toContain('OkHttp')
  })

  it('evaluates ios-polyfills.js in an empty vm context with working navigator and timer hooks', () => {
    const scheduled: Array<{ id: number; ms: number }> = []
    const cleared: number[] = []
    const context = vm.createContext({
      __setTimeout: (id: number, ms: number) => scheduled.push({ id, ms }),
      __clearTimeout: (id: number) => cleared.push(id),
    })

    vm.runInContext(iosPolyfills, context, { filename: 'ios-polyfills.js' })

    expect(context.navigator.userAgent).toBe('Openfy iOS')
    expect(typeof context.queueMicrotask).toBe('function')

    const onFire = vi.fn()
    const timerId = context.setTimeout(onFire, 250, 'arg1')
    expect(scheduled).toEqual([{ id: timerId, ms: 250 }])

    context.__fireTimer(timerId)
    expect(onFire).toHaveBeenCalledTimes(1)
    expect(onFire).toHaveBeenCalledWith('arg1')

    // Firing again must be a no-op for one-shot timeouts.
    context.__fireTimer(timerId)
    expect(onFire).toHaveBeenCalledTimes(1)

    const cancelledId = context.setTimeout(() => {}, 500)
    context.clearTimeout(cancelledId)
    expect(cleared).toEqual([cancelledId])
  })

  it('evaluates polyfills.js + ios-polyfills.js + openfy-provider.js and exposes the provider methods without calling __http', () => {
    const httpStub = vi.fn(() => {
      throw new Error('Unexpected __http call during bundle evaluation')
    })
    const decipherStub = vi.fn(() => {
      throw new Error('Unexpected __decipher call during bundle evaluation')
    })

    const context = vm.createContext({
      __uuid: () => randomUUID(),
      __random: (byteLength: number) => JSON.stringify(Array.from(randomBytes(byteLength))),
      __base64: (value: string, encode: boolean) =>
        encode
          ? Buffer.from(value, 'latin1').toString('base64')
          : Buffer.from(value, 'base64').toString('latin1'),
      __utf8: (value: string, encode: boolean) =>
        encode
          ? Buffer.from(value, 'utf8').toString('base64')
          : Buffer.from(value, 'base64').toString('utf8'),
      __bytes64: (bytes: number[]) => Buffer.from(bytes).toString('base64'),
      __sha1: (data: string) => createHash('sha1').update(data).digest('hex'),
      __result: () => {},
      __setTimeout: () => {},
      __clearTimeout: () => {},
      __http: httpStub,
      __decipher: decipherStub,
    })

    vm.runInContext(polyfills, context, { filename: 'polyfills.js' })
    vm.runInContext(iosPolyfills, context, { filename: 'ios-polyfills.js' })
    vm.runInContext(bundle, context, { filename: 'openfy-provider.js' })

    expect(context.openfy).toBeTypeOf('object')
    expect(context.openfy).not.toBeNull()
    for (const method of PROVIDER_METHODS) {
      expect(typeof context.openfy[method]).toBe('function')
    }
    expect(httpStub).not.toHaveBeenCalled()
    expect(decipherStub).not.toHaveBeenCalled()
  })
})
