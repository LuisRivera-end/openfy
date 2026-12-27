import Foundation

/// Pure DJ-grade mixing, harmonic/BPM compatibility, and Smart Shuffle rules shared across clients
/// (PWA Web Audio, Windows Openfy.Core, Android, iOS).
/// Values are pinned by `tests/fixtures/mix-contract.json`.

enum ShuffleMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case shuffle
    case smart

    var wire: String { rawValue }

    static func fromWire(_ value: String?) -> ShuffleMode? {
        guard let value else { return nil }
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "off": return .off
        case "shuffle": return .shuffle
        case "smart": return .smart
        default: return nil
        }
    }
}

enum TransitionMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case crossfade
    case automix

    var wire: String { rawValue }

    static func fromWire(_ value: String?) -> TransitionMode? {
        guard let value else { return nil }
        switch value {
        case "off": return .off
        case "crossfade": return .crossfade
        case "automix": return .automix
        default: return nil
        }
    }
}

enum TransitionKind: String, Codable, CaseIterable, Hashable, Sendable {
    case none
    case fade
    case crossfade
    case beatmatch

    var wire: String { rawValue }
}

enum MixConstants {
    static let minBpmConfidence = 0.35
    static let minKeyConfidence = 0.35
    static let rateRecoverSeconds = 8.0
    static let gaplessPreloadSeconds = 10.0
    static let defaultTransitionMode: TransitionMode = .off
    static let defaultCrossfadeSeconds: Double = 6.0
    static let minCrossfadeSeconds: Double = 2.0
    static let maxCrossfadeSeconds: Double = 12.0
    static let crossfadeStep: Double = 0.5
    static let beatmatchMaxDiff: Double = 0.08
    static let maxBeatmatchDelta: Double = 0.08
    static let preloadLeadSeconds: Double = 15.0
    static let defaultSmartDuration: Bool = true
    static let minSmartDurationSeconds: Double = 1.0
    static let maxSmartOutroWindowSeconds: Double = 25.0
    /// Below this, a section's beat grid is ignored: a doubtful bar gets a clean fade, never a beatmatch.
    static let minGridConfidence: Double = 0.5
    /// Bars a beatmatched overlap may last.
    static let beatmatchBars: [Int] = [2, 4, 8]
    /// A recording that fades for longer than this is mixed from the start of its fade.
    static let fadeOutMinSeconds: Double = 2.0
    /// Longest overlap of two songs that do not share a beat, unless the listener chose the length of a plain crossfade.
    static let maxUnsyncedSeconds: Double = 4.0
    /// Without cues the next song is ready this long before the end, so the ending watch can bring it in.
    static let unanalyzedPreloadSeconds: Double = 35.0
    /// Milliseconds between two levels given to `EndingWatch`.
    static let endingSampleMs = 100
    static let bassSwapFreqHz: Double = 220.0
    static let bassSwapCutDb: Double = -18.0
    static let bassSwapQ: Double = 0.7071067811865475 // 1 / sqrt(2) Butterworth shelf
}

/// Mix analysis metadata persisted per track (mirrors Android's `TrackMixAnalysis` / SQLite columns).
struct MixAnalysisResult: Codable, Equatable, Hashable, Sendable {
    var keyConfidence: Double?
    var bpmConfidence: Double?
    var bpm: Double
    var beatOffsetMs: Int
    var camelot: String
    var introEndMs: Int?
    var outroStartMs: Int?
    var introPeakMs: Int?
    var outroFadeStartMs: Int?
    var mixAnalyzedAt: Int64
    var introBpm: Double?
    var introDownbeatMs: Int?
    var introGridConfidence: Double?
    var outroBpm: Double?
    var outroDownbeatMs: Int?
    var outroGridConfidence: Double?
    var audibleEndMs: Int?

    var analyzedAt: Int64 {
        get { mixAnalyzedAt }
        set { mixAnalyzedAt = newValue }
    }

    init(
        bpm: Double,
        beatOffsetMs: Int,
        camelot: String,
        bpmConfidence: Double? = nil,
        keyConfidence: Double? = nil,
        introEndMs: Int? = nil,
        outroStartMs: Int? = nil,
        introPeakMs: Int? = nil,
        outroFadeStartMs: Int? = nil,
        mixAnalyzedAt: Int64 = 0,
        introBpm: Double? = nil,
        introDownbeatMs: Int? = nil,
        introGridConfidence: Double? = nil,
        outroBpm: Double? = nil,
        outroDownbeatMs: Int? = nil,
        outroGridConfidence: Double? = nil,
        audibleEndMs: Int? = nil
    ) {
        self.keyConfidence = keyConfidence
        self.bpmConfidence = bpmConfidence
        self.bpm = bpm
        self.beatOffsetMs = beatOffsetMs
        self.camelot = camelot
        self.introEndMs = introEndMs
        self.outroStartMs = outroStartMs
        self.introPeakMs = introPeakMs
        self.outroFadeStartMs = outroFadeStartMs
        self.mixAnalyzedAt = mixAnalyzedAt
        self.introBpm = introBpm
        self.introDownbeatMs = introDownbeatMs
        self.introGridConfidence = introGridConfidence
        self.outroBpm = outroBpm
        self.outroDownbeatMs = outroDownbeatMs
        self.outroGridConfidence = outroGridConfidence
        self.audibleEndMs = audibleEndMs
    }

