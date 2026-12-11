import { promisify } from 'node:util'
import { setImmediate as yieldTurn } from 'node:timers/promises'
import { inflateRaw as inflateRawCallback } from 'node:zlib'

const inflateRaw = promisify(inflateRawCallback)
import { SPOTIFY_IMPORT_LIMITS, type SpotifyExportError, type SpotifyExportLibrary, type SpotifyExportPlaylist, type SpotifyExportTrack } from '../../shared/types/spotify-import'

/**
 * Port of Android's SpotifyExport.kt: reads a Spotify "Download your data" zip, or a loose
 * YourLibrary.json / PlaylistN.json, entirely in memory. Zip entry names are only compared by
 * basename and never used as filesystem paths.
 */
export class SpotifyExportException extends Error {
  constructor(readonly reason: SpotifyExportError) { super(reason) }
}

/** Structural zip failure (Android propagates the ZipInputStream IOException without a reason). */
export class SpotifyExportCorrupt extends Error {}

const { entryBytes: ENTRY_LIMIT, archiveBytes: ARCHIVE_LIMIT, entries: ENTRY_COUNT_LIMIT } = SPOTIFY_IMPORT_LIMITS
const PLAYLIST_FILE = /^Playlist\d*\.json$/i
const TRACK_URI = /^spotify:track:[A-Za-z0-9]+$/

type Json = null | boolean | number | string | Json[] | { [key: string]: Json }
type JsonObject = { [key: string]: Json }

const tooLarge = (): never => { throw new SpotifyExportException('TOO_LARGE') }
const corrupt = (): never => { throw new SpotifyExportCorrupt('corrupt zip') }
const isObject = (value: Json | undefined): value is JsonObject => !!value && typeof value === 'object' && !Array.isArray(value)

/** Kotlin's `JsonPrimitive.isString` content, trimmed and non-empty. */
function string(value: Json | undefined) {
  if (typeof value !== 'string') return undefined
  const trimmed = value.trim()
  return trimmed || undefined
}
function text(value: JsonObject, ...names: string[]) {
  for (const name of names) {
    const found = string(value[name])
    if (found !== undefined) return found
  }
  return undefined
}
/** `booleanOrNull == true`: Kotlin parses the primitive content, so the string "true" counts too. */
const isTrue = (value: Json | undefined) => value === true || value === 'true'
/** `longOrNull` on the primitive content, then `> 0`. */
function long(value: Json | undefined) {
  let parsed: number | undefined
  if (typeof value === 'number' && Number.isSafeInteger(value)) parsed = value
  else if (typeof value === 'string' && /^[+-]?\d+$/.test(value)) parsed = Number(value)
  return parsed !== undefined && Number.isSafeInteger(parsed) && parsed > 0 ? parsed : undefined
}
// Kotlin's trimEnd uses Char.isWhitespace; JavaScript's trimEnd is the closest equivalent.
const take = (value: string, length: number) => value.slice(0, length)

function isLocal(value: JsonObject) {
  return isObject(value.localTrack) || string(value.localTrack) !== undefined
    || ['localTrack', 'isLocal', 'is_local'].some(name => isTrue(value[name]))
}

function key(value: string) {
  return value.normalize('NFKD').toLowerCase().replace(/\p{M}+/gu, '').replace(/[^\p{L}\p{N}]+/gu, '')
}
const trackKey = (track: SpotifyExportTrack) => JSON.stringify([key(track.title), track.artists.map(key)])

function parseTrack(value: Json | undefined, saved: boolean): SpotifyExportTrack | undefined {
  if (!isObject(value) || isLocal(value)) return undefined
  const title = text(value, 'trackName', 'track', 'title', 'name')
  if (title === undefined) return undefined
  const rawUri = text(value, 'trackUri', 'uri')
  const uri = rawUri === undefined ? undefined : take(rawUri, 100)
  if (uri !== undefined && uri.startsWith('spotify:') && !TRACK_URI.test(uri)) return undefined
  let artists = Array.isArray(value.artists)
    ? value.artists.flatMap(item => { const name = isObject(item) ? text(item, 'name') : string(item); return name === undefined ? [] : [name] })
    : []
  if (!artists.length) {
    const single = text(value, 'artistName', 'artist') ?? (isObject(value.artist) ? text(value.artist, 'name') : undefined)
    artists = single === undefined ? [] : [single]
  }
  const album = text(value, 'albumName', 'album') ?? (isObject(value.album) ? text(value.album, 'name') : undefined)
  const isrc = text(value, 'isrc') ?? (isObject(value.external_ids) ? text(value.external_ids, 'isrc') : undefined)
  // Key presence decides, as with Kotlin's `value["durationMs"] ?: value["duration_ms"]`.
  const durationMs = long('durationMs' in value ? value.durationMs : value.duration_ms)
  const track: SpotifyExportTrack = { title: take(title, 300).trimEnd(), artists: artists.slice(0, 12).map(artist => take(artist, 200).trimEnd()), saved }
  if (album !== undefined) track.album = take(album, 300)
  if (uri !== undefined && TRACK_URI.test(uri)) track.uri = uri
  if (durationMs !== undefined) track.durationMs = durationMs
  if (isrc !== undefined) track.isrc = take(isrc, 32)
  return track
}

