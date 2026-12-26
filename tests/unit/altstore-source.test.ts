import { execFileSync } from 'node:child_process'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { generateSources, writeSources } from '../../site/scripts/build-altstore-source.mjs'
import { describe, expect, it, vi } from 'vitest'
import {
  BUNDLE_IDENTIFIER,
  SOURCE_IDENTIFIER,
  buildAltStoreSource,
  validateSourceEntry,
} from '../../site/scripts/altstore-source.mjs'

const VALID_SHA256 = 'a'.repeat(64)

function makeEntry(overrides: Record<string, unknown> = {}) {
  return {
    bundleIdentifier: BUNDLE_IDENTIFIER,
    version: '1.0.0',
    buildVersion: '1',
    date: '2026-12-01T12:00:00Z',
    size: 12_345_678,
    sha256: VALID_SHA256,
    minOSVersion: '17.0',
    downloadURL: 'https://github.com/LuisRivera-end/openfy/releases/download/ios-v1.0.0/Openfy-1.0.0.ipa',
    localizedDescription: 'Primera versión independiente de Openfy para iOS.',
    ...overrides,
  }
}

describe('altstore-source', () => {
  it('exposes fixed identifiers', () => {
    expect(SOURCE_IDENTIFIER).toBe('app.openfy.source')
    expect(BUNDLE_IDENTIFIER).toBe('app.openfy.ios')
  })

  it('returns an empty valid AltStore source when there are no entries', () => {
    const source = buildAltStoreSource([])

    expect(source).toEqual({
      name: 'Openfy',
      identifier: 'app.openfy.source',
      subtitle: 'Tu biblioteca musical personal.',
      iconURL: 'https://luisrivera-end.github.io/openfy/apple-touch-icon.png',
      website: 'https://luisrivera-end.github.io/openfy/',
      tintColor: '#1ED760',
      apps: [],
      news: [],
    })
  })

  it('normalizes a valid entry to AltStore v2 version fields only', () => {
    const normalized = validateSourceEntry(
      makeEntry({
        appPermissions: {
          privacy: {
            NSLocalNetworkUsageDescription: 'Descubrimiento local opcional.',
          },
        },
        extraField: 'ignored',
      }),
    )

    expect(Object.keys(normalized).sort()).toEqual([
      'buildVersion',
      'date',
      'downloadURL',
      'localizedDescription',
      'minOSVersion',
      'sha256',
      'size',
      'version',
    ])
  })

  it('sorts versions from newest to oldest by semver and numeric buildVersion', () => {
    const source = buildAltStoreSource([
      makeEntry({ version: '1.2.0', buildVersion: '2' }),
      makeEntry({ version: '1.10.0', buildVersion: '1' }),
      makeEntry({ version: '1.2.0', buildVersion: '10' }),
      makeEntry({ version: '0.9.5', buildVersion: '99' }),
      makeEntry({ version: '1.10.0', buildVersion: '12' }),
    ])

    expect(source.identifier).toBe('app.openfy.source')
    expect(source.apps).toHaveLength(1)
    expect(source.apps[0].bundleIdentifier).toBe('app.openfy.ios')
    expect(source.apps[0].appPermissions.entitlements).toEqual([])
    expect(source.apps[0].versions.map(v => `${v.version}+${v.buildVersion}`)).toEqual([
      '1.10.0+12',
      '1.10.0+1',
      '1.2.0+10',
      '1.2.0+2',
      '0.9.5+99',
    ])
  })

  it('takes appPermissions.privacy from the most recent version and keeps entitlements empty', () => {
    const source = buildAltStoreSource([
      makeEntry({
        version: '1.0.0',
        buildVersion: '1',
        appPermissions: {
          privacy: {
            NSAppleMusicUsageDescription: 'Permiso anterior.',
          },
        },
      }),
      makeEntry({
        version: '1.1.0',
        buildVersion: '2',
        appPermissions: {
          privacy: {
            NSLocalNetworkUsageDescription: 'Conectar con dispositivos de red local.',
          },
        },
      }),
    ])

    expect(source.apps[0].appPermissions).toEqual({
      entitlements: [],
      privacy: {
        NSLocalNetworkUsageDescription: 'Conectar con dispositivos de red local.',
      },
    })
  })

  it('defaults appPermissions.privacy to an empty object when the newest version omits it', () => {
    const source = buildAltStoreSource([
      makeEntry({
        version: '1.0.0',
        buildVersion: '1',
        appPermissions: {
          privacy: {
            NSLocalNetworkUsageDescription: 'Solo en versión antigua.',
          },
        },
      }),
      makeEntry({
        version: '1.1.0',
        buildVersion: '1',
      }),
    ])

    expect(source.apps[0].appPermissions).toEqual({
      entitlements: [],
      privacy: {},
    })
  })

  it('rejects invalid size values (zero, negative, decimal)', () => {
    expect(() => validateSourceEntry(makeEntry({ size: 0 }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ size: -1024 }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ size: 123.45 }))).toThrow()
  })

  it('rejects invalid sha256 values', () => {
    expect(() => validateSourceEntry(makeEntry({ sha256: 'abc123' }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ sha256: 'A'.repeat(64) }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ sha256: 'g'.repeat(64) }))).toThrow()
  })

  it('rejects a different bundleIdentifier', () => {
    expect(() => validateSourceEntry(makeEntry({ bundleIdentifier: 'com.example.other' }))).toThrow()
  })

  it('rejects non-https downloadURL, other hosts, wrong path, or non-ipa files', () => {
    expect(() =>
      validateSourceEntry(
        makeEntry({
          downloadURL: 'http://github.com/LuisRivera-end/openfy/releases/download/v1.0.0/Openfy.ipa',
        }),
      ),
    ).toThrow()

    expect(() =>
      validateSourceEntry(
        makeEntry({
          downloadURL: 'https://example.com/LuisRivera-end/openfy/releases/download/v1.0.0/Openfy.ipa',
        }),
      ),
    ).toThrow()

    expect(() =>
      validateSourceEntry(
        makeEntry({
          downloadURL: 'https://github.com/other/repo/releases/download/v1.0.0/Openfy.ipa',
        }),
      ),
    ).toThrow()

    expect(() =>
      validateSourceEntry(
        makeEntry({
          downloadURL: 'https://github.com/LuisRivera-end/openfy/releases/download/v1.0.0/Openfy.zip',
        }),
      ),
    ).toThrow()
  })

  it('rejects duplicate version and buildVersion pairs', () => {
    expect(() =>
      buildAltStoreSource([
        makeEntry({ version: '1.0.0', buildVersion: '5' }),
        makeEntry({ version: '1.0.0', buildVersion: '5' }),
      ]),
    ).toThrow(/duplicada/i)
  })

  it('rejects invalid semver, buildVersion, date, or empty localizedDescription', () => {
    expect(() => validateSourceEntry(makeEntry({ version: '1.0' }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ buildVersion: '1a' }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ date: '2026-02-31T00:00:00Z' }))).toThrow()
    expect(() => validateSourceEntry(makeEntry({ localizedDescription: '   ' }))).toThrow()
  })
})

