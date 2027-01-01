// Judges one stress group: leaked Openfy objects, retained windows and instances, memory growth,
// processor at rest and audio errors. Limits come from docs/.../estabilidad.md.
//   node memoria.mjs <output folder>
import { readdirSync, readFileSync } from 'node:fs'
import { basename, dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { cutWindows, json, jsonLines, publish, read } from './informe.mjs'

const dir = resolve(process.argv[2] ?? '.')
const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const failures = cutWindows(dir)
const lines = []
const MB = 1024 * 1024
const mb = bytes => `${(bytes / MB).toFixed(1)} MB`

// Every class declared by the app, to tell its objects apart from those of the system.
function classNames(folder, names = new Set()) {
  for (const entry of readdirSync(folder, { withFileTypes: true })) {
    const path = join(folder, entry.name)
    if (entry.isDirectory()) classNames(path, names)
    else if (entry.name.endsWith('.swift')) {
      for (const match of readFileSync(path, 'utf8').matchAll(/^\s*(?:@\w+(?:\([^)]*\))?\s+|public |private |fileprivate |final )*(?:class|actor) ([A-Z]\w*)/gm)) {
        if (!['func', 'var', 'let'].includes(match[1])) names.add(match[1])
      }
    }
  }
  return names
}
const ours = new Set([...classNames(join(root, 'ios', 'Openfy')), ...classNames(join(root, 'macos', 'Openfy'))])

const done = json(dir, 'done.json')
if (!done) failures.push('La sesión no terminó (falta done.json).')
const group = done?.group ?? basename(dir)

// A repetition that did nothing must not pass.
for (const note of done?.notes ?? []) {
  if (note === 'menu bar item not found') lines.push('- ⚠️ No se encontró el icono de la barra de menús.')
  else failures.push(`El recorrido no hizo su trabajo: ${note}.`)
}
if (done?.audioErrors) failures.push(`${done.audioErrors} errores de audio.`)
for (const [kind, count] of Object.entries(done?.aliveWindows ?? {})) {
  lines.push(`- Ventanas «${kind}» aún vivas tras cerrarlas: ${count}`)
  // AppKit may keep the very last closed window; a real retention grows with the iterations.
  if (count > 1) failures.push(`${count} ventanas «${kind}» no se liberaron.`)
}

// leaks
const expectsLeaks = process.env.LEAKS !== '0'
if (expectsLeaks && done && read(dir, 'leaks-end.txt') === null) failures.push('Falta el informe final de leaks.')
for (const name of ['mid', 'end', 'extra']) {
  const report = read(dir, `leaks-${name}.txt`)
  if (report === null) continue
  const total = report.match(/Process \d+: (\d+) leaks? for (\d+) total leaked bytes/)
  if (!total) {
    failures.push(`leaks no pudo inspeccionar la app (${name}).`)
    continue
  }
  const leaked = new Set()
  for (const match of report.matchAll(/<(?:\w+\.)*?([A-Z]\w*)(?=[ >])/g)) if (ours.has(match[1])) leaked.add(match[1])
  // Openfy types also leak inside generic system storage.
  for (const match of report.matchAll(/ROOT (?:LEAK|CYCLE): <[^\n]*?\bOpenfy\.((?:\w+\.)*\w+)/g)) leaked.add(match[1])
  lines.push(`- leaks ${name}: ${total[1]} fugas en total (${total[2]} bytes), ${leaked.size} clases de Openfy`)
  if (leaked.size) failures.push(`leaks (${name}) muestra objetos de Openfy: ${[...leaked].sort().join(', ')}.`)
}

