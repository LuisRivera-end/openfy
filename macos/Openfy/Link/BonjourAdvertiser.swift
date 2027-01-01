import Darwin
import Foundation
import Network

/// Follows one announcement. Without the Local Network permission macOS answers nothing until the person decides, so
/// silence counts as not announced. A rejected one is tried again: the permission may be granted later in Settings.
final class BonjourAnnouncement: NSObject, NetServiceDelegate {
    static let patience: TimeInterval = 3
    static let retry: TimeInterval = 5
    private let report: (Bool) -> Void
    private var reported: Bool?
    private var published = false
    private var since: Date
    private var retryAt: Date?

    init(now: Date = Date(), report: @escaping (Bool) -> Void) {
        since = now
        self.report = report
    }

    func netServiceDidPublish(_ sender: NetService) { accepted() }
    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) { rejected() }

    func accepted() {
        published = true
        retryAt = nil
        tell(true)
    }

    func rejected(now: Date = Date()) {
        published = false
        retryAt = now.addingTimeInterval(Self.retry)
        tell(false)
    }

    /// True when it is time to publish again.
    func tick(now: Date = Date()) -> Bool {
        if !published, now.timeIntervalSince(since) >= Self.patience { tell(false) }
        guard let retryAt, now >= retryAt else { return false }
        self.retryAt = nil
        return true
    }

    private func tell(_ value: Bool) {
        guard reported != value else { return }
        reported = value
        report(value)
    }
}

/// NetService needs a live run loop. Publication, TXT changes and withdrawal all run on this thread.
final class BonjourAdvertiser: @unchecked Sendable {
    private let lock = NSLock()
    private var loop: CFRunLoop?
    private var stopped = false
    private let path = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.openfy.link.path")

    static func txt(id: String, name: String) -> [String: String] {
        ["v": "1", "id": id, "name": name, "os": "mac", "link": "1"]
    }

    init(id: String, name: String, port: Int, announced: @escaping @Sendable (Bool) -> Void = { _ in },
         changed: @escaping @Sendable () -> Void) {
        let thread = Thread { [weak self] in
            guard let self else { return }
            let service = NetService(domain: "local.", type: SyncProtocol.serviceType + ".",
                                     name: "Openfy " + name, port: Int32(port))
            let data = Self.txt(id: id, name: name).mapValues { Data($0.utf8) }
            service.schedule(in: .current, forMode: .default)
            service.includesPeerToPeer = true
            _ = service.setTXTRecord(NetService.data(fromTXTRecord: data))
            let announcement = BonjourAnnouncement(report: announced)
            service.delegate = announcement
            service.publish()
            defer {
                service.delegate = nil
                service.stop()
                service.remove(from: .current, forMode: .default)
                self.lock.withLock { self.loop = nil }
            }
            let active = self.lock.withLock {
                self.loop = CFRunLoopGetCurrent()
                return !self.stopped
            }
            if active {
                while !self.lock.withLock({ self.stopped }) {
                    if !RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.5)) { break }
                    if announcement.tick() { service.publish() }
                }
            }
        }
        thread.name = "Openfy Bonjour"
        thread.start()
        path.pathUpdateHandler = { [weak self] value in
            guard let self, !self.lock.withLock({ self.stopped }) else { return }
            if self.receivedFirst { changed() }
            self.receivedFirst = true
        }
        path.start(queue: queue)
    }

    // Accessed only on the path queue.
    private var receivedFirst = false

    func stop() {
        path.cancel()
        lock.withLock {
            stopped = true
            if let loop { CFRunLoopStop(loop) }
        }
    }

    static func isPrivate(_ ip: String) -> Bool {
        guard LanSyncValidation.isValidIPv4(ip) else { return false }
        if ip.hasPrefix("10.") || ip.hasPrefix("192.168.") { return true }
        guard ip.hasPrefix("172."), let second = ip.split(separator: ".").dropFirst().first.flatMap({ Int($0) })
        else { return false }
        return (16...31).contains(second)
    }

    static func addresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var preferred = Set<String>(), other = Set<String>(), virtual = Set<String>()
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = pointer.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  item.ifa_flags & UInt32(IFF_UP) != 0, item.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(NI_MAXHOST),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            guard isPrivate(ip) else { continue }
            let name = String(cString: item.ifa_name)
            if name.hasPrefix("en") { preferred.insert(ip) }
            else if ["utun", "bridge", "vmnet", "vbox", "tun"].contains(where: { name.hasPrefix($0) }) {
                virtual.insert(ip)
            } else { other.insert(ip) }
        }
        let real = preferred.sorted() + other.subtracting(preferred).sorted()
        return real.isEmpty ? virtual.sorted() : real
    }
}
