import { createRequire } from 'node:module'
import { existsSync } from 'node:fs'
import { opendir, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import { basename, extname, join, resolve } from 'node:path'
import { createJiti } from 'jiti'

const jiti = createJiti(import.meta.url)
const { analyzeAudioFileForMix } = await jiti.import('../server/utils/mix-scan.ts')

const AUDIO_EXTENSIONS = new Set(['.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.wma', '.webm'])
const COLUMNS = [
  { name: 'Track', width: 48, right: false },
  { name: 'BPM', width: 5, right: true },
  { name: 'BeatOffset', width: 10, right: true },
  { name: 'Camelot', width: 7, right: false },
  { name: 'IntroEnd', width: 10, right: true },
  { name: 'OutroStart', width: 10, right: true },
  { name: 'TimeMs', width: 6, right: true },
]

function defaultLibraryRoot() {
  return resolve(process.env.OPENFY_DATA_DIR || join(process.env.LOCALAPPDATA || homedir(), 'Openfy', 'data'))
}

function loadTrackLabels(root) {
  const labels = new Map()
  const dbPath = join(root, 'openfy.sqlite')
  if (!existsSync(dbPath)) return labels
  try {
    const require = createRequire(import.meta.url)
    const Database = require('better-sqlite3')
    const db = new Database(dbPath, { readonly: true, fileMustExist: true })
    try {
      const rows = db.prepare(`
        SELECT a.filename AS filename, t.metadata AS metadata
        FROM tracks t
        JOIN assets a ON a.id = t.original_id
      `).all()
      for (const row of rows) {
        try {
          const meta = JSON.parse(row.metadata)
          const label = meta.artist ? `${meta.artist} - ${meta.title || row.filename}` : (meta.title || row.filename)
          labels.set(row.filename, label)
        } catch {
          labels.set(row.filename, row.filename)
        }
      }
      const ytRows = db.prepare(`
        SELECT a.filename AS filename, ys.song AS song
        FROM youtube_audio ya
        JOIN assets a ON a.id = ya.asset_id
        LEFT JOIN youtube_songs ys ON ys.video_id = ya.video_id
      `).all()
      for (const row of ytRows) {
        if (labels.has(row.filename) || !row.song) continue
        try {
          const song = JSON.parse(row.song)
          const artist = Array.isArray(song.artists) && song.artists.length ? song.artists.join(', ') : ''
          const label = artist ? `${artist} - ${song.title || row.filename}` : (song.title || row.filename)
          labels.set(row.filename, label)
        } catch {
          // Keep default filename fallback.
        }
      }
    } finally {
      db.close()
    }
  } catch {
    // Fall back to filenames if the database is locked or unreadable.
  }
  return labels
}

async function collectFiles(target, explicit) {
  const info = await stat(target)
  if (info.isFile()) {
    if (explicit || AUDIO_EXTENSIONS.has(extname(target).toLowerCase())) return [target]
    return []
  }
  if (!info.isDirectory()) return []
  const out = []
  for await (const entry of await opendir(target)) {
    if (entry.isSymbolicLink()) continue
    const child = join(target, entry.name)
    if (entry.isDirectory()) {
      out.push(...await collectFiles(child, false))
    } else if (entry.isFile() && AUDIO_EXTENSIONS.has(extname(entry.name).toLowerCase())) {
      out.push(child)
    }
  }
  return out
}

function formatCell(value, width, right) {
  const str = String(value)
  const clipped = str.length > width ? `${str.slice(0, width - 1)}…` : str
  return right ? clipped.padStart(width) : clipped.padEnd(width)
}

function formatRow(values) {
  return values.map((val, i) => formatCell(val, COLUMNS[i].width, COLUMNS[i].right)).join(' | ')
}

const args = process.argv.slice(2)
const jsonMode = args.includes('--json')
const limitArg = args.find(arg => arg.startsWith('--limit='))
const limit = limitArg ? Math.max(1, Number.parseInt(limitArg.slice(8), 10) || 0) : 0
const targets = args.filter(arg => arg !== '--json' && !arg.startsWith('--limit='))

let files = []
let labels = new Map()
let hasMissingExplicit = false

if (targets.length > 0) {
  for (const rawTarget of targets) {
    const resolved = resolve(rawTarget)
    try {
      files.push(...await collectFiles(resolved, true))
    } catch (error) {
      console.error(`Cannot read path "${rawTarget}": ${error instanceof Error ? error.message : String(error)}`)
      hasMissingExplicit = true
    }
  }
} else {
  const root = defaultLibraryRoot()
  const originals = join(root, 'originals')
  labels = loadTrackLabels(root)
  if (existsSync(originals)) {
    files = await collectFiles(originals, false)
  }
}

files.sort((a, b) => a.localeCompare(b))
if (limit > 0) files = files.slice(0, limit)

if (!files.length) {
  if (hasMissingExplicit) process.exit(1)
  console.log(targets.length ? 'No audio files found in specified paths.' : `No local originals found in ${join(defaultLibraryRoot(), 'originals')}.`)
  process.exit(0)
}

if (!jsonMode) {
  console.log(formatRow(COLUMNS.map(c => c.name)))
  console.log(COLUMNS.map(c => '-'.repeat(c.width)).join('-+-'))
}

const jsonResults = []
let failedCount = 0
let totalMs = 0

for (const file of files) {
  const filename = basename(file)
  const label = labels.get(filename) || filename
  const started = performance.now()
  try {
    const analysis = await analyzeAudioFileForMix(file)
    const elapsedMs = Math.round(performance.now() - started)
    totalMs += elapsedMs
    if (!analysis) {
      if (!jsonMode) console.log(formatRow([label, '-', '-', '-', '-', '-', elapsedMs]))
      else jsonResults.push({ file, label, analysis: null, elapsedMs })
    } else {
      if (!jsonMode) {
        console.log(formatRow([
          label,
          analysis.bpm.toFixed(1),
          `${analysis.beatOffsetMs} ms`,
          analysis.camelot,
          analysis.introEndMs !== undefined ? `${analysis.introEndMs} ms` : '-',
          analysis.outroStartMs !== undefined ? `${analysis.outroStartMs} ms` : '-',
          elapsedMs,
        ]))
      } else {
        jsonResults.push({ file, label, analysis, elapsedMs })
      }
    }
  } catch (error) {
    failedCount++
    const elapsedMs = Math.round(performance.now() - started)
    totalMs += elapsedMs
    if (!jsonMode) console.log(formatRow([label, 'ERR', '-', '-', '-', '-', elapsedMs]))
    else jsonResults.push({ file, label, error: error instanceof Error ? error.message : String(error), elapsedMs })
  }
}

if (jsonMode) {
  console.log(JSON.stringify(jsonResults, null, 2))
} else {
  console.log(`\nAnalyzed ${files.length} file(s) in ${totalMs} ms${failedCount ? ` (${failedCount} failed)` : ''}.`)
}

if (hasMissingExplicit || failedCount > 0) process.exit(1)
