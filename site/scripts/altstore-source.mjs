export const SOURCE_IDENTIFIER = 'app.openfy.source'
export const BUNDLE_IDENTIFIER = 'app.openfy.ios'

const SEMVER_PATTERN = /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/
const DIGITS_PATTERN = /^\d+$/
const SHA256_PATTERN = /^[0-9a-f]{64}$/
const MIN_OS_PATTERN = /^\d+\.\d+(?:\.\d+)?$/
const ISO_DATE_PATTERN = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(Z|([+-])(\d{2}):(\d{2})))?$/
const DOWNLOAD_PATH_PREFIX = '/LuisRivera-end/openfy/releases/download/'

/**
 * @typedef {object} SourceEntryAppPermissions
 * @property {Record<string, string>} [privacy]
 */

/**
 * @typedef {object} SourceEntryInput
 * @property {string} bundleIdentifier
 * @property {string} version
 * @property {string} buildVersion
 * @property {string} date
 * @property {number} size
 * @property {string} sha256
 * @property {string} minOSVersion
 * @property {string} downloadURL
 * @property {string} localizedDescription
 * @property {SourceEntryAppPermissions} [appPermissions]
 */

/**
 * @typedef {object} AltStoreVersion
 * @property {string} version
 * @property {string} buildVersion
 * @property {string} date
 * @property {string} localizedDescription
 * @property {string} downloadURL
 * @property {number} size
 * @property {string} sha256
 * @property {string} minOSVersion
 */

/**
 * @typedef {object} AltStoreApp
 * @property {string} name
 * @property {string} bundleIdentifier
 * @property {string} developerName
 * @property {string} subtitle
 * @property {string} localizedDescription
 * @property {string} iconURL
 * @property {string} category
 * @property {string} tintColor
 * @property {AltStoreVersion[]} versions
 * @property {{ entitlements: string[], privacy: Record<string, string> }} appPermissions
 */

/**
 * @typedef {object} AltStoreSource
 * @property {string} name
 * @property {string} identifier
 * @property {string} subtitle
 * @property {string} iconURL
 * @property {string} website
 * @property {string} tintColor
 * @property {AltStoreApp[]} apps
 * @property {unknown[]} news
 */

/**
 * Checks whether a value is a plain non-null, non-array object.
 * @param {unknown} value
 * @returns {value is Record<string, unknown>}
 */