describe('AltStore release channels', () => {
  it('writes the package channel separately from the numeric IPA version', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-ipa-'))
    try {
      const pkg = JSON.parse(await readFile('package.json', 'utf8'))
      const ipa = join(dir, 'Openfy-ios.ipa')
      const plist = join(dir, 'Info.json')
      const output = join(dir, 'entry.json')
      await writeFile(ipa, 'fixture')
      await writeFile(plist, JSON.stringify({ CFBundleIdentifier: BUNDLE_IDENTIFIER, OpenfyChannel: pkg.openfyChannel }))
      execFileSync(process.execPath, ['ios/scripts/source-entry.mjs', ipa, plist, 'v' + pkg.version + '-build.201',
        'LuisRivera-end/openfy', output])
      const entry = JSON.parse(await readFile(output, 'utf8'))
      expect(entry.channel).toBe(pkg.openfyChannel ?? 'stable')
      expect(validateSourceEntry(entry).version).toBe(pkg.version)
    } finally {
      await rm(dir, { recursive: true, force: true })
    }
  })

  it('filters GitHub drafts and mismatched channels before rendering either source', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-github-'))
    const releases = ['1', '2', '3', '4'].map(build => ({
      tag_name: 'v1.0.0-build.' + build, draft: build === '4', prerelease: build === '2',
      assets: [{ name: 'openfy-ios-source-entry.json', browser_download_url: 'https://example.test/' + build }],
    }))
    const fetch = vi.fn(async (url: string) => {
      if (url.startsWith('https://api.github.com/')) return Response.json(releases)
      const buildVersion = url.slice(-1)
      return Response.json(makeEntry({ buildVersion, channel: buildVersion === '1' ? undefined : 'beta' }))
    })
    vi.stubGlobal('fetch', fetch)
    try {
      await generateSources(dir)
      const builds = async (name: string) => JSON.parse(await readFile(join(dir, name), 'utf8'))
        .apps[0].versions.map((entry: { buildVersion: string }) => entry.buildVersion)
      expect(await builds('source.json')).toEqual(['1'])
      expect(await builds('source-beta.json')).toEqual(['2', '1'])
      expect(fetch).toHaveBeenCalledTimes(4)
    } finally {
      vi.unstubAllGlobals()
      await rm(dir, { recursive: true, force: true })
    }
  })

  it('keeps the stable bytes, separates previews and offers the later final to beta users', async () => {
    const dir = await mkdtemp(join(tmpdir(), 'openfy-sources-'))
    const stable = join(dir, 'source.json')
    const beta = join(dir, 'source-beta.json')
    const previous = makeEntry({ version: '0.9.0' })
    const preview = makeEntry({ channel: 'beta', buildVersion: '200' })
    const final = makeEntry({ channel: 'stable', buildVersion: '300' })
    try {
      await writeSources(dir, [previous, preview], [preview])
      expect(await readFile(stable, 'utf8')).toBe(JSON.stringify(buildAltStoreSource([previous]), null, 2) + '\n')
      const source = JSON.parse(await readFile(beta, 'utf8'))
      expect(source.identifier).toBe('app.openfy.source.beta')
      expect(source.apps[0].versions[0].buildVersion).toBe('200')
      await writeFile(stable, 'preserved')
      await writeSources(dir, [previous], [preview], true)
      expect(await readFile(stable, 'utf8')).toBe('preserved')
      await writeSources(dir, [previous, final], [preview])
      expect(JSON.parse(await readFile(stable, 'utf8'))).toEqual(buildAltStoreSource([previous, final]))
      expect(JSON.parse(await readFile(beta, 'utf8')).apps[0].versions[0].buildVersion).toBe('300')
    } finally {
      await rm(dir, { recursive: true, force: true })
    }
  })
})
