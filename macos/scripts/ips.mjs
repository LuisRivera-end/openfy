// An Openfy crash report fails the job even if the tests passed.
//   node ips.mjs [--desde <marker file>] [--salida <folder>]
import { execFileSync } from 'node:child_process'
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { publish } from './informe.mjs'

const option = name => {
  const index = process.argv.indexOf(name)
  return index > 0 ? process.argv[index + 1] : undefined
}
const marker = option('--desde')
const since = marker && existsSync(marker) ? statSync(marker).mtimeMs : 0
const output = resolve(option('--salida') ?? 'build/ips')
mkdirSync(output, { recursive: true })

const folders = [join(homedir(), 'Library/Logs/DiagnosticReports'), '/Library/Logs/DiagnosticReports']
  .flatMap(folder => [folder, join(folder, 'Retired')])
const failures = []
const lines = []
const reports = []

for (const folder of folders) {
  let names = []
  try { names = readdirSync(folder) } catch { continue }
  for (const name of names.filter(item => item.endsWith('.ips'))) {
    const path = join(folder, name)
    if (statSync(path).mtimeMs < since) continue
    const text = readFileSync(path, 'utf8')
    const split = text.indexOf('\n')
    let header, body
    try {
      header = JSON.parse(text.slice(0, split))
      body = JSON.parse(text.slice(split + 1))
    } catch { continue }
    const app = header.app_name ?? header.name ?? ''
    // The runners carry crash reports of system processes.
    if (!app.startsWith('Openfy') && !String(header.bundleID ?? '').startsWith('app.openfy')) continue
    copyFileSync(path, join(output, name))
    const thread = body.threads?.[body.faultingThread ?? 0]
    const frames = (thread?.frames ?? []).slice(0, 30).map((frame, index) => {
      const image = body.usedImages?.[frame.imageIndex]
      let symbol = frame.symbol
      if (!symbol && image?.path && existsSync(image.path)) {
        try {
          symbol = execFileSync('atos', ['-o', image.path, '-arch', image.arch ?? 'arm64', '-l', String(image.base),
            String(image.base + frame.imageOffset)], { encoding: 'utf8' }).trim()
        } catch { /* The raw offset stays. */ }
      }
      return `${index} ${image?.name ?? '?'} ${symbol ?? `+${frame.imageOffset}`}`
    })
    const exception = `${body.exception?.type ?? '?'} ${body.exception?.signal ?? ''}`.trim()
    failures.push(`Cierre de ${app}: ${exception} (${name}).`)
    lines.push('', `<details><summary>${name}</summary>`, '', '```', ...frames, '```', '', '</details>')
    reports.push({ name, app, exception, frames })
  }
}

publish(output, 'ips.json', 'Informes de cierre', lines, failures, { reports })
