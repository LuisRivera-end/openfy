import { describe, expect, it } from 'vitest'
import { stripEditLists, withoutEditLists } from '../../server/utils/mp4-edits'

// Synthetic fragmented MP4 pieces. Payloads are zero bytes so "edts" can only appear as a box type.
const ascii = (text: string) => new Uint8Array([...text].map(char => char.charCodeAt(0)))
const concat = (parts: Uint8Array[]) => {
  const out = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0))
  let offset = 0
  for (const part of parts) { out.set(part, offset); offset += part.length }
  return out
}
const payload = (length: number) => new Uint8Array(length)
function box(type: string, ...children: Uint8Array[]): Uint8Array {
  const body = concat(children)
  const out = new Uint8Array(8 + body.length)
  new DataView(out.buffer).setUint32(0, out.length)
  out.set(ascii(type), 4)
  out.set(body, 8)
  return out
}
function largeBox(type: string, ...children: Uint8Array[]): Uint8Array {
  const body = concat(children)
  const out = new Uint8Array(16 + body.length)
  const view = new DataView(out.buffer)
  view.setUint32(0, 1)
  out.set(ascii(type), 4)
  view.setUint32(8, 0)
  view.setUint32(12, out.length)
  out.set(body, 16)
  return out
}
const trak = () => box('trak', box('tkhd', payload(20)), box('edts', box('elst', payload(12))), box('mdia', payload(16)))
const moov = (...traks: Uint8Array[]) => box('moov', box('mvhd', payload(24)), box('mvex', payload(16)), ...traks)
const ftyp = () => box('ftyp', ascii('isom'), payload(8))
const media = () => [box('sidx', payload(24)), box('moof', payload(32)), box('mdat', payload(64))]
const file = (...boxes: Uint8Array[]) => concat(boxes)

// The patched file must equal the original except for the 4 type bytes of each edts box.
function withEdtsRenamed(original: Uint8Array, count: number): Uint8Array {
  const expected = original.slice()
  let from = 0
  for (let index = 0; index < count; index++) {
    const at = indexOfAscii(expected, 'edts', from)
    expected.set(ascii('free'), at)
    from = at + 4
  }
  return expected
}
function indexOfAscii(bytes: Uint8Array, text: string, from = 0): number {
  const needle = ascii(text)
  for (let i = from; i <= bytes.length - needle.length; i++) {
    if (needle.every((byte, k) => bytes[i + k] === byte)) return i
  }
  return -1
}
function streamOf(bytes: Uint8Array, chunkSize: number): ReadableStream<Uint8Array> {
  return new ReadableStream<Uint8Array>({
    start(controller) {
      for (let offset = 0; offset < bytes.length; offset += chunkSize) controller.enqueue(bytes.slice(offset, offset + chunkSize))
      controller.close()
    },
  })
}
async function readAll(stream: ReadableStream<Uint8Array>): Promise<Uint8Array> {
  return new Uint8Array(await new Response(stream).arrayBuffer())
}

describe('stripEditLists', () => {
  it('renames the edit list of a fragmented MP4 to free without moving any byte', () => {
    const original = file(ftyp(), moov(trak()), ...media())
    const result = stripEditLists(original)
    expect(result.done).toBe(true)
    expect(result.bytes.length).toBe(original.length)
    expect(result.bytes).toEqual(withEdtsRenamed(original, 1))
    expect(indexOfAscii(result.bytes, 'edts')).toBe(-1)
    expect(indexOfAscii(original, 'edts')).toBeGreaterThan(0)
  })

  it('patches every trak, not only the first', () => {
    const original = file(ftyp(), moov(trak(), trak()), ...media())
    const result = stripEditLists(original)
    expect(result.done).toBe(true)
    expect(result.bytes).toEqual(withEdtsRenamed(original, 2))
    expect(indexOfAscii(result.bytes, 'edts')).toBe(-1)
  })

  it('leaves a file without edit lists byte for byte identical', () => {
    const original = file(ftyp(), moov(box('trak', box('tkhd', payload(20)), box('mdia', payload(16)))), ...media())
    const result = stripEditLists(original)
    expect(result.done).toBe(true)
    expect(result.bytes).toEqual(original)
  })

  it('asks for more bytes while moov is incomplete and keeps the input', () => {
    const original = file(ftyp(), moov(trak()), ...media())
    const head = original.slice(0, ftyp().length + 30)
    const result = stripEditLists(head)
    expect(result.done).toBe(false)
    expect(result.bytes).toBe(head)
  })

  it('returns moof or mdat before moov unchanged', () => {
    const moofFirst = file(ftyp(), box('moof', payload(32)), moov(trak()))
    expect(stripEditLists(moofFirst)).toEqual({ done: true, bytes: moofFirst })
    const mdatFirst = file(ftyp(), box('mdat', payload(32)), moov(trak()))
    expect(stripEditLists(mdatFirst)).toEqual({ done: true, bytes: mdatFirst })
  })

  it('returns input whose first box is not ftyp unchanged', () => {
    const original = file(box('free', payload(8)), moov(trak()), ...media())
    expect(stripEditLists(original)).toEqual({ done: true, bytes: original })
  })

  it('handles a 64-bit largesize moov', () => {
    const original = file(ftyp(), largeBox('moov', box('mvhd', payload(24)), box('trak', box('tkhd', payload(20)), box('edts', box('elst', payload(12))))), ...media())
    const result = stripEditLists(original)
    expect(result.done).toBe(true)
    expect(result.bytes.length).toBe(original.length)
    expect(result.bytes).toEqual(withEdtsRenamed(original, 1))
  })
})

describe('withoutEditLists', () => {
  it('rewrites the file when it arrives in 7-byte chunks split inside moov', async () => {
    const original = file(ftyp(), moov(trak(), trak()), ...media())
    const patched = await readAll(withoutEditLists(streamOf(original, 7), 0))
    expect(patched).toEqual(withEdtsRenamed(original, 2))
  })

  it('returns the body untouched when the response starts after byte 0', () => {
    const body = streamOf(file(ftyp(), moov(trak())), 16)
    expect(withoutEditLists(body, 100)).toBe(body)
  })

  it('flushes a truncated file unchanged', async () => {
    const original = file(ftyp(), moov(trak()), ...media())
    const truncated = original.slice(0, ftyp().length + 30)
    expect(await readAll(withoutEditLists(streamOf(truncated, 7), 0))).toEqual(truncated)
  })

  it('stops rewriting past the buffer limit and passes the rest through', async () => {
    const original = file(ftyp(), moov(trak()), ...media())
    expect(await readAll(withoutEditLists(streamOf(original, 7), 0, 16))).toEqual(original)
  })
})
