// Inspect the complete JPEG stream, including markers between progressive scans.
// On-device, strip all APPn/COM segments written by the canvas encoder. The service
// rejects metadata, extra bytes after EOI and malformed lengths before storage.
export function inspectJpeg(bytes: Uint8Array, strip = false) {
  const fail = (): never => { throw new Error('La imagen no es válida. Prueba con otra foto o clip.') }
  const n = bytes.length
  if (n < 64 || bytes[0] !== 255 || bytes[1] !== 216) fail()
  let at = 2, start = 0, out = 0, width = 0, height = 0, scans = 0, tables = 0, segments = 0
  const number = (i: number) => bytes[i]! * 256 + bytes[i + 1]!
  while (at < n) {
    if (++segments > 1024 || bytes[at] !== 255) fail()
    const marker = at
    while (bytes[at] === 255) at++
    const type = bytes[at++]!
    if (type === 217) {
      if (!scans || !tables || at !== n) fail()
      if (start) bytes.copyWithin(out, start, n)
      return { width, height, bytes: out + n - start }
    }
    const length = number(at)
    if (at + 2 > n || length < 2 || at + length > n) fail()
    if (type >= 224 && type <= 239 || type === 254) {
      if (!strip) fail()
      bytes.copyWithin(out, start, marker)
      out += marker - start
      start = at + length
    } else if (type === 192 || type === 194) {
      if (length < 11 || width || bytes[at + 2] !== 8) fail()
      height = number(at + 3)
      width = number(at + 5)
      const channels = bytes[at + 7]!
      if (!width || !height || width > 1280 || height > 720 || ![1,3].includes(channels) || length !== 8 + 3 * channels) fail()
    } else if (type === 219) {
      tables++
    } else if (type === 218) {
      if (!width || length < 8 || length !== 6 + 2 * bytes[at + 2]! || ++scans > 64) fail()
      at += length
      for (;;) {
        const index = bytes.indexOf(255, at)
        if (index < 0) fail()
        const code = bytes[index + 1]
        if (code === 0 || code && code >= 208 && code <= 215) { at = index + 2; continue }
        at = index
        break
      }
      continue
    } else if (type !== 196 && type !== 221) fail()
    at += length
  }
  return fail()
}
