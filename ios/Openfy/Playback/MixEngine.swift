import Foundation

/// Pure network gating policy for in-memory streaming Mixup analysis.
enum MixNetworkPolicy {
    /// Streaming analysis runs only when transitions need audio cues (AutoMix, or Crossfade with
    /// smart duration), the device is online, Low Data Mode (`isConstrained`) is off, and the route
    /// is non-expensive (Wi-Fi) unless the user opted into cellular analysis.
    static func shouldAnalyzeStream(
        isOnline: Bool,
        isExpensive: Bool,
        isConstrained: Bool = false,
        analyzeOnCellular: Bool,
        transitionMode: TransitionMode,
        smartDuration: Bool = true
    ) -> Bool {
        guard transitionMode != .off else { return false }
        if transitionMode == .crossfade && !smartDuration { return false }
        guard isOnline else { return false }
        if isConstrained { return false }
        if isExpensive && !analyzeOnCellular { return false }
        return true
    }
}

/// Snapshot of playback state passed into `MixTransitionEvaluator`.
struct MixPlaybackSnapshot: Equatable, Sendable {
    let currentIndex: Int
    let queueCount: Int
    let currentKey: String
    let nextKey: String?
    let positionSec: Double
    let currentDurationSec: Double
    let nextDurationSec: Double?
    let currentAnalysis: MixAnalysisResult?
    let nextAnalysis: MixAnalysisResult?
    let mode: TransitionMode
    let crossfadeSeconds: Double
    let smartDuration: Bool
    let isPlaying: Bool
    let isTransitionActive: Bool
    let isStandbyReady: Bool
    let preloadedKey: String?
    let preloadedPlan: TransitionPlan?
    let failedPreloadKey: String?

    var targetKey: String? {
        guard let nextKey else { return nil }
        return "\(currentKey)->\(nextKey)@\(currentIndex + 1)"
    }
}

/// Pure decision returned by `MixTransitionEvaluator.evaluate(_:)`.
enum MixMonitorAction: Equatable, Sendable {
    case none
    case cancelPreload
    case preload(targetKey: String, plan: TransitionPlan)
    case reconfigurePreload(plan: TransitionPlan)
    case beginTransition(plan: TransitionPlan, effectiveDurationSec: Double)
}

/// Pure frame computed on each ~50 ms tick of an active overlap between outgoing and incoming decks.
struct MixRampFrame: Equatable, Sendable {
    let progress: Double
    let outgoingVolume: Float
    let incomingVolume: Float
    let incomingRate: Float
    let isComplete: Bool
}

/// Pure transition scheduling and equal-power/beatmatch ramp math extracted from `PlaybackController`
/// so all timing, volume, rate, last-track, and failure rules are unit-testable without `AVPlayer`.
enum MixTransitionEvaluator {
    static let preloadBufferMarginSec: Double = 2.0
    static let minEffectiveDurationSec: Double = 0.5
    static let rateTolerance: Double = 0.002

    static func evaluate(_ snapshot: MixPlaybackSnapshot) -> MixMonitorAction {
        let mode = MixAnalysis.sanitizeTransitionMode(snapshot.mode)
        if mode == .off {
            return snapshot.preloadedKey != nil ? .cancelPreload : .none
        }
        if snapshot.isTransitionActive {
            return .none
        }
        guard snapshot.isPlaying else {
            return .none
        }
        // Last track in queue never fades into another track.
        guard snapshot.queueCount > 0,
              snapshot.currentIndex >= 0,
              snapshot.currentIndex + 1 < snapshot.queueCount,
              let targetKey = snapshot.targetKey
        else {
            return snapshot.preloadedKey != nil ? .cancelPreload : .none
        }
        guard snapshot.currentDurationSec.isFinite, snapshot.currentDurationSec > 1.0 else {
            return .none
        }
        if snapshot.failedPreloadKey == targetKey {
            return .none
        }

        let nextDurationSec = (snapshot.nextDurationSec.flatMap { $0.isFinite && $0 > 1.0 ? $0 : nil })
            ?? snapshot.currentDurationSec

        let plan = MixAnalysis.computeTransitionPlan(
            trackA: snapshot.currentAnalysis,
            trackB: snapshot.nextAnalysis,
            durationASec: snapshot.currentDurationSec,
            durationBSec: nextDurationSec,
            mode: mode,
            crossfadeSeconds: snapshot.crossfadeSeconds,
            smartDuration: snapshot.smartDuration
        )

        if plan.kind == .none {
            return snapshot.preloadedKey != nil ? .cancelPreload : .none
        }

        let posSec = max(0.0, snapshot.positionSec.isFinite ? snapshot.positionSec : 0.0)
        let leadRemaining = plan.outgoingStartSec - posSec
        if leadRemaining > plan.preloadLeadSec + preloadBufferMarginSec {
            return .none
        }

        let needsPrepare = snapshot.preloadedKey != targetKey
        if needsPrepare {
            return .preload(targetKey: targetKey, plan: plan)
        }

        if let priorPlan = snapshot.preloadedPlan, needsReconfigure(prior: priorPlan, next: plan) {
            return .reconfigurePreload(plan: plan)
        }

        if posSec >= plan.outgoingStartSec && snapshot.isStandbyReady {
            let activePlan = snapshot.preloadedPlan ?? plan
            let actualRemaining = max(0.0, snapshot.currentDurationSec - posSec)
            let effectiveDur = min(activePlan.durationSec, actualRemaining)
            if effectiveDur < minEffectiveDurationSec {
                return .cancelPreload
            }
            return .beginTransition(plan: activePlan, effectiveDurationSec: effectiveDur)
        }

        return .none
    }

    static func needsReconfigure(prior: TransitionPlan, next: TransitionPlan) -> Bool {
        abs(next.incomingStartSec - prior.incomingStartSec) > 0.05
            || abs(next.durationSec - prior.durationSec) > 0.25
            || next.bassSwap != prior.bassSwap
            || next.outCurvePower != prior.outCurvePower
            || next.inCurvePower != prior.inCurvePower
            || abs(next.initialPlaybackRate - prior.initialPlaybackRate) > rateTolerance
    }

    /// Computes equal-power volumes and linear beatmatch rate ramp (back to 1.0x) at `elapsedSec`.
    static func rampFrame(
        elapsedSec: Double,
        durationSec: Double,
        plan: TransitionPlan
    ) -> MixRampFrame {
        let safeDuration = max(durationSec, 0.001)
        let safeElapsed = elapsedSec.isFinite ? max(0.0, elapsedSec) : 0.0
        let progress = min(1.0, max(0.0, safeElapsed / safeDuration))

        let gains = MixAnalysis.equalPowerGains(
            progress: progress,
            outCurvePower: plan.outCurvePower,
            inCurvePower: plan.inCurvePower
        )

        let rate: Double
        if plan.kind == .beatmatch && abs(plan.initialPlaybackRate - 1.0) > rateTolerance {
            let clampedInitial = min(
                1.0 + MixConstants.beatmatchMaxDiff,
                max(1.0 - MixConstants.beatmatchMaxDiff, plan.initialPlaybackRate)
            )
            let interpolated = clampedInitial + (1.0 - clampedInitial) * progress
            rate = min(
                1.0 + MixConstants.beatmatchMaxDiff,
                max(1.0 - MixConstants.beatmatchMaxDiff, interpolated)
            )
        } else {
            rate = 1.0
        }

        return MixRampFrame(
            progress: progress,
            outgoingVolume: Float(gains.outGain),
            incomingVolume: Float(gains.inGain),
            incomingRate: Float(rate),
            isComplete: progress >= 1.0
        )
    }
}
