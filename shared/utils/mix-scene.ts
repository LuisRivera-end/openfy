/**
 * Big Picture "Cruce" scene geometry while AutoMix/Crossfade mixes two songs.
 * Twins: desktop/Openfy.Core/MixScene.cs and android/app/src/main/java/app/openfy/android/ui/MixScene.kt,
 * pinned by tests/fixtures/mix-scene-contract.json.
 */

export const MIX_SCENE = {
  /** Shorter mixes keep the existing scene fade. */
  minPresentSeconds: 1.5,
  /** Enter and exit last min(cap, share of the mix) each. */
  maxPhaseSeconds: 1.0,
  phaseShare: 0.3,
  /** The pair is centred on the viewport, keeping at least 6% of its width on each side. */
  stageMargin: 0.06,
  /** The crossfader between the covers takes half a cover side, never less than 168 px. */
  bridgeShare: 0.5,
  bridgeMin: 168,
  /** A cover side is at most 66% of the stage height, and cover plus caption always fit the stage. */
  maxHeightShare: 0.66,
  /** Room under each cover for its title and artist, and the gap above them. */
  captionSpace: 76,
  captionGap: 18,
  /** A silent deck rests at 88% of the pair size and 55% opacity; a full one at 100%. */
  depthScale: 0.12,
  depthDim: 0.45,
  /** Largest bass pulse of the louder cover (the view scales by 1 + pulseScale * bass * gain). */
  pulseScale: 0.02,
  /** The incoming cover starts to arrive after a quarter of the enter phase, once the lyrics have left. */
  arriveShare: 0.25,
  /**
   * How far the incoming cover has grown back (see mixGrow) when the picture's title and mini progress
   * return under the slot, and when the lyrics return beside it.
   */
  infoLands: 0.98,
  lyricsLand: 0.997,
  veilOpacity: 0.30,
  beamAlpha: 0.12,
  /** Portrait (phone) pair: covers side by side, the crossfader full width underneath. */
  portraitPairGap: 18,
  portraitCaptionSpace: 50,
  portraitCaptionGap: 10,
  portraitBridgeGap: 28,
  portraitBridgeHeight: 128,
  portraitMaxHeightShare: 0.44,
  portraitFootRoom: 24,
} as const

export interface MixBox {
  x: number
  y: number
  width: number
  height: number
}

export interface MixSceneState {
  outgoing: MixBox
  outgoingOpacity: number
  incoming: MixBox
  incomingOpacity: number
  beams: number
  captions: number
  fader: number
  outgoingGain: number
  incomingGain: number
}

export interface MixSceneLayout {
  left: MixBox
  right: MixBox
  bridge: MixBox
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value))
}

function unit(t: number, from: number, to: number): number {
  return to <= from ? (t >= to ? 1 : 0) : clamp((t - from) / (to - from), 0, 1)
}

function mix(a: number, b: number, u: number): number {
  return a + (b - a) * u
}

function lerpBox(a: MixBox, b: MixBox, u: number): MixBox {
  return {
    x: mix(a.x, b.x, u),
    y: mix(a.y, b.y, u),
    width: mix(a.width, b.width, u),
    height: mix(a.height, b.height, u),
  }
}

function smoothStep(u: number): number {
  return u * u * (3 - 2 * u)
}

function easeOutCubic(u: number): number {
  return 1 - Math.pow(1 - u, 3)
}

function easeInCubic(u: number): number {
  return u * u * u
}

function easeInOutCubic(u: number): number {
  return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2
}

/** The box scaled by `k` about its centre. */
export function scaledBox(box: MixBox, k: number): MixBox {
  return {
    x: box.x + (box.width * (1 - k)) / 2,
    y: box.y + (box.height * (1 - k)) / 2,
    width: box.width * k,
    height: box.height * k,
  }
}

/** Length of the enter (and exit) phase for a mix of `durationSec`. */
export function mixPhaseSeconds(durationSec: number): number {
  return Number.isFinite(durationSec) && durationSec > 0
    ? Math.min(MIX_SCENE.maxPhaseSeconds, MIX_SCENE.phaseShare * durationSec)
    : 0
}

