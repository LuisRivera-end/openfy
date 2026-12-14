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
    static let beatPhraseCandidates: [Int] = [2, 4, 8, 12, 16, 24, 32, 48, 64]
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
        mixAnalyzedAt: Int64 = 0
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
        targetPlaybackRate: Double = 1.0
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

    static func snapOutgoingStartToBeat(_ start: Double, _ analysis: MixAnalysisResult?) -> Double {
        guard start.isFinite, let analysis, isBpmReliable(analysis) else { return start }
        let period = 60 / analysis.bpm
        let offset = Double(analysis.beatOffsetMs) / 1000
        let k = floor((start - offset) / period + 1e-9)
        var snapped = offset + k * period
        if snapped < 0 { snapped = offset + (k + 1) * period }
        return snapped.isFinite ? snapped : start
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
    static func equalPowerOutGain(progress: Double, outCurvePower: Double = 1.0) -> Double {
        let t = progress.isFinite ? mixClamp(progress, 0.0, 1.0) : 0.0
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
        inCurvePower: Double = 1.0
    ) -> EqualPowerGains {
        EqualPowerGains(
            outGain: equalPowerOutGain(progress: progress, outCurvePower: outCurvePower),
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

    private static func snapIncomingStartToBeat(
        incomingStartSec: Double,
        inDur: Double,
        analysis: MixAnalysisResult?
    ) -> Double {
        guard let analysis, analysis.bpm.isFinite, analysis.bpm > 0.0 else {
            return incomingStartSec
        }
        let beatPeriod = 60.0 / analysis.bpm
        let offsetSec = Double(analysis.beatOffsetMs) / 1000.0
        let maxWindow = inDur * 0.25
        let kMin = ceil((0.0 - offsetSec) / beatPeriod)
        let kMax = floor((maxWindow - offsetSec) / beatPeriod)
        if kMin > kMax { return incomingStartSec }
        let k = mixClamp(mixJsRound((incomingStartSec - offsetSec) / beatPeriod), kMin, kMax)
        return mixClamp(offsetSec + k * beatPeriod, 0.0, maxWindow)
    }

    private static func computeSmartTransitionPlan(
        mode: TransitionMode,
        outDur: Double,
        inDur: Double,
        outAnalysis: MixAnalysisResult?,
        inAnalysis: MixAnalysisResult?,
        compatibilityScore: Double
    ) -> TransitionPlan {
        let maxSafeDur = min(outDur * 0.4, inDur * 0.4)
        if maxSafeDur < 0.5 {
            return nonePlan(outgoingDurationSec: outDur, compatibilityScore: compatibilityScore)
        }

        let outroStartMsVal = outAnalysis?.outroStartMs.map(Double.init) ?? Double.nan
        let hasValidOutro = outroStartMsVal.isFinite &&
            outroStartMsVal > outDur * 0.6 * 1000.0 &&
            outroStartMsVal <= outDur * 1000.0
        let outActiveEnd = hasValidOutro ? outroStartMsVal / 1000.0 : outDur

        let maxOutDecay = max(0.5, min(MixConstants.maxSmartOutroWindowSeconds, outDur * 0.38))
        let outroFadeStartMs = outAnalysis?.outroFadeStartMs.map(Double.init)
        let outDecaySec: Double
        if let outroFadeStartMs,
           outroFadeStartMs.isFinite,
           outroFadeStartMs >= outDur * 0.55 * 1000.0,
           outroFadeStartMs <= outActiveEnd * 1000.0 {
            outDecaySec = mixClamp(outActiveEnd - outroFadeStartMs / 1000.0, 0.5, maxOutDecay)
        } else if hasValidOutro && outroStartMsVal < outDur * 1000.0 {
            outDecaySec = mixClamp((outDur - outActiveEnd) * 1.4, 2.0, 14.0)
        } else {
            outDecaySec = mixClamp(outDur * 0.045, 3.0, 12.0)
        }

        let maxIntroSec = min(inDur * 0.25, 20.0)
        let introEndMsVal = inAnalysis?.introEndMs.map(Double.init) ?? Double.nan
        let hasValidIntro = introEndMsVal.isFinite &&
            introEndMsVal > 0.0 &&
            introEndMsVal <= maxIntroSec * 1000.0
        let inEntry = hasValidIntro ? introEndMsVal / 1000.0 : 0.0

        let maxInRise = max(0.5, min(MixConstants.maxSmartOutroWindowSeconds, inDur * 0.38))
        let introPeakMs = inAnalysis?.introPeakMs.map(Double.init)
        let inRiseSec: Double
        if let introPeakMs,
           introPeakMs.isFinite,
           introPeakMs >= inEntry * 1000.0,
           introPeakMs <= min(inDur * 0.35, MixConstants.maxSmartOutroWindowSeconds + inEntry) * 1000.0 {
            inRiseSec = mixClamp(introPeakMs / 1000.0 - inEntry, 0.5, maxInRise)
        } else if hasValidIntro {
            inRiseSec = mixClamp(inEntry * 1.2 + 2.0, 2.0, 14.0)
        } else {
            inRiseSec = mixClamp(inDur * 0.04, 3.0, 12.0)
        }

        let avg = 0.55 * outDecaySec + 0.45 * inRiseSec
        let minSide = min(outDecaySec, inRiseSec)
        let maxSide = max(outDecaySec, inRiseSec)
        let rawSmartDur = (minSide < 2.5 && maxSide > 8.0)
            ? (0.45 * avg + 0.55 * max(minSide * 2.2, 2.5))
            : avg

        let minDur = min(MixConstants.minSmartDurationSeconds, maxSafeDur)
        let kind: TransitionKind
        var durationSec: Double
        let bassSwap: Bool
        var initialPlaybackRate = 1.0

        if mode == .crossfade {
            kind = .crossfade
            bassSwap = false
            durationSec = mixClamp(rawSmartDur, minDur, maxSafeDur)
        } else {
            let match: BpmMatchResult?
            if let outAnalysis, let inAnalysis, isBpmReliable(outAnalysis), isBpmReliable(inAnalysis) {
                match = bpmMatch(fromBpm: outAnalysis.bpm, toBpm: inAnalysis.bpm)
            } else {
                match = nil
            }
            if let match,
               let outAnalysis,
               match.diffFraction <= MixConstants.beatmatchMaxDiff,
               compatibilityScore >= 0.65 {
                kind = .beatmatch
                bassSwap = true
                initialPlaybackRate = mixClamp(
                    match.ratio,
                    1.0 - MixConstants.beatmatchMaxDiff,
                    1.0 + MixConstants.beatmatchMaxDiff
                )
                let scale = mixClamp(1.0 + (compatibilityScore - 0.75) * 0.35, 0.95, 1.15)
                let targetDur = mixClamp(rawSmartDur * scale, minDur, maxSafeDur)
                let beatSec = 60.0 / outAnalysis.bpm
                var bestCand = targetDur
                var bestDiff = Double.infinity
                for beats in MixConstants.beatPhraseCandidates {
                    let cand = Double(beats) * beatSec
                    if cand >= minDur && cand <= maxSafeDur {
                        let diff = abs(cand - targetDur)
                        if diff < bestDiff {
                            bestDiff = diff
                            bestCand = cand
                        }
                    }
                }
                durationSec = bestCand
            } else if compatibilityScore >= 0.4 {
                kind = .crossfade
                bassSwap = true
                durationSec = mixClamp(rawSmartDur * 0.85, minDur, maxSafeDur)
            } else {
                kind = .fade
                bassSwap = false
                durationSec = mixClamp(rawSmartDur * 0.5, min(1.2, maxSafeDur), min(4.5, maxSafeDur))
            }
        }

        let rawOutStart = max(outDur * 0.55, min(outDur - durationSec, outActiveEnd - durationSec))
        var outgoingStartSec = mixClamp(rawOutStart, 0.0, max(0.0, outDur - 0.5))
        durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))

        var incomingStartSec = inEntry
        if kind == .beatmatch {
            outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, outAnalysis)
            durationSec = min(durationSec, max(0, outDur - outgoingStartSec))
            incomingStartSec = snapIncomingStartToBeat(
                incomingStartSec: incomingStartSec,
                inDur: inDur,
                analysis: inAnalysis
            )
        }

        let outCurvePower = lerpClamp(outDecaySec, inMin: 2.5, inMax: 12.0, outMin: 1.25, outMax: 0.85)
        let inCurvePower = lerpClamp(inRiseSec, inMin: 2.5, inMax: 12.0, outMin: 1.25, outMax: 0.82)
        let preloadLeadSec = min(outgoingStartSec, max(MixConstants.preloadLeadSeconds, durationSec + 6.0))

        return TransitionPlan(
            kind: kind,
            durationSec: durationSec,
            outgoingStartSec: outgoingStartSec,
            incomingStartSec: incomingStartSec,
            initialPlaybackRate: initialPlaybackRate,
            bassSwap: bassSwap,
            outCurvePower: outCurvePower,
            inCurvePower: inCurvePower,
            preloadLeadSec: preloadLeadSec,
            compatibilityScore: compatibilityScore,
            targetPlaybackRate: 1.0
        )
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
        let cleanMode = sanitizeTransitionMode(mode)
        let outDur = durationASec.isFinite ? max(0.0, durationASec) : 0.0
        let inDur = durationBSec.isFinite ? max(0.0, durationBSec) : 0.0
        let compatibilityScore = trackCompatibilityScore(trackA, trackB)

        if cleanMode == .off || outDur <= 1.0 || inDur <= 1.0 {
            return nonePlan(outgoingDurationSec: outDur, compatibilityScore: compatibilityScore)
        }

        if inOrder && isAlbumContinuation(outgoing, incoming) {
            return nonePlan(outgoingDurationSec: outDur, compatibilityScore: compatibilityScore)
        }

        if smartDuration {
            return computeSmartTransitionPlan(
                mode: cleanMode,
                outDur: outDur,
                inDur: inDur,
                outAnalysis: trackA,
                inAnalysis: trackB,
                compatibilityScore: compatibilityScore
            )
        }

        let maxDur = min(sanitizeCrossfadeSeconds(crossfadeSeconds), min(outDur * 0.35, inDur * 0.35))
        if maxDur < 0.5 {
            return nonePlan(outgoingDurationSec: outDur, compatibilityScore: compatibilityScore)
        }

        if cleanMode == .crossfade {
            let durationSec = maxDur
            let outgoingStartSec = max(0.0, outDur - durationSec)
            return TransitionPlan(
                kind: .crossfade,
                durationSec: durationSec,
                outgoingStartSec: outgoingStartSec,
                incomingStartSec: 0.0,
                initialPlaybackRate: 1.0,
                bassSwap: false,
                outCurvePower: 1.0,
                inCurvePower: 1.0,
                preloadLeadSec: min(MixConstants.preloadLeadSeconds, outgoingStartSec),
                compatibilityScore: compatibilityScore,
                targetPlaybackRate: 1.0
            )
        }

        let match: BpmMatchResult?
        if let trackA, let trackB, isBpmReliable(trackA), isBpmReliable(trackB) {
            match = bpmMatch(fromBpm: trackA.bpm, toBpm: trackB.bpm)
        } else {
            match = nil
        }
        let kind: TransitionKind
        var durationSec = maxDur
        let bassSwap: Bool
        var initialPlaybackRate = 1.0

        if let match,
           match.diffFraction <= MixConstants.beatmatchMaxDiff,
           compatibilityScore >= 0.65 {
            kind = .beatmatch
            bassSwap = true
            initialPlaybackRate = mixClamp(
                match.ratio,
                1.0 - MixConstants.beatmatchMaxDiff,
                1.0 + MixConstants.beatmatchMaxDiff
            )
        } else if compatibilityScore >= 0.4 {
            kind = .crossfade
            bassSwap = true
        } else {
            kind = .fade
            durationSec = min(maxDur, 4.0)
            bassSwap = false
        }

        let baseOut = max(0.0, outDur - durationSec)
        var outgoingStartSec = baseOut
        if let outroStartMs = trackA?.outroStartMs {
            let outroSec = Double(outroStartMs) / 1000.0
            if outroSec.isFinite && outroSec >= outDur * 0.6 && outroSec <= outDur - min(durationSec, 2.0) {
                if outDur - outroSec <= durationSec * 1.5 {
                    outgoingStartSec = min(baseOut, outroSec)
                } else {
                    outgoingStartSec = max(outDur * 0.65, min(baseOut, outroSec))
                }
                outgoingStartSec = max(outDur * 0.6, min(baseOut, outgoingStartSec))
                durationSec = min(durationSec, max(0.0, outDur - outgoingStartSec))
            }
        }

        var incomingStartSec = 0.0
        let maxIntroSec = min(inDur * 0.25, 20.0)
        if let introEndMs = trackB?.introEndMs {
            let introMs = Double(introEndMs)
            if introMs.isFinite && introMs > 0.0 && introMs <= maxIntroSec * 1000.0 {
                incomingStartSec = introMs / 1000.0
            }
        }
        if kind == .beatmatch {
            outgoingStartSec = snapOutgoingStartToBeat(outgoingStartSec, trackA)
            durationSec = min(durationSec, max(0, outDur - outgoingStartSec))
            incomingStartSec = snapIncomingStartToBeat(incomingStartSec: incomingStartSec, inDur: inDur, analysis: trackB)
        }

        return TransitionPlan(
            kind: kind,
            durationSec: durationSec,
            outgoingStartSec: outgoingStartSec,
            incomingStartSec: incomingStartSec,
            initialPlaybackRate: initialPlaybackRate,
            bassSwap: bassSwap,
            outCurvePower: 1.0,
            inCurvePower: 1.0,
            preloadLeadSec: min(MixConstants.preloadLeadSeconds, outgoingStartSec),
            compatibilityScore: compatibilityScore,
            targetPlaybackRate: 1.0
        )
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
