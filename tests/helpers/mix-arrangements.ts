/**
 * Random band-like arrangements with a known grid: many kick, snare, bass, chord and hat patterns, with a lead and a voice.
 * `mix-songs.ts` alone let a detector pass that failed on more than half of these.
 */
export function arrangeSong(seed: number, perBar = 4, seconds = 45, RATE = 22050) {
  let s = seed * 7919 % 2147483647 || 1; const u = () => (s = s * 48271 % 2147483647) / 2147483647, pick = <T>(a: readonly T[]) => a[Math.floor(u() * a.length)]!
  for (let i = 0; i < 5; i++) u()
  const bpm = 78 + u() * 70, beat = 60 / bpm, first = u() * 1.2, n = seconds * RATE, x = new Float32Array(n)
  const spec = { bpm, first, kick: pick(['four', 'four', 'rock', 'sync', 'one']), snare: pick([0.08, 0.15, 0.25, 0.3, 0]), half: u() < 0.12, bass: pick(['off', 'eight', 'root', 'sync', 'walk']), bassAmp: 0.08 + u() * 0.2,
    chord: pick(['saw', 'saw', 'pluck', 'sine', 'none']), every: pick([4, 4, 4, 2, 8, 0]), push: pick([0, 0, 0, 0, 0.5, 1]), hat: pick(['off', 'eight', 'six', 'none'] as const), hatAmp: 0.03 + u() * 0.12, lead: u() < 0.6, vocal: u() < 0.5 }
  let noise = seed * 31 % 2147483647 || 3; const w = () => (noise = noise * 16807 % 2147483647) / 1073741823.5 - 1
  const add = (at: number, len: number, fn: (t: number) => number) => { const a = Math.round(at * RATE), c = Math.round(len * RATE); for (let i = Math.max(0, -a); i < c && a + i < n; i++) x[a + i]! += fn(i / RATE) }
  const hz = (m: number) => 440 * 2 ** ((m - 69) / 12), key = 55 + Math.floor(u() * 12), minor = u() < 0.5
  const degrees = minor ? [[0, 3, 7], [-4, 0, 3], [3, 7, 10], [-2, 2, 5], [5, 8, 12]] : [[0, 4, 7], [-3, 0, 4], [-7, -3, 0], [-5, -1, 2], [2, 5, 9]]
  if (perBar === 3 && spec.every) spec.every = 3
  const prog = Array.from({ length: 4 }, () => pick(degrees)), scale = minor ? [0, 3, 5, 7, 10] : [0, 2, 4, 7, 9]
  const riff = Array.from({ length: 16 }, () => u() < 0.55 ? Math.floor(u() * 5) : -1), sync = Array.from({ length: 8 }, (_, i) => i === 0 || u() < 0.4)
  const kickSync = [0, pick([1.5, 2.5]), pick([2, 2.5, 3.5])]
  const beats: number[] = []
  const chordAt = (b: number) => prog[spec.every ? ((Math.floor((b + spec.push) / spec.every) % 4) + 4) % 4 : 0]!
  const kickHit = (t: number) => add(t, 0.3, v => 0.5 * Math.exp(-13 * v) * Math.sin(2 * Math.PI * (48 * v + 2.6 * (1 - Math.exp(-32 * v)))))
  const bassHit = (t: number, b: number, len: number) => { const f = hz(key + chordAt(b)[0]! - 24); add(t, len, v => spec.bassAmp * Math.min(1, v * 200) * Math.exp(-3 * v) * (Math.sin(2 * Math.PI * f * v) + 0.4 * Math.sin(4 * Math.PI * f * v))) }
  for (let b = 0; first + b * beat < seconds; b++) {
    const t = first + b * beat, k = b % perBar; beats.push(t)
    if (spec.kick === 'four' || spec.kick === 'rock' && (perBar === 3 ? k === 0 : k % 2 === 0) || spec.kick === 'one' && k === 0) kickHit(t)
    if (spec.kick === 'sync') for (const q of kickSync) if (Math.floor(q) === k) kickHit(t + (q % 1) * beat)
    if (spec.snare && (perBar === 3 ? k > 0 : spec.half ? k === 2 : k % 2)) { let lp = 0; add(t, 0.22, v => { const q = w(); lp += 0.5 * (q - lp); return spec.snare * (Math.exp(-20 * v) * (q - lp) + 0.6 * Math.exp(-26 * v) * Math.sin(2 * Math.PI * 190 * v)) }) }
    for (const h of { off: [0.5], eight: [0, 0.5], six: [0, 0.25, 0.5, 0.75], none: [] }[spec.hat]!) { let p = 0; add(t + h * beat, 0.07, v => { const q = w(), d = q - p; p = q; return spec.hatAmp * Math.exp(-65 * v) * d }) }
    if (spec.bass === 'off') { bassHit(t + beat / 2, b + 0.5, beat * 0.4) } else if (spec.bass === 'eight') { bassHit(t, b, beat * 0.4); bassHit(t + beat / 2, b + 0.5, beat * 0.4) }
    else if (spec.bass === 'root') { if (k === 0) bassHit(t, b, beat * 3.5) } else if (spec.bass === 'walk') bassHit(t, b, beat * 0.9)
    else for (const h of [0, 1]) if (sync[k * 2 + h]) bassHit(t + h * beat / 2, b + h / 2, beat * 0.45)
    const step = spec.every || perBar, start = b % step === 0
    if (spec.chord === 'pluck' ? true : start) {
      const len = spec.chord === 'pluck' ? beat * 0.8 : step * beat, at = t - (spec.chord === 'pluck' ? 0 : spec.push * beat), at2 = spec.chord === 'pluck' ? b : b - spec.push
      if (spec.chord !== 'none') for (const note of chordAt(at2 + 1e-6)) { const f = hz(key + note), top = spec.chord === 'saw' ? 7 : 3
        add(at, len, v => { let q = 0; for (let h = 1; h < top; h++) q += Math.sin(2 * Math.PI * f * h * v) / (h * h * 0.8); return 0.045 * q * Math.min(1, v * 40, (len - v) * 30) * (spec.chord === 'pluck' ? Math.exp(-4 * v) : 1) }) }
    }
    if (spec.lead) for (let q = 0; q < 4; q++) { const r = riff[k * 4 + q]!; if (r >= 0) { const f = hz(key + 12 + scale[r]!); add(t + q * beat / 4, 0.3, v => 0.06 * Math.exp(-9 * v) * Math.min(1, v * 400) * (Math.sin(2 * Math.PI * f * v) + 0.5 * Math.sin(4 * Math.PI * f * v))) } }
    if (spec.vocal && u() < 0.5) { const f = hz(key + pick(scale) + 12), d = (u() - 0.3) * beat * 0.4; add(t + d, beat * (0.5 + u()), v => 0.07 * Math.min(1, v * 25) * Math.exp(-1.5 * v) * (Math.sin(2 * Math.PI * f * v + 0.8 * Math.sin(2 * Math.PI * 5.5 * v)) + 0.5 * Math.sin(4 * Math.PI * f * v) + 0.3 * Math.sin(6 * Math.PI * f * v))) }
  }
  return { spec, pcm: x, beats }
}
