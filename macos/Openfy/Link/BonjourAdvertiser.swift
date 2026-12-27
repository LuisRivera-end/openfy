import Darwin
import Foundation
import Network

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

    init(id: String, name: String, port: Int, changed: @escaping @Sendable () -> Void) {
        let thread = Thread { [weak self] in
            guard let self else { return }
            let service = NetService(domain: "local.", type: SyncProtocol.serviceType + ".",
                                     name: "Openfy " + name, port: Int32(port))
            let data = Self.txt(id: id, name: name).mapValues { Data($0.utf8) }
            service.schedule(in: .current, forMode: .default)
            service.includesPeerToPeer = true
            _ = service.setTXTRecord(NetService.data(fromTXTRecord: data))
            service.publish()
            defer {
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
