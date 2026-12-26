import AppKit
import CoreAudio

/// A default-output change alone is not a disconnection. Inspect the device
/// that was rendering, even when HAL delivers the default notification first.
@MainActor
final class AudioOutputCoordinator: AudioRoute {
    var onEvent: ((AudioRouteEvent) -> Void)?
    private let center: NotificationCenter

    init(workspaceNotifications: NotificationCenter? = nil) {
        center = workspaceNotifications ?? NSWorkspace.shared.notificationCenter
    }

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var current: AudioDeviceID?
    private var systemListener: AudioObjectPropertyListenerBlock?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var asleep = false
    private var generation = 0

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

    func activate() {
        guard sleepObserver == nil else { refresh(); return }
        generation &+= 1
        let token = generation
        sleepObserver = center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.asleep = true
                self.onEvent?(.interruptionBegan)
            }
        }
        wakeObserver = center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == token else { return }
                self.asleep = false
                self.onEvent?(.interruptionEnded(shouldResume: false))
                self.refresh()
            }
        }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.refresh()
            }
        }
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        if AudioObjectAddPropertyListenerBlock(system, &property, .main, block) == noErr { systemListener = block }
        refresh()
    }

    nonisolated static func lostOutput(previous: AudioDeviceID?, alive: UInt32?) -> Bool {
        previous != nil && alive == 0
    }

    private func refresh() {
        guard !asleep else { return }
        let previous = current
        let alive = previous.flatMap { read($0, kAudioDevicePropertyDeviceIsAlive) }
        let lost = Self.lostOutput(previous: previous, alive: alive)
        let next = read(system, kAudioHardwarePropertyDefaultOutputDevice) ?? previous
        if lost || next != previous {
            detachDevice()
            if let next, next != kAudioObjectUnknown, !(lost && next == previous) {
                current = next
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    Task { @MainActor in
                        guard let self, self.current == next else { return }
                        self.refresh()
                    }
                }
                var property = address(kAudioDevicePropertyDeviceIsAlive)
                if AudioObjectAddPropertyListenerBlock(next, &property, .main, block) == noErr { deviceListener = block }
            }
            if lost { onEvent?(.outputLost) }
        }
    }

    private func detachDevice() {
        if let current, let deviceListener {
            var property = address(kAudioDevicePropertyDeviceIsAlive)
            AudioObjectRemovePropertyListenerBlock(current, &property, .main, deviceListener)
        }
        deviceListener = nil
        current = nil
    }

    func deactivate() {
        generation &+= 1
        detachDevice()
        if let systemListener {
            var property = address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(system, &property, .main, systemListener)
        }
        systemListener = nil
        if let sleepObserver { center.removeObserver(sleepObserver) }
        if let wakeObserver { center.removeObserver(wakeObserver) }
        sleepObserver = nil
        wakeObserver = nil
        asleep = false
    }
}
