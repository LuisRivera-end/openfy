// Check or write a local Wrangler config offline. Only --verify contacts the named service,
// without credentials, changes to a subscription, provisioning or deployment.
import { readFile, writeFile } from 'node:fs/promises'
import { pathToFileURL } from 'node:url'
import { resolve } from 'node:path'

const template = new URL('../social/wrangler.example.toml', import.meta.url)
const output = new URL('../social/wrangler.toml', import.meta.url)
export function publicSettings(env) {
  const entries = [
    ['OPENFY_SOCIAL_ORIGIN', /^https:\/\/openfy-social\.[a-z0-9](?:[a-z0-9-]{0,60}[a-z0-9])?\.workers\.dev$/],
    ['FIREBASE_PROJECT_ID', /^[a-z][a-z0-9-]{4,28}[a-z0-9]$/],
    ['OPENFY_SOCIAL_D1_ID', /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/i],
  ]
  const invalid = entries.filter(([key, pattern]) => typeof env[key] !== 'string' || !pattern.test(env[key]) || /[\r\n]/.test(env[key]))
  if (invalid.length) throw new Error('Faltan datos públicos o hay valores no válidos en ' + invalid.map(([k]) => k).join(', ') + '.')
  return { origin: env.OPENFY_SOCIAL_ORIGIN, project: env.FIREBASE_PROJECT_ID, database: env.OPENFY_SOCIAL_D1_ID }
}
export function render(source, env) {
  const { origin, project, database } = publicSettings(env)
  const config = source.replace('https://openfy-social.REPLACE.workers.dev', origin)
    .replace('REPLACE_WITH_SPARK_PROJECT_ID', project).replace('REPLACE_WITH_D1_ID', database)
  if (/REPLACE/.test(config) || !config.includes('database_id = "' + database + '"') ||
      !config.includes('SOCIAL_ORIGIN = "' + origin + '"') || !config.includes('FIREBASE_PROJECT_ID = "' + project + '"'))
    throw new Error('Comprueba la plantilla de Wrangler.')
  return config
}
export async function verifyPublicService(origin, request = fetch) {
  async function get(path, init) {
    try {
      return await request(origin + path, { ...init, credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(12000) })
    } catch {
      throw new Error('No se pudo consultar ' + path + ' sin redirecciones. Comprueba el origen HTTPS y la conexión.')
    }
  }
  const cors = await get('/v1/config', { method: 'OPTIONS', headers: {
    Origin: 'https://social.openfy.invalid', 'Access-Control-Request-Method': 'POST',
    'Access-Control-Request-Headers': 'content-type,authorization,x-openfy-operation',
  } })
  const allows = (header, value) => cors.headers.get('access-control-allow-' + header)?.toLowerCase().split(/,\s*/).includes(value)
  if (cors.status !== 204 || cors.headers.get('access-control-allow-origin') !== '*' ||
      !allows('methods', 'post') || !['content-type', 'authorization', 'x-openfy-operation'].every(k => allows('headers', k)))
    throw new Error('El servicio no admite las peticiones del reproductor. Revisa CORS en /v1/config.')
  const config = await get('/v1/config', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' })
  if (!config.ok || !config.headers.get('content-type')?.startsWith('application/json') ||
      !config.headers.get('cache-control')?.includes('no-store') || config.headers.get('access-control-allow-origin') !== '*')
    throw new Error('La configuración de /v1/config o sus cabeceras no son válidas.')
  const data = await config.json().catch(() => undefined)
  if (!data || data.version !== 1 || data.local !== false || data.google !== true ||
      typeof data.firebase !== 'string' || !data.firebase.trim())
    throw new Error('El servicio de producción debe admitir cuentas de Openfy y Google con el protocolo 1.')
  const open = await get('/open', { method: 'GET' })
  if (!open.ok || !open.headers.get('content-type')?.startsWith('text/html') ||
      !open.headers.get('cache-control')?.includes('no-store') || open.headers.get('referrer-policy') !== 'no-referrer' ||
      !open.headers.get('content-security-policy')?.includes("frame-ancestors 'none'"))
    throw new Error('Comprueba la página de enlaces /open y sus cabeceras de privacidad.')
  const html = await open.text()
  if (!html.includes('openfy-social://') || !html.includes('noindex'))
    throw new Error('La página de apertura no corresponde a Openfy Social.')
}
async function main() {
  const args = process.argv.slice(2)
  if (args.length !== 1 || !['--check','--write','--verify'].includes(args[0]))
    throw new Error('Usa --check para validar, --write para crear social/wrangler.toml o --verify para consultar una instancia configurada.')
  const config = render(await readFile(template, 'utf8'), process.env)
  if (args[0] === '--verify') {
    const current = await readFile(output, 'utf8').catch(() => '')
    const { origin, project, database } = publicSettings(process.env)
    for (const entry of [`SOCIAL_ORIGIN = "${origin}"`, `FIREBASE_PROJECT_ID = "${project}"`, `database_id = "${database}"`]) {
      if (!current.split(/\r?\n/).includes(entry)) throw new Error('Comprueba primero los identificadores de social/wrangler.toml.')
    }
    await verifyPublicService(origin)
    console.log('El origen respondió con la configuración de cuentas, CORS y enlaces esperados.')
    console.log('Falta confirmar planes, credenciales, acceso real y escritura en D1 con las cuentas de prueba.')
    return
  }
  if (args[0] === '--write') {
    await writeFile(output, config, { flag: 'wx', mode: 0o600 })
    console.log('Configuración creada en social/wrangler.toml. No contiene secretos.')
  } else console.log('Los tres identificadores públicos tienen un formato válido.')
  console.log('Falta verificar los planes gratuitos, las credenciales y las pruebas de integración con el servicio real.')
}
if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  main().catch(error => {
    console.error(error?.code === 'EEXIST' ? 'Ya existe social/wrangler.toml. Se conserva el archivo anterior.' : error.message)
    process.exitCode = 1
  })
}
