// Exercise the exact Android session bundle inside QuickJS on the JVM, with fictitious accounts and no public traffic.
import { once } from 'node:events'
import { createServer } from 'node:net'
import { spawn } from 'node:child_process'
import path from 'node:path'

const reservation = createServer().listen(0, '127.0.0.1')
await once(reservation, 'listening')
const port = reservation.address().port
await new Promise(resolve => reservation.close(resolve))
const server = spawn(process.execPath, ['scripts/social-local.mjs', '--test', '--memory'], {
  env: { ...process.env, OPENFY_SOCIAL_PORT: String(port) }, windowsHide: true, stdio: ['ignore', 'pipe', 'inherit'],
})
try {
  await Promise.race([once(server.stdout, 'data'), once(server, 'exit').then(() => { throw Error('Servidor local no disponible') })])
  const windows = process.platform === 'win32'
  const gradle = spawn(windows ? '.\\gradlew.bat' : './gradlew', ['-q', ':provider-smoke:socialTest', '-PsocialOrigin=http://127.0.0.1:' + port],
    { cwd: path.resolve('android'), shell: windows, windowsHide: true, stdio: 'inherit' })
  const [code] = await once(gradle, 'exit')
  process.exitCode = code ?? 1
} finally { server.kill() }