    private enum CodingKeys: String, CodingKey {
        case keyConfidence
        case bpmConfidence
        case bpm
        case beatOffsetMs
        case camelot
        case introEndMs
        case outroStartMs
        case introPeakMs
        case outroFadeStartMs
        case mixAnalyzedAt = "analyzedAt"
        case introBpm
        case introDownbeatMs
        case introGridConfidence
        case outroBpm
        case outroDownbeatMs
        case outroGridConfidence
        case audibleEndMs
    }
}

typealias TrackMixAnalysis = MixAnalysisResult

struct CamelotKey: Equatable, Hashable, Sendable {
    let number: Int
    let letter: Character
}

struct BpmMatchResult: Equatable, Hashable, Sendable {
    let matchedToBpm: Double
    let ratio: Double
    let diffFraction: Double
}

struct EqualPowerGains: Equatable, Hashable, Sendable {
    let outGain: Double
    let inGain: Double

    var out: Double { outGain }
    var `in`: Double { inGain }
}

struct TransitionTrackInput: Equatable, Sendable, Decodable {
    var albumId: String?
    var disc: Int?
    var trackNumber: Int?

    var effectiveDisc: Int { max(1, disc ?? 1) }
}

struct TransitionPlan: Equatable, Hashable, Sendable {
    let kind: TransitionKind
    let durationSec: Double
    let outgoingStartSec: Double
    let incomingStartSec: Double
    let initialPlaybackRate: Double
    let bassSwap: Bool
    let outCurvePower: Double
    let inCurvePower: Double
    let preloadLeadSec: Double
    let compatibilityScore: Double
    let targetPlaybackRate: Double
    /// Share of the mix (0...1) in which the outgoing song keeps its level.
    let outHold: Double
    /// The outgoing song has no cues: `EndingWatch` listens to its level and may bring the mix forward.
    let watchEnding: Bool
    /// Why this kind was chosen; diagnostics only.
    let reason: String

    var rateHoldSec: Double { kind == .beatmatch ? durationSec : 0 }
    var rateRecoverSec: Double { kind == .beatmatch ? MixConstants.rateRecoverSeconds : 0 }

    var incomingInitialRate: Double { initialPlaybackRate }

    init(
        kind: TransitionKind,
        durationSec: Double,
        outgoingStartSec: Double,
        incomingStartSec: Double,
        initialPlaybackRate: Double,
        bassSwap: Bool,
        outCurvePower: Double = 1.0,
        inCurvePower: Double = 1.0,
        preloadLeadSec: Double = MixConstants.preloadLeadSeconds,
        compatibilityScore: Double = 0.5,
        targetPlaybackRate: Double = 1.0,
        outHold: Double = 0.0,
        watchEnding: Bool = false,
        reason: String = "none"
    ) {
        self.kind = kind
        self.durationSec = durationSec
        self.outgoingStartSec = outgoingStartSec
        self.incomingStartSec = incomingStartSec
        self.initialPlaybackRate = initialPlaybackRate
        self.bassSwap = bassSwap
        self.outCurvePower = outCurvePower
        self.inCurvePower = inCurvePower
        self.preloadLeadSec = preloadLeadSec
        self.compatibilityScore = compatibilityScore
        self.targetPlaybackRate = targetPlaybackRate
        self.outHold = outHold
        self.watchEnding = watchEnding
        self.reason = reason
    }
}

/// JavaScript `Math.round` semantics (rounds half toward +infinity) for exact cross-platform parity.
@inline(__always)
func mixJsRound(_ value: Double) -> Double {
    floor(value + 0.5)
}

@inline(__always)
private func mixClamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    min(high, max(low, value))
}

private func lerpClamp(
    _ value: Double,
    inMin: Double,
    inMax: Double,
    outMin: Double,
    outMax: Double
) -> Double {
    guard value.isFinite, inMax != inMin else { return outMin }
    let t = mixClamp((value - inMin) / (inMax - inMin), 0.0, 1.0)
    return outMin + t * (outMax - outMin)
}

enum MixAnalysis {
    static func normalizeShuffleMode(_ mode: String?, legacyShuffle: Bool = false) -> ShuffleMode {
        if let parsed = ShuffleMode.fromWire(mode) {
            return parsed
        }
        return legacyShuffle ? .shuffle : .off
    }

    static func nextShuffleMode(_ mode: ShuffleMode) -> ShuffleMode {
        switch mode {
        case .off: return .shuffle
        case .shuffle: return .smart
        case .smart: return .off
        }
    }

