import jsQR from 'jsqr'
import { start as session } from './session'

const read = typeof jsQR === 'function' ? jsQR : (jsQR as { default: typeof jsQR }).default

/** The session of Windows. WinUI owns the camera and sends one grey image at a time, which never leaves this computer. */
export function start(post: (message: object) => void) {
  const receive = session(post)
  return async (message: Parameters<typeof receive>[0] | { action: 'decode', id: string, width: number, height: number, data: string }) => {
    if (message.action !== 'decode') return receive(message as Parameters<typeof receive>[0])
    const { id, width, height, data } = message as { id: string, width: number, height: number, data: string }
    let text = ''
    try {
      const grey = Buffer.from(data, 'base64')
      if (width > 0 && height > 0 && width <= 1400 && height <= 1400 && grey.length === width * height) {
        const pixels = new Uint8ClampedArray(grey.length * 4)
        for (let i = 0; i < grey.length; i++) pixels[i * 4] = pixels[i * 4 + 1] = pixels[i * 4 + 2] = grey[i]!, pixels[i * 4 + 3] = 255
        text = read(pixels, width, height, { inversionAttempts: 'dontInvert' })?.data ?? ''
      }
    } catch { /* An image without a readable code. */ }
    post({ action: 'decoded', id, text: text.slice(0, 2048) })
  }
}
