import AppKit
import CoreAudio

/// A default-output change alone is not a disconnection. Inspect the device
/// that was rendering, even when HAL delivers the default notification first.
@MainActor
final class AudioOutputCoordinator: AudioRoute {
    var onEvent: ((AudioRouteEvent) -> Void)?
    private let center: NotificationCenter
    private let hal = HALState()

    init(workspaceNotifications: NotificationCenter? = nil) {
        center = workspaceNotifications ?? NSWorkspace.shared.notificationCenter
    }

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var generation = 0

    deinit {
        hal.deactivate()
    }

    func activate() {
        guard sleepObserver == nil else {
            hal.refresh()
            return
        }
        generation &+= 1
        let token = generation
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.hal.setAsleep(true)
                self.onEvent?(.interruptionBegan)
            }
        }
        wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.onEvent?(.interruptionEnded(shouldResume: false))
                self.hal.setAsleep(false)
            }
        }
        hal.activate { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.onEvent?(.outputLost)
            }
        }
    }

    nonisolated static func lostOutput(previous: AudioDeviceID?, alive: UInt32?) -> Bool {
        previous != nil && alive == 0
    }

    func deactivate() {
        generation &+= 1
        hal.deactivate()
        if let sleepObserver { center.removeObserver(sleepObserver) }
        if let wakeObserver { center.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil
    }
}

/// Runs CoreAudio HAL registration and property queries off the main thread so first playback
/// never blocks on HAL initialization or XPC. All mutable fields live strictly on `queue`.
private final class HALState: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.openfy.audio-output", qos: .userInitiated)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var active = false
    private var asleep = false
    private var current: AudioDeviceID?
    private var systemListener: AudioObjectPropertyListenerBlock?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var onOutputLost: (@Sendable () -> Void)?

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var property = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let error = AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value)
        if error == kAudioHardwareBadObjectError || error == kAudioHardwareBadDeviceError { return 0 }
        return error == noErr ? value : nil
    }

    func activate(onOutputLost: @escaping @Sendable () -> Void) {
        queue.async {
            self.onOutputLost = onOutputLost
            self.asleep = false
            if !self.active {
                self.active = true
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.refreshOnQueue()
                }
                var property = self.address(kAudioHardwarePropertyDefaultOutputDevice)
                if AudioObjectAddPropertyListenerBlock(self.system, &property, self.queue, block) == noErr {
                    self.systemListener = block
                }
            }
            self.refreshOnQueue()
        }
    }

    func refresh() {
        queue.async {
            self.refreshOnQueue()
        }
    }

    func setAsleep(_ value: Bool) {
        queue.async {
            self.asleep = value
            if !value {
                self.refreshOnQueue()
            }
        }
    }

    func deactivate() {
        queue.async {
            self.active = false
            self.asleep = false
            self.onOutputLost = nil
            self.detachDeviceOnQueue()
            if let systemListener = self.systemListener {
                var property = self.address(kAudioHardwarePropertyDefaultOutputDevice)
                AudioObjectRemovePropertyListenerBlock(self.system, &property, self.queue, systemListener)
                self.systemListener = nil
            }
        }
    }

    private func refreshOnQueue() {
        guard active, !asleep else { return }
        let previous = current
        let alive = previous.flatMap { read($0, kAudioDevicePropertyDeviceIsAlive) }
        let lost = AudioOutputCoordinator.lostOutput(previous: previous, alive: alive)
        let next = read(system, kAudioHardwarePropertyDefaultOutputDevice) ?? previous
        if lost || next != previous {
            detachDeviceOnQueue()
            if let next, next != kAudioObjectUnknown, !(lost && next == previous) {
                current = next
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    guard let self, self.current == next else { return }
                    self.refreshOnQueue()
                }
                var property = address(kAudioDevicePropertyDeviceIsAlive)
                if AudioObjectAddPropertyListenerBlock(next, &property, queue, block) == noErr {
                    deviceListener = block
                }
            }
            if lost {
                onOutputLost?()
            }
        }
    }

    private func detachDeviceOnQueue() {
        if let current, let deviceListener {
            var property = address(kAudioDevicePropertyDeviceIsAlive)
            AudioObjectRemovePropertyListenerBlock(current, &property, queue, deviceListener)
        }
        deviceListener = nil
        current = nil
    }
}