    static func sanitizeTransitionMode(_ value: String?) -> TransitionMode {
        switch value {
        case "crossfade": return .crossfade
        case "automix": return .automix
        default: return MixConstants.defaultTransitionMode
        }
    }

    static func sanitizeTransitionMode(_ value: TransitionMode?) -> TransitionMode {
        value ?? MixConstants.defaultTransitionMode
    }

    static func sanitizeSmartDuration(_ value: Bool?) -> Bool {
        value ?? MixConstants.defaultSmartDuration
    }

    /// Clamped to [2, 12] seconds and snapped to 0.5 s steps; nil or non-finite values default to 6 s.
    static func sanitizeCrossfadeSeconds(_ value: Double?) -> Double {
        guard let value, value.isFinite else {
            return MixConstants.defaultCrossfadeSeconds
        }
        let clamped = mixClamp(value, MixConstants.minCrossfadeSeconds, MixConstants.maxCrossfadeSeconds)
        return mixJsRound(clamped * 2.0) / 2.0 + 0.0
    }

    static func parseCamelot(_ code: String?) -> CamelotKey? {
        guard let code else { return nil }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count >= 2 && trimmed.count <= 3 else { return nil }
        guard let letter = trimmed.last, letter == "A" || letter == "B" else { return nil }
        let digits = trimmed.dropLast()
        guard !digits.isEmpty && digits.count <= 2 else { return nil }
        guard digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        guard let number = Int(digits), number >= 1 && number <= 12 else { return nil }
        return CamelotKey(number: number, letter: letter)
    }

    /// Circular 12-hour Camelot distance; nil if either key is invalid.
    static func camelotDistance(_ a: String?, _ b: String?) -> Int? {
        guard let ca = parseCamelot(a), let cb = parseCamelot(b) else { return nil }
        let raw = abs(ca.number - cb.number)
        let wheelDiff = min(raw, 12 - raw)
        if ca.letter == cb.letter {
            return wheelDiff
        }
        return wheelDiff == 0 ? 1 : wheelDiff + 1
    }

    static func camelotCompatibilityScore(_ a: String?, _ b: String?) -> Double {
        guard let dist = camelotDistance(a, b) else { return 0.5 }
        switch dist {
        case 0: return 1.0
        case 1: return 0.9
        case 2: return 0.65
        case 3: return 0.4
        default: return max(0.1, 1.0 - Double(dist) * 0.2)
        }
    }

    static func bpmMatch(fromBpm: Double, toBpm: Double) -> BpmMatchResult? {
        guard fromBpm.isFinite, toBpm.isFinite, fromBpm > 0.0, toBpm > 0.0 else { return nil }
        var bestCandidate = toBpm
        var bestDiff = abs(bestCandidate - fromBpm) / fromBpm

        let doubleCand = toBpm * 2.0
        let doubleDiff = abs(doubleCand - fromBpm) / fromBpm
        if doubleDiff < bestDiff {
            bestDiff = doubleDiff
            bestCandidate = doubleCand
        }

        let halfCand = toBpm * 0.5
        let halfDiff = abs(halfCand - fromBpm) / fromBpm
        if halfDiff < bestDiff {
            bestDiff = halfDiff
            bestCandidate = halfCand
        }

        return BpmMatchResult(
            matchedToBpm: bestCandidate,
            ratio: fromBpm / bestCandidate,
            diffFraction: bestDiff
        )
    }

    static func bpmCompatibilityScore(_ bpmA: Double?, _ bpmB: Double?) -> Double {
        guard let bpmA, let bpmB, let match = bpmMatch(fromBpm: bpmA, toBpm: bpmB) else {
            return 0.5
        }
        let diff = match.diffFraction
        if diff <= 0.02 { return 1.0 }
        if diff <= 0.08 { return 1.0 - ((diff - 0.02) / 0.06) * 0.28 }
        if diff <= 0.16 { return 0.72 - ((diff - 0.08) / 0.08) * 0.37 }
        return max(0.05, 0.35 - (diff - 0.16) * 1.2)
    }

    static func isBpmReliable(_ a: MixAnalysisResult) -> Bool {
        let confidence = a.bpmConfidence ?? 1
        return a.bpm.isFinite && a.bpm > 0 && confidence.isFinite && confidence >= MixConstants.minBpmConfidence
    }

    static func isKeyReliable(_ a: MixAnalysisResult) -> Bool {
        let confidence = a.keyConfidence ?? 1
        return parseCamelot(a.camelot) != nil && confidence.isFinite && confidence >= MixConstants.minKeyConfidence
    }

    static func isAlbumContinuation(_ outgoing: TransitionTrackInput, _ incoming: TransitionTrackInput) -> Bool {
        guard let id = outgoing.albumId, !id.isEmpty, id == incoming.albumId,
              let a = outgoing.trackNumber, a > 0, let b = incoming.trackNumber, b > 0 else { return false }
        let discDelta = incoming.effectiveDisc - outgoing.effectiveDisc
        return (discDelta == 0 && b - a == 1) || (discDelta == 1 && b == 1)
    }

