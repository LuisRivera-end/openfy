import Foundation
import Network

/// Expose an indexed, single-track DASH resource as on-demand fMP4 HLS.
/// Only the initialization section changes. Every media fragment is byte-for-byte AAC.
struct IndexedAudioPlaylist: Sendable {
    let initialization: Data
    let segments: [ByteRange]
    let playlist: Data

    init?(prefix: Data, total: Int64) {
        guard let reader = try? FragmentedAACReader(initSegment: prefix), reader.audioObjectType == 2 else { return nil }
        let ranges = reader.segments()
        guard let first = ranges.first, first.start >= 16, first.start <= Int64(prefix.count) - 8,
              ranges.count >= 2, ranges.count <= 4096, ranges.last?.end == total - 1,
              prefix[Int(first.start + 4)..<Int(first.start + 8)].elementsEqual("moof".utf8) else { return nil }
        var position = first.start
        var longest = 0.0
        for range in ranges {
            guard range.start == position, range.length > 8, range.length <= YouTubeAudioStream.partSize,
                  range.durationSec > 0, range.durationSec <= 20 else { return nil }
            position += range.length
            longest = max(longest, range.durationSec)
        }
        var header = Data(prefix.prefix(Int(first.start)))
        guard Self.prepareHeader(&header) else { return nil }
        initialization = header
        segments = ranges
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:\(Int(ceil(longest)))",
                     "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-MAP:URI=\"init.mp4\""]
        for (index, range) in ranges.enumerated() {
            let duration = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), range.durationSec)
            lines.append("#EXTINF:\(duration),")
            lines.append("\(index).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        playlist = Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    // RFC 8216 §3.3: keep ftyp + moov, zero movie/track duration for the initialization
    // section, and leave media timing in tfdt and trun. Reject unexpected box layouts.
    private static func prepareHeader(_ data: inout Data) -> Bool {
        var offset = 0
        var movieEnd = 0
        var tracks = 0
        var durations = 0
        var containerEnds: [Int] = [data.count]
        while let end = containerEnds.last {
            if offset == end { containerEnds.removeLast(); continue }
            guard offset + 8 <= end else { return false }
            let size = data[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) }
            guard size >= 8, size <= end - offset else { return false }
            let name = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            if offset == 0 && name != "ftyp" { return false }
            if name == "moov" || name == "trak" {
                if name == "moov" {
                    guard containerEnds.count == 1, movieEnd == 0 else { return false }
                    movieEnd = offset + size
                } else {
                    guard containerEnds.count == 2 else { return false }
                    tracks += 1
                }
                containerEnds.append(offset + size)
                offset += 8
                continue
            }
            if name == "mvhd" || name == "tkhd" {
                guard size >= 12, data[offset + 8] <= 1 else { return false }
                let wide = data[offset + 8] == 1
                let field = offset + (name == "mvhd" ? 24 : 28) + (wide ? 8 : 0)
                let width = wide ? 8 : 4
                guard field + width <= offset + size else { return false }
                data.resetBytes(in: field..<(field + width))
                durations += 1
            }
            offset += size
        }
        guard movieEnd > 0, tracks == 1, durations == 2 else { return false }
        data.removeSubrange(movieEnd..<data.count)
        return true
    }
}

/// A per-item loopback origin. Nothing is published to the LAN and AVPlayer never sees
/// upstream URLs. The listener and outstanding requests die with their owner.
final class IndexedAudioOrigin: @unchecked Sendable {
    private let stream: YouTubeAudioStream
    let index: IndexedAudioPlaylist
    private let prefix: Data
    private let listener: NWListener
    private let queue = DispatchQueue(label: "app.openfy.indexed-audio")
    private let root = "/\(UUID().uuidString)/"
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var closed = false
    private var failedRead = false
    var upstreamFailed: Bool { lock.withLock { failedRead } }

