// Loaded by WinUI in the existing backend process. A local-only listener never opens a TCP port.
import { connect } from 'node:net'
import { createInterface } from 'node:readline'
const name = process.env.OPENFY_FRIENDS_PIPE
delete process.env.OPENFY_FRIENDS_PIPE
if (process.platform === 'win32' && /^\\\\\.\\pipe\\openfy-friends-[a-f0-9]{32}$/.test(name)) {
  const socket = connect(name)
  socket.unref()
  socket.on('error', () => socket.destroy())
  const send = message => { if (!socket.destroyed) socket.write(JSON.stringify(message) + '\n') }
  let session
  createInterface({ input: socket, crlfDelay: Infinity }).on('line', line => {
    if (line.length > 48 * 1024 * 1024) return socket.destroy()
    session ??= import('./session.mjs').then(module => module.start(send))
    session.then(receive => receive(JSON.parse(line))).catch(() => send({ action: 'failed' }))
  })
}