    static func trackCompatibilityScore(_ a: MixAnalysisResult?, _ b: MixAnalysisResult?) -> Double {
        guard let a, let b else { return 0.5 }
        let hasBpm = isBpmReliable(a) && isBpmReliable(b)
        let hasCamelot = isKeyReliable(a) && isKeyReliable(b)
        if !hasBpm && !hasCamelot { return 0.5 }
        let tempo = hasBpm ? bpmCompatibilityScore(a.bpm, b.bpm) : 0.5
        let key = hasCamelot ? camelotCompatibilityScore(a.camelot, b.camelot) : 0.5
        return 0.55 * tempo + 0.45 * key
    }

    /// Outgoing equal-power curve gain in [0, 1].
    static func equalPowerOutGain(progress: Double, outCurvePower: Double = 1.0, outHold: Double = 0.0) -> Double {
        let hold = outHold.isFinite ? mixClamp(outHold, 0.0, 0.9) : 0.0
        let raw = progress.isFinite ? mixClamp(progress, 0.0, 1.0) : 0.0
        let t = hold == 0.0 ? raw : max(0.0, (raw - hold) / (1.0 - hold))
        let outPower = outCurvePower.isFinite ? mixClamp(outCurvePower, 0.5, 2.0) : 1.0
        let tOut = outPower == 1.0 ? t : pow(t, outPower)
        return cos((tOut * Double.pi) / 2.0)
    }

    /// Incoming equal-power curve gain in [0, 1].
    static func equalPowerInGain(progress: Double, inCurvePower: Double = 1.0) -> Double {
        let t = progress.isFinite ? mixClamp(progress, 0.0, 1.0) : 0.0
        let inPower = inCurvePower.isFinite ? mixClamp(inCurvePower, 0.5, 2.0) : 1.0
        let tIn = inPower == 1.0 ? t : pow(t, inPower)
        return sin((tIn * Double.pi) / 2.0)
    }

    static func equalPowerGains(
        progress: Double,
        outCurvePower: Double = 1.0,
        inCurvePower: Double = 1.0,
        outHold: Double = 0.0
    ) -> EqualPowerGains {
        EqualPowerGains(
            outGain: equalPowerOutGain(progress: progress, outCurvePower: outCurvePower, outHold: outHold),
            inGain: equalPowerInGain(progress: progress, inCurvePower: inCurvePower)
        )
    }

    private static func nonePlan(outgoingDurationSec: Double, compatibilityScore: Double) -> TransitionPlan {
        TransitionPlan(
            kind: .none,
            durationSec: 0.0,
            outgoingStartSec: max(0.0, outgoingDurationSec),
            incomingStartSec: 0.0,
            initialPlaybackRate: 1.0,
            bassSwap: false,
            outCurvePower: 1.0,
            inCurvePower: 1.0,
            preloadLeadSec: min(MixConstants.gaplessPreloadSeconds, max(0, outgoingDurationSec)),
            compatibilityScore: compatibilityScore,
            targetPlaybackRate: 1.0
        )
    }

    private struct Grid {
        let bpm: Double
        let downbeatSec: Double

        init?(_ bpm: Double?, _ downbeatMs: Int?) {
            guard let bpm, bpm.isFinite, bpm > 0.0, let downbeatMs else { return nil }
            self.bpm = bpm
            downbeatSec = Double(downbeatMs) / 1000.0
        }
    }

    private struct GridMatch {
        let reason: String
        var grids: (out: Grid, into: Grid, rate: Double)?
    }

    /// Decides whether both songs can share a tempo, using only the two sections that overlap.
    private static func matchGrids(
        _ outgoing: MixAnalysisResult?, _ incoming: MixAnalysisResult?, compatibility: Double
    ) -> GridMatch {
        guard let outgoing, let incoming else { return GridMatch(reason: "no-analysis") }
        guard let out = Grid(outgoing.outroBpm, outgoing.outroDownbeatMs),
              let into = Grid(incoming.introBpm, incoming.introDownbeatMs),
              let outConfidence = outgoing.outroGridConfidence, outConfidence.isFinite,
              let inConfidence = incoming.introGridConfidence, inConfidence.isFinite
        else { return GridMatch(reason: "no-grid") }
        guard min(outConfidence, inConfidence) >= MixConstants.minGridConfidence else { return GridMatch(reason: "confidence") }
        guard let match = bpmMatch(fromBpm: out.bpm, toBpm: into.bpm), match.diffFraction <= MixConstants.beatmatchMaxDiff
        else { return GridMatch(reason: "tempo") }
        guard compatibility >= 0.65 else { return GridMatch(reason: "compatibility") }
        let delta = MixConstants.beatmatchMaxDiff
        return GridMatch(reason: "beat", grids: (out, into, mixClamp(match.ratio, 1.0 - delta, 1.0 + delta)))
    }

