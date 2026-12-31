// Trims the screen recording to the walkthrough, normalizes it to 30 fps H.264 and checks that it is usable:
// it opens, lasts what pasos.json says (±1 s), is not black and carries its step marks.
//   node video.mjs <folder> <video id>
//   node video.mjs --lado-a-lado <left.mp4> <right.mp4> <output.mp4>
import { execFileSync, spawnSync } from 'node:child_process'
import { existsSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { cutWindows, json, longBlocks, publish, read } from './informe.mjs'

const encode = ['-c:v', 'libx264', '-preset', 'veryfast', '-crf', '23', '-pix_fmt', 'yuv420p', '-an', '-movflags', '+faststart']
const probe = (path, entries) => execFileSync('ffprobe', ['-v', 'error', '-select_streams', 'v:0', '-show_entries', entries,
  '-of', 'json', path], { encoding: 'utf8' })

if (process.argv[2] === '--lado-a-lado') {
  const [left, right, output] = process.argv.slice(3)
  // Both recordings share the clock: they are trimmed from the same first step.
  execFileSync('ffmpeg', ['-v', 'error', '-y', '-i', left, '-i', right, '-filter_complex',
    '[0:v]scale=-2:900,fps=30[a];[1:v]scale=-2:900,fps=30[b];[a][b]hstack=shortest=0', ...encode, output], { stdio: 'inherit' })
  process.exit(0)
}

const dir = resolve(process.argv[2])
const video = process.argv[3]
const failures = [...cutWindows(dir), ...longBlocks(dir)]
const lines = []
const report = json(dir, 'pasos.json')
const raw = join(dir, 'raw.mov')
const output = join(dir, `${video}.mp4`)
let duration = null

if (!report?.steps?.length) failures.push('No hay marcas de paso.')
if (!existsSync(raw)) failures.push('No se grabó el vídeo.')
if (report?.steps?.length && existsSync(raw)) {
  const recordStart = Number(read(dir, 'record-start'))
  if (!report.endedAtMs) failures.push('El recorrido no llegó al final.')
  const endMs = report.endedAtMs ?? report.startedAtMs + (report.steps.at(-1).seconds + 3) * 1_000
  const from = Math.max(0, (report.startedAtMs - recordStart) / 1_000 - 1)
  const length = (endMs - report.startedAtMs) / 1_000 + 2
  const width = JSON.parse(probe(raw, 'stream=width')).streams[0].width
  const filters = ['fps=30', 'tpad=stop_mode=clone:stop_duration=30', `trim=start=${from}:duration=${length}`, 'setpts=PTS-STARTPTS']
  // Full screen walkthroughs keep the whole display; the others only the 1440×900 window.
  if (!['V07', 'V08', 'V09'].includes(video) && report.window.w > 0 && report.screen.w > 0) {
    const scale = width / report.screen.w
    const even = value => Math.floor(value * scale / 2) * 2
    filters.push(`crop=${even(report.window.w)}:${even(report.window.h)}:${even(Math.max(0, report.window.x))}:${even(Math.max(0, report.window.y))}`)
  }
  filters.push("scale='min(1440,iw)':-2")
  const result = spawnSync('ffmpeg', ['-v', 'error', '-y', '-i', raw, '-vf', filters.join(','), ...encode, output], { encoding: 'utf8' })
  if (result.status !== 0) failures.push(`ffmpeg no pudo convertir el vídeo: ${result.stderr?.slice(-300)}`)
  else {
    duration = Number(JSON.parse(probe(output, 'stream=duration')).streams[0].duration)
    lines.push(`- Duración: ${duration.toFixed(1)} s (esperada ${length.toFixed(1)})`)
    if (Math.abs(duration - length) > 1) failures.push(`El vídeo dura ${duration.toFixed(1)} s y pasos.json indica ${length.toFixed(1)}.`)
    const black = spawnSync('ffmpeg', ['-i', output, '-vf', 'blackdetect=d=0.5:pix_th=0.05', '-f', 'null', '-'], { encoding: 'utf8' })
    const dark = [...(black.stderr ?? '').matchAll(/black_duration:([\d.]+)/g)].reduce((sum, match) => sum + Number(match[1]), 0)
    if (dark > duration * 0.5) failures.push(`El vídeo está en negro ${dark.toFixed(1)} s.`)
  }
}
for (const step of report?.steps ?? []) {
  lines.push(`- ${step.failed ? '❌' : '·'} paso ${step.step} (${step.seconds.toFixed(1)} s): ${step.action}`)
  if (step.failed) failures.push(`Paso ${step.step} fallido: ${step.action} (esperado: ${step.expect}).`)
}

publish(dir, 'video.json', `Vídeo ${video}`, lines, failures, { video, duration })
