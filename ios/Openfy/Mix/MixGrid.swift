import Foundation

/// Beat grid of one section of a song (its first or last ~45 s): exact tempo, and which beat starts the bar.
struct SectionGrid: Equatable, Sendable {
    let bpm: Double
    let downbeatSec: Double
    let confidence: Double
}

/// Twin of server/utils/mix-grid.ts, which explains the method; tests/fixtures/mix-grid-contract.json pins both.
enum MixGrid {
    private static let hop = 128
    private static let minSeconds = 12
    private static let zoneSeconds = 20.0
    private static let pulseFloor = 0.5
    private static let pulseSpan = 1.0
    private static let barFloor = 0.5
    private static let barSpan = 0.4
    private static let slotCount = 8
    private static let onsetBands: [(Double, Double)] = [(30, 120), (120, 650), (650, 4000)]
    private static let cueBands: [(Double, Double)] = [(30, 110), (150, 600), (700, 4000), (5000, 0)]
    private static let barWeights: [[Double]] = [
        [1.70, 0.22, -0.88, -0.17, -0.47, 0.27, -0.40, -0.27], // kick
        [1.53, -1.63, 0.33, 0.06, 0.03, 0.34, -0.33, -0.31], // low mids
        [0.00, 0.31, -0.33, 0.17, 0.21, 0.27, 0.00, -0.63], // mids
        [0.00, -0.28, -0.28, 0.24, 1.22, 0.08, -0.77, -0.22], // highs
        [0.41, -0.51, 0.37, -0.34, 0.18, -0.42, 0.42, -0.11], // snare body
        [0.32, -0.27, -0.39, -0.25, -0.06, -0.14, 0.19, 0.60], // chord change
        [0.39, 0.15, -0.25, -0.14, -0.16, -0.19, 0.26, -0.06], // bass note change
    ]
    private static let backbeatWeights: [(cue: Int, weight: Double)] = [(3, 1.46), (2, 0.84)]

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, value))
    }

    private static func pole(_ hz: Double, _ sampleRate: Int) -> Double {
        1.0 - exp(-2.0 * Double.pi * hz / Double(sampleRate))
    }

    /// Attacks per frame: rising energy in three bands.
    private static func onsetFlux(_ samples: UnsafeBufferPointer<Float>, sampleRate: Int) -> [Double] {
        let frames = samples.count / hop
        var flux = [Double](repeating: 0, count: frames)
        var sumSq = 0.0
        for s in samples where s.isFinite { sumSq += Double(s) * Double(s) }
        let scale = 1.0 / max(1e-9, sqrt(sumSq / Double(max(1, samples.count))))
        for (from, to) in onsetBands {
            let kLow = pole(from, sampleRate)
            let kHigh = pole(to, sampleRate)
            var level = [Double](repeating: 0, count: frames)
            var a = 0.0, b = 0.0, c = 0.0
            var previousEnergy = 0.0
            for frame in 0..<frames {
                var energy = 0.0
                for i in (frame * hop)..<((frame + 1) * hop) {
                    let s = samples[i]
                    let x = s.isFinite ? Double(s) * scale : 0.0
                    a += kHigh * (x - a)
                    b += kHigh * (a - b)
                    c += kLow * (b - c)
                    let band = b - c
                    energy += band * band
                }
                level[frame] = log1p(30.0 * sqrt((energy + previousEnergy) / Double(2 * hop)))
                previousEnergy = energy
            }
            if frames > 4 {
                for t in 4..<frames { flux[t] += max(0.0, level[t] - level[t - 2]) }
            }
        }
        return flux
    }

    private struct Onsets {
        /// The envelope without its mean and blurred over five frames, so a small timing error still scores.
        let smooth: [Double]
        let deviation: Double

        init(_ flux: [Double]) {
            let n = flux.count
            var mean = 0.0
            for value in flux { mean += value / Double(n) }
            var blurred = [Double](repeating: 0, count: n)
            var variance = 0.0
            if n > 4 {
                for t in 2..<(n - 2) {
                    let sides = flux[t - 2] + flux[t + 2]
                    let near = 2.0 * (flux[t - 1] + flux[t + 1])
                    let value = (sides + near + 3.0 * flux[t]) / 9.0 - mean
                    blurred[t] = value
                    variance += value * value / Double(n)
                }
            }
            smooth = blurred
            deviation = sqrt(variance + 1e-12)
        }

        /// Mean strength at `first`, `first + period`... before `end`.
        func score(first: Double, period: Double, end: Double) -> Double {
            smooth.withUnsafeBufferPointer { values in
                var sum = 0.0
                var count = 0
                var x = first
                while x < end {
                    let i = Int(x)
                    let f = x - Double(i)
                    sum += values[i] * (1.0 - f) + values[i + 1] * f
                    count += 1
                    x += period
                }
                return count > 0 ? sum / Double(count) : 0.0
            }
        }
    }

    private struct Fit {
        var score: Double
        var bpm: Double
        /// Frame of one beat.
        var beat: Double
    }

    /// Joint search of period and phase around a known tempo: the grid that collects the most attacks.
    private static func fitGrid(_ onsets: Onsets, fps: Double, approxBpm: Double) -> Fit {
        var best = Fit(score: -Double.infinity, bpm: approxBpm, beat: 0)
        let end = Double(onsets.smooth.count - 1)
        func scan(from: Double, to: Double, step: Double, phaseStep: Double, around: Double?) {
            var bpm = from
            while bpm <= to {
                let period = 60.0 * fps / bpm
                var phase = around.map { $0 - 6.0 } ?? 0.0
                let high = around.map { $0 + 6.0 } ?? period
                while phase < high {
                    let value = onsets.score(first: phase < 0 ? phase + period : phase, period: period, end: end)
                    if value > best.score { best = Fit(score: value, bpm: bpm, beat: phase) }
                    phase += phaseStep
                }
                bpm += step
            }
        }
        scan(from: approxBpm * 0.99, to: approxBpm * 1.01, step: approxBpm * 0.0005, phaseStep: 1.0, around: nil)
        let coarse = best
        scan(from: coarse.bpm - approxBpm * 0.0005, to: coarse.bpm + approxBpm * 0.0005,
             step: approxBpm * 0.00005, phaseStep: 0.25, around: coarse.beat)
        return best
    }

    /// Refits tempo and one known beat inside `from..to` (frames). The beat moves less than a fifth, so it keeps its identity.
    private static func refine(_ onsets: Onsets, fps: Double, bpm: Double, beat: Double, from: Double, to: Double) -> Fit {
        var best = Fit(score: -Double.infinity, bpm: bpm, beat: beat)
        func scan(center: Fit, span: Double, step: Double, move: Double, moveStep: Double) {
            var ratio = -span
            while ratio <= span + 1e-9 {
                var shift = -move
                while shift <= move {
                    let tempo = center.bpm * (1.0 + ratio)
                    let anchor = center.beat + shift
                    let period = 60.0 * fps / tempo
                    let first = anchor - floor((anchor - from) / period) * period
                    let value = onsets.score(first: first, period: period, end: to)
                    if value > best.score { best = Fit(score: value, bpm: tempo, beat: anchor) }
                    shift += moveStep
                }
                ratio += step
            }
        }
        scan(center: best, span: 0.015, step: 0.001, move: 60.0 * fps / bpm / 5.0, moveStep: 1.0)
        scan(center: best, span: 0.001, step: 0.0001, move: 1.0, moveStep: 0.25)
        return best
    }

    /// Loudness per frame of one band. `to` 0 keeps everything above `from`.
    private static func bandLevel(
        _ samples: UnsafeBufferPointer<Float>, sampleRate: Int, from: Double, to: Double, frames: Int
    ) -> [Double] {
        let kLow = pole(from, sampleRate)
        let kHigh = to > 0 ? pole(to, sampleRate) : 1.0
        var level = [Double](repeating: 0, count: frames)
        var a = 0.0, b = 0.0, c = 0.0, d = 0.0
        for frame in 0..<frames {
            var energy = 0.0
            for i in (frame * hop)..<((frame + 1) * hop) {
                let s = samples[i]
                let x = s.isFinite ? Double(s) : 0.0
                a += kHigh * (x - a)
                b += kHigh * (a - b)
                c += kLow * (b - c)
                d += kLow * (b - c - d)
                let high = b - c - d
                energy += high * high
            }
            level[frame] = sqrt(energy / Double(hop))
        }
        return level
    }

    /// How much of each of the twelve notes sounds in one window, reading `midi` notes only.
    private static func notes(
        _ slow: [Float], start: Int, hann: [Double], midi: ClosedRange<Int>, rate: Double
    ) -> [Double]? {
        guard start >= 0, start + hann.count <= slow.count else { return nil }
        var chroma = [Double](repeating: 0, count: 12)
        slow.withUnsafeBufferPointer { signal in
            hann.withUnsafeBufferPointer { window in
                for note in midi {
                    let hz = 440.0 * pow(2.0, Double(note - 69) / 12.0)
                    let coeff = 2.0 * cos(2.0 * Double.pi * hz / rate)
                    var s1 = 0.0, s2 = 0.0
                    for i in 0..<window.count {
                        let s0 = Double(signal[start + i]) * window[i] + coeff * s1 - s2
                        s2 = s1
                        s1 = s0
                    }
                    let power = s1 * s1 + s2 * s2 - coeff * s1 * s2
                    chroma[note % 12] += sqrt(max(0.0, power))
                }
            }
        }
        var squares = 0.0
        for value in chroma { squares += value * value }
        let norm = squares > 0 ? sqrt(squares) : 1.0
        return chroma.map { $0 / norm }
    }

    /// How different two sets of notes are; -1 when it cannot be measured.
    private static func change(_ list: [[Double]?], _ i: Int, back: Int) -> Double {
        guard i >= back, let before = list[i - back], let after = list[i] else { return -1.0 }
        var dot = 0.0
        for c in 0..<12 { dot += before[c] * after[c] }
        return max(0.0, 1.0 - dot)
    }

    /// The seven cues of `barWeights` at every half beat. A change that cannot be measured is -1.
    private static func slotCues(
        _ samples: UnsafeBufferPointer<Float>, sampleRate: Int, slots: [Double], half: Double, frames: Int
    ) -> [[Double]] {
        let bands = cueBands.map { bandLevel(samples, sampleRate: sampleRate, from: $0.0, to: $0.1, frames: frames) }
        // Notes are read at a quarter of the rate: nothing above 900 Hz is needed.
        let rate = Double(sampleRate) / 4.0
        var slow = [Float](repeating: 0, count: samples.count / 4)
        for i in 0..<slow.count {
            var sum = 0.0
            for k in 0..<4 { sum += Double(samples[4 * i + k]) }
            slow[i] = sum.isFinite ? Float(sum / 4.0) : 0
        }
        let slotSamples = half * Double(hop) / 4.0
        let window = Int(mixJsRound(min(slotSamples * 1.7, rate * 0.5)))
        let back = Int(mixJsRound(Double(window) / slotSamples))
        let hann: [Double] = (0..<window).map { i in
            let angle = 2.0 * Double.pi * (Double(i) + 0.5) / Double(window)
            return 0.5 - 0.5 * cos(angle)
        }
        var chords: [[Double]?] = []
        var basses: [[Double]?] = []
        for slot in slots {
            let start = Int(mixJsRound((slot * Double(hop) + 0.02 * Double(sampleRate)) / 4.0))
            chords.append(notes(slow, start: start, hann: hann, midi: 50...81, rate: rate))
            basses.append(notes(slow, start: start, hann: hann, midi: 33...50, rate: rate))
        }
        func bright(_ range: Range<Int>) -> Double {
            var sum = 0.0
            for t in range where t >= 0 && t < frames { sum += bands[2][t] + bands[3][t] }
            return sum
        }
        return slots.indices.map { i in
            let at = Int(mixJsRound(slots[i]))
            var row: [Double] = bands.map { level in
                var rise = 0.0
                var t = max(3, at - 3)
                while t <= at + 4 && t < frames {
                    rise = max(rise, level[t] - min(level[t - 2], level[t - 3]))
                    t += 1
                }
                return rise
            }
            // A snare rings on after its attack; a hat or a chord attack does not.
            let ring = bright((at + 6)..<(at + 16)) / 10.0
            let before = bright((at - 10)..<(at - 2)) / 8.0
            row.append(max(0.0, ring - before))
            row.append(change(chords, i, back: back))
            row.append(change(basses, i, back: back))
            return row
        }
    }

    /// Mean of one cue at each slot of the bar, as a relative difference from the overall mean.
    private static func barProfile(_ cues: [[Double]], cue: Int) -> [Double] {
        var sum = [Double](repeating: 0, count: slotCount)
        var count = [Int](repeating: 0, count: slotCount)
        for (i, row) in cues.enumerated() where row[cue] >= 0 {
            sum[i % slotCount] += row[cue]
            count[i % slotCount] += 1
        }
        var mean = 0.0
        for k in 0..<slotCount {
            sum[k] /= Double(max(1, count[k]))
            mean += sum[k] / Double(slotCount)
        }
        guard mean > 1e-5 else { return [Double](repeating: 0, count: slotCount) }
        return sum.map { clamp($0 / mean - 1.0, -1.0, 4.0) }
    }

    /// The slot where the bar starts, and its probability among the eight.
    private static func firstSlot(_ cues: [[Double]]) -> (index: Int, probability: Double) {
        let profiles = barWeights.indices.map { barProfile(cues, cue: $0) }
        var scores = [Double](repeating: 0, count: slotCount)
        for slot in 0..<slotCount {
            var score = 0.0
            for (cue, weights) in barWeights.enumerated() {
                for k in 0..<slotCount { score += weights[k] * profiles[cue][(k + slot) % slotCount] }
            }
            for (cue, weight) in backbeatWeights {
                let profile = profiles[cue]
                let backbeat = min(profile[(2 + slot) % slotCount], profile[(6 + slot) % slotCount])
                let strong = max(profile[slot], profile[(4 + slot) % slotCount])
                score += weight * (backbeat - strong)
            }
            scores[slot] = score
        }
        var best = 0
        for slot in 1..<slotCount where scores[slot] > scores[best] { best = slot }
        var total = 0.0
        for score in scores { total += exp(score - scores[best]) }
        return (best, 1.0 / total)
    }

    /// `atStart`: the songs overlap at the start of this section; otherwise at its end.
    static func fitSection(_ samples: [Float], sampleRate: Int, approxBpm: Double, atStart: Bool) -> SectionGrid? {
        guard sampleRate > 0, approxBpm > 0, samples.count >= sampleRate * minSeconds else { return nil }
        return samples.withUnsafeBufferPointer { buffer in
            fit(buffer, sampleRate: sampleRate, approxBpm: approxBpm, atStart: atStart)
        }
    }

    private static func fit(
        _ samples: UnsafeBufferPointer<Float>, sampleRate: Int, approxBpm: Double, atStart: Bool
    ) -> SectionGrid? {
        let flux = onsetFlux(samples, sampleRate: sampleRate)
        let fps = Double(sampleRate) / Double(hop)
        let frames = flux.count
        let onsets = Onsets(flux)
        let grid = fitGrid(onsets, fps: fps, approxBpm: approxBpm)
        let half = 60.0 * fps / grid.bpm / 2.0
        var slots: [Double] = []
        // Like JavaScript's %, a negative phase keeps its sign.
        var x = grid.beat.truncatingRemainder(dividingBy: half)
        while x < Double(frames - 1) {
            slots.append(x)
            x += half
        }
        guard slots.count >= 32 else { return nil }
        let first = firstSlot(slotCues(samples, sampleRate: sampleRate, slots: slots, half: half, frames: frames))
        let pulse = clamp((grid.score / onsets.deviation - pulseFloor) / pulseSpan, 0.0, 1.0)
        let bar = clamp((first.probability - barFloor) / barSpan, 0.0, 1.0)
        let zone = min(Double(frames), zoneSeconds * fps)
        let from = atStart ? 0.0 : Double(frames) - zone
        let to = min(from + zone, Double(frames - 1))
        let middle = (from + to) / 2.0
        var downbeat = slots[first.index]
        for i in stride(from: first.index, to: slots.count, by: slotCount) where abs(slots[i] - middle) < abs(downbeat - middle) {
            downbeat = slots[i]
        }
        let local = refine(onsets, fps: fps, bpm: grid.bpm, beat: downbeat, from: from, to: to)
        return SectionGrid(
            bpm: mixJsRound(local.bpm * 100.0) / 100.0,
            downbeatSec: local.beat * Double(hop) / Double(sampleRate),
            confidence: mixJsRound(min(pulse, bar) * 1000.0) / 1000.0
        )
    }
}