/** True when a mix of `durationSec` is long enough for the two-cover scene. */
export function mixPresents(durationSec: number): boolean {
  return Number.isFinite(durationSec) && durationSec >= MIX_SCENE.minPresentSeconds
}

/** Advance from the last presented frame. A null clock always presents the start first. */
export function mixStepClock(previous: number | null, estimate: number, duration: number, dt: number): number {
  if (previous === null || !mixPresents(duration) || !Number.isFinite(previous)) return 0
  const t = clamp(previous, 0, duration)
  if (!Number.isFinite(dt) || dt <= 0 || !Number.isFinite(estimate)) return t
  const clampedDt = Math.min(dt, 0.05)
  const phase = mixPhaseSeconds(duration)
  const exit = duration - phase
  const target = clamp(estimate, 0, duration)
  // Filter late reports without freezing a frame. A stalled estimate still stops us within 50 ms.
  const ceiling = clamp(target + 0.05, t, duration)
  // Recover larger delays only while the pair rests. Never spend that extra step in the exit.
  const speed = t < phase ? 1.6 : t < exit ? 3 : 1.35
  let step = clamp(clampedDt + 0.15 * (target - t - clampedDt), 0, speed * clampedDt)
  if (t < exit && t + step > exit) step = Math.min(step, 1.35 * clampedDt)
  // Sample the flat end of the cubic even on short mixes with a slow final frame.
  const settle = duration - 0.06 * 0.7 * phase
  const next = Math.min(ceiling, t + step)
  return t < settle && next >= duration ? settle : next
}

/**
 * The resting pair: two equal covers centred on a viewport of `viewportWidth` with the crossfader
 * between them, as large as the margins and `stage` allow; cover plus caption are centred in the stage.
 */
export function mixPair(stage: MixBox, viewportWidth: number): MixSceneLayout {
  const vw = Number.isFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : stage.x + stage.width
  const available = Math.max(0, vw * (1 - 2 * MIX_SCENE.stageMargin))
  let side = Math.min(
    Math.min(available / (2 + MIX_SCENE.bridgeShare), (available - MIX_SCENE.bridgeMin) / 2),
    Math.min(stage.height * MIX_SCENE.maxHeightShare, stage.height - MIX_SCENE.captionSpace),
  )
  side = Math.max(1, side)
  const gap = Math.max(MIX_SCENE.bridgeMin, side * MIX_SCENE.bridgeShare)
  const x = (vw - 2 * side - gap) / 2
  const y = stage.y + (stage.height - side - MIX_SCENE.captionSpace) / 2
  return {
    left: { x, y, width: side, height: side },
    right: { x: x + side + gap, y, width: side, height: side },
    bridge: { x: x + side, y, width: gap, height: side },
  }
}

/**
 * Portrait (phone) resting pair: two equal covers side by side centred on `viewportWidth` with
 * the crossfader full width underneath them, as large as the margins and `stage` allow.
 */
export function mixPortraitPair(stage: MixBox, viewportWidth: number): MixSceneLayout {
  const vw = Number.isFinite(viewportWidth) && viewportWidth > 0 ? viewportWidth : stage.x + stage.width
  const available = Math.max(0, vw * (1 - 2 * MIX_SCENE.stageMargin))
  const side = Math.max(
    1,
    Math.min(
      (available - MIX_SCENE.portraitPairGap) / 2,
      Math.min(
        stage.height * MIX_SCENE.portraitMaxHeightShare,
        stage.height
          - MIX_SCENE.portraitCaptionSpace
          - MIX_SCENE.portraitBridgeGap
          - MIX_SCENE.portraitBridgeHeight
          - MIX_SCENE.portraitFootRoom,
      ),
    ),
  )
  const pairW = 2 * side + MIX_SCENE.portraitPairGap
  const totalH = side + MIX_SCENE.portraitCaptionSpace + MIX_SCENE.portraitBridgeGap + MIX_SCENE.portraitBridgeHeight
  const x = (vw - pairW) / 2
  const y = stage.y + (stage.height - totalH) / 2
  return {
    left: { x, y, width: side, height: side },
    right: { x: x + side + MIX_SCENE.portraitPairGap, y, width: side, height: side },
    bridge: {
      x,
      y: y + side + MIX_SCENE.portraitCaptionSpace + MIX_SCENE.portraitBridgeGap,
      width: pairW,
      height: MIX_SCENE.portraitBridgeHeight,
    },
  }
}

