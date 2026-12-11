import { readFileSync } from 'node:fs'
import { crc32, deflateRawSync } from 'node:zlib'
import { describe, expect, it } from 'vitest'
import { readSpotifyExport, SpotifyExportCorrupt, SpotifyExportException } from '../../server/utils/spotify-export'
import { SPOTIFY_IMPORT_LIMITS } from '../../shared/types/spotify-import'

interface FixtureEntry { name: string; json?: unknown; text?: string; declaredSize?: number }
interface FixtureCase {
  name: string
  kind: 'zip' | 'json'
  entries?: FixtureEntry[]
  filler?: { count: number; bytes: number }
  content?: unknown
  text?: string
  expected?: unknown
  error?: string
}
const contract = JSON.parse(readFileSync(new URL('../fixtures/spotify-export-contract.json', import.meta.url), 'utf8')) as {
  limits: { entryBytes: number; archiveBytes: number; entries: number }
  cases: FixtureCase[]
}

interface ZipInput { name: string; data: Buffer; declaredSize?: number; dataDescriptor?: boolean }

/** Minimal zip writer for tests (deflate, central directory, no zip64). */
function buildZip(entries: ZipInput[]) {
  const locals: Buffer[] = [], centrals: Buffer[] = []
  let offset = 0
  for (const entry of entries) {
    const name = Buffer.from(entry.name, 'utf8')
    const compressed = deflateRawSync(entry.data)
    const crc = crc32(entry.data)
    const flags = 0x0800 | (entry.dataDescriptor ? 0x08 : 0)
    const local = Buffer.alloc(30)
    local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(flags, 6); local.writeUInt16LE(8, 8)
    local.writeUInt32LE(entry.dataDescriptor ? 0 : crc, 14)
    local.writeUInt32LE(entry.dataDescriptor ? 0 : compressed.length, 18)
    local.writeUInt32LE(entry.dataDescriptor ? 0 : entry.declaredSize ?? entry.data.length, 22)
    local.writeUInt16LE(name.length, 26)
    const descriptor = Buffer.alloc(entry.dataDescriptor ? 16 : 0)
    if (entry.dataDescriptor) { descriptor.writeUInt32LE(0x08074b50, 0); descriptor.writeUInt32LE(crc, 4); descriptor.writeUInt32LE(compressed.length, 8); descriptor.writeUInt32LE(entry.data.length, 12) }
    locals.push(local, name, compressed, descriptor)
    const central = Buffer.alloc(46)
    central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(20, 4); central.writeUInt16LE(20, 6); central.writeUInt16LE(flags, 8); central.writeUInt16LE(8, 10)
    central.writeUInt32LE(crc, 16); central.writeUInt32LE(compressed.length, 20); central.writeUInt32LE(entry.data.length, 24)
    central.writeUInt16LE(name.length, 28); central.writeUInt32LE(offset, 42)
    centrals.push(central, name)
    offset += 30 + name.length + compressed.length + descriptor.length
  }
  const directory = Buffer.concat(centrals)
  const end = Buffer.alloc(22)
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10)
  end.writeUInt32LE(directory.length, 12); end.writeUInt32LE(offset, 16)
  return Buffer.concat([...locals, directory, end])
}

function fixtureInput(test: FixtureCase) {
  if (test.kind === 'json') return Buffer.from(test.text ?? JSON.stringify(test.content), 'utf8')
  const entries: ZipInput[] = (test.entries || []).map(entry => ({
    name: entry.name,
    data: Buffer.from(entry.text ?? JSON.stringify(entry.json), 'utf8'),
    declaredSize: entry.declaredSize,
  }))
  if (test.filler) {
    const zeros = Buffer.alloc(test.filler.bytes)
    for (let index = 0; index < test.filler.count; index++) entries.push({ name: `filler/${index}.bin`, data: zeros })
  }
  return buildZip(entries)
}

async function outcome(data: Buffer) {
  try { return { expected: await readSpotifyExport(data) } }
  catch (error) {
    if (error instanceof SpotifyExportException) return { error: error.reason }
    throw error
  }
}

describe('Spotify export contract', () => {
  it('pins the same limits as the shared contract', async () => {
    expect(contract.limits).toEqual({ entryBytes: SPOTIFY_IMPORT_LIMITS.entryBytes, archiveBytes: SPOTIFY_IMPORT_LIMITS.archiveBytes, entries: SPOTIFY_IMPORT_LIMITS.entries })
  })
  for (const test of contract.cases) {
    it(test.name, async () => {
      const result = await outcome(fixtureInput(test))
      // Optional fields are omitted, never undefined, so the JSON round trip is exact.
      expect(JSON.parse(JSON.stringify(result))).toEqual(test.error ? { error: test.error } : { expected: test.expected })
    })
  }
})

describe('Spotify export reader', () => {
  it('rejects a loose JSON file over the entry limit', async () => {
    const big = Buffer.alloc(SPOTIFY_IMPORT_LIMITS.entryBytes + 1, 0x20)
    expect(await outcome(big)).toEqual({ error: 'TOO_LARGE' })
  })
  it('skips the declared check when the size is in a data descriptor but still counts real bytes', async () => {
    const library = Buffer.from(JSON.stringify({ tracks: [{ track: 'A', artist: 'B' }] }))
    expect((await outcome(buildZip([{ name: 'YourLibrary.json', data: library, dataDescriptor: true }]))).expected?.tracks).toHaveLength(1)
    const big = Buffer.alloc(SPOTIFY_IMPORT_LIMITS.entryBytes + 1)
    expect(await outcome(buildZip([{ name: 'YourLibrary.json', data: library }, { name: 'x.bin', data: big, dataDescriptor: true }]))).toEqual({ error: 'TOO_LARGE' })
  })
  it('reports a damaged zip without a contract reason', async () => {
    const zip = buildZip([{ name: 'YourLibrary.json', data: Buffer.from('{"tracks":[]}') }])
    await expect(readSpotifyExport(zip.subarray(0, zip.length - 10))).rejects.toThrow(SpotifyExportCorrupt)
  })
  it('rejects entries that share the same data offset', async () => {
    const zip = buildZip([{ name: 'YourLibrary.json', data: Buffer.from('{"tracks":[]}') }, { name: 'Playlist1.json', data: Buffer.from('{}') }])
    const directory = zip.readUInt32LE(zip.length - 6)
    const second = directory + 46 + 'YourLibrary.json'.length
    zip.writeUInt32LE(0, second + 42)
    await expect(readSpotifyExport(zip)).rejects.toThrow(SpotifyExportCorrupt)
  })
  it('treats files shorter than the zip signature as loose JSON', async () => {
    expect(await outcome(Buffer.from('PK'))).toEqual({ error: 'UNSUPPORTED' })
  })
})
