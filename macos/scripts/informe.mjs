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

export function publish(dir, name, title, lines, failures, data) {
  const verdict = failures.length ? `**Falla** (${failures.length})` : '**Pasa**'
  const text = [`### ${title}: ${verdict}`, '', ...failures.map(item => `- ❌ ${item}`), ...lines, ''].join('\n')
  console.log(text)
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, text + '\n')
  writeFileSync(join(dir, name), JSON.stringify({ failures, ...data }, null, 2))
  process.exitCode = failures.length ? 1 : 0
}