// heap: instances that are still referenced but pile up.
function instances(name) {
  const counts = new Map()
  const report = read(dir, `heap-${name}.txt`)
  if (report === null) return null
  for (const match of report.matchAll(/^\s*(\d+)\s+\d+\s+[\d.]+\s+(.+?)\s{2,}\S+\s+(\S+)\s*$/gm)) {
    const [, count, type, binary] = match
    const short = type.split('<')[0].split('.').pop()
    if ((binary === 'Openfy' || type.startsWith('Openfy.')) && ours.has(short)) counts.set(short, Number(count))
  }
  return counts
}
// One tiny marker for each song shown: the library is its limit.
const perSong = new Set(['SongMarker'])
const warmHeap = instances('warm')
const endHeap = instances('extra') ?? instances('end')
const grown = []
if (warmHeap && endHeap) {
  for (const [type, count] of endHeap) {
    const growth = count - (warmHeap.get(type) ?? 0)
    if (growth > 0) grown.push({ type, before: warmHeap.get(type) ?? 0, after: count })
    if (growth > 5 && !perSong.has(type) && group !== 'larga' && group !== 'acelerada') failures.push(`${type} creció de ${warmHeap.get(type) ?? 0} a ${count} objetos.`)
  }
  for (const item of grown) lines.push(`- heap: ${item.type} ${item.before} → ${item.after}`)
}

// Memory
const at = (name, folder = dir) => json(folder, `checkpoint-${name}`)?.memory
const total = sample => sample.appBytes + sample.webKitBytes
// MallocStackLogging keeps its records inside the app: the footprint includes them and vmmap tells them apart.
const units = { K: 1024, M: MB, G: 1024 * MB }
// Dirty plus compressed pages: both count in the footprint.
const toolBytes = (name, folder = dir) => {
  const sizes = read(folder, `regiones-${name}.txt`)
    ?.match(/^Performance tool data +\S+ +\S+ +([\d.]+)([KMG]) +([\d.]+)([KMG])/m)
  return sizes ? Number(sizes[1]) * units[sizes[2]] + Number(sizes[3]) * units[sizes[4]] : 0
}
// The frames of the animated background: the system keeps or drops the last one of a still layer as it likes. They are
// not growth, but they have their own limit because a pile of them would be.
const frames = (name, folder = dir) => [...(read(folder, `graficos-${name}.txt`) ?? '')
  .matchAll(/^IOSurface .*\[ *\S+ +\S+ +([\d.]+)([KMG]) +([\d.]+)([KMG])\].*'CAMetalLayer Display Drawable'/gm)]
  .map(match => Number(match[1]) * units[match[2]] + Number(match[3]) * units[match[4]])
const layers = name => Number((read(dir, `heap-${name}.txt`) ?? '').match(/^\s*(\d+)\s+\d+\s+[\d.]+\s+CAMetalLayer\s/m)?.[1] ?? 1)
for (const name of ['warm', 'mid', 'end', 'extra']) {
  const count = frames(name).length
  if (count) lines.push(`- Fotogramas del fondo animado (${name}): ${count}, ${mb(frames(name).reduce((sum, size) => sum + size, 0))}`)
  // Metal gives each layer three at most.
  if (count > 3 * layers(name)) failures.push(`${count} fotogramas del fondo animado sin soltar (${name}).`)
}
const own = (name, folder = dir) => {
  const sample = at(name, folder)
  return sample && { ...sample, appBytes: sample.appBytes - toolBytes(name, folder) - frames(name, folder).reduce((sum, size) => sum + size, 0) }
}
// The twin repeats the system controls of this group in a plain window: what it keeps growing is not Openfy's. Only a
// steady growth is discounted, so the smaller of its two stretches counts. The 5 % limits discount it once per stretch
// since the reference, and never more than the twin itself grew since its own. The app
// and WebKit are compared apart, and neither gives more than what grew there: the twin of one never hides the other.
const twinDir = join(dir, 'gemelo')
const steady = { appBytes: 0, webKitBytes: 0 }
const sinceWarm = { end: { appBytes: 0, webKitBytes: 0 }, extra: { appBytes: 0, webKitBytes: 0 } }
const parts = Object.keys(steady)
const discount = (from, to, limit = steady) => !from || !to ? 0
  : parts.reduce((sum, part) => sum + Math.min(limit[part], Math.max(0, to[part] - from[part])), 0)
