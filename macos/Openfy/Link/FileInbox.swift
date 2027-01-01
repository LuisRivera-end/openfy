import Foundation
import CryptoKit
import GRDB
import Darwin
import AVFoundation
import UniformTypeIdentifiers

/// All paths originate here or in the local database. Incoming names, MIME types and paths are never used.
actor FileInbox {
    struct Upload: Equatable, Sendable {
        let start: Int64
        let end: Int64
        let total: Int64

        init(_ range: String, count: Int) throws {
            guard range.hasPrefix("bytes "), (1...LinkLimits.chunk).contains(count) else { throw RouteError.range }
            let parts = range.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, let span = parts.first, let size = parts.last,
                  let total = LinkFileRoutes.number(size), total > 0, SyncValidation.safe.contains(total)
            else { throw RouteError.range }
            let limits = span.split(separator: "-", omittingEmptySubsequences: false)
            guard limits.count == 2, let a = limits.first, let b = limits.last,
                  let first = LinkFileRoutes.number(a), let last = LinkFileRoutes.number(b),
                  first <= last, last < total, last - first == Int64(count - 1) else { throw RouteError.range }
            self.start = first
            self.end = last + 1
            self.total = total
        }
    }

    struct Source: Sendable {
        let url: URL
        let size: Int64
        let ext: String

        func read(_ range: Range<Int64>) throws -> Data {
            guard range.lowerBound >= 0, range.upperBound <= size, range.count <= LinkLimits.chunk else {
                throw RouteError.range
            }
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw RouteError.missing }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  info.st_size >= range.upperBound else { throw RouteError.missing }
            try handle.seek(toOffset: UInt64(range.lowerBound))
            guard let data = try handle.read(upToCount: range.count), data.count == range.count else {
                throw RouteError.unavailable
            }
            return data
        }
    }

    private struct Incoming {
        let device: String
        let track: Track?
        var offset: Int64
        var size: Int64?
        var ext = "m4a"
        var finalizing = false
        var stamp = LinkTime.uptime
    }
    private let root: URL
    private let database: LibraryDatabase
    private let library: LibraryRepository?
    private let free: @Sendable (URL) throws -> Int64
    private var pending: [String: Incoming] = [:]
    private struct Receipt {
        let device: String
        let hash: String
        let range: Upload
        let digest: SHA256.Digest
    }
    private var receipts = [Receipt]()
    private var paused = false
    private var closed = false
    private let progress: @Sendable (String, String, Int64, Int64) async -> Void

    init(root: URL, database: LibraryDatabase, library: LibraryRepository? = nil, free: @escaping @Sendable (URL) throws -> Int64 = {
        let values = try $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values.volumeAvailableCapacityForImportantUsage ?? 0
    }, progress: @escaping @Sendable (String, String, Int64, Int64) async -> Void = { _,_,_,_ in }) {
        self.root = root
        self.database = database
        self.library = library
        self.free = free
        self.progress = progress
    }

    private var folder: URL { root.appendingPathComponent("originals", isDirectory: true) }
    private func part(_ hash: String) -> URL { folder.appendingPathComponent(hash + ".partial") }

    func pause(_ value: Bool) { paused = value }
    func close() { closed = true; pending.removeAll(); receipts.removeAll() }
    func cancel(_ device: String, hash: String? = nil, discard: Bool = false) {
        receipts.removeAll { $0.device == device && (hash == nil || hash == $0.hash) }
        for (key, item) in pending where item.device == device && (hash == nil || key == hash) {
            guard !item.finalizing || discard else { continue }
            pending[key] = nil
            if discard { try? FileManager.default.removeItem(at: part(key)) }
        }
    }

    func source(_ hash: String) async throws -> Source? {
        guard LinkLimits.hash(hash), !closed else { throw RouteError.missing }
        let path = try await database.writer.read { db -> String? in
            if let local = try String.fetchOne(db, sql: "SELECT path FROM songs WHERE lower(hash)=? AND source='local'",
                                               arguments: [hash]) { return local }
            if let id = try String.fetchOne(db, sql: "SELECT id FROM downloads WHERE lower(hash)=? AND state='ready'",
                                            arguments: [hash]), id.hasPrefix("youtube:"),
               ListeningEntryCodec.isValidYouTubeVideoId(String(id.dropFirst(8))) {
                return "downloads/" + String(id.dropFirst(8)) + ".m4a"
            }
            return nil
        }
        guard !closed, let path else { return nil }
        let url = URL(fileURLWithPath: path, relativeTo: root.appendingPathComponent("", isDirectory: true))
            .resolvingSymlinksInPath().standardizedFileURL
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard url.path.hasPrefix(base + "originals/") || url.path.hasPrefix(base + "downloads/"),
              let count = Self.size(url), count > 0 else { return nil }
        return Source(url: url, size: count, ext: url.pathExtension.lowercased())
    }

    private static func size(_ url: URL) -> Int64? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1, info.st_uid == geteuid() else { return nil }
        return info.st_size
    }

    /// Keep the verified prefix across disconnects. A resumed file is rehashed in full before publication.
    func request(_ hash: String, from device: String, track: Track? = nil, size: Int64? = nil) throws -> Int64 {
        guard !closed, !paused, LinkLimits.hash(hash) else { throw RouteError.invalid }
        guard size.map({ $0 > 0 && SyncValidation.safe.contains($0) }) ?? true,
              track.map({ $0.linkSafe && (!$0.isLocal || $0.portableHash == hash) }) ?? true else { throw RouteError.invalid }
        pending = pending.filter { $0.value.finalizing || LinkTime.uptime - $0.value.stamp < 3_600_000 }
        if var item = pending[hash] {
            guard size == nil || item.size == nil || item.size == size else { throw RouteError.range }
            guard item.device == device else { throw RouteError.unauthorized }
            guard !item.finalizing else { throw RouteError.unavailable }
            item.size = item.size ?? size
            item.stamp = LinkTime.uptime
            pending[hash] = item
            return item.offset
        }
        guard pending.count < LinkLimits.tracks else { throw LinkFailure.limit }
        receipts.removeAll { $0.hash == hash }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard folder.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().appendingPathComponent("originals").path
        else { throw RouteError.invalid }
        var offset = Self.size(part(hash)) ?? 0
        if let size, offset >= size {
            try FileManager.default.removeItem(at: part(hash))
            offset = 0
        }
        pending[hash] = Incoming(device: device, track: track, offset: offset, size: size)
        return offset
    }

    func validate(_ hash: String, device: String, range: Upload) throws {
        guard !closed, !paused else { throw RouteError.unauthorized }
        if receipt(hash, device: device, range: range) != nil { return }
        guard let item = pending[hash], item.device == device else { throw RouteError.unauthorized }
        guard !item.finalizing, item.offset == range.start, item.size == nil || item.size == range.total
        else { throw RouteError.range }
        guard try free(folder) >= range.total - range.start + 500_000_000 else {
            cancel(device, hash: hash, discard: true)
            throw RouteError.disk
        }
    }

    private func receipt(_ hash: String, device: String, range: Upload) -> Receipt? {
        receipts.first { $0.hash == hash && $0.device == device && $0.range == range }
    }

    private func acknowledge(_ hash: String, device: String, range: Upload, bytes: Data) async {
        guard !closed else { return }
        receipts.removeAll { $0.hash == hash }
        if receipts.count >= LinkLimits.connections { receipts.removeFirst() }
        receipts.append(Receipt(device: device, hash: hash, range: range, digest: SHA256.hash(data: bytes)))
        await progress(device, hash, range.end, range.total)
    }

    static func format(_ data: Data) -> String? {
        if data.starts(with: "fLaC".utf8) { return "flac" }
        if data.dropFirst(4).starts(with: "ftyp".utf8) { return "m4a" }
        if data.starts(with: "ID3".utf8) { return "mp3" }
        if data.first == 255, let second = data.dropFirst().first, second & 0xe0 == 0xe0 {
            return second & 0xf6 == 0xf0 ? "aac" : "mp3"
        }
        return nil
    }

    func put(_ hash: String, device: String, range: Upload, bytes: Data) async throws {
        try validate(hash, device: device, range: range)
        // A connection can be lost between committing a chunk and delivering HTTP 200.
        if let prior = receipt(hash, device: device, range: range) {
            guard prior.digest == SHA256.hash(data: bytes) else { throw RouteError.range }
            return
        }
        guard var item = pending[hash], bytes.count == range.end - range.start else { throw RouteError.range }
        let temp = part(hash)
        do {
            let fd = open(temp.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
            guard fd >= 0 else { throw RouteError.disk }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_size == range.start, info.st_nlink == 1,
                  info.st_uid == geteuid(), info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw RouteError.range }
            try handle.seek(toOffset: UInt64(range.start))
            try handle.write(contentsOf: bytes)
            try handle.seek(toOffset: 0)
            let header = try handle.read(upToCount: 16) ?? Data()
            if let ext = Self.format(header) { item.ext = ext }
            item.offset = range.end
            item.size = range.total
            item.stamp = LinkTime.uptime
            item.finalizing = range.end == range.total
            pending[hash] = item
            if item.finalizing {
                try handle.synchronize()
                try handle.seek(toOffset: 0)
                var digest = SHA256()
                var count: Int64 = 0
                while let block = try handle.read(upToCount: LinkLimits.chunk), !block.isEmpty {
                    if Task.isCancelled {
                        try handle.truncate(atOffset: UInt64(range.start))
                        throw CancellationError()
                    }
                    digest.update(data: block)
                    count += Int64(block.count)
                }
                let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == hash, count == range.total, Self.format(header) != nil else { throw RouteError.invalid }
            }
        } catch is CancellationError {
            pending[hash] = nil
            throw CancellationError()
        } catch {
            cancel(device, hash: hash, discard: true)
            throw (error as? RouteError) ?? RouteError.disk
        }
        if item.finalizing {
            if let track = item.track, !track.isLocal {
                do {
                    // The file is complete and verified: losing the connection now must not throw it away.
                    let ext = item.ext
                    try await Task { try await installDownload(track, ext: ext, hash: hash, total: range.total) }.value
                } catch {
                    cancel(device, hash: hash, discard: true)
                    throw error
                }
                pending[hash] = nil
                await acknowledge(hash, device: device, range: range, bytes: bytes)
                return
            }
            let path = "originals/" + hash + "." + item.ext
            let final = root.appendingPathComponent(path)
            // The name is the verified hash, so a file already there is this one or a damaged leftover.
            guard rename(temp.path, final.path) == 0 else {
                cancel(device, hash: hash, discard: true)
                throw RouteError.disk
            }
            let track = item.track
            let ms = track?.duration.flatMap { Int64(exactly: ($0 * 1000).rounded()) } ?? 0
            let record = SongRecord(id: UUID().uuidString.lowercased(), title: track?.title ?? hash,
                artist: track?.artistLine ?? "", album: track?.album, duration: ms, source: "local",
                path: path, hash: hash, saved: true, offlineReady: true, addedAt: LinkTime.now)
            do {
                let database = database
                try await Task {
                    try await database.writer.write { db in
                        if let prior = try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE lower(hash)=?", arguments: [hash]) {
                            guard prior.isLocal else { throw RouteError.invalid }
                            var repaired = prior
                            repaired.path = path
                            repaired.offlineReady = true
                            try repaired.update(db)
                        } else { try record.insert(db) }
                    }
                }.value
            } catch {
                try? FileManager.default.removeItem(at: final)
                pending[hash] = nil
                throw error
            }
            pending[hash] = nil
        }
        await acknowledge(hash, device: device, range: range, bytes: bytes)
    }

    private func installDownload(_ track: Track, ext: String, hash: String, total: Int64) async throws {
        guard let library, ext == "m4a", ListeningEntryCodec.isValidYouTubeVideoId(track.videoId) else {
            throw RouteError.invalid
        }
        let song = YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists, album: track.album,
                               artwork: track.artwork, duration: track.duration)
        guard SyncValidation.song(song) else { throw RouteError.invalid }
        let directory = root.appendingPathComponent("downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard directory.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().appendingPathComponent("downloads").path
        else { throw RouteError.invalid }
        let final = directory.appendingPathComponent(track.videoId + ".m4a")
        let base = root
        let ready = try await database.writer.write { db in
            let state = try DownloadRecord.fetchOne(db, key: track.songId)?.state
            if let state, !["removed", "error", "ready"].contains(state) { throw RouteError.unavailable }
            _ = try LibraryRepository.upsertRemoteSong(song, in: db, filesRoot: base)
            return state == "ready"
        }
        guard !closed, pending[hash]?.finalizing == true else { throw RouteError.unavailable }
        // The Mac may hold its own download of this video with other bytes. Keep it and let the copy go on.
        if ready, Self.size(final) ?? 0 > 0 {
            try FileManager.default.removeItem(at: part(hash))
            return
        }
        guard rename(part(hash).path, final.path) == 0 else { throw RouteError.unavailable }
        do {
            let row = DownloadRecord(id: track.songId, state: "ready", bytes: total, total: total,
                                     hash: hash, updatedAt: LinkTime.now)
            try await library.persistTransfer(row, isValid: { true })
        } catch {
            try? FileManager.default.removeItem(at: final)
            throw error
        }
    }

    func slice(_ hash: String, at offset: Int64, limit: Int64) async throws -> (Source, Data)? {
        guard !closed, !paused, offset >= 0, limit >= 0 else { throw LinkFailure.fileOnOtherDevice }
        let file: Source
        let available: Int64
        if let item = pending[hash], !item.finalizing {
            guard let size = item.size, item.offset > offset else { return nil }
            file = Source(url: part(hash), size: size, ext: item.ext)
            available = item.offset
        } else {
            guard let local = try await source(hash) else { return nil }
            file = local
            available = local.size
        }
        guard offset <= file.size else { throw RouteError.range }
        let length = min(available - offset, min(limit, YouTubeAudioStream.partSize))
        return (file, length == 0 ? Data() : try file.read(offset..<(offset + length)))
    }
}

