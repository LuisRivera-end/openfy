import Foundation
import Darwin

enum DiscordError: Error { case connection, rejected, invalid }

protocol DiscordTransport: AnyObject {
    var descriptor: Int32 { get }
    func connect() throws
    func publish(_ activity: DiscordActivity?) throws
    func receive() throws
    func close()
}

final class DiscordSocket: DiscordTransport {
    private(set) var descriptor: Int32 = -1
    private var nonce = ""
    private var ready = false

    static func frame(_ opcode: UInt32, _ payload: Data) throws -> Data {
        guard payload.count <= 65536 else { throw DiscordError.invalid }
        var bytes = [opcode.littleEndian, UInt32(payload.count).littleEndian].withUnsafeBytes { Data($0) }
        bytes.append(payload)
        return bytes
    }

    func connect() throws {
        let directory = FileManager.default.temporaryDirectory
        for index in 0..<10 {
            let path = directory.appendingPathComponent("discord-ipc-\(index)").path
            var metadata = stat()
            guard lstat(path, &metadata) == 0, metadata.st_uid == getuid(),
                  metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFSOCK) else { continue }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            let bytes = path.utf8CString
            guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { continue }
            withUnsafeMutableBytes(of: &address.sun_path) { buffer in
                bytes.withUnsafeBufferPointer { buffer.copyBytes(from: UnsafeRawBufferPointer($0)) }
            }
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { continue }
            var on: Int32 = 1
            var timeout = timeval(tv_sec: 1, tv_usec: 0)
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
            else { Darwin.close(fd); continue }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard result == 0 else { Darwin.close(fd); continue }
            descriptor = fd
            do {
                try sendFrame(0, JSONSerialization.data(withJSONObject: ["v": 1, "client_id": "1571729156608229426"]))
                for _ in 0..<4 where !ready { try receive() }
                guard ready else { throw DiscordError.connection }
                return
            } catch { close(); throw error }
        }
        throw DiscordError.connection
    }

    private func sendFrame(_ code: UInt32, _ payload: Data) throws {
        let data = try Self.frame(code, payload)
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            guard let base = buffer.baseAddress else { throw DiscordError.invalid }
            var sent = 0
            while sent < buffer.count {
                let n = Darwin.send(descriptor, base.advanced(by: sent), buffer.count - sent, 0)
                guard n > 0 else { throw DiscordError.connection }
                sent += n
            }
        }
    }

    private func read(_ count: Int) throws -> Data {
        guard (1...65536).contains(count) else { throw DiscordError.invalid }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let base = buffer.baseAddress else { throw DiscordError.invalid }
            let limit = ProcessInfo.processInfo.systemUptime + 2
            var received = 0
            while received < count {
                let n = recv(descriptor, base.advanced(by: received), count - received, 0)
                guard n > 0, ProcessInfo.processInfo.systemUptime < limit else { throw DiscordError.connection }
                received += n
            }
        }
        return data
    }

    func receive() throws {
        let header = try read(8)
        let op = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian }
        let size = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian }
        let data = try read(Int(size))
        if op == 3 { try sendFrame(4, data); return }
        if op == 4 { return }
        guard op == 1, let message = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw DiscordError.connection }
        if message["evt"] as? String == "READY" { ready = true }
        if message["evt"] as? String == "ERROR" {
            if let id = message["nonce"] as? String, id != nonce { return }
            let details = message["data"] as? [String: Any]
            let text = (details?["message"] as? String)?.lowercased() ?? ""
            if text.contains("image") || text.contains("asset") { throw DiscordError.rejected }
            throw DiscordError.connection
        }
    }

    func publish(_ activity: DiscordActivity?) throws {
        nonce = UUID().uuidString
        var args: [String: Any] = ["pid": getpid(), "activity": NSNull()]
        if let activity {
            var value: [String: Any] = ["type": 2, "details": activity.details,
                "assets": ["large_image": activity.image, "large_text": activity.largeText]]
            if !activity.state.isEmpty { value["state"] = activity.state }
            if let start = activity.start, let end = activity.end {
                value["timestamps"] = ["start": Int64(start.timeIntervalSince1970), "end": Int64(end.timeIntervalSince1970)]
            }
            args["activity"] = value
        }
        try sendFrame(1, JSONSerialization.data(withJSONObject: ["cmd": "SET_ACTIVITY", "args": args, "nonce": nonce]))
    }

    func close() {
        if descriptor >= 0 { Darwin.close(descriptor); descriptor = -1 }
        ready = false
    }

    deinit { close() }
}
