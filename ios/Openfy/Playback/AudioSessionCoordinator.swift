import AVFoundation
import Foundation

/// Owns the `.playback` audio session and reports interruptions and lost outputs.
@MainActor
final class AudioSessionCoordinator {
    enum Event: Equatable {
        case interruptionBegan
        /// iOS says whether resuming is appropriate; playback resumes only when it does.
        case interruptionEnded(shouldResume: Bool)
        /// Headphones or Bluetooth disconnected: pause, never continue on the speaker.
        case outputLost
    }

    var onEvent: ((Event) -> Void)?
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            guard let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let event: Event
            switch type {
            case .began:
                event = .interruptionBegan
            case .ended:
                let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                event = .interruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default:
                return
            }
            MainActor.assumeIsolated { self?.onEvent?(event) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.onEvent?(.outputLost) }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func activate() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Playback still works in the foreground; nothing useful to show the user here.
        }
    }
}
