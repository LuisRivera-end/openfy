import Foundation

enum AudioRouteEvent: Equatable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case outputLost
}

@MainActor
protocol AudioRoute: AnyObject {
    var onEvent: ((AudioRouteEvent) -> Void)? { get set }
    func activate()
    func deactivate()
}

#if os(macOS)
typealias SystemAudioRoute = AudioOutputCoordinator
#else
typealias SystemAudioRoute = AudioSessionCoordinator
#endif