class ExportBuilder {
  private readonly tracks: SpotifyExportTrack[] = []
  private readonly playlists: SpotifyExportPlaylist[] = []
  private readonly byUri = new Map<string, number>()
  private readonly byMetadata = new Map<string, number>()
  private recognized = false

  add(value: Json, libraryFile: boolean, playlistFile: boolean) {
    const root = isObject(value) ? value : undefined
    if (libraryFile && root && Array.isArray(root.tracks)) {
      this.recognized = true
      for (const item of root.tracks) {
        const track = parseTrack(item, true)
        if (track) this.addTrack(track)
      }
    }
    if (playlistFile) {
      const list = root && Array.isArray(root.playlists) ? root.playlists : Array.isArray(value) ? value : undefined
      if (list) {
        if (root || list.some(item => isObject(item) && Array.isArray(item.items))) this.recognized = true
        for (const item of list) this.addPlaylist(item)
      } else if (root && Array.isArray(root.items) && text(root, 'name') !== undefined) {
        this.recognized = true
        this.addPlaylist(root)
      }
    }
  }

  private addPlaylist(value: Json) {
    if (!isObject(value)) return
    const rawName = text(value, 'name', 'playlistName')
    if (rawName === undefined) return
    const refs: number[] = []
    for (const entry of Array.isArray(value.items) ? value.items : []) {
      if (!isObject(entry)) continue
      if (isLocal(entry) || isObject(entry.episode) || string(entry.episode) !== undefined) continue
      const source = isObject(entry.track) ? entry.track : text(entry, 'trackName', 'track', 'title') !== undefined ? entry : undefined
      const track = parseTrack(source, false)
      if (!track) continue
      const index = this.addTrack(track)
      if (!refs.includes(index)) refs.push(index)
    }
    this.playlists.push({ name: take(rawName, 100).trimEnd(), tracks: refs })
  }

  private addTrack(track: SpotifyExportTrack) {
    const metadata = trackKey(track)
    const known = this.byMetadata.get(metadata)
    const sameMetadata = known !== undefined && (track.uri === undefined || this.tracks[known]!.uri === undefined) ? known : undefined
    const index = (track.uri !== undefined ? this.byUri.get(track.uri) : undefined) ?? sameMetadata ?? this.tracks.length
    const previous = this.tracks[index]
    let combined = track
    if (previous) {
      combined = { title: previous.title, artists: previous.artists.length ? previous.artists : track.artists, saved: previous.saved || track.saved }
      const album = previous.album ?? track.album, uri = previous.uri ?? track.uri
      const durationMs = previous.durationMs ?? track.durationMs, isrc = previous.isrc ?? track.isrc
      if (album !== undefined) combined.album = album
      if (uri !== undefined) combined.uri = uri
      if (durationMs !== undefined) combined.durationMs = durationMs
      if (isrc !== undefined) combined.isrc = isrc
      this.tracks[index] = combined
    } else this.tracks.push(combined)
    if (combined.uri !== undefined) this.byUri.set(combined.uri, index)
    if (!this.byMetadata.has(metadata)) this.byMetadata.set(metadata, index)
    const combinedKey = trackKey(combined)
    if (!this.byMetadata.has(combinedKey)) this.byMetadata.set(combinedKey, index)
    return index
  }

  build(): SpotifyExportLibrary {
    if (!this.recognized) throw new SpotifyExportException('UNSUPPORTED')
    return { tracks: this.tracks, playlists: this.playlists }
  }
}

/** Skips a UTF-8 BOM; malformed JSON drops the whole entry silently (Kotlin's SerializationException). */
function readJson(bytes: Uint8Array): Json | undefined {
  const start = bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf ? 3 : 0
  try { return JSON.parse(new TextDecoder().decode(bytes.subarray(start))) as Json }
  catch { return undefined }
}

