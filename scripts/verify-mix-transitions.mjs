// Analyzes eight songs with a known beat grid, plans all 56 ordered pairs and measures the resulting mixes against
// docs/superpowers/specs/2026-12-24-automix-fundamentos-design.md, section 3. Needs no server and no personal library.
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createJiti } from 'jiti'

const jiti = createJiti(import.meta.url)
const { analyzeAudioFileForMix } = await jiti.import('../server/utils/mix-scan.ts')
const { computeTransitionPlan, ENDING_SAMPLE_MS, EndingWatch, equalPowerGains, watchedEndingPlan } = await jiti.import('../shared/utils/mix-analysis.ts')
const { synthesizeSong } = await jiti.import('../tests/helpers/mix-songs.ts')

const RATE = 22050
const SONGS = [
  { name: 'seco-124', bpm: 124.02, first: 0.31, style: 'club', seed: 3, durationSec: 96 },
  { name: 'fundido-largo-121', bpm: 121.37, first: 0.8, style: 'club', seed: 4, durationSec: 110, fadeFrom: 90 },
  { name: 'fundido-corto-118', bpm: 118.05, first: 0.1, style: 'minor', seed: 5, durationSec: 100, fadeFrom: 95 },
  { name: 'silencio-final-126', bpm: 126.4, first: 0.5, style: 'club', seed: 6, durationSec: 92, silence: 4 },
  { name: 'grupo-97', bpm: 97.83, first: 1.2, style: 'rock', seed: 7, durationSec: 104, drift: 0.003 },
  { name: 'grupo-fundido-101', bpm: 101.2, first: 0.7, style: 'rock', seed: 8, durationSec: 108, fadeFrom: 94 },
  { name: 'balada-81', bpm: 81.3, first: 0.4, style: 'minor', seed: 9, durationSec: 100 },
  { name: 'vals-120', bpm: 120, first: 0.4, style: 'rock', beatsPerBar: 3, seed: 10, durationSec: 96 },
]

function wav(pcm) {
  const data = Buffer.alloc(44 + pcm.length * 2)
  data.write('RIFF', 0); data.writeUInt32LE(36 + pcm.length * 2, 4); data.write('WAVEfmt ', 8)
  data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22)
  data.writeUInt32LE(RATE, 24); data.writeUInt32LE(RATE * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34)
  data.write('data', 36); data.writeUInt32LE(pcm.length * 2, 40)
  for (let i = 0; i < pcm.length; i++) data.writeInt16LE(Math.round(Math.max(-1, Math.min(1, pcm[i])) * 32767), 44 + i * 2)
  return data
}

/** Level of `seconds` around a moment, in dB. */
function level(pcm, center, seconds) {
  const from = Math.max(0, Math.round((center - seconds / 2) * RATE)), to = Math.min(pcm.length, Math.round((center + seconds / 2) * RATE))
  let sum = 0
  for (let i = from; i < to; i++) sum += pcm[i] * pcm[i]
  return 10 * Math.log10(Math.max(1e-10, sum / Math.max(1, to - from)))
}
function normalLevel(pcm) {
  const levels = []
  for (let t = 0.5; t < pcm.length / RATE; t += 0.5) levels.push(level(pcm, t, 1))
  return levels.sort((a, b) => a - b)[Math.floor(levels.length * 0.7)]
}
const nearest = (list, at) => list.reduce((best, value) => Math.abs(value - at) < Math.abs(best - at) ? value : best, Infinity)
const db = gain => 20 * Math.log10(Math.max(1e-5, gain))

/** Measures the mix with the real beats of both songs, never with the analyzed ones. */
function measure(out, into, plan) {
  const start = plan.outgoingStartSec, duration = plan.durationSec
  let both = 0, steps = 0
  for (let t = 0.1; t < duration; t += 0.2, steps++) {
    const { outGain, inGain } = equalPowerGains(t / duration, plan.outCurvePower, plan.inCurvePower, plan.outHold)
    const leaving = level(out.pcm, start + t, 0.6) - out.normal + db(outGain)
    const entering = level(into.pcm, plan.incomingStartSec + t * plan.initialPlaybackRate, 0.6) - into.normal + db(inGain)
    if (leaving > -20 && entering > -20) both++
  }
  const result = { startDb: level(out.pcm, start, 1) - out.normal, both: both / Math.max(1, steps) }
  if (plan.kind !== 'beatmatch') return result
  const entered = into.beats.map(beat => start + (beat - plan.incomingStartSec) / plan.initialPlaybackRate)
  const outBeat = 60 / out.spec.bpm, inBeat = 60 / into.spec.bpm / plan.initialPlaybackRate
  // The slower pulse is compared against the faster one, so half and double tempo also count.
  const [slow, fast] = inBeat > outBeat * 1.4 ? [entered, out.beats] : [out.beats, entered]
  const inMix = slow.filter(beat => beat >= start - 0.05 && beat <= start + duration - 0.05)
  result.beatMs = Math.max(...inMix.map(beat => Math.abs(nearest(fast, beat) - beat))) * 1000
  const ones = (beats, perBar) => beats.filter((_, i) => i % perBar === 0)
  result.oneMs = Math.abs(nearest(ones(out.beats, 4), start) - nearest(ones(entered, 4), start)) * 1000
  return result
}

