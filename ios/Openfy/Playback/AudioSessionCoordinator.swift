import AVFoundation
import Foundation

/// Owns the `.playback` audio session and reports interruptions and lost outputs.
@MainActor
final class AudioSessionCoordinator: AudioRoute {
    var onEvent: ((AudioRouteEvent) -> Void)?
    private var isActivated = false
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            guard let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let event: AudioRouteEvent
            switch type {
            case .began:
                event = .interruptionBegan
            case .ended:
                let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                event = .interruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default:
                return
            }
            MainActor.assumeIsolated {
                if event == .interruptionBegan { self?.isActivated = false }
                self?.onEvent?(event)
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isActivated = false }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                self?.isActivated = false
                self?.onEvent?(.outputLost)
            }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func deactivate() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if isActivated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        isActivated = false
    }

    func beginRecognition() throws {
        let session = AVAudioSession.sharedInstance()
        isActivated = false
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            endRecognition()
            throw error
        }
    }

    func endRecognition() {
        let session = AVAudioSession.sharedInstance()
        // A remote play command may already have restored playback while the sheet was open.
        guard session.category != .playback else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback, mode: .default)
        isActivated = false
    }

    func activate() {
        // Ordinary pauses keep the session active. Reconfiguring it on every tap
        // makes a synchronous round trip to the system audio service.
        guard !isActivated else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            isActivated = true
        } catch {
            // Playback still works in the foreground; nothing useful to show the user here.
        }
    }
}