    static func computeTransitionPlan(
        trackA: MixAnalysisResult?,
        trackB: MixAnalysisResult?,
        durationASec: Double,
        durationBSec: Double,
        mode: TransitionMode,
        crossfadeSeconds: Double = MixConstants.defaultCrossfadeSeconds,
        smartDuration: Bool = MixConstants.defaultSmartDuration,
        outgoing: TransitionTrackInput = .init(),
        incoming: TransitionTrackInput = .init(),
        inOrder: Bool = false
    ) -> TransitionPlan {
        let outDur = durationASec.isFinite ? max(0.0, durationASec) : 0.0
        let inDur = durationBSec.isFinite ? max(0.0, durationBSec) : 0.0
        let compatibilityScore = trackCompatibilityScore(trackA, trackB)
        let maxDur = min(outDur, inDur) * (smartDuration ? 0.4 : 0.35)
        if mode == .off || outDur <= 1.0 || inDur <= 1.0 || maxDur < 0.5
            || (inOrder && isAlbumContinuation(outgoing, incoming)) {
            return nonePlan(outgoingDurationSec: outDur, compatibilityScore: compatibilityScore)
        }

        // Where the outgoing song stops being worth hearing, and where its own fade starts.
        func mark(_ ms: Int?) -> Double? {
            guard let ms, Double(ms) > outDur * 600.0, Double(ms) <= outDur * 1000.0 else { return nil }
            return Double(ms) / 1000.0
        }
        let marked = mark(trackA?.audibleEndMs) ?? mark(trackA?.outroStartMs)
        let end = marked ?? outDur
        var fadeStart: Double?
        if let ms = trackA?.outroFadeStartMs, Double(ms) >= outDur * 550.0, Double(ms) <= end * 1000.0 {
            fadeStart = Double(ms) / 1000.0
        }

        let maxIntroSec = min(inDur * 0.25, 20.0)
        var introEnd: Double?
        if let ms = trackB?.introEndMs, ms > 0, Double(ms) <= maxIntroSec * 1000.0 { introEnd = Double(ms) / 1000.0 }
        let entry = introEnd ?? 0.0

        let target: Double
        var outCurvePower = 1.0
        var inCurvePower = 1.0
        if smartDuration {
            let window = MixConstants.maxSmartOutroWindowSeconds
            let outDecaySec: Double
            if let fadeStart {
                outDecaySec = mixClamp(end - fadeStart, 0.5, max(0.5, min(window, outDur * 0.38)))
            } else if marked != nil && end < outDur {
                outDecaySec = mixClamp((outDur - end) * 1.4, 2.0, 14.0)
            } else {
                outDecaySec = mixClamp(outDur * 0.045, 3.0, 12.0)
            }
            let inRiseSec: Double
            if let ms = trackB?.introPeakMs, Double(ms) >= entry * 1000.0,
               Double(ms) <= min(inDur * 0.35, window + entry) * 1000.0 {
                inRiseSec = mixClamp(Double(ms) / 1000.0 - entry, 0.5, max(0.5, min(window, inDur * 0.38)))
            } else if introEnd != nil {
                inRiseSec = mixClamp(entry * 1.2 + 2.0, 2.0, 14.0)
            } else {
                inRiseSec = mixClamp(inDur * 0.04, 3.0, 12.0)
            }
            let avg = 0.55 * outDecaySec + 0.45 * inRiseSec
            let minSide = min(outDecaySec, inRiseSec)
            let uneven = minSide < 2.5 && max(outDecaySec, inRiseSec) > 8.0
            target = uneven ? 0.45 * avg + 0.55 * max(minSide * 2.2, 2.5) : avg
            outCurvePower = lerpClamp(outDecaySec, inMin: 2.5, inMax: 12.0, outMin: 1.25, outMax: 0.85)
            inCurvePower = lerpClamp(inRiseSec, inMin: 2.5, inMax: 12.0, outMin: 1.25, outMax: 0.82)
        } else {
            target = min(sanitizeCrossfadeSeconds(crossfadeSeconds), maxDur)
        }

        // A recording that already fades is mixed from the start of its fade and only pulled down in the second half.
        var ownFade: Double?
        if let fadeStart, end - fadeStart > MixConstants.fadeOutMinSeconds { ownFade = fadeStart }
        if ownFade != nil { outCurvePower = 1.0 }
        var outHold = ownFade != nil ? 0.5 : 0.0
        let earliest = outDur * 0.55
        func startFor(_ duration: Double) -> Double {
            max(earliest, min(end - duration, ownFade ?? Double.infinity))
        }

        let match = mode == .automix
            ? matchGrids(trackA, trackB, compatibility: compatibilityScore) : GridMatch(reason: "fixed")
        var reason = match.reason
        var bars = 0
        if let grids = match.grids {
            let barSec = 240.0 / grids.out.bpm
            let scale = mixClamp(1.0 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15)
            let wanted = smartDuration ? target * scale : target
            let longest = min(maxDur, end - earliest)
            var bestDiff = Double.infinity
            for count in MixConstants.beatmatchBars {
                let length = Double(count) * barSec
                let diff = abs(length - wanted)
                if length <= longest && diff < bestDiff {
                    bestDiff = diff
                    bars = count
                }
            }
            if bars == 0 { reason = "too-short" }
        }

        let kind: TransitionKind
        var bassSwap = false
        var durationSec: Double
        let outgoingStartSec: Double
        var incomingStartSec = entry
        var initialPlaybackRate = 1.0
        if let grids = match.grids, bars > 0 {
            kind = .beatmatch
            bassSwap = true
            initialPlaybackRate = grids.rate
            let barSec = 240.0 / grids.out.bpm
            let planned = Double(bars) * barSec
            durationSec = planned
            // The first beat of a bar at or before the ideal start: at most one bar early, never late.
            let outBar = floor((startFor(planned) - grids.out.downbeatSec) / barSec + 1e-9)
            outgoingStartSec = grids.out.downbeatSec + outBar * barSec
            // Starting early must not end early: the last word is heard, so the mix lasts until the audible end.
            let reach = end - outgoingStartSec
            if reach > planned && reach < planned + barSec {
                durationSec = max(planned, min(reach, maxDur))
                // It holds its level only for the added time, then leaves over the planned length.
                if ownFade == nil { outHold = (durationSec - planned) / durationSec }
            }
            let inBarSec = 240.0 / grids.into.bpm
            let first = ceil(-grids.into.downbeatSec / inBarSec - 1e-9)
            let last = floor((inDur * 0.25 - grids.into.downbeatSec) / inBarSec)
            let nearest = mixJsRound((entry - grids.into.downbeatSec) / inBarSec)
            incomingStartSec = max(0.0, grids.into.downbeatSec + max(first, min(last, nearest)) * inBarSec)
        } else {
            if mode == .crossfade {
                kind = .crossfade
                durationSec = target
            } else if compatibilityScore >= 0.4 {
                kind = .crossfade
                bassSwap = true
                durationSec = smartDuration ? target * 0.85 : target
            } else {
                kind = .fade
                durationSec = smartDuration ? mixClamp(target * 0.5, 1.2, 4.5) : target
            }
            durationSec = mixClamp(durationSec, min(MixConstants.minSmartDurationSeconds, maxDur), maxDur)
            if mode == .crossfade && !smartDuration {
                outgoingStartSec = startFor(durationSec)
            } else {
                // Without a shared beat the drums clash: overlap briefly, once the outgoing song is really ending.
                durationSec = min(durationSec, MixConstants.maxUnsyncedSeconds)
                outgoingStartSec = max(earliest, end - durationSec)
            }
            durationSec = min(durationSec, end - outgoingStartSec)
        }

        let watchEnding = trackA == nil
        var preloadLeadSec = MixConstants.preloadLeadSeconds
        if smartDuration { preloadLeadSec = max(preloadLeadSec, durationSec + 6.0) }
        if watchEnding {
            preloadLeadSec = max(preloadLeadSec, outgoingStartSec - (outDur - MixConstants.unanalyzedPreloadSeconds))
        }

        return TransitionPlan(
            kind: kind,
            durationSec: durationSec,
            outgoingStartSec: outgoingStartSec,
            incomingStartSec: incomingStartSec,
            initialPlaybackRate: initialPlaybackRate,
            bassSwap: bassSwap,
            outCurvePower: outCurvePower,
            inCurvePower: inCurvePower,
            preloadLeadSec: min(outgoingStartSec, preloadLeadSec),
            compatibilityScore: compatibilityScore,
            targetPlaybackRate: 1.0,
            outHold: outHold,
            watchEnding: watchEnding,
            reason: reason
        )
    }

