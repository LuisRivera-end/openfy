// Main thread blocks of one run: none of 250 ms or more; those of 100 to 250 ms are listed to be explained.
//   node bloqueos.mjs <output folder>
import { resolve } from 'node:path'
import { json, jsonLines, publish, read } from './informe.mjs'

const dir = resolve(process.argv[2] ?? '.')
// Runs that measure memory report the blocks without failing on them.
const informative = process.argv.includes('--informativo')
const failures = []
const lines = []
const hangs = jsonLines(dir, 'hangs.jsonl')
const ready = json(dir, 'ready')?.atMs
const launch = Number(read(dir, 'launch') ?? 0)
let startupMs = null

if (!ready) failures.push('La app no llegó a tener una ventana utilizable.')
else if (launch) {
  startupMs = ready - launch
  // The runner is a virtual machine: the value is kept to compare between commits, not to fail.
  lines.push(`- Arranque hasta ventana utilizable: ${startupMs} ms${startupMs > 2_000 ? ' ⚠️ (objetivo 2000)' : ''}`)
}

// Blocks while launching are reported apart from the ones during use.
const during = hangs.filter(hang => !ready || hang.at > ready)
const startup = hangs.filter(hang => ready && hang.at <= ready)
const long = during.filter(hang => hang.level !== 'notice')
const short = during.filter(hang => hang.level === 'notice')
for (const hang of long) failures.push(`Bloqueo de ${hang.ms} ms en «${hang.screen}»${hang.level === 'stuck' ? ' (sin respuesta)' : ''}.`)
lines.push(`- Bloqueos de 250 ms o más: ${long.length}`, `- Bloqueos de 100 a 250 ms: ${short.length}`,
  `- Durante el arranque: ${startup.length}`)
if (short.length || startup.length) {
  lines.push('', '| Pantalla | Milisegundos | Momento |', '|---|---|---|')
  for (const hang of [...startup, ...short].slice(0, 60)) lines.push(`| ${hang.screen} | ${hang.ms} | ${ready && hang.at <= ready ? 'arranque' : 'uso'} |`)
}

if (informative) lines.unshift(...failures.splice(0).map(item => `- ⚠️ ${item}`))

publish(dir, 'bloqueos.json', informative ? 'Bloqueos (informativo)' : 'Bloqueos', lines, failures, { startupMs, hangs })