function isPlainObject(value) {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/**
 * Validates that a string is a valid ISO 8601 date or timestamp.
 * @param {unknown} value
 * @returns {value is string}
 */
function isValidIsoDate(value) {
  if (typeof value !== 'string') return false
  const match = ISO_DATE_PATTERN.exec(value)
  if (!match) return false

  const year = Number(match[1])
  const month = Number(match[2])
  const day = Number(match[3])
  const calendarDate = new Date(Date.UTC(year, month - 1, day))
  if (
    calendarDate.getUTCFullYear() !== year
    || calendarDate.getUTCMonth() !== month - 1
    || calendarDate.getUTCDate() !== day
  ) {
    return false
  }

  if (match[4] !== undefined) {
    const hour = Number(match[4])
    const minute = Number(match[5])
    const second = Number(match[6])
    if (hour > 23 || minute > 59 || second > 59) return false
    if (match[8] !== undefined) {
      const offsetHour = Number(match[9])
      const offsetMinute = Number(match[10])
      if (offsetHour > 23 || offsetMinute > 59) return false
    }
  }

  return !Number.isNaN(Date.parse(value))
}

/**
 * Validates that a download URL points to a release IPA hosted on GitHub.
 * @param {unknown} value
 * @returns {value is string}
 */
function isValidDownloadUrl(value) {
  if (typeof value !== 'string') return false
  let parsed
  try {
    parsed = new URL(value)
  } catch {
    return false
  }

  if (parsed.protocol !== 'https:') return false
  if (parsed.host !== 'github.com') return false
  if (parsed.username || parsed.password) return false
  if (parsed.search || parsed.hash) return false
  if (!parsed.pathname.startsWith(DOWNLOAD_PATH_PREFIX)) return false
  if (!parsed.pathname.endsWith('.ipa')) return false
  if (parsed.pathname.endsWith('/.ipa')) return false

  const relativePath = parsed.pathname.slice(DOWNLOAD_PATH_PREFIX.length)
  return relativePath.length > '.ipa'.length
}

/**
 * Validates optional appPermissions and extracts the privacy map.
 * @param {unknown} appPermissions
 * @returns {Record<string, string>}
 */
function extractPrivacy(appPermissions) {
  if (appPermissions === undefined) return {}
  if (!isPlainObject(appPermissions)) {
    throw new Error('El campo appPermissions debe ser un objeto.')
  }
  if (appPermissions.privacy === undefined) return {}
  if (!isPlainObject(appPermissions.privacy)) {
    throw new Error('El campo appPermissions.privacy debe ser un objeto.')
  }

  /** @type {Record<string, string>} */
  const privacy = {}
  for (const [key, value] of Object.entries(appPermissions.privacy)) {
    if (typeof value !== 'string') {
      throw new Error(`La descripción de privacidad para «${key}» debe ser una cadena de texto.`)
    }
    privacy[key] = value
  }
  return privacy
}

/**
 * Validates a release source entry and returns the normalized AltStore v2 version object.
 * @param {unknown} entry
 * @returns {AltStoreVersion}
 */
export function validateSourceEntry(entry) {
  if (!isPlainObject(entry)) {
    throw new Error('La entrada de versión debe ser un objeto JSON válido.')
  }

  if (entry.bundleIdentifier !== BUNDLE_IDENTIFIER) {
    throw new Error(`El bundleIdentifier debe ser exactamente «${BUNDLE_IDENTIFIER}».`)
  }

  if (typeof entry.version !== 'string' || !SEMVER_PATTERN.test(entry.version)) {
    throw new Error('El campo version debe tener formato semver X.Y.Z.')
  }

  if (typeof entry.buildVersion !== 'string' || !DIGITS_PATTERN.test(entry.buildVersion)) {
    throw new Error('El campo buildVersion debe ser una cadena de dígitos.')
  }

  if (!isValidIsoDate(entry.date)) {
    throw new Error('El campo date debe ser una fecha ISO 8601 válida.')
  }

  if (typeof entry.size !== 'number' || !Number.isSafeInteger(entry.size) || entry.size <= 0) {
    throw new Error('El campo size debe ser un número entero mayor que 0.')
  }

  if (typeof entry.sha256 !== 'string' || !SHA256_PATTERN.test(entry.sha256)) {
    throw new Error('El campo sha256 debe tener exactamente 64 dígitos hexadecimales en minúsculas.')
  }

  if (typeof entry.minOSVersion !== 'string' || !MIN_OS_PATTERN.test(entry.minOSVersion)) {
    throw new Error('El campo minOSVersion debe indicar una versión válida de iOS (por ejemplo, «17.0»).')
  }

  if (!isValidDownloadUrl(entry.downloadURL)) {
    throw new Error('El campo downloadURL debe ser una URL HTTPS de GitHub terminada en .ipa para este repositorio.')
  }

  if (typeof entry.localizedDescription !== 'string' || entry.localizedDescription.trim().length === 0) {
    throw new Error('El campo localizedDescription debe ser una cadena de texto no vacía.')
  }

  extractPrivacy(entry.appPermissions)

  return {
    version: entry.version,
    buildVersion: entry.buildVersion,
    date: entry.date,
    localizedDescription: entry.localizedDescription,
    downloadURL: entry.downloadURL,
    size: entry.size,
    sha256: entry.sha256,
    minOSVersion: entry.minOSVersion,
  }
}

/**
 * Compares two normalized versions in descending order (newest first) by semver, then numeric buildVersion.
 * @param {AltStoreVersion} a
 * @param {AltStoreVersion} b
 * @returns {number}
 */
function compareVersionsDesc(a, b) {
  const aParts = a.version.split('.').map(Number)
  const bParts = b.version.split('.').map(Number)

  for (let i = 0; i < 3; i++) {
    if (aParts[i] !== bParts[i]) {
      return bParts[i] - aParts[i]
    }
  }

  const aBuild = BigInt(a.buildVersion)
  const bBuild = BigInt(b.buildVersion)
  if (aBuild === bBuild) return 0
  return bBuild > aBuild ? 1 : -1
}

/**
 * Builds an AltStore v2 Source document from validated release entries.
 * @param {unknown[]} entries
 * @returns {AltStoreSource}
 */
export function buildAltStoreSource(entries) {
  if (!Array.isArray(entries)) {
    throw new Error('La lista de entradas debe ser un arreglo.')
  }

  const seen = new Set()
  /** @type {Array<{ version: AltStoreVersion, privacy: Record<string, string> }>} */
  const validated = []

  for (const entry of entries) {
    const normalized = validateSourceEntry(entry)
    const key = `${normalized.version}+${normalized.buildVersion}`
    if (seen.has(key)) {
      throw new Error(`Versión duplicada detectada: ${normalized.version} (build ${normalized.buildVersion}).`)
    }
    seen.add(key)

    const rawEntry = /** @type {Record<string, unknown>} */ (entry)
    validated.push({
      version: normalized,
      privacy: extractPrivacy(rawEntry.appPermissions),
    })
  }

  validated.sort((a, b) => compareVersionsDesc(a.version, b.version))

  const apps = validated.length === 0
    ? []
    : [{
        name: 'Openfy',
        bundleIdentifier: BUNDLE_IDENTIFIER,
        developerName: 'Luis Rivera',
        subtitle: 'Tu música de YouTube Music en el iPhone, sin el PC.',
        localizedDescription: 'Busca y reproduce YouTube Music directamente en el iPhone, también con la pantalla bloqueada. App independiente de Openfy.',
        iconURL: 'https://luisrivera-end.github.io/openfy/apple-touch-icon.png',
        category: 'entertainment',
        tintColor: '#1ED760',
        versions: validated.map(item => item.version),
        appPermissions: {
          entitlements: [],
          privacy: { ...validated[0].privacy },
        },
      }]

  return {
    name: 'Openfy',
    identifier: SOURCE_IDENTIFIER,
    subtitle: 'Tu biblioteca musical personal.',
    iconURL: 'https://luisrivera-end.github.io/openfy/apple-touch-icon.png',
    website: 'https://luisrivera-end.github.io/openfy/',
    tintColor: '#1ED760',
    apps,
    news: [],
  }
}