    /// The quick fade `EndingWatch` asks for, keeping the entry point of the song that is already prepared.
    static func watchedEndingPlan(_ plan: TransitionPlan, positionSec: Double, durationSec: Double) -> TransitionPlan {
        TransitionPlan(
            kind: .fade,
            durationSec: max(0.0, min(3.0, durationSec - positionSec)),
            outgoingStartSec: positionSec,
            incomingStartSec: plan.incomingStartSec,
            initialPlaybackRate: 1.0,
            bassSwap: false,
            preloadLeadSec: 0.0,
            compatibilityScore: plan.compatibilityScore,
            reason: "watcher"
        )
    }
}

/// Safety net for a song without cues: tells when it has become much quieter than it normally is, near its end.
/// The normal level is the 70th percentile of what was heard so far, in a 0.5 dB histogram from -80 to 0 dB.
struct EndingWatch {
    private static let smoothSamples = 5
    private let durationSec: Double
    private var histogram = [Int](repeating: 0, count: 160)
    private var recent = [Double](repeating: 0.0, count: EndingWatch.smoothSamples)
    private var heard = 0
    private var recentCount = 0
    private var quiet = 0
    private var last = Double.nan
    private var fired = false

    init(durationSec: Double) { self.durationSec = durationSec }

    /// One RMS level (linear, 0...1) every `endingSampleMs`. True once, when the next song should come in now.
    mutating func sample(positionSec: Double, level: Double) -> Bool {
        guard positionSec.isFinite else { return false }
        if abs(positionSec - last) > 0.5 {
            recentCount = 0
            quiet = 0
            fired = false
        }
        last = positionSec
        let rms = level.isFinite && level > 0.0 ? level : 0.0
        let db = min(0.0, 20.0 * log10(max(rms, 1e-4)))
        if db > -60.0 {
            histogram[min(159, Int(floor((db + 80.0) * 2.0)))] += 1
            heard += 1
        }
        recent[recentCount % Self.smoothSamples] = rms
        recentCount += 1
        let left = durationSec - positionSec
        guard !fired, recentCount >= Self.smoothSamples, heard >= 100, durationSec > 60.0, left <= 30.0, left > 0.5 else {
            quiet = 0
            return false
        }
        let smoothDb = 20.0 * log10(max(recent.reduce(0.0, +) / Double(Self.smoothSamples), 1e-4))
        quiet = smoothDb < normalDb() - 12.0 ? quiet + 1 : 0
        fired = quiet >= 10
        return fired
    }

