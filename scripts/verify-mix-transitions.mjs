import { spawn } from 'node:child_process'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import ffmpegPath from 'ffmpeg-static'
import { createJiti } from 'jiti'

const jiti = createJiti(import.meta.url)
const { analyzeAudioFileForMix } = await jiti.import('../server/utils/mix-scan.ts')
const { camelotDistance, computeTransitionPlan, equalPowerGains, parseCamelot } = await jiti.import('../shared/utils/mix-analysis.ts')

function assert(condition, message) {
  if (!condition) throw new Error(message)
}

function synthesizeTrack(outputPath, { bpm, durationSec, fadeOutAtSec, fadeInDurationSec }) {
  const period = 60 / bpm
  // Synthesize an A-minor chord (A3, C4, E4, A4) with a clear 80 Hz kick + 1200 Hz transient pulse at exact BPM.
  const pulse = `(0.55*exp(-22*mod(t,${period}))*sin(2*PI*80*t)+0.15*exp(-90*mod(t,${period}))*sin(2*PI*1200*t))`
  const chord = `0.12*(sin(2*PI*220*t)+sin(2*PI*261.63*t)+sin(2*PI*329.63*t)+0.7*sin(2*PI*440*t))`
  const expr = `${pulse}+${chord}`
  const filters = []
  if (fadeInDurationSec > 0) filters.push(`afade=t=in:st=0:d=${fadeInDurationSec}`)
  if (fadeOutAtSec > 0 && fadeOutAtSec < durationSec) {
    filters.push(`afade=t=out:st=${fadeOutAtSec}:d=${durationSec - fadeOutAtSec}`)
  }

  const args = [
    '-hide_banner', '-loglevel', 'error', '-y',
    '-f', 'lavfi', '-i', `aevalsrc='${expr}':s=22050:d=${durationSec}`,
    ...(filters.length ? ['-af', filters.join(',')] : []),
    '-c:a', 'pcm_s16le', outputPath,
  ]

  return new Promise((resolve, reject) => {
    const child = spawn(process.env.OPENFY_FFMPEG || ffmpegPath || 'ffmpeg', args, {
      windowsHide: true,
      stdio: ['ignore', 'ignore', 'pipe'],
    })
    let stderr = ''
    child.stderr?.on('data', chunk => { stderr += chunk.toString() })
    child.on('error', reject)
    child.on('close', code => {
      if (code === 0) resolve()
      else reject(new Error(`FFmpeg synthesis failed (exit ${code}): ${stderr}`))
    })
  })
}