/**
 * The scene at `elapsedSec` into a mix of `durationSec`. `slot`, `stage` and the result share
 * the viewport's coordinates; the incoming cover enters past its right edge (`viewportWidth`).
 */
export function mixFrame(
  elapsedSec: number,
  durationSec: number,
  slot: MixBox,
  stage: MixBox,
  viewportWidth: number,
): MixSceneState {
  return frameIn(mixPair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth)
}

/**
 * The portrait (phone) scene at `elapsedSec` into a mix of `durationSec`, using `mixPortraitPair`
 * for the resting covers.
 */
export function mixPortraitFrame(
  elapsedSec: number,
  durationSec: number,
  slot: MixBox,
  stage: MixBox,
  viewportWidth: number,
): MixSceneState {
  return frameIn(mixPortraitPair(stage, viewportWidth), elapsedSec, durationSec, slot, viewportWidth)
}

function frameIn(
  pair: MixSceneLayout,
  elapsedSec: number,
  durationSec: number,
  slot: MixBox,
  viewportWidth: number,
): MixSceneState {
  if (!Number.isFinite(durationSec) || durationSec <= 0) {
    return {
      outgoing: slot,
      outgoingOpacity: 0,
      incoming: slot,
      incomingOpacity: 1,
      beams: 0,
      captions: 0,
      fader: 1,
      outgoingGain: 0,
      incomingGain: 1,
    }
  }

  const d = durationSec
  const t = Number.isFinite(elapsedSec) ? clamp(elapsedSec, 0, d) : 0
  const e = mixPhaseSeconds(d)
  const x = e
  const { left, right } = pair

  const angle = (t / d) * Math.PI / 2
  const outGain = Math.cos(angle)
  const inGain = Math.sin(angle)
  const restOut = scaledBox(left, mixDepth(outGain))
  const restIn = scaledBox(right, mixDepth(inGain))
  const outDim = mixDim(outGain)
  const inDim = mixDim(inGain)

  let outgoing: MixBox
  let outgoingOpacity: number
  const exitStart = d - x
  const outEnd = d - 0.3 * x
  if (t <= 0.7 * e) {
    const u = easeOutCubic(unit(t, 0, 0.7 * e))
    outgoing = lerpBox(slot, restOut, u)
    outgoingOpacity = mix(1, outDim, u)
  } else if (t < exitStart) {
    outgoing = restOut
    outgoingOpacity = outDim
  } else {
    // A short drift to the left while it fades: a full trip off-screen reads as a cut.
    const drift = unit(t, exitStart, outEnd)
    const u = easeInCubic(drift)
    const shrunk = scaledBox(restOut, 1 - 0.08 * u)
    outgoing = { ...shrunk, x: shrunk.x - 0.35 * restOut.width * u }
    outgoingOpacity = outDim * (1 - smoothStep(drift))
  }

  let incoming: MixBox
  let incomingOpacity: number
  const growStart = d - 0.7 * x
  if (t < growStart) {
    const offRight: MixBox = { ...restIn, x: Math.max(viewportWidth, restIn.x + restIn.width) }
    incoming = lerpBox(offRight, restIn, easeOutCubic(unit(t, MIX_SCENE.arriveShare * e, e)))
    incomingOpacity = inDim * smoothStep(unit(t, MIX_SCENE.arriveShare * e, 0.8 * e))
  } else {
    const u = mixGrow(t, d)
    incoming = lerpBox(restIn, slot, u)
    incomingOpacity = mix(inDim, 1, u)
  }

  const beams = e > 0 ? clamp(Math.min(t / e, (d - t) / x), 0, 1) : 0
  const captions = e > 0 ? clamp(Math.min((t - 0.4 * e) / (0.6 * e), (growStart - t) / (0.3 * x)), 0, 1) : 0
  return {
    outgoing,
    outgoingOpacity,
    incoming,
    incomingOpacity,
    beams: smoothStep(beams),
    captions,
    fader: unit(t, 0, exitStart),
    outgoingGain: outGain,
    incomingGain: inGain,
  }
}

