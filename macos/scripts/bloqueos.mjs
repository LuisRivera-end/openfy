// Main thread blocks of one run. The runner is a virtual machine whose speed changes up to five times between runs,
// so each action is compared with the same one on a plain window, measured in the same process (`control-*`).
// A block fails when it reaches 250 ms and is more than half again as long as the longest of its twin.
// Those of 100 ms or more are listed to be explained.
//   node bloqueos.mjs <output folder>
import { resolve } from 'node:path'
import { json, jsonLines, publish, read } from './informe.mjs'

const dir = resolve(process.argv[2] ?? '.')
// Runs that measure memory report the blocks without failing on them.
const informative = process.argv.includes('--informativo')
const FACTOR = 1.5
const FLOOR = 250
// The last part of a label is what was being done. Anything else puts new content on screen.
const TWINS = { scroll: ['scroll'], resize: ['resize'], theme: ['theme'], fullscreen: ['over-app', 'fullscreen'] }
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
const isControl = hang => hang.screen.includes('/control-')
const used = hangs.filter(hang => !ready || hang.at > ready)
const control = used.filter(isControl)
const during = used.filter(hang => !isControl(hang))
const twins = hang => TWINS[hang.screen.split('/')[1]] ?? ['open']
const limit = hang => Math.max(FLOOR, Math.round(FACTOR * Math.max(0, ...control
  .filter(item => twins(hang).some(twin => item.screen.endsWith(`/control-${twin}`))).map(item => item.ms))))
if (!informative && read(dir, 'control') === null) failures.push('La ventana de control no se midió.')
const startup = hangs.filter(hang => ready && hang.at <= ready)
const long = during.filter(hang => hang.level !== 'notice')
const short = during.filter(hang => hang.level === 'notice')
const beyond = long.filter(hang => hang.level === 'stuck' || hang.ms > limit(hang))
for (const hang of beyond) failures.push(`Bloqueo de ${hang.ms} ms en «${hang.screen}»${hang.level === 'stuck' ? ' (sin respuesta)' : ''}; límite por el control: ${limit(hang)} ms.`)
lines.push(`- Bloqueos de 250 ms o más: ${long.length}`, `- Bloqueos de 100 a 250 ms: ${short.length}`,
  `- Durante el arranque: ${startup.length}`)
const screens = [...new Set(long.map(hang => hang.screen))]
if (screens.length) {
  lines.push('', '| Acción | De 250 ms o más | El más largo | Su procesador | Límite por el control |', '|---|---|---|---|---|')
  for (const screen of screens) {
    const own = long.filter(hang => hang.screen === screen)
    const worst = own.reduce((a, b) => (b.ms > a.ms ? b : a))
    lines.push(`| ${screen} | ${own.length} | ${worst.ms} | ${worst.cpu ?? '—'} | ${limit(worst)} |`)
  }
}
if (short.length || startup.length) {
  lines.push('', '| Pantalla | Milisegundos | Momento |', '|---|---|---|')
  for (const hang of [...startup, ...short].slice(0, 60)) lines.push(`| ${hang.screen} | ${hang.ms} | ${ready && hang.at <= ready ? 'arranque' : 'uso'} |`)
}

if (informative) lines.unshift(...failures.splice(0).map(item => `- ⚠️ ${item}`))

publish(dir, 'bloqueos.json', informative ? 'Bloqueos (informativo)' : 'Bloqueos', lines, failures, { startupMs, hangs })
