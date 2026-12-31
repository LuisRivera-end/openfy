// Shared by the measurement scripts: a readable summary on the run page and a JSON file next to the data.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

export const read = (dir, name) => (existsSync(join(dir, name)) ? readFileSync(join(dir, name), 'utf8') : null)

export const json = (dir, name) => {
  const text = read(dir, name)
  return text ? JSON.parse(text) : null
}

export const jsonLines = (dir, name) => (read(dir, name) ?? '')
  .split('\n').filter(Boolean)
  .flatMap(line => {
    try { return [JSON.parse(line)] } catch { return [] }
  })

// Windows that macOS still drew cut a second after entering or leaving full screen. A run can start the app several times.
export function cutWindows(dir) {
  const same = (a, b) => a.every((value, index) => Math.abs(value - b[index]) <= 1)
  const samples = jsonLines(dir, 'fullscreen.jsonl')
  return samples
    .filter((sample, index) => samples[index + 1]?.entry !== sample.entry || samples[index + 1].at - sample.at > 3_000)
    .filter(sample => !same(sample.window, sample.server) || (sample.full && !same(sample.window, sample.screen)))
    .map(sample => `«${sample.title}» se dibuja a ${sample.server.join('×')} y mide ${sample.window.join('×')} (pantalla ${sample.screen.join('×')}).`)
}

// The main thread went five seconds or more without attending the app: never acceptable, whatever the machine.
export const longBlocks = dir => jsonLines(dir, 'hangs.jsonl')
  .filter(hang => hang.level === 'block' && hang.ms >= 5_000)
  .map(hang => `La app no respondió durante ${(hang.ms / 1_000).toFixed(1)} s en ${hang.screen} (vueltas del bucle: ${hang.turns ?? 'sin dato'}).`)

export function publish(dir, name, title, lines, failures, data) {
  const verdict = failures.length ? `**Falla** (${failures.length})` : '**Pasa**'
  const text = [`### ${title}: ${verdict}`, '', ...failures.map(item => `- ❌ ${item}`), ...lines, ''].join('\n')
  console.log(text)
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, text + '\n')
  writeFileSync(join(dir, name), JSON.stringify({ failures, ...data }, null, 2))
  process.exitCode = failures.length ? 1 : 0
}