interface ZipEntry { name: string; offset: number; compressedSize: number }

/** Central directory, ordered by local header offset: the order ZipInputStream presents entries. */
function centralDirectory(data: Buffer): ZipEntry[] {
  let end = -1
  for (let index = data.length - 22; index >= Math.max(0, data.length - 22 - 0xffff); index--) {
    if (data.readUInt32LE(index) === 0x06054b50) { end = index; break }
  }
  if (end < 0) corrupt()
  const count = data.readUInt16LE(end + 10)
  // More entries than allowed is rejected before walking the directory (Android fails at entry 1025).
  if (count > ENTRY_COUNT_LIMIT) tooLarge()
  let position = data.readUInt32LE(end + 16)
  const entries: ZipEntry[] = []
  for (let index = 0; index < count; index++) {
    if (position + 46 > data.length || data.readUInt32LE(position) !== 0x02014b50) corrupt()
    const nameLength = data.readUInt16LE(position + 28), extraLength = data.readUInt16LE(position + 30), commentLength = data.readUInt16LE(position + 32)
    entries.push({ name: data.toString('utf8', position + 46, position + 46 + nameLength), compressedSize: data.readUInt32LE(position + 20), offset: data.readUInt32LE(position + 42) })
    position += 46 + nameLength + extraLength + commentLength
  }
  entries.sort((a, b) => a.offset - b.offset)
  // Overlapping entries (several names for the same data) are a zip bomb pattern.
  if (entries.some((entry, index) => index > 0 && entries[index - 1]!.offset === entry.offset)) corrupt()
  return entries
}

/** Reads the export. Throws SpotifyExportException (UNSUPPORTED/TOO_LARGE) or SpotifyExportCorrupt. */
export async function readSpotifyExport(data: Buffer): Promise<SpotifyExportLibrary> {
  const result = new ExportBuilder()
  if (data.length >= 4 && data[0] === 0x50 && data[1] === 0x4b) {
    let expanded = 0, count = 0
    for (const entry of centralDirectory(data)) {
      const at = entry.offset
      if (at + 30 > data.length || data.readUInt32LE(at) !== 0x04034b50) corrupt()
      const flags = data.readUInt16LE(at + 6), method = data.readUInt16LE(at + 8)
      // With a data descriptor the local header carries no size: ZipInputStream reports -1 and skips the declared check.
      const declared = flags & 0x08 ? -1 : data.readUInt32LE(at + 22)
      if (++count > ENTRY_COUNT_LIMIT || declared > ENTRY_LIMIT) tooLarge()
      if (flags & 0x01) corrupt()
      const start = at + 30 + data.readUInt16LE(at + 26) + data.readUInt16LE(at + 28)
      const compressed = data.subarray(start, start + entry.compressedSize)
      if (start + entry.compressedSize > data.length) corrupt()
      // Real expanded bytes: never materialize more than the remaining budget plus one byte.
      const budget = Math.min(ENTRY_LIMIT, ARCHIVE_LIMIT - expanded)
      let bytes: Buffer
      if (method === 0) bytes = compressed
      else if (method === 8) {
        try { bytes = await inflateRaw(compressed, { maxOutputLength: budget + 1 }) }
        catch (error) {
          if ((error as { code?: string }).code === 'ERR_BUFFER_TOO_LARGE' || error instanceof RangeError) tooLarge()
          return corrupt()
        }
      } else return corrupt()
      // Ignored and malformed entries count against both limits too.
      expanded += bytes.length
      if (bytes.length > ENTRY_LIMIT || expanded > ARCHIVE_LIMIT) tooLarge()
      const name = entry.name.slice(entry.name.lastIndexOf('/') + 1).split('\\').pop()!
      const libraryFile = name.toLowerCase() === 'yourlibrary.json'
      const playlistFile = PLAYLIST_FILE.test(name)
      if (!entry.name.endsWith('/') && (libraryFile || playlistFile)) {
        const json = readJson(bytes)
        if (json !== undefined) result.add(json, libraryFile, playlistFile)
      }
      // Let requests and playback streams run between entries.
      await yieldTurn()
    }
  } else {
    if (data.length > ENTRY_LIMIT) tooLarge()
    const json = readJson(data)
    if (json !== undefined) result.add(json, true, true)
  }
  return result.build()
}
