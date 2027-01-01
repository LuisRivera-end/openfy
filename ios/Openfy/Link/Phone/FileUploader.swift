import Darwin
import Foundation
import GRDB
import UIKit

struct PhoneFile: Sendable {
    let hash: String
    let url: URL
    let size: Int64
    let track: Track
    let part: ImportPart

    static func catalog(database: LibraryDatabase, root: URL, parts: Set<ImportPart>,
                        matching hash: String? = nil) async throws -> [Self] {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        return try await database.writer.read { db in
            var result = [Self]()
            var seen = Set<String>()
            func append(_ song: SongRecord, digest: String?, path: String?, part: ImportPart) throws {
                try Task.checkCancellation()
                guard let digest = digest?.lowercased(), LinkLimits.hash(digest),
                      hash == nil || hash == digest, !seen.contains(digest), let path, !path.isEmpty,
                      let track = try song.track?.forLink(hash: digest) else { return }
                let file = URL(fileURLWithPath: path, relativeTo: root.appendingPathComponent("", isDirectory: true))
                    .standardizedFileURL.resolvingSymlinksInPath()
                let folder = part == .downloads ? "downloads/" : "originals/"
                guard file.path.hasPrefix(base.path + "/" + folder) else { return }
                var info = stat()
                guard lstat(file.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                      info.st_size > 0, SyncValidation.safe.contains(info.st_size), info.st_nlink == 1 else { return }
                seen.insert(digest)
                result.append(Self(hash: digest, url: file, size: info.st_size, track: track, part: part))
            }
            if parts.contains(.localFiles) {
                let rows = try SongRecord.fetchAll(db, sql: """
                    SELECT * FROM songs WHERE source='local' AND hash IS NOT NULL AND (? IS NULL OR lower(hash)=?) ORDER BY id
                    """, arguments: [hash, hash])
                for song in rows { try append(song, digest: song.hash, path: song.path, part: .localFiles) }
            }
            if parts.contains(.downloads) {
                let rows = try DownloadRecord.fetchAll(db, sql: """
                    SELECT * FROM downloads WHERE state='ready' AND (? IS NULL OR lower(hash)=?) ORDER BY id
                    """, arguments: [hash, hash])
                for download in rows {
                    guard let song = try SongRecord.fetchOne(db, key: download.id),
                          let id = song.videoId, ListeningEntryCodec.isValidYouTubeVideoId(id) else { continue }
                    try append(song, digest: download.hash, path: "downloads/" + id + ".m4a", part: .downloads)
                }
            }
            return result
        }
    }

    func chunk(at offset: Int64) throws -> Data {
        guard offset >= 0, offset < size else { throw LinkFailure.invalid }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw LinkFailure.fileOnOtherDevice }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_nlink == 1, info.st_size == size else { throw LinkFailure.invalid }
        try file.seek(toOffset: UInt64(offset))
        let count = Int(min(Int64(LinkLimits.chunk), size - offset))
        guard let bytes = try file.read(upToCount: count), bytes.count == count else { throw LinkFailure.invalid }
        return bytes
    }

    func upload(_ link: SyncLink, offset: Int64) async throws -> Int64 {
        try Task.checkCancellation()
        let data = try chunk(at: offset)
        var request = try PhoneFileHTTP.request(link, hash: hash, method: "PUT")
        request.httpBody = data
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(data.count), forHTTPHeaderField: "Content-Length")
        request.setValue(try PhoneFileHTTP.range(offset, data.count, total: size), forHTTPHeaderField: "Content-Range")
        let session = PinnedSession(expectedPin: link.pin)
        defer { session.invalidate() }
        let (_, response) = try await session.read(request, limit: LinkLimits.headers)
        guard response.statusCode != 507 else { throw LinkFailure.noSpace }
        guard (200..<300).contains(response.statusCode) else { throw LinkFailure.unavailable }
        let end = offset + Int64(data.count)
        guard response.value(forHTTPHeaderField: "Upload-Offset") == String(end) else { throw LinkFailure.invalid }
        return end
    }
}