const tempDir = await mkdtemp(join(tmpdir(), 'openfy-mix-verify-'))
try {
  const trackAPath = join(tempDir, 'track-a-120bpm-8A.wav')
  const trackBPath = join(tempDir, 'track-b-124bpm-8A.wav')
  const durationSec = 24

  await synthesizeTrack(trackAPath, { bpm: 120, durationSec, fadeInDurationSec: 0, fadeOutAtSec: 22 })
  await synthesizeTrack(trackBPath, { bpm: 124, durationSec, fadeInDurationSec: 1.5, fadeOutAtSec: 0 })

  const analysisA = await analyzeAudioFileForMix(trackAPath)
  const analysisB = await analyzeAudioFileForMix(trackBPath)

  assert(analysisA !== null, 'Track A analysis returned null')
  assert(analysisB !== null, 'Track B analysis returned null')

  console.log('Track A (target 120 BPM, 8A):', analysisA)
  console.log('Track B (target 124 BPM, 8A):', analysisB)

  assert(Math.abs(analysisA.bpm - 120) <= 2, `Track A BPM ${analysisA.bpm} outside 120 ± 2`)
  assert(Math.abs(analysisB.bpm - 124) <= 2, `Track B BPM ${analysisB.bpm} outside 124 ± 2`)

  assert(parseCamelot(analysisA.camelot) !== null, `Invalid Track A Camelot: ${analysisA.camelot}`)
  assert(parseCamelot(analysisB.camelot) !== null, `Invalid Track B Camelot: ${analysisB.camelot}`)

  const distA = camelotDistance(analysisA.camelot, '8A')
  const distB = camelotDistance(analysisB.camelot, '8A')
  const pairDist = camelotDistance(analysisA.camelot, analysisB.camelot)
  assert(distA !== null && distA <= 1, `Track A Camelot ${analysisA.camelot} incompatible with 8A (distance=${distA})`)
  assert(distB !== null && distB <= 1, `Track B Camelot ${analysisB.camelot} incompatible with 8A (distance=${distB})`)
  assert(pairDist !== null && pairDist <= 1, `Track A (${analysisA.camelot}) and Track B (${analysisB.camelot}) incompatible (distance=${pairDist})`)

  assert(Number.isInteger(analysisA.introPeakMs) && analysisA.introPeakMs >= (analysisA.introEndMs ?? 0), `Invalid Track A introPeakMs: ${analysisA.introPeakMs}`)
  assert(Number.isInteger(analysisA.outroFadeStartMs) && analysisA.outroFadeStartMs <= (analysisA.outroStartMs ?? durationSec * 1000), `Invalid Track A outroFadeStartMs: ${analysisA.outroFadeStartMs}`)
  assert(Number.isInteger(analysisB.introPeakMs) && analysisB.introPeakMs >= (analysisB.introEndMs ?? 0), `Invalid Track B introPeakMs: ${analysisB.introPeakMs}`)
  assert(Number.isInteger(analysisB.outroFadeStartMs) && analysisB.outroFadeStartMs <= (analysisB.outroStartMs ?? durationSec * 1000), `Invalid Track B outroFadeStartMs: ${analysisB.outroFadeStartMs}`)

  const plan = computeTransitionPlan(
    { durationSec, analysis: analysisA },
    { durationSec, analysis: analysisB },
    { mode: 'automix', crossfadeSeconds: 6 },
  )
  console.log('Manual transition plan:', plan)

  assert(plan.kind === 'beatmatch', `Expected plan.kind === 'beatmatch', got '${plan.kind}'`)
  assert(plan.bassSwap === true, `Expected plan.bassSwap === true, got ${plan.bassSwap}`)
  assert(plan.durationSec >= 2 && plan.durationSec <= 6, `Unexpected plan.durationSec: ${plan.durationSec}`)
  assert(plan.initialPlaybackRate > 0.92 && plan.initialPlaybackRate < 1.08, `Unexpected initialPlaybackRate: ${plan.initialPlaybackRate}`)
  assert(plan.outCurvePower === 1 && plan.inCurvePower === 1, `Expected manual powers=1, got (${plan.outCurvePower}, ${plan.inCurvePower})`)

  const smartPlan = computeTransitionPlan(
    { durationSec, analysis: analysisA },
    { durationSec, analysis: analysisB },
    { mode: 'automix', crossfadeSeconds: 6, smartDuration: true },
  )
  console.log('Smart transition plan:', smartPlan)
  assert(smartPlan.kind === 'beatmatch', `Expected smartPlan.kind === 'beatmatch', got '${smartPlan.kind}'`)
  assert(smartPlan.bassSwap === true, `Expected smartPlan.bassSwap === true`)
  assert(smartPlan.outCurvePower >= 0.85 && smartPlan.outCurvePower <= 1.25, `Unexpected outCurvePower: ${smartPlan.outCurvePower}`)
  assert(smartPlan.inCurvePower >= 0.82 && smartPlan.inCurvePower <= 1.25, `Unexpected inCurvePower: ${smartPlan.inCurvePower}`)

  for (const progress of [0, 0.15, 0.35, 0.5, 0.65, 0.85, 1]) {
    const { outGain, inGain } = equalPowerGains(progress)
    const powerSum = outGain * outGain + inGain * inGain
    assert(Math.abs(powerSum - 1.0) < 1e-6, `Equal power violation at t=${progress}: out^2 + in^2 = ${powerSum}`)

    const curved = equalPowerGains(progress, smartPlan.outCurvePower, smartPlan.inCurvePower)
    assert(Number.isFinite(curved.outGain) && curved.outGain >= 0 && curved.outGain <= 1, `Invalid curved outGain at t=${progress}: ${curved.outGain}`)
    assert(Number.isFinite(curved.inGain) && curved.inGain >= 0 && curved.inGain <= 1, `Invalid curved inGain at t=${progress}: ${curved.inGain}`)
  }

  console.log('PASS: Mix analyzer & AutoMix transition verification succeeded.')
} catch (error) {
  console.error('FAIL:', error instanceof Error ? error.stack || error.message : String(error))
  process.exitCode = 1
} finally {
  await rm(tempDir, { recursive: true, force: true })
}
