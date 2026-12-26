import CoreGraphics
import CryptoKit
import Foundation

/// The streaming budget excludes local and downloaded albums, matching the desktop cache.
actor MotionArtStore {
    /// MediaPlayer needs the local URL to stay readable until its artwork is replaced.
    final class Lease: Sendable {
        let key: String
        let ambientKey: String?
        init(_ request: MotionRequest, cover: String? = nil) {
            key = request.cacheKey
            ambientKey = cover.map {
                "ambient-v2-" + SHA256.hash(data: Data($0.utf8)).map { String(format: "%02x", $0) }.joined()
            }
        }
    }
    private weak var nowPlaying: Lease?
    static let shared = MotionArtStore()
    private let root: URL
    private let limit: Int
    private let provider: any MotionProvider
    private let files = FileManager.default
    private var retry: [String: Date] = [:]
    /// Outcome of the last ambient loop or video read: stage, codes and timings only.
    private(set) var lastReport: String?

    init(root: URL = URL.cachesDirectory.appendingPathComponent("motion", isDirectory: true),
         limit: Int = 1024 * 1024 * 1024, provider: any MotionProvider = AppleMotion()) {
        self.root = root
        self.limit = limit
        self.provider = provider
    }

    func hasVideo(_ request: MotionRequest) -> Bool {
        let url = root.appendingPathComponent(request.cacheKey + ".mp4")
        return request.valid && ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
    }

    func resolve(_ request: MotionRequest, wifi: Bool, isDownloaded: Bool = false,
                 songs: [SongRecord] = [], lease: Lease? = nil) async -> URL? {
        guard request.valid, !Task.isCancelled else { return nil }
        let key = request.cacheKey
        if let lease, lease.key == key { nowPlaying = lease }
        let url = root.appendingPathComponent(key + ".mp4")
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
            try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return url
        }
        guard wifi, (retry[key] ?? .distantPast) <= Date() else { return nil }
        do {
            guard let bytes = try await provider.video(for: request) else {
                if !Task.isCancelled { retry[key] = Date().addingTimeInterval(86_400) }
                return nil
            }
            try Task.checkCancellation()
            guard !bytes.isEmpty, bytes.count <= MotionPlaylist.maxBytes else { throw MotionFailure.invalid }
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
            try trim(songs: songs, currentDownload: isDownloaded ? key : nil)
            retry[key] = nil
            return files.fileExists(atPath: url.path) ? url : nil
        } catch {
            if !Task.isCancelled { retry[key] = Date().addingTimeInterval(900) }
            return nil
        }
    }

    #if os(iOS)
    func ambient(lease: Lease, cover: CGImage, songs: [SongRecord]) async -> URL? {
        guard let key = lease.ambientKey, !Task.isCancelled else { return nil }
        nowPlaying = lease
        let url = root.appendingPathComponent(key + ".mp4")
        if files.fileExists(atPath: url.path) {
            try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            return url
        }
        guard (retry[key] ?? .distantPast) <= Date() else { return nil }
        let temporary = root.appendingPathComponent(UUID().uuidString + ".partial")
        defer { try? files.removeItem(at: temporary) }
        let started = ContinuousClock.now
        do {
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            let timings = try await LockScreenAmbient(cover: cover).write(to: temporary)
            report("Ambient encoded total=\(started.duration(to: .now)) " + timings)
            try Task.checkCancellation()
            try files.moveItem(at: temporary, to: url)
            try trim(songs: songs, currentDownload: nil)
            retry[key] = nil
            return url
        } catch {
            if !Task.isCancelled {
                retry[key] = Date().addingTimeInterval(900)
                // The total also covers cancelling the writer, which waits for its encoder.
                report("Ambient failed total=\(started.duration(to: .now))", error: error)
            }
            return nil
        }
    }

    /// Never include paths, titles or keys: the log can be shared from Ajustes.
    func report(_ message: String, error: Error? = nil) {
        var text = message
        if let failure = error as? LockScreenAmbient.Failure {
            text += " " + failure.summary
        } else if let error = error as NSError? {
            text += " error=\(error.domain) \(error.code)"
        }
        lastReport = text
        if error == nil { DiagnosticsLog.info("Motion", text) } else { DiagnosticsLog.warn("Motion", text) }
    }

    #endif

    func discard(_ url: URL) {
        guard url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
              url.pathExtension == "mp4" else { return }
        try? files.removeItem(at: url)
        retry[url.deletingPathExtension().lastPathComponent] = Date().addingTimeInterval(900)
    }

    private func trim(songs: [SongRecord], currentDownload: String?) throws {
        let fields: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let urls = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(fields))
        var records: [(url: URL, key: String, size: Int, date: Date)] = []
        var total = 0
        for url in urls where url.pathExtension == "mp4" {
            let info = try url.resourceValues(forKeys: fields)
            let key = url.deletingPathExtension().lastPathComponent
            let size = info.fileSize ?? 0
            records.append((url, key, size, info.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > limit else { return }
        var protected = Set<String>()
        if let currentDownload { protected.insert(currentDownload) }
        if let nowPlaying { protected.insert(nowPlaying.key) }
        if let ambientKey = nowPlaying?.ambientKey { protected.insert(ambientKey) }
        for song in songs where song.offlineReady || song.isLocal {
            guard let album = song.album else { continue }
            for artist in Set([song.artist] + song.artists) {
                let key = MotionRequest(artist: artist, album: album).cacheKey
                protected.insert(key)
                protected.insert(key + "-3x4")
            }
        }
        for record in records where protected.contains(record.key) { total -= record.size }
        for record in records.sorted(by: { $0.date < $1.date }) where total > limit {
            if protected.contains(record.key) { continue }
            try files.removeItem(at: record.url)
            total -= record.size
        }
    }
}