if (process.env.GEMELO === '1') {
  const twinDone = json(twinDir, 'done.json')
  const [first, middle, last, more] = ['warm', 'mid', 'end', 'extra'].map(name => own(name, twinDir))
  if (!twinDone || twinDone.notes?.length || !middle || !last || !more) {
    failures.push(`La ventana de control no terminó su recorrido${twinDone?.notes?.length ? ` (${twinDone.notes.join(', ')})` : ''}.`)
  } else {
    for (const part of parts) steady[part] = Math.max(0, Math.min(last[part] - middle[part], more[part] - last[part]))
    for (const [name, sample, stretches] of [['end', last, 2], ['extra', more, 3]]) {
      for (const part of parts) sinceWarm[name][part] = first ? Math.max(0, Math.min(steady[part] * stretches, sample[part] - first[part])) : 0
    }
    lines.push(`- Control con los mismos elementos de Apple: ${mb(total(middle))} → ${mb(total(last))} → ${mb(total(more))}; se descuentan hasta ${mb(steady.appBytes)} de la app y ${mb(steady.webKitBytes)} de WebKit por tramo.`)
  }
}
const warm = own('warm')
const mid = own('mid')
const end = own('end')
const extra = own('extra')
const samples = jsonLines(dir, 'memory.jsonl')
// WebKit sometimes keeps one idle process after its page closes. Whether it was there when the reference was taken is
// chance, so a reference without it gets what that process took when it first settled: only its later growth counts.
const IDLE_PROCESS = 16 * MB
const SINGLE_JUMP = 3 * MB
const FLAT = 0.5 * MB
// MB per hour in a long session. Five hours on the CI virtual machine measured 1.46, mostly graphics memory of unknown origin.
const HOURLY_GROWTH = 2
for (const [before, after] of [[mid, end], [end, extra], [warm, end], [warm, extra]]) {
  if (!before || !after || before.webKitProcesses !== 0 || after.webKitProcesses !== 1) continue
  const alone = samples.filter(item => item.at > before.at && item.at <= after.at)
  const since = alone.findLastIndex(item => item.webKitProcesses === 0) + 1
  const settled = alone.slice(since).filter(item => item.webKitProcesses === 1).slice(0, 5).map(item => item.webKitBytes).sort((a, b) => a - b)
  const bytes = settled[Math.floor(settled.length / 2)] ?? 0
  if (!bytes || bytes > IDLE_PROCESS) continue
  before.webKitBytes = bytes
  lines.push(`- Un proceso de WebKit en espera desde después de la referencia: ${mb(bytes)}`)
}
if (warm && end) {
  lines.push('', '| Momento | App | WebKit | Total |', '|---|---|---|---|')
  for (const [label, sample] of [['Calentamiento', warm], ['Mitad', mid], ['Final', end], ['Tramo adicional', extra]]) {
    if (sample) lines.push(`| ${label} | ${mb(sample.appBytes)} | ${mb(sample.webKitBytes)} (${sample.webKitProcesses}) | ${mb(total(sample))} |`)
  }
  if (group === 'larga') {
    // Least squares after the first half hour. The control window opens after the end and is not part of the session.
    const points = samples.filter(item => item.at >= warm.at + 30 * 60_000 && item.at <= end.at)
      .map(item => [(item.at - warm.at) / 3_600_000, total(item) / MB])
    if (points.length < 60) failures.push('La sesión larga no tiene muestras después de la primera media hora.')
    else {
      const meanX = points.reduce((sum, [x]) => sum + x, 0) / points.length
      const meanY = points.reduce((sum, [, y]) => sum + y, 0) / points.length
      const slope = points.reduce((sum, [x, y]) => sum + (x - meanX) * (y - meanY), 0)
        / points.reduce((sum, [x]) => sum + (x - meanX) ** 2, 0)
      lines.push('', `Pendiente tras la primera media hora: ${slope.toFixed(2)} MB/h (límite ${HOURLY_GROWTH}).`)
      if (slope >= HOURLY_GROWTH) failures.push(`La memoria sube ${slope.toFixed(2)} MB por hora.`)
    }
  } else if (group !== 'reposo' && group !== 'bloqueos' && group !== 'corto' && group !== 'control') {
    const beyond = [discount(warm, end, sinceWarm.end), discount(warm, extra, sinceWarm.extra)]
    if (beyond[0] || beyond[1]) lines.push('', `Descontado del tope del 5 %: ${mb(beyond[0])} al final y ${mb(beyond[1])} en el tramo adicional.`)
    if (total(end) - beyond[0] > total(warm) * 1.05) failures.push(`La memoria final supera en más del 5 % a la del calentamiento (${mb(total(warm))} → ${mb(total(end))}).`)
    if (extra && total(extra) - beyond[1] > total(warm) * 1.05) failures.push(`La memoria del tramo adicional supera en más del 5 % a la del calentamiento (${mb(total(warm))} → ${mb(total(extra))}).`)
    // 1 % of noise allowed. A single jump of up to 3 MB that then stays flat is a warning, not a trend: the memory of a
    // trend also rises in the additional stretch, which runs as many repetitions as the second half. Measured jumps moved
    // 0.1 MB there at most, and real growth 2.8 MB at least.
    const second = discount(mid, end)
    const third = discount(end, extra)
    if (mid && group !== 'acelerada' && total(end) - second > total(mid) * 1.01) {
      const change = `${mb(total(mid))} → ${mb(total(end))}`
      const jump = total(end) - second - total(mid)
      const after = extra ? total(extra) - third - total(end) : 0
      const settled = after <= FLAT || (after <= total(end) * 0.01 && jump + after <= total(mid) * 0.02)
      if (!extra) failures.push(`La memoria sigue subiendo en la segunda mitad (${change}).`)
      else if (!settled) failures.push(`La memoria sigue subiendo en la segunda mitad y en el tramo adicional (${change} → ${mb(total(extra))}).`)
      else if (jump > SINGLE_JUMP) failures.push(`La memoria dio un salto de más de 3 MB en la segunda mitad (${change} → ${mb(total(extra))}).`)
      else lines.push(`- ⚠️ La memoria subió una vez en la segunda mitad (${change}) y no siguió en el tramo adicional (${mb(total(extra))}).`)
    } else if (extra && total(extra) - third > total(end) * 1.01 && total(extra) - second - third > total(mid ?? end) * 1.02) failures.push(`La memoria sube en el tramo adicional (${mb(total(end))} → ${mb(total(extra))}).`)
  }
} else if (done && group !== 'corto') {
  failures.push('Faltan las medidas de memoria.')
}

