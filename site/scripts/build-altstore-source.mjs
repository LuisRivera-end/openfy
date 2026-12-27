import { mkdir, writeFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { buildAltStoreSource } from './altstore-source.mjs'

const DEFAULT_REPO = 'LuisRivera-end/openfy'
const ASSET_NAME = 'openfy-ios-source-entry.json'
const PER_PAGE = 100
const REQUEST_TIMEOUT_MS = 30_000
const USER_AGENT = 'openfy-pages'

/**
 * Builds GitHub REST API headers without exposing secrets in logs.
 * @param {string} token
 * @returns {Record<string, string>}
 */
function buildApiHeaders(token) {
  /** @type {Record<string, string>} */
  const headers = {
    Accept: 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': USER_AGENT,
  }
  if (token) {
    headers.Authorization = `Bearer ${token}`
  }
  return headers
}

/**
 * Fetches all releases from GitHub using page-based pagination.
 * @param {string} repo
 * @param {Record<string, string>} headers
 * @returns {Promise<Array<Record<string, unknown>>>}
 */
async function fetchAllReleases(repo, headers) {
  /** @type {Array<Record<string, unknown>>} */
  const releases = []

  for (let page = 1; ; page++) {
    const url = `https://api.github.com/repos/${repo}/releases?per_page=${PER_PAGE}&page=${page}`
    let response
    try {
      response = await fetch(url, {
        headers,
        redirect: 'follow',
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      })
    } catch {
      throw new Error(`No se pudo conectar con la API de GitHub al consultar las releases (página ${page}).`)
    }

    if (!response.ok) {
      await response.body?.cancel().catch(() => {})
      throw new Error(`Error HTTP ${response.status} al consultar las releases de GitHub (página ${page}).`)
    }

    let batch
    try {
      batch = await response.json()
    } catch {
      throw new Error(`La respuesta de releases de GitHub no es un JSON válido (página ${page}).`)
    }

    if (!Array.isArray(batch)) {
      throw new Error('La API de GitHub devolvió un formato inesperado para la lista de releases.')
    }

    releases.push(...batch)
    if (batch.length < PER_PAGE) break
  }

  return releases
}

/**
 * Downloads and parses a single release source-entry asset JSON.
 * @param {string} downloadUrl
 * @param {string} releaseLabel
 * @returns {Promise<unknown>}
 */
async function fetchSourceEntry(downloadUrl, releaseLabel) {
  let response
  try {
    response = await fetch(downloadUrl, {
      headers: {
        Accept: 'application/json',
        'User-Agent': USER_AGENT,
      },
      redirect: 'follow',
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    })
  } catch {
    throw new Error(`No se pudo descargar el asset ${ASSET_NAME} de la release «${releaseLabel}».`)
  }

  if (!response.ok) {
    await response.body?.cancel().catch(() => {})
    throw new Error(`Error HTTP ${response.status} al descargar ${ASSET_NAME} de la release «${releaseLabel}».`)
  }

  try {
    return await response.json()
  } catch {
    throw new Error(`El asset ${ASSET_NAME} de la release «${releaseLabel}» no contiene JSON válido.`)
  }
}

export async function generateSources(outputDir) {
  if (!outputDir) {
    throw new Error('Uso: node scripts/build-altstore-source.mjs <directorio-salida>')
  }

  const repo = (process.env.GITHUB_REPOSITORY || DEFAULT_REPO).trim()
  const token = (process.env.GH_TOKEN || process.env.GITHUB_TOKEN || '').trim()
  const headers = buildApiHeaders(token)

  const releases = await fetchAllReleases(repo, headers)
  const entries = []

  for (const release of releases) {
    if (release.draft !== false || release.prerelease !== false) continue
    if (!Array.isArray(release.assets)) continue

    const asset = release.assets.find(
      item => typeof item === 'object' && item !== null && item.name === ASSET_NAME,
    )
    if (!asset) continue

    const releaseLabel = typeof release.tag_name === 'string' && release.tag_name
      ? release.tag_name
      : String(release.id ?? 'desconocida')

    if (typeof asset.browser_download_url !== 'string' || !asset.browser_download_url) {
      throw new Error(`El asset ${ASSET_NAME} de la release «${releaseLabel}» no tiene URL de descarga.`)
    }

    const entry = await fetchSourceEntry(asset.browser_download_url, releaseLabel)
    if (releaseLabel !== 'v' + entry.version + '-build.' + entry.buildVersion) {
      throw new Error('La etiqueta no coincide con la entrada de AltStore')
    }
    if ((entry.channel ?? 'stable') === 'stable') entries.push(entry)
  }

  const source = buildAltStoreSource(entries)
  await mkdir(outputDir, { recursive: true })
  const outputPath = join(outputDir, 'source.json')
  await writeFile(outputPath, `${JSON.stringify(source, null, 2)}\n`, 'utf8')

  const versionCount = source.apps[0]?.versions.length ?? 0
  console.log(`Source de AltStore: ${versionCount} versiones → ${outputPath}`)
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  await generateSources(process.argv[2]?.trim()).catch(error => {
    console.error(error instanceof Error ? error.message : 'Error al generar las Sources de AltStore.')
    process.exitCode = 1
  })
}