/// Only a file.request can authorize an upload. Priority changes take effect at chunk boundaries.
@MainActor
final class FileUploader {
    private struct Job {
        let hash: String
        var offset: Int64
        var file: PhoneFile?
        let token = UUID()
    }
    private var jobs: [Job] = []
    private var worker: Task<Void, Never>?
    private var current: String?
    private var remote: String?
    private var link: SyncLink?
    private var active: String?
    private let database: LibraryDatabase
    private let root: URL
    var progress: ((String, Int64, Int64, Bool) -> Void)?
    var failed: ((String, LinkFailure) -> Void)?

    init(database: LibraryDatabase, root: URL) {
        self.database = database
        self.root = root
    }

    nonisolated static func allowed(level: Float, charging: Bool, current: Bool) -> Bool {
        current || charging || level < 0 || level >= 0.2
    }

    func resume(_ link: SyncLink) {
        self.link = link
        start()
    }

    func prioritize(_ hash: String?) {
        current = hash
        start()
    }

    func playingRemotely(_ hash: String?) {
        remote = hash
        start()
    }

    func request(_ hash: String, offset: Int64) {
        guard LinkLimits.hash(hash), SyncValidation.safe.contains(offset) else { return }
        if let index = jobs.firstIndex(where: { $0.hash == hash }) {
            if active == hash { return }
            jobs.remove(at: index)
        }
        guard jobs.count < LinkLimits.tracks else { failed?(hash, .limit); return }
        jobs.append(Job(hash: hash, offset: offset))
        start()
    }

    func cancel(_ hash: String) {
        jobs.removeAll { $0.hash == hash }
        if active == hash { worker?.cancel() }
    }

    func pause() {
        link = nil
        remote = nil
        jobs.removeAll()
        worker?.cancel()
    }

    func close() {
        pause()
        jobs.removeAll()
        progress = nil
        failed = nil
    }

    private func start() {
        guard worker == nil, let link, !jobs.isEmpty else { return }
        worker = Task { [weak self, database, root] in
            var retry = 0
            while !Task.isCancelled, let job = self?.next() {
                do {
                    let file: PhoneFile
                    if let cached = job.file { file = cached }
                    else {
                        let matches = try await PhoneFile.catalog(database: database, root: root,
                            parts: [.localFiles, .downloads], matching: job.hash)
                        guard let match = matches.first else { throw LinkFailure.fileOnOtherDevice }
                        file = match
                    }
                    try Task.checkCancellation()
                    guard job.offset <= file.size else { throw LinkFailure.invalid }
                    var end = file.size
                    if job.offset < end { end = try await file.upload(link, offset: job.offset) }
                    guard !Task.isCancelled, let index = self?.jobs.firstIndex(where: { $0.token == job.token }) else { break }
                    retry = 0
                    self?.jobs[index].offset = end
                    self?.jobs[index].file = file
                    if end == file.size { self?.jobs.remove(at: index) }
                    self?.active = nil
                    self?.progress?(file.hash, end, file.size, false)
                } catch {
                    if Task.isCancelled { break }
                    self?.active = nil
                    if retry < 3 && (error is URLError || error as? LinkFailure == .unavailable) {
                        retry += 1
                        try? await Task.sleep(for: .seconds(LinkChannelClient.retry(retry - 1)))
                    } else {
                        retry = 0
                        self?.jobs.removeAll { $0.token == job.token }
                        self?.failed?(job.hash, error as? LinkFailure == .noSpace ? .noSpace : .fileOnOtherDevice)
                    }
                }
            }
            self?.worker = nil
            self?.active = nil
            if Task.isCancelled { self?.start() }
        }
    }

    private func next() -> Job? {
        let priority = jobs.first { $0.hash == remote } ?? jobs.first { $0.hash == current }
        guard let job = priority ?? jobs.first else { return nil }
        let device = UIDevice.current
        guard Self.allowed(level: device.batteryLevel, charging: device.batteryState == .charging || device.batteryState == .full,
                           current: priority != nil) else {
            progress?(job.hash, job.offset, job.file?.size ?? 0, true)
            return nil
        }
        active = job.hash
        return job
    }

    deinit { worker?.cancel() }
}