// Processor at rest
const seconds = text => (text ?? '').trim().split(':').reduce((sum, part) => sum * 60 + Number(part), 0)
if (group === 'reposo') {
  const from = json(dir, 'idle-start')?.atMs
  const to = json(dir, 'idle-end')?.atMs
  const before = read(dir, 'cpu-start')
  const after = read(dir, 'cpu-end')
  if (!from || !to || before === null || after === null) failures.push('No se midió el procesador en reposo.')
  else {
    const percent = (seconds(after) - seconds(before)) / ((to - from) / 1_000) * 100
    lines.push('', `Procesador en reposo: ${percent.toFixed(2)} % (límite 1 %).`)
    if (percent >= 1) failures.push(`El procesador en reposo es ${percent.toFixed(2)} %.`)
  }
}

// Sanitizer reports of the app itself.
const log = read(dir, 'app.log') ?? ''
const reports = log.split('\n').filter(line => /ERROR: (AddressSanitizer|LeakSanitizer)|WARNING: ThreadSanitizer|runtime error:/.test(line))
if (reports.length) failures.push(`${reports.length} avisos de sanitizers en app.log: ${reports[0].slice(0, 200)}`)

// The peak of every ten samples is enough to draw the curve elsewhere.
const curve = []
for (let index = 0; index < samples.length; index += 10) curve.push(Math.max(...samples.slice(index, index + 10).map(total)))
if (curve.length) lines.push('', `Pico observado: ${mb(Math.max(...curve))} en ${samples.length} muestras.`)

publish(dir, 'memoria.json', `Memoria · ${group}`, lines, failures, {
  group, warm, mid, end, extra, controlBytes: steady.appBytes + steady.webKitBytes, grown, curveBytes: curve, aliveWindows: done?.aliveWindows ?? {}
})