    private func normalDb() -> Double {
        var seen = 0
        for bin in histogram.indices {
            seen += histogram[bin]
            if Double(seen) >= Double(heard) * 0.7 { return -80.0 + (Double(bin) + 0.5) * 0.5 }
        }
        return 0.0
    }
}

/// Pure 3-state Shuffle (`off`, `shuffle`, `smart`) and repeat-all rollover ordering,
/// matching `shared/utils/queue.ts` and Android `SmartQueue.kt`.
enum SmartQueue {
    static let repeatShuffleRecoveryMatches = 5

    private struct IndexedEntry<T> {
        let item: T
        let sourceIndex: Int
    }

    private struct ScoredEntry<T> {
        let entry: IndexedEntry<T>
        let score: Double
    }

    private static func randUnit(_ random: () -> Double) -> Double {
        let value = random()
        if !value.isFinite || value < 0.0 { return 0.0 }
        return value >= 1.0 ? (1.0 - 1e-12) : value
    }

    private static func fisherYates<T>(_ items: inout [T], random: () -> Double) {
        guard items.count > 1 else { return }
        for i in stride(from: items.count - 1, through: 1, by: -1) {
            let j = min(i, max(0, Int(floor(randUnit(random) * Double(i + 1)))))
            items.swapAt(i, j)
        }
    }

    private static func pickSmartCandidate<T>(
        pool: [IndexedEntry<T>],
        anchorAnalysis: MixAnalysisResult?,
        step: Int,
        analysisFor: (T) -> MixAnalysisResult?,
        random: () -> Double
    ) -> IndexedEntry<T> {
        var scored = pool.map { entry in
            ScoredEntry(entry: entry, score: MixAnalysis.trackCompatibilityScore(anchorAnalysis, analysisFor(entry.item)))
        }
        // Stable descending sort matches JS Array.prototype.sort and Kotlin sortedByDescending.
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.entry.sourceIndex < rhs.entry.sourceIndex
        }

        // Every 5th step widens the candidate pool so Smart Shuffle can jump energy/keys.
        let k = (step > 0 && step % 5 == 0) ? scored.count : min(scored.count, 6)
        var weights = [Double](repeating: 0.0, count: k)
        var totalWeight = 0.0
        for i in 0..<k {
            let s = scored[i].score
            let w = s * s + 0.05
            weights[i] = w
            totalWeight += w
        }

