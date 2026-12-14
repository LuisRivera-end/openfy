/**
 * Windows Media Foundation (MediaPlayer + MediaSource.CreateFromUri) rejects YouTube's
 * video-only H.264 DASH MP4 because its `trak` carries an `edts`/`elst` edit list
 * (segment duration of the whole movie, media time of one frame). It fails every such
 * file with MF_E_END_OF_STREAM. Renaming the `edts` box type to `free` makes the same
 * bytes play. The change keeps every byte offset and length, so HTTP Range stays valid.
 * Browsers do not need this and never receive it: only `?edits=0` asks for it.
 */

const EDTS = 'edts'
const FREE = [0x66, 0x72, 0x65, 0x65] // "free"

interface BoxHeader {
  type: string
  offset: number
  size: number
  headerSize: number
  /** size 0: the box runs to the end of the file, so its real extent is unknown here */
  toEnd: boolean
}

type Read = { box: BoxHeader } | { needMore: true } | { malformed: true }

function readBox(buffer: Uint8Array, offset: number, end = buffer.length): Read {
  if (end - offset < 8) return { needMore: true }
  const view = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength)
  const type = String.fromCharCode(...buffer.subarray(offset + 4, offset + 8))
  const size32 = view.getUint32(offset)
  let size: number
  let headerSize = 8
  const toEnd = size32 === 0
  if (size32 === 1) {
    if (end - offset < 16) return { needMore: true }
    const high = view.getUint32(offset + 8)
    const low = view.getUint32(offset + 12)
    size = high * 2 ** 32 + low
    headerSize = 16
    if (!Number.isSafeInteger(size)) return { malformed: true }
  } else if (size32 === 0) {
    size = end - offset
  } else {
    size = size32
  }
  if (size < headerSize) return { malformed: true }
  return { box: { type, offset, size, headerSize, toEnd } }
}

// Child boxes of a container spanning [start, end). Null when a child does not fit or is malformed.
function childBoxes(buffer: Uint8Array, start: number, end: number): BoxHeader[] | null {
  const children: BoxHeader[] = []
  let offset = start
  while (offset < end) {
    const read = readBox(buffer, offset, end)
    if (!('box' in read)) return null
    if (offset + read.box.size > end) return null
    children.push(read.box)
    offset += read.box.size
  }
  return children
}

function renameEditLists(bytes: Uint8Array, moov: BoxHeader): boolean {
  const moovEnd = moov.offset + moov.size
  const moovChildren = childBoxes(bytes, moov.offset + moov.headerSize, moovEnd)
  if (!moovChildren) return false
  for (const trak of moovChildren.filter(box => box.type === 'trak')) {
    const trakChildren = childBoxes(bytes, trak.offset + trak.headerSize, trak.offset + trak.size)
    if (!trakChildren) return false
    for (const edts of trakChildren.filter(box => box.type === EDTS)) bytes.set(FREE, edts.offset + 4)
  }
  return true
}

/**
 * Walks the top-level boxes of a fragmented MP4 head. When the whole `moov` is in `head`,
 * returns a copy with every trak `edts` renamed to `free`. Otherwise (or when the file is
 * not an MP4 this rule covers) returns the input unchanged. Never throws.
 */
export function stripEditLists(head: Uint8Array): { done: boolean; bytes: Uint8Array } {
  const unchanged = (): { done: boolean; bytes: Uint8Array } => ({ done: true, bytes: head })
  const incomplete = { done: false, bytes: head }
  let offset = 0
  let first = true
  while (true) {
    const read = readBox(head, offset)
    if ('needMore' in read) return incomplete
    if ('malformed' in read) return unchanged()
    const box = read.box
    if (first) {
      if (box.type !== 'ftyp') return unchanged()
      first = false
    }
    if (box.type === 'moov') {
      // A size-0 moov runs to the end of the file, so its extent is unknown until the body ends.
      if (box.toEnd || offset + box.size > head.length) return incomplete
      const patched = head.slice()
      return renameEditLists(patched, box) ? { done: true, bytes: patched } : unchanged()
    }
    // Media data before moov means the file is not a plain fragmented MP4 we handle.
    if (box.type === 'moof' || box.type === 'mdat') return unchanged()
    // A size-0 box runs to the end of the file, so no moov can follow it.
    if (box.toEnd) return unchanged()
    offset += box.size
  }
}

/**
 * Passes a response body through, rewriting the edit lists of the first bytes of the file.
 * Only a response starting at byte 0 is rewritten; any other start is returned as is.
 * Buffers until `moov` is complete (or `limit` bytes), then streams the rest unchanged.
 */
export function withoutEditLists(body: ReadableStream<Uint8Array>, start: number, limit = 256 * 1024): ReadableStream<Uint8Array> {
  if (start !== 0) return body
  let buffer = new Uint8Array(0)
  let passthrough = false
  return body.pipeThrough(new TransformStream<Uint8Array, Uint8Array>({
    transform(chunk, controller) {
      if (passthrough) {
        controller.enqueue(chunk)
        return
      }
      const joined = new Uint8Array(buffer.length + chunk.length)
      joined.set(buffer)
      joined.set(chunk, buffer.length)
      buffer = joined
      const result = stripEditLists(buffer)
      if (result.done || buffer.length > limit) {
        passthrough = true
        if (result.bytes.length) controller.enqueue(result.bytes)
        buffer = new Uint8Array(0)
      }
    },
    flush(controller) {
      if (!passthrough && buffer.length) controller.enqueue(buffer)
      buffer = new Uint8Array(0)
    },
  }))
}