    private init(stream: YouTubeAudioStream, index: IndexedAudioPlaylist, prefix: Data) throws {
        self.stream = stream
        self.index = index
        self.prefix = prefix
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func prepare(_ stream: YouTubeAudioStream) async throws -> (origin: IndexedAudioOrigin, url: URL)? {
        let audio = try await stream.open()
        try Task.checkCancellation()
        guard audio.mime.hasPrefix("audio/mp4"), let total = audio.bytes, total > 196608 else { return nil }
        var prefix = Data()
        try await stream.read(from: 0, length: 196608) { prefix.append($0) }
        try Task.checkCancellation()
        guard let index = IndexedAudioPlaylist(prefix: prefix, total: total),
              let origin = try? IndexedAudioOrigin(stream: stream, index: index, prefix: prefix),
              let url = await origin.start() else { return nil }
        return (origin, url)
    }

    private func start() async -> URL? {
        let states = AsyncStream<NWEndpoint.Port?>.makeStream()
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: states.continuation.yield(self?.listener.port)
            case .failed, .cancelled: states.continuation.finish()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.accept(connection)
        }
        listener.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 1) { states.continuation.finish() }
        defer { states.continuation.finish() }
        for await port in states.stream {
            guard let port else { break }
            return URL(string: "http://127.0.0.1:\(port.rawValue)\(root)audio.m3u8")
        }
        stop()
        return nil
    }

    func stop() {
        let active = lock.withLock {
            closed = true
            let active = Array(connections.values)
            connections.removeAll()
            tasks.values.forEach { $0.cancel() }
            tasks.removeAll()
            return active
        }
        listener.cancel()
        active.forEach { $0.cancel() }
    }

    deinit { stop() }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let accepted = lock.withLock {
            guard !closed, connections.count < 8 else { return false }
            connections[id] = connection
            return true
        }
        guard accepted else { connection.cancel(); return }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                guard let self else { return }
                let task = self.lock.withLock {
                    self.connections.removeValue(forKey: id)
                    return self.tasks.removeValue(forKey: id)
                }
                task?.cancel()
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 35) { [weak connection] in connection?.cancel() }
        receive(connection, data: Data())
    }

    private func receive(_ connection: NWConnection, data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] part, _, complete, error in
            guard let self, error == nil, let part, data.count + part.count <= 16384 else { connection.cancel(); return }
            let request = data + part
            guard request.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if complete { connection.cancel() } else { self.receive(connection, data: request) }
                return
            }
            let tokens = String(decoding: request, as: UTF8.self).prefix(while: { !$0.isNewline }).split(separator: " ")
            guard tokens.count == 3, tokens[0] == "GET" || tokens[0] == "HEAD", tokens[1].hasPrefix(self.root) else {
                connection.cancel()
                return
            }
            let file = String(tokens[1].dropFirst(self.root.count))
            let head = tokens[0] == "HEAD"
            let task = Task {
                do {
                    let (mime, body) = try await self.resource(file)
                    try Task.checkCancellation()
                    let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                    let response = Data(header.utf8) + (head ? Data() : body)
                    connection.send(content: response, completion: .contentProcessed { [weak self] error in
                        if error == nil && !head && file != "audio.m3u8" {
                            self?.stream.trace?.sentSegment(file, bytes: body.count)
                        }
                        connection.cancel()
                    })
                } catch {
                    let response = Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            let id = ObjectIdentifier(connection)
            self.lock.withLock {
                if self.connections[id] == nil { task.cancel() } else { self.tasks[id] = task }
            }

        }
    }

    private func resource(_ file: String) async throws -> (String, Data) {
        if file == "audio.m3u8" { return ("application/vnd.apple.mpegurl", index.playlist) }
        if file == "init.mp4" { return ("audio/mp4", index.initialization) }
        guard let number = Int(file.dropLast(4)), file == "\(number).m4s",
              index.segments.indices.contains(number), !upstreamFailed else { throw AudioStreamError.positionOutside }
        let range = index.segments[number]
        var bytes = Data()
        let cachedEnd = min(range.end + 1, Int64(prefix.count))
        if range.start < cachedEnd { bytes.append(prefix[Int(range.start)..<Int(cachedEnd)]) }
        let start = max(range.start, cachedEnd)
        if start <= range.end {
            do {
                try Task.checkCancellation()
                try await stream.read(from: start, length: range.end + 1 - start) { bytes.append($0) }
            } catch {
                if !(error is CancellationError) { lock.withLock { failedRead = true } }
                throw error
            }
        }
        return ("audio/mp4", bytes)
    }
}