        var threshold = randUnit(random) * totalWeight
        for i in 0..<k {
            threshold -= weights[i]
            if threshold <= 0.0 {
                return scored[i].entry
            }
        }
        return scored[k - 1].entry
    }

    private static func chainSmart<T>(
        pool: inout [IndexedEntry<T>],
        initialAnchorAnalysis: MixAnalysisResult?,
        startStep: Int,
        analysisFor: (T) -> MixAnalysisResult?,
        random: () -> Double
    ) -> [T] {
        var ordered: [T] = []
        ordered.reserveCapacity(pool.count)
        var anchorAnalysis = initialAnchorAnalysis
        var step = startStep
        while !pool.isEmpty {
            let chosen = pickSmartCandidate(
                pool: pool,
                anchorAnalysis: anchorAnalysis,
                step: step,
                analysisFor: analysisFor,
                random: random
            )
            if let idx = pool.firstIndex(where: { $0.sourceIndex == chosen.sourceIndex }) {
                pool.remove(at: idx)
            }
            ordered.append(chosen.item)
            anchorAnalysis = analysisFor(chosen.item)
            step += 1
        }
        return ordered
    }

    /// Reorders queue entries strictly after `index` according to `mode`, keeping `entries[0...index]` untouched.
    static func orderPending<T>(
        entries: [T],
        index: Int,
        originalOrder: [String],
        mode: ShuffleMode,
        entryKeyOf: (T) -> String = { String(describing: $0) },
        analysisFor: (T) -> MixAnalysisResult? = { _ in nil },
        seedAnchor: MixAnalysisResult? = nil,
        hasAnchor: Bool? = nil,
        random: () -> Double = { Double.random(in: 0.0..<1.0) }
    ) -> [T] {
        let split = max(0, min(entries.count, index + 1))
        let prefix = Array(entries[0..<split])
        let remaining = Array(entries[split..<entries.count])

        if mode == .off {
            var rankQueues: [String: [Int]] = [:]
            rankQueues.reserveCapacity(originalOrder.count)
            for (i, key) in originalOrder.enumerated() {
                rankQueues[key, default: []].append(i)
            }
            for p in prefix {
                let key = entryKeyOf(p)
                if let list = rankQueues[key], list.count > 1 {
                    rankQueues[key]?.removeFirst()
                }
            }
            let keyed: [(item: T, rank: Int, pos: Int)] = remaining.enumerated().map { (pos, item) in
                let key = entryKeyOf(item)
                let rank: Int
                if var list = rankQueues[key], !list.isEmpty {
                    rank = list.removeFirst()
                    rankQueues[key] = list
                } else {
                    rank = Int.max
                }
                return (item, rank, pos)
            }
            let restored = keyed.sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.pos < rhs.pos
            }.map(\.item)
            return prefix + restored
        }

        if remaining.count <= 1 {
            return entries
        }

        if mode == .shuffle {
            var shuffled = remaining
            fisherYates(&shuffled, random: random)
            return prefix + shuffled
        }

        var pool = remaining.enumerated().map { IndexedEntry(item: $0.element, sourceIndex: $0.offset) }
        fisherYates(&pool, random: random)

        let anchored = hasAnchor ?? ((index >= 0 && index < entries.count) || seedAnchor != nil)
        if anchored {
            let anchorAnalysis = (index >= 0 && index < entries.count) ? analysisFor(entries[index]) : seedAnchor
            let chained = chainSmart(
                pool: &pool,
                initialAnchorAnalysis: anchorAnalysis,
                startStep: 0,
                analysisFor: analysisFor,
                random: random
            )
            return prefix + chained
        }

        let firstIdx = min(pool.count - 1, max(0, Int(floor(randUnit(random) * Double(pool.count)))))
        let first = pool.remove(at: firstIdx)
        let chained = chainSmart(
            pool: &pool,
            initialAnchorAnalysis: analysisFor(first.item),
            startStep: 0,
            analysisFor: analysisFor,
            random: random
        )
        return prefix + [first.item] + chained
    }

    /// Generates the next full queue round when wrapping repeat-all with shuffle/smart shuffle active,
    /// avoiding repeating `entries.last` at slot 0 whenever another distinct track exists.
    static func mixNextRound<T>(
        entries: [T],
        mode: ShuffleMode = .shuffle,
        entryKeyOf: (T) -> String = { String(describing: $0) },
        analysisFor: (T) -> MixAnalysisResult? = { _ in nil },
        random: () -> Double = { Double.random(in: 0.0..<1.0) }
    ) -> [T] {
        guard entries.count > 1 else { return entries }

        if mode == .smart {
            let lastIdx = entries.count - 1
            let last = entries[lastIdx]
            let lastKey = entryKeyOf(last)
            var pool = entries.enumerated().map { IndexedEntry(item: $0.element, sourceIndex: $0.offset) }
            fisherYates(&pool, random: random)

            var firstCandidates = pool.filter { $0.sourceIndex != lastIdx && entryKeyOf($0.item) != lastKey }
            if firstCandidates.isEmpty {
                firstCandidates = pool.filter { $0.sourceIndex != lastIdx }
            }
            if firstCandidates.isEmpty {
                firstCandidates = pool
            }

            let first = pickSmartCandidate(
                pool: firstCandidates,
                anchorAnalysis: analysisFor(last),
                step: 0,
                analysisFor: analysisFor,
                random: random
            )
            if let idx = pool.firstIndex(where: { $0.sourceIndex == first.sourceIndex }) {
                pool.remove(at: idx)
            }
            let tail = chainSmart(
                pool: &pool,
                initialAnchorAnalysis: analysisFor(first.item),
                startStep: 1,
                analysisFor: analysisFor,
                random: random
            )
            return [first.item] + tail
        }

        var mixed = orderPending(
            entries: entries,
            index: -1,
            originalOrder: [],
            mode: .shuffle,
            entryKeyOf: entryKeyOf,
            analysisFor: analysisFor,
            random: random
        )
        if let lastEntry = entries.last, mixed.count > 1, entryKeyOf(mixed[0]) == entryKeyOf(lastEntry) {
            let other = min(mixed.count - 1, max(1, 1 + Int(floor(randUnit(random) * Double(mixed.count - 1)))))
            mixed.swapAt(0, other)
        }
        return mixed
    }
}
