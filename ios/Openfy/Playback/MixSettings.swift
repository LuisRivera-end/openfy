import Combine
import Foundation

/// Persisted Mixup preferences (transitions, crossfade duration, smart duration, 3-state shuffle,
/// and cellular streaming analysis), sanitized via `MixAnalysis`.
@MainActor
final class MixSettings: ObservableObject {
    private enum Keys {
        static let layout = "openfy.mix.layout.v1"
        static let transitionMode = "openfy.mix.transitionMode.v1"
        static let crossfadeSeconds = "openfy.mix.crossfadeSeconds.v1"
        static let smartDuration = "openfy.mix.smartDuration.v1"
        static let shuffleMode = "openfy.mix.shuffleMode.v1"
        static let analyzeOnCellular = "openfy.mix.analyzeOnCellular.v1"
    }

    @Published private(set) var layout: MixScene.Arrangement
    @Published private(set) var transitionMode: TransitionMode
    @Published private(set) var crossfadeSeconds: Double
    @Published private(set) var smartDuration: Bool
    @Published private(set) var shuffleMode: ShuffleMode
    @Published private(set) var analyzeOnCellular: Bool

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = MixScene.parseArrangement(defaults.string(forKey: Keys.layout))

        let rawMode = defaults.string(forKey: Keys.transitionMode)
        self.transitionMode = MixAnalysis.sanitizeTransitionMode(rawMode)

        if defaults.object(forKey: Keys.crossfadeSeconds) != nil {
            self.crossfadeSeconds = MixAnalysis.sanitizeCrossfadeSeconds(
                defaults.double(forKey: Keys.crossfadeSeconds)
            )
        } else {
            self.crossfadeSeconds = MixConstants.defaultCrossfadeSeconds
        }

        if defaults.object(forKey: Keys.smartDuration) != nil {
            self.smartDuration = MixAnalysis.sanitizeSmartDuration(
                defaults.bool(forKey: Keys.smartDuration)
            )
        } else {
            self.smartDuration = MixConstants.defaultSmartDuration
        }

        let rawShuffle = defaults.string(forKey: Keys.shuffleMode)
        self.shuffleMode = MixAnalysis.normalizeShuffleMode(rawShuffle)

        if defaults.object(forKey: Keys.analyzeOnCellular) != nil {
            self.analyzeOnCellular = defaults.bool(forKey: Keys.analyzeOnCellular)
        } else {
            self.analyzeOnCellular = false
        }
    }

    var isTransitionsActive: Bool {
        transitionMode != .off
    }

    /// Short Spanish summary for the Settings hub row (matches Android `transitionsHubSummary`).
    var summaryText: String {
        switch transitionMode {
        case .off:
            return "Desactivado"
        case .crossfade:
            let detail = smartDuration ? "Auto" : Self.formatSecondsShort(crossfadeSeconds)
            return "Fundido · \(detail)"
        case .automix:
            let detail = smartDuration ? "Auto" : Self.formatSecondsShort(crossfadeSeconds)
            return "AutoMix · \(detail)"
        }
    }

    func setLayout(_ value: MixScene.Arrangement) {
        layout = value
        defaults.set(value.key, forKey: Keys.layout)
    }

    func setTransitionMode(_ mode: TransitionMode) {
        let sanitized = MixAnalysis.sanitizeTransitionMode(mode)
        guard sanitized != transitionMode else { return }
        transitionMode = sanitized
        defaults.set(sanitized.wire, forKey: Keys.transitionMode)
    }

    func setCrossfadeSeconds(_ seconds: Double) {
        let sanitized = MixAnalysis.sanitizeCrossfadeSeconds(seconds)
        guard sanitized != crossfadeSeconds else { return }
        crossfadeSeconds = sanitized
        defaults.set(sanitized, forKey: Keys.crossfadeSeconds)
    }

    func resetCrossfadeSeconds() {
        setCrossfadeSeconds(MixConstants.defaultCrossfadeSeconds)
    }

    func setSmartDuration(_ enabled: Bool) {
        let sanitized = MixAnalysis.sanitizeSmartDuration(enabled)
        guard sanitized != smartDuration else { return }
        smartDuration = sanitized
        defaults.set(sanitized, forKey: Keys.smartDuration)
    }

    func setShuffleMode(_ mode: ShuffleMode) {
        guard mode != shuffleMode else { return }
        shuffleMode = mode
        defaults.set(mode.wire, forKey: Keys.shuffleMode)
    }

    func setAnalyzeOnCellular(_ enabled: Bool) {
        guard enabled != analyzeOnCellular else { return }
        analyzeOnCellular = enabled
        defaults.set(enabled, forKey: Keys.analyzeOnCellular)
    }

    /// Formats duration cleanly for visual labels (e.g. `6.0` -> `"6 s"`, `6.5` -> `"6.5 s"`).
    nonisolated static func formatSecondsShort(_ seconds: Double) -> String {
        "\(formatSecondsNumber(seconds)) s"
    }

    /// Formats duration for VoiceOver (e.g. `6.0` -> `"6 segundos"`, `6.5` -> `"6.5 segundos"`).
    nonisolated static func formatSecondsAccessible(_ seconds: Double) -> String {
        "\(formatSecondsNumber(seconds)) segundos"
    }

    private nonisolated static func formatSecondsNumber(_ seconds: Double) -> String {
        let clean = MixAnalysis.sanitizeCrossfadeSeconds(seconds)
        let tenths = Int((clean * 10.0).rounded())
        if tenths % 10 == 0 {
            return "\(tenths / 10)"
        }
        return "\(tenths / 10).\(tenths % 10)"
    }
}
