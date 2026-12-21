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

    var outgoing: TransitionTrackInput = .init()
    var incoming: TransitionTrackInput = .init()
    var inOrder = false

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
    static let minEffectiveDurationSec = 0.25
    static let schedulingLeadSec = 0.8

    // Allow one ramp tick for the timer callback and the audio render queue.
    static func shouldStopForSleep(remaining: Double?, startDelay: Double) -> Bool {
        guard let remaining else { return false }
        return remaining <= max(0, startDelay) + 0.05
    }

    static func evaluate(_ snapshot: MixPlaybackSnapshot) -> MixMonitorAction {
        let mode = MixAnalysis.sanitizeTransitionMode(snapshot.mode)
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
        guard snapshot.currentDurationSec.isFinite, snapshot.currentDurationSec > 0 else {
            return .none
        }
        if snapshot.failedPreloadKey == targetKey {
            return .none
        }

        let nextDurationSec = (snapshot.nextDurationSec.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
            ?? snapshot.currentDurationSec

        let plan = MixAnalysis.computeTransitionPlan(
            trackA: snapshot.currentAnalysis,
            trackB: snapshot.nextAnalysis,
            durationASec: snapshot.currentDurationSec,
            durationBSec: nextDurationSec,
            mode: mode,
            crossfadeSeconds: snapshot.crossfadeSeconds,
            smartDuration: snapshot.smartDuration,
            outgoing: snapshot.outgoing,
            incoming: snapshot.incoming,
            inOrder: snapshot.inOrder
        )

        let posSec = max(0.0, snapshot.positionSec.isFinite ? snapshot.positionSec : 0.0)
        let leadRemaining = plan.outgoingStartSec - posSec
        if leadRemaining > plan.preloadLeadSec + (plan.kind == .none ? 0 : preloadBufferMarginSec) {
            return snapshot.preloadedKey != nil ? .cancelPreload : .none
        }

        let needsPrepare = snapshot.preloadedKey != targetKey
        if needsPrepare {
            return .preload(targetKey: targetKey, plan: plan)
        }

        if let priorPlan = snapshot.preloadedPlan, needsReconfigure(prior: priorPlan, next: plan) {
            return .reconfigurePreload(plan: plan)
        }

        if leadRemaining <= schedulingLeadSec && snapshot.isStandbyReady {
            let timing = startTiming(plan: plan, position: posSec)
            return .beginTransition(plan: plan, effectiveDurationSec: timing.duration)
        }
        return .none
    }

    static func needsReconfigure(prior: TransitionPlan, next: TransitionPlan) -> Bool {
        prior != next
    }

    static func startTiming(plan: TransitionPlan, position: Double) -> (delay: Double, offset: Double, duration: Double, hold: Double) {
        let delta = plan.outgoingStartSec - position
        let late = max(0, -delta)
        let remaining = plan.durationSec - late
        return (max(0, delta), plan.incomingStartSec + late * plan.initialPlaybackRate,
                remaining < minEffectiveDurationSec ? 0 : remaining, max(0, plan.rateHoldSec - late))
    }

    static func bassGains(progress: Double) -> (outgoing: Float, incoming: Float) {
        let cut = MixConstants.bassSwapCutDb
        let outgoing = min(1, max(0, (progress - 0.15) / 0.60))
        let incoming = min(1, max(0, (progress - 0.25) / 0.60))
        return (Float(cut * outgoing), Float(cut * (1 - incoming)))
    }

    static func playbackRate(elapsedSec: Double, plan: TransitionPlan, hold: Double? = nil) -> Float {
        guard plan.rateRecoverSec > 0 else { return Float(plan.targetPlaybackRate) }
        let delta = MixConstants.beatmatchMaxDiff
        let initial = min(1 + delta, max(1 - delta, plan.initialPlaybackRate))
        let t = min(1, max(0, (elapsedSec - (hold ?? plan.rateHoldSec)) / plan.rateRecoverSec))
        return Float(initial + (plan.targetPlaybackRate - initial) * t)
    }

    /// Computes equal-power volumes and the independent beatmatch rate at `elapsedSec`.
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

        return MixRampFrame(
            progress: progress,
            outgoingVolume: Float(gains.outGain),
            incomingVolume: Float(gains.inGain),
            incomingRate: playbackRate(elapsedSec: safeElapsed, plan: plan),
            isComplete: progress >= 1.0
        )
    }
}

/// Keep the spectral time stretcher running between tempo changes. The volume
/// ramp needs frequent updates, but the promoted player's rate does not.
struct BeatmatchRecovery {
    private let plan: TransitionPlan
    private let start: Double
    private var lastStep = 0.0
    var isComplete: Bool { lastStep >= plan.rateRecoverSec }

    init?(plan: TransitionPlan, hostStart: Double, hold: Double) {
        guard plan.rateRecoverSec > 0, plan.initialPlaybackRate != plan.targetPlaybackRate else { return nil }
        self.plan = plan
        start = hostStart + hold
    }

    mutating func nextRate(at hostTime: Double) -> Float? {
        let elapsed = hostTime - start
        guard elapsed.isFinite, !isComplete else { return nil }
        let step = min(plan.rateRecoverSec, floor(elapsed))
        guard step > lastStep else { return nil }
        lastStep = step
        return MixTransitionEvaluator.playbackRate(elapsedSec: step, plan: plan, hold: 0)
    }
}