/**
 * Progress (0..1, eased) of the incoming cover's way back to the slot at `elapsedSec`:
 * 0 while the pair rests, 1 when it lands.
 */
export function mixGrow(elapsedSec: number, durationSec: number): number {
  if (!Number.isFinite(durationSec) || durationSec <= 0 || !Number.isFinite(elapsedSec)) return 0
  return easeInOutCubic(unit(elapsedSec, durationSec - 0.7 * mixPhaseSeconds(durationSec), durationSec))
}

/** Relative size of a resting cover whose deck plays at `gain`. */
export function mixDepth(gain: number): number {
  return 1 - MIX_SCENE.depthScale * (1 - clamp(gain, 0, 1))
}

/** Opacity of a resting cover whose deck plays at `gain`. */
export function mixDim(gain: number): number {
  return 1 - MIX_SCENE.depthDim * (1 - clamp(gain, 0, 1))
}

export interface MixTrackMeta {
  bpm?: number | null
  camelot?: string | null
}

export interface MixDescribeInput {
  mode: 'automix' | 'crossfade'
  durationSec: number
  planKind?: string | null
  outgoing?: MixTrackMeta | null
  incoming?: MixTrackMeta | null
}

export type MixDescribeFigure =
  | { kind: 'seconds' }
  | { kind: 'bpm'; from: number; to: number }

export type MixDescribeNote =
  | { kind: 'crossfade' }
  | { kind: 'automix' }
  | { kind: 'tempoSync' }
  | { kind: 'key'; key: string }
  | { kind: 'keyChange'; from: string; to: string }

export interface MixDescription {
  label: 'automix' | 'crossfade'
  figure: MixDescribeFigure
  note: MixDescribeNote
  countdown: boolean
}

/** Format mix seconds clamped at 0 with one decimal and a dot ("8.6"). */
export function mixSeconds(seconds: number): string {
  const clamped = Number.isFinite(seconds) ? Math.max(0, seconds) : 0
  return clamped.toFixed(1)
}

/** Describe the crossfader label, figure, note and countdown flag for a mix. */
export function mixDescribe(input: MixDescribeInput): MixDescription {
  const automix = input.mode === 'automix'
  const label: 'automix' | 'crossfade' = automix ? 'automix' : 'crossfade'
  let figure: MixDescribeFigure = { kind: 'seconds' }
  let note: MixDescribeNote = automix ? { kind: 'automix' } : { kind: 'crossfade' }

  if (automix) {
    const outCamelot = input.outgoing?.camelot || ''
    const inCamelot = input.incoming?.camelot || ''
    const keyNote: MixDescribeNote | null = outCamelot && inCamelot
      ? outCamelot === inCamelot
        ? { kind: 'key', key: inCamelot }
        : { kind: 'keyChange', from: outCamelot, to: inCamelot }
      : null

    const outBpm = input.outgoing?.bpm
    const inBpm = input.incoming?.bpm
    if (
      typeof outBpm === 'number' && Number.isFinite(outBpm) && outBpm > 0
      && typeof inBpm === 'number' && Number.isFinite(inBpm) && inBpm > 0
    ) {
      figure = { kind: 'bpm', from: Math.round(outBpm), to: Math.round(inBpm) }
      note = keyNote ?? (input.planKind === 'beatmatch' ? { kind: 'tempoSync' } : note)
    } else if (keyNote) {
      note = keyNote
    }
  }

  return {
    label,
    figure,
    note,
    countdown: figure.kind === 'seconds',
  }
}
