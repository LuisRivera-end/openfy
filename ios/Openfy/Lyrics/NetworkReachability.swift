import Foundation
import Network

extension Notification.Name {
    static let openfyNetworkBecameOnline = Notification.Name("app.openfy.networkBecameOnline")
}

/// Observes network reachability via `NWPathMonitor` on a dedicated queue with lock-protected state.
/// Defaults to `isOnline == true` until the first path update arrives, and posts
/// `.openfyNetworkBecameOnline` on the main queue whenever connectivity transitions from offline to online.
final class NetworkReachability: @unchecked Sendable {
    static let shared = NetworkReachability()

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "app.openfy.network-reachability", qos: .utility)
    private let lock = NSLock()
    private let notificationCenter: NotificationCenter
    private var online = true
    private var started = false

    init(notificationCenter: NotificationCenter = .default) {
        self.monitor = NWPathMonitor()
        self.notificationCenter = notificationCenter
    }

    deinit {
        monitor.cancel()
    }

    var isOnline: Bool {
        lock.withLock { online }
    }

    func start() {
        let shouldStart: Bool = lock.withLock {
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handleStatusUpdate(isOnline: path.status == .satisfied)
        }
        monitor.start(queue: queue)
    }

    internal func handleStatusUpdate(isOnline nextOnline: Bool) {
        let becameOnline: Bool = lock.withLock {
            let wasOnline = online
            online = nextOnline
            return !wasOnline && nextOnline
        }
        if becameOnline {
            let center = notificationCenter
            DispatchQueue.main.async {
                center.post(name: .openfyNetworkBecameOnline, object: self)
            }
        }
    }
}