final class LinkResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let inbox: FileInbox
    private let queue = DispatchQueue(label: "app.openfy.link.loader")
    private let lock = NSLock()
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var closed = false

    init(inbox: FileInbox) { self.inbox = inbox }

    func asset(_ hash: String) -> AVURLAsset? {
        guard LinkLimits.hash(hash), let url = URL(string: "openfy-inbox://\(hash)") else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func close() {
        lock.withLock {
            closed = true
            for task in tasks.values { task.cancel() }
            tasks.removeAll()
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        lock.withLock { tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel() }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let hash = request.request.url?.host, LinkLimits.hash(hash) else { return false }
        let key = ObjectIdentifier(request)
        return lock.withLock {
            guard !closed, tasks.count < 32 else { return false }
            tasks[key] = Task { [weak self] in
                guard let self else { return }
                defer { _ = self.lock.withLock { self.tasks.removeValue(forKey: key) } }
                do {
                    let data = request.dataRequest
                    var offset = data?.currentOffset ?? 0
                    var left: Int64 = 0
                    if let data {
                        guard offset >= data.requestedOffset, data.requestedOffset >= 0,
                              data.requestedLength >= 0 else { throw RouteError.range }
                        left = data.requestsAllDataToEndOfResource ? Int64.max :
                            max(0, Int64(data.requestedLength) - (offset - data.requestedOffset))
                    }
                    var deadline = LinkTime.uptime + 15_000
                    var informed = false
                    repeat {
                        try Task.checkCancellation()
                        guard let (file, bytes) = try await self.inbox.slice(hash, at: offset, limit: left) else {
                            guard LinkTime.uptime < deadline else { throw LinkFailure.fileOnOtherDevice }
                            try await Task.sleep(for: .milliseconds(80))
                            continue
                        }
                        try Task.checkCancellation()
                        try self.queue.sync {
                            guard !request.isCancelled else { throw CancellationError() }
                            if !informed, let info = request.contentInformationRequest {
                                info.contentType = UTType(filenameExtension: file.ext)?.identifier ?? UTType.audio.identifier
                                info.contentLength = file.size
                                info.isByteRangeAccessSupported = true
                            }
                            if !bytes.isEmpty { data?.respond(with: bytes) }
                        }
                        informed = true
                        offset += Int64(bytes.count)
                        left = min(left - Int64(bytes.count), file.size - offset)
                        deadline = LinkTime.uptime + 15_000
                    } while left > 0 || !informed
                    self.queue.sync { if !request.isCancelled { request.finishLoading() } }
                } catch {
                    self.queue.sync { if !request.isCancelled { request.finishLoading(with: URLError(.resourceUnavailable)) } }
                }
            }
            return true
        }
    }
}
