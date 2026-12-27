// Smoke check: the built production server must start (node .output/server/index.mjs)
// with LAN sync off and on. Uses a temporary data directory, never the personal library.
import { spawn } from 'node:child_process'
import { mkdtemp, rm } from 'node:fs/promises'
import { existsSync } from 'node:fs'
import { createServer } from 'node:net'
import { request as httpsRequest } from 'node:https'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const entry = resolve('.output/server/index.mjs')
if (!existsSync(entry)) throw new Error('Falta .output; ejecuta npm run build primero.')

function freePort() {
  return new Promise((resolvePort, reject) => {
    const probe = createServer()
    probe.once('error', reject)
    probe.listen(0, '127.0.0.1', () => {
      const { port } = probe.address()
      probe.close(() => resolvePort(port))
    })
  })
}

function httpsStatus(port, path) {
  return new Promise((resolveStatus, reject) => {
    const req = httpsRequest({ host: '127.0.0.1', port, path, method: 'GET', rejectUnauthorized: false, timeout: 5000 }, res => {
      res.resume()
      res.on('end', () => resolveStatus(res.statusCode))
    })
    req.on('timeout', () => req.destroy(new Error('timeout')))
    req.on('error', reject)
    req.end()
  })
}

async function waitForStatus(port, child, output) {
  const deadline = Date.now() + 60_000
  while (Date.now() < deadline) {
    if (child.exitCode !== null) throw new Error(`El servidor terminó con código ${child.exitCode}:\n${output.join('')}`)
    try {
      const response = await fetch(`http://127.0.0.1:${port}/api/status`, { signal: AbortSignal.timeout(2000) })
      return response
    } catch { await new Promise(r => setTimeout(r, 300)) }
  }
  throw new Error(`El servidor no respondió a tiempo:\n${output.join('')}`)
}

async function run(label, lanMode) {
  const dataDir = await mkdtemp(join(tmpdir(), 'openfy-start-check-'))
  const port = await freePort()
  const output = []
  const child = spawn(process.execPath, [entry], {
    env: {
      ...process.env,
      OPENFY_DATA_DIR: dataDir,
      NITRO_PORT: String(port),
      NITRO_HOST: '127.0.0.1',
      OPENFY_SYNC_LAN: lanMode,
      OPENFY_MOTION_ART: 'off',
      NODE_ENV: 'production',
    },
    stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true,
  })
  child.stdout.on('data', chunk => output.push(String(chunk)))
  child.stderr.on('data', chunk => output.push(String(chunk)))
  try {
    const response = await waitForStatus(port, child, output)
    if (response.status !== 200) throw new Error(`GET /api/status devolvió ${response.status}.`)
    console.log(`${label}: GET /api/status -> 200`)
    if (lanMode === 'on') {
      const pairing = await fetch(`http://127.0.0.1:${port}/api/sync/pairing`, {
        method: 'POST',
        headers: { origin: `http://127.0.0.1:${port}` },
      })
      let lanPort = 37421
      if (pairing.ok) lanPort = (await pairing.json()).lan.port
      else console.log(`${label}: sin emparejamiento (${pairing.status}); se prueba el puerto preferido ${lanPort}.`)
      const status = await httpsStatus(lanPort, '/')
      if (status !== 404) throw new Error(`El listener LAN respondió ${status} a GET / (se esperaba 404).`)
      console.log(`${label}: listener LAN https :${lanPort} GET / -> 404`)
    }
  } finally {
    child.kill()
    await new Promise(r => (child.exitCode !== null ? r() : child.once('exit', r)))
    await rm(dataDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 })
  }
}

try {
  await run('OPENFY_SYNC_LAN=off', 'off')
  await run('OPENFY_SYNC_LAN=on', 'on')
  console.log('Arranque del servidor compilado: correcto.')
} catch (error) {
  console.error(error instanceof Error ? error.message : error)
  process.exit(1)
}