const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }
const directory = await mkdtemp(join(tmpdir(), 'openfy-mix-verify-'))
try {
  const songs = await Promise.all(SONGS.map(async (spec, i) => {
    const { pcm, beats } = synthesizeSong(spec)
    if (spec.silence) pcm.fill(0, pcm.length - spec.silence * RATE)
    const path = join(directory, `${i}.wav`)
    await writeFile(path, wav(pcm))
    const analysis = await analyzeAudioFileForMix(path)
    if (!analysis) throw new Error(`${spec.name}: no analysis`)
    return { spec, pcm, beats, analysis, normal: normalLevel(pcm) }
  }))

  const rows = []
  for (const smartDuration of [true, false]) for (const out of songs) for (const into of songs) {
    if (out === into) continue
    const plan = computeTransitionPlan(
      { durationSec: out.spec.durationSec, analysis: out.analysis }, { durationSec: into.spec.durationSec, analysis: into.analysis },
      { mode: 'automix', crossfadeSeconds: 6, smartDuration },
    )
    const mix = measure(out, into, plan), name = `${out.spec.name} -> ${into.spec.name}${smartDuration ? '' : ' (6 s)'}`
    rows.push({ mezcla: name, tipo: plan.kind, motivo: plan.reason, empieza: +plan.outgoingStartSec.toFixed(2), dura: +plan.durationSec.toFixed(2), 'saliente dB': +mix.startDb.toFixed(1), 'juntas %': Math.round(mix.both * 100), 'golpe ms': mix.beatMs === undefined ? '' : +mix.beatMs.toFixed(1), '1 ms': mix.oneMs === undefined ? '' : +mix.oneMs.toFixed(1) })
    check(plan.kind !== 'none', `${name}: no mix`)
    check(mix.startDb >= -6, `${name}: the outgoing song is already ${mix.startDb.toFixed(1)} dB down when the mix starts`)
    check(mix.both >= 0.6, `${name}: both songs are heard only ${Math.round(mix.both * 100)} % of the mix`)
    if (plan.kind === 'beatmatch') {
      check(mix.beatMs < 20, `${name}: beats ${mix.beatMs.toFixed(1)} ms apart`)
      check(mix.oneMs < 20, `${name}: first beats ${mix.oneMs.toFixed(1)} ms apart`)
      check(!out.spec.beatsPerBar && !into.spec.beatsPerBar, `${name}: beatmatched a waltz`)
    }
  }
  if (process.argv.includes('--all')) console.table(rows)
  const matched = rows.filter(row => row.tipo === 'beatmatch'), beatmatched = matched.length
  const worst = (list, key, pick) => pick(...list.map(row => row[key]))
  console.log(`${rows.length} mixes, ${beatmatched} beatmatched. Worst: beats ${worst(matched, 'golpe ms', Math.max)} ms, first beats ${worst(matched, '1 ms', Math.max)} ms, `
    + `outgoing at start ${worst(rows, 'saliente dB', Math.min)} dB, both heard ${worst(rows, 'juntas %', Math.min)} % (--all lists every mix)`)
  check(beatmatched >= 12, `only ${beatmatched} mixes were beatmatched`)

  // Without analysis: the ending watch has to bring the next song in before the silence.
  for (const out of songs) {
    const into = songs[0], duration = out.spec.durationSec
    let plan = computeTransitionPlan({ durationSec: duration }, { durationSec: into.spec.durationSec, analysis: into.analysis }, { mode: 'automix', crossfadeSeconds: 6, smartDuration: true })
    const watch = new EndingWatch(duration), step = ENDING_SAMPLE_MS / 1000
    let moved = false
    for (let t = step; t < plan.outgoingStartSec && !moved; t += step) {
      if (watch.sample(t, 10 ** (level(out.pcm, t - step / 2, step) / 20))) { plan = watchedEndingPlan(plan, t, duration); moved = true }
    }
    let quiet = 0, longest = 0
    for (let t = duration - 30; t < plan.outgoingStartSec + plan.durationSec; t += 0.1) {
      const progress = (t - plan.outgoingStartSec) / plan.durationSec
      const { outGain, inGain } = equalPowerGains(progress, plan.outCurvePower, plan.inCurvePower, plan.outHold)
      const heard = Math.max(level(out.pcm, t, 0.4) - out.normal + db(outGain), progress > 0 ? level(into.pcm, plan.incomingStartSec + t - plan.outgoingStartSec, 0.4) - into.normal + db(inGain) : -100)
      quiet = heard < -30 ? quiet + 0.1 : 0
      longest = Math.max(longest, quiet)
    }
    console.log(`sin analisis ${out.spec.name}: ${moved ? `adelantada a ${plan.outgoingStartSec.toFixed(1)}` : `normal en ${plan.outgoingStartSec.toFixed(1)}`} de ${duration} s, silencio mayor ${longest.toFixed(1)} s`)
    check(longest <= 2, `${out.spec.name} without analysis: ${longest.toFixed(1)} s of silence`)
  }
  if (failures.length) throw new Error(`${failures.length} checks failed:\n- ${failures.join('\n- ')}`)
  console.log('PASS: every mix is heard, on the beat and on the bar.')
} catch (error) {
  console.error('FAIL:', error instanceof Error ? error.message : String(error))
  process.exitCode = 1
} finally {
  await rm(directory, { recursive: true, force: true })
}
