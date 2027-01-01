// Main thread blocks of one run. The runner is a virtual machine whose speed changes up to five times between runs,
// so each action is compared with the same one on a plain window, measured in the same process (`control-*`).
// What counts is the time the main thread worked, not what it waited for the system; long waits are only listed.
// What is compared is the usual block: the median and the 90th percentile of those of 100 ms or more. The app is
// measured many more times than its twin, so its single worst block says more about the machine than about the app.
// An action fails when one of them passes 250 ms and is more than half again as long as its twin's.
// Until the warm-up checkpoint everything is used for the first time: there no block may work more than a second.
// Five seconds without an answer always fail, waiting or not.
//   node bloqueos.mjs <output folder>
import { resolve } from 'node:path'
import { json, jsonLines, publish, read } from './informe.mjs'

const dir = resolve(process.argv[2] ?? '.')
// Runs that measure memory report the blocks without failing on them.
const informative = process.argv.includes('--informativo')
const FACTOR = 1.5
const FLOOR = 250
const FIRST_USE = 1_000
// With ten blocks or fewer the 90th percentile is just the worst one.
const ENOUGH = 11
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

// Blocks while launching are reported apart from the ones during use, also the one that ends once the window is ready.
const isControl = hang => hang.screen.includes('/control-')
const isStartup = hang => ready && (hang.at <= ready || hang.screen === 'launch')
const used = hangs.filter(hang => !isStartup(hang))
const control = used.filter(hang => isControl(hang) && hang.level !== 'stuck')
const during = used.filter(hang => !isControl(hang))
const action = hang => hang.screen.split('/')[1] ?? 'reposo'
const at = (values, part) => [...values].sort((a, b) => a - b)[Math.min(values.length - 1, Math.floor(values.length * part))] ?? 0
const limit = (twin, part) => Math.max(FLOOR, Math.round(FACTOR * at(twin, part)))
if (!informative && read(dir, 'control') === null) failures.push('La ventana de control no se midió.')
const startup = hangs.filter(isStartup)
const long = during.filter(hang => hang.level !== 'notice')
const short = during.filter(hang => hang.level === 'notice')
for (const hang of used.filter(hang => hang.level === 'stuck')) failures.push(`Sin respuesta durante 5 s en «${hang.screen}».`)
// The counter starts at the last answer, before the block, so it may include earlier work: no block works for longer
// than it lasts.
const work = hang => Math.min(hang.cpu ?? hang.ms, hang.ms)
const warmAt = json(dir, 'checkpoint-warm')?.memory?.at ?? 0
const isFirstUse = hang => hang.at <= warmAt
const first = during.filter(hang => isFirstUse(hang) && hang.level !== 'stuck')
for (const hang of first.filter(hang => work(hang) > FIRST_USE)) {
  failures.push(`Primer uso de «${hang.screen}»: ${work(hang)} ms de trabajo; límite: ${FIRST_USE} ms.`)
}
const measured = during.filter(hang => !isFirstUse(hang) && hang.level !== 'stuck')
const actions = [...new Set(measured.map(action))].map(name => {
  const own = measured.filter(hang => action(hang) === name).map(work)
  const twins = TWINS[name] ?? ['open']
  const twin = control.filter(hang => twins.some(item => hang.screen.endsWith(`/control-${item}`))).map(work)
  const median = [at(own, 0.5), limit(twin, 0.5)]
  const high = [at(own, 0.9), limit(twin, 0.9)]
  if (median[0] > median[1]) failures.push(`Trabajo típico de ${median[0]} ms por tirón en «${name}»; límite por el control: ${median[1]} ms.`)
  if (own.length >= ENOUGH && high[0] > high[1]) failures.push(`El 10 % de los tirones de «${name}» llega a ${high[0]} ms de trabajo; límite por el control: ${high[1]} ms.`)
  return { name, count: own.length, control: twin.length, median, high, worst: Math.max(...own) }
})
lines.push(`- Bloqueos de 250 ms o más: ${long.length}`, `- Bloqueos de 100 a 250 ms: ${short.length}`,
  `- Durante el arranque: ${startup.length}`,
  `- Primer uso: ${first.length}, el de más trabajo ${Math.max(0, ...first.map(work))} ms`)
if (actions.length) {
  lines.push('', 'Milisegundos de trabajo de la app, tras el primer uso:', '',
    '| Acción | Tirones | Del control | Típico / límite | 90 % / límite | El peor |', '|---|---|---|---|---|---|')
  for (const item of actions) {
    lines.push(`| ${item.name} | ${item.count} | ${item.control} | ${item.median.join(' / ')} | ${item.count < ENOUGH ? '—' : item.high.join(' / ')} | ${item.worst} |`)
  }
}
const worst = [...long].sort((a, b) => b.ms - a.ms).slice(0, 10)
if (worst.length) {
  lines.push('', '| Los más largos | Milisegundos | De trabajo | Momento |', '|---|---|---|---|')
  for (const hang of worst) lines.push(`| ${hang.screen} | ${hang.ms} | ${hang.cpu ?? '—'} | ${isFirstUse(hang) ? 'primer uso' : 'uso'} |`)
}
if (short.length || startup.length) {
  lines.push('', '| Pantalla | Milisegundos | Momento |', '|---|---|---|')
  for (const hang of [...startup, ...short].slice(0, 60)) lines.push(`| ${hang.screen} | ${hang.ms} | ${isStartup(hang) ? 'arranque' : 'uso'} |`)
}

if (informative) lines.unshift(...failures.splice(0).map(item => `- ⚠️ ${item}`))

publish(dir, 'bloqueos.json', informative ? 'Bloqueos (informativo)' : 'Bloqueos', lines, failures, { startupMs, actions, hangs })
