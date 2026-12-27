import AVFoundation
import Combine
import CryptoKit
import Darwin
import Foundation
import Observation

@MainActor
@Observable
private final class DownloadTransferProgress {
    var values: [String: Double] = [:]
}

enum DownloadManagerError: LocalizedError, Equatable {
    case invalidSong
    case unsupportedFormat
    case hostRejected
    case outOfSpace
    case verificationFailed
    case httpError(Int)
    case networkFailed

    var errorDescription: String? {
        switch self {
        case .invalidSong:
            return "Esta canción no se puede descargar."
        case .unsupportedFormat:
            return "Este audio no se puede descargar en el iPhone."
        case .hostRejected:
            return "No se pudo validar el origen del audio."
        case .outOfSpace:
            return "No queda espacio en el iPhone."
        case .verificationFailed:
            return "No se pudo verificar el audio descargado."
        case .httpError:
            return "No se pudo descargar el audio. Puedes reintentar."
        case .networkFailed:
            return "Error de conexión durante la descarga. Puedes reintentar."
        }
    }
}

/// Manages user-requested offline M4A downloads (at most 2 in parallel, 4 MiB ranged GETs,
/// SHA-256 and AVURLAsset verification). Streaming audio never goes through this class.
@MainActor
final class DownloadManager: ObservableObject {
    typealias AudioResolver = @Sendable (_ videoId: String, _ renew: Bool) async throws -> ResolvedAudio

    nonisolated static let chunkSize: Int64 = 4 << 20 // 4 MiB
    nonisolated static let maxConcurrent = 2

    nonisolated static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private let live = DownloadTransferProgress()
    private(set) var progress: [String: Double] {
        get { live.values }
        set { live.values = newValue }
    }

    /// Stores what a finished download needs offline: its cover and lyrics.
    var onReady: (@MainActor (_ songId: String) async -> Void)?
    private let resolver: AudioResolver
    private let library: LibraryRepository
    private let filesRoot: URL
    private let downloadsDirectory: URL
    private let session: URLSession
    private let redirectBlocker = RedirectBlocker()

    private var reconciliation: Task<Void, Never>?
    private nonisolated static let files = DispatchQueue(label: "app.openfy.download-files", qos: .utility)

    private nonisolated static func onFiles<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            files.async { continuation.resume(returning: body()) }
        }
    }

    private func discard(_ urls: [URL]) {
        Self.files.async { urls.forEach { Self.removeFileIfExists($0) } }
    }

    private var queueOrder: [String] = []
    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var activeTokens: [String: CancellationToken] = [:]
    private var pausedIds: Set<String> = []
    private var removedIds: Set<String> = []

    convenience init(catalog: Catalog, library: LibraryRepository, filesRoot: URL, session: URLSession? = nil) {
        self.init(
            resolve: { videoId, renew in try await catalog.resolve(videoId, renew: renew) },
            library: library,
            filesRoot: filesRoot,
            session: session
        )
    }

    init(resolve: @escaping AudioResolver, library: LibraryRepository, filesRoot: URL, session: URLSession? = nil) {
        self.resolver = resolve
        self.library = library
        self.filesRoot = filesRoot
        self.downloadsDirectory = filesRoot.appendingPathComponent("downloads", isDirectory: true)
        self.session = session ?? Self.defaultSession
        let directory = downloadsDirectory
        Self.files.async { Self.ensureDownloadsDirectory(directory) }
    }

    // MARK: - Pure helpers (internal for unit tests)

    /// Returns the next inclusive byte range to fetch, or `nil` when the download is complete.
    nonisolated static func nextRange(have: Int64, total: Int64?, chunk: Int64 = chunkSize) -> ClosedRange<Int64>? {
        guard have >= 0, chunk > 0 else { return nil }
        if let total {
            guard total > 0, have < total else { return nil }
            let end = min(have + chunk - 1, total - 1)
            return have...end
        }
        return have...(have + chunk - 1)
    }

    /// Only HTTPS URLs on hosts ending with `.googlevideo.com` (default port, no credentials).
    nonisolated static func isAllowedAudioURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil,
              let host = url.host?.lowercased(),
              host.count > ".googlevideo.com".count,
              host.hasSuffix(".googlevideo.com")
        else { return false }
        return true
    }

    nonisolated static func isExpired(_ expires: Double, nowMs: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        guard expires > 0 else { return false }
        // Provider returns epoch milliseconds; handle seconds defensively if a caller passes them.
        if expires < 10_000_000_000 {
            return (nowMs / 1000.0) >= expires
        }
        return nowMs >= expires
    }

    nonisolated static func parseContentRange(_ header: String?) -> (start: Int64, end: Int64, total: Int64?)? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let spec = trimmed.dropFirst("bytes ".count).trimmingCharacters(in: .whitespaces)
        let slashParts = spec.split(separator: "/", omittingEmptySubsequences: false)
        guard slashParts.count == 2 else { return nil }
        let rangeParts = slashParts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard rangeParts.count == 2,
              let start = Int64(rangeParts[0].trimmingCharacters(in: .whitespaces)),
              let end = Int64(rangeParts[1].trimmingCharacters(in: .whitespaces)),
              start >= 0,
              end >= start
        else { return nil }
        let totalToken = slashParts[1].trimmingCharacters(in: .whitespaces)
        let total: Int64?
        if totalToken == "*" {
            total = nil
        } else {
            guard let parsedTotal = Int64(totalToken), parsedTotal > end else { return nil }
            total = parsedTotal
        }
        return (start, end, total)
    }

    nonisolated static func parseContentRangeTotal(_ header: String?) -> Int64? {
        parseContentRange(header)?.total
    }

    nonisolated static func videoId(fromSongId id: String) -> String? {
        guard id.hasPrefix("youtube:") else { return nil }
        let raw = String(id.dropFirst("youtube:".count))
        guard !raw.isEmpty, !raw.contains("/"), !raw.contains("\\"), !raw.contains("..") else { return nil }
        return raw
    }

    // MARK: - Public API

    func enqueue(_ song: YouTubeSong) {
        guard let record = try? library.saveRemote(song) else { return }
        enqueue(songId: record.id)
    }

    func enqueue(songId: String) {
        enqueue(songIds: [songId])
    }

    /// Persist a collection in one transaction before starting any transfers.
    func enqueue(songIds: [String]) {
        var queued = Set(queueOrder)
        var records: [DownloadRecord] = []
        for id in songIds {
            guard let videoId = Self.videoId(fromSongId: id),
                  activeTasks[id] == nil, queued.insert(id).inserted else { continue }
            let existing = library.downloads[id]
            if existing?.downloadState == .ready { continue }
            if existing?.downloadState == .error {
                discard([partialFileURL(forVideoId: videoId), verifyingFileURL(forVideoId: videoId)])
            }
            records.append(DownloadRecord(
                id: id, state: DownloadState.queued.rawValue,
                bytes: existing?.downloadState == .error ? 0 : (existing?.bytes ?? 0),
                total: existing?.downloadState == .error ? 0 : (existing?.total ?? 0),
                updatedAt: Self.nowMs()
            ))
        }
        do { try library.setDownloads(records) } catch { return }
        guard !records.isEmpty else { return }
        var fractions = progress
        for record in records {
            pausedIds.remove(record.id)
            removedIds.remove(record.id)
            fractions.removeValue(forKey: record.id)
            queueOrder.append(record.id)
        }
        if fractions.count != progress.count { progress = fractions }
        pumpQueue()
    }

    func pause(_ id: String) {
        pause(ids: [id])
    }

    private func pause(ids: Set<String>) {
        var records: [DownloadRecord] = []
        queueOrder.removeAll { ids.contains($0) }
        for id in ids {
            pausedIds.insert(id)
            activeTokens.removeValue(forKey: id)?.invalidate()
            activeTasks.removeValue(forKey: id)?.cancel()
            let existing = library.downloads[id]
            let have = existing?.bytes ?? 0
            records.append(DownloadRecord(
                id: id, state: DownloadState.paused.rawValue, bytes: have,
                total: existing?.total ?? 0, updatedAt: Self.nowMs()
            ))
        }
        try? library.setDownloads(records)
        pumpQueue()
    }

    func pauseAll() {
        pause(ids: Set(library.downloads.values.filter {
            $0.downloadState == .queued || $0.downloadState == .downloading
        }.map(\.id)))
    }

    func resumeAll() {
        enqueue(songIds: library.downloads.values.filter { $0.downloadState == .paused }.map(\.id))
    }

    func retryFailed() {
        enqueue(songIds: library.downloads.values.filter { $0.downloadState == .error }.map(\.id))
    }

    func resume(_ id: String) {
        enqueue(songId: id)
    }

    func retry(_ id: String) {
        guard let videoId = Self.videoId(fromSongId: id) else { return }
        pausedIds.remove(id)
        removedIds.remove(id)
        queueOrder.removeAll { $0 == id }
        activeTokens.removeValue(forKey: id)?.invalidate()
        if let task = activeTasks.removeValue(forKey: id) {
            task.cancel()
        }
        discard([partialFileURL(forVideoId: videoId), verifyingFileURL(forVideoId: videoId), finalFileURL(forVideoId: videoId)])
        progress[id] = 0
        try? library.setDownload(DownloadRecord(
            id: id,
            state: DownloadState.queued.rawValue,
            bytes: 0,
            total: 0,
            hash: nil,
            error: nil,
            updatedAt: Self.nowMs()
        ))
        queueOrder.append(id)
        pumpQueue()
    }

    func remove(_ id: String) {
        removedIds.insert(id)
        pausedIds.remove(id)
        queueOrder.removeAll { $0 == id }
        if let token = activeTokens.removeValue(forKey: id) {
            token.markRemoved()
        }
        if let task = activeTasks.removeValue(forKey: id) {
            task.cancel()
        }
        if let videoId = Self.videoId(fromSongId: id) {
            discard([partialFileURL(forVideoId: videoId), verifyingFileURL(forVideoId: videoId), finalFileURL(forVideoId: videoId)])
        }
        progress.removeValue(forKey: id)
        try? library.removeDownload(id: id)
        pruneCovers()
        pumpQueue()
    }

    func removeAll() async {
        queueOrder.removeAll()
        pausedIds.removeAll()
        let tasks = Array(activeTasks.values)
        for id in activeTasks.keys {
            removedIds.insert(id)
        }
        for token in activeTokens.values {
            token.markRemoved()
        }
        activeTasks.removeAll()
        activeTokens.removeAll()
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            _ = await task.value
        }

        let dir = downloadsDirectory
        await Self.onFiles {
            let fm = FileManager.default
            if let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for url in urls {
                    try? fm.removeItem(at: url)
                }
            }
        }

        try? library.removeDownloads(ids: Array(library.downloads.keys))
        progress.removeAll()
        removedIds.removeAll()
        pruneCovers()
    }

    private func pruneCovers() {
        let covers = library.downloads.values.filter { $0.downloadState != .removed }
            .compactMap { library.songsById[$0.id]?.artwork }
        Task.detached(priority: .utility) { OfflineArtwork.prune(keeping: covers) }
    }

    func usedBytes() async -> Int64 {
        let directory = downloadsDirectory
        return await Task.detached(priority: .utility) {
            Self.storageBytes(in: directory)
        }.value
    }

    nonisolated private static func storageBytes(in directory: URL) -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for url in urls {
            // Verification uses a hard link to the partial file.
            if url.lastPathComponent.hasSuffix(".verifying.m4a") { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize
            else { continue }
            total += Int64(size)
        }
        return total
    }

    /// Serialize startup inspection with retry/removal. Transfers wait for the
    /// snapshot and only unchanged rows may receive a repair.
    @discardableResult
    func reconcile() -> Task<Void, Never> {
        if let reconciliation { return reconciliation }
        let records = library.downloads
        let directory = downloadsDirectory
        let work = Task { @MainActor [weak self] in
            let result = await Self.onFiles { Self.inspect(directory, records: records) }
            guard let self, !Task.isCancelled else { return }
            self.reconciliation = nil
            let current = self.library.downloads
            let repairs = result.repairs.filter { current[$0.id] == records[$0.id] && self.activeTasks[$0.id] == nil }
            for repair in repairs where repair.downloadState == .error {
                self.progress.removeValue(forKey: repair.id)
            }
            try? self.library.setDownloads(repairs)
            var queued = Set(self.queueOrder)
            for id in result.resume where current[id] == records[id] && queued.insert(id).inserted && self.activeTasks[id] == nil {
                self.queueOrder.append(id)
            }
            self.pumpQueue()
        }
        reconciliation = work
        return work
    }

    private nonisolated static func inspect(_ downloadsDirectory: URL, records: [String: DownloadRecord])
        -> (repairs: [DownloadRecord], resume: [String]) {
        Self.ensureDownloadsDirectory(downloadsDirectory)
        let knownVideoIds = Set(records.values.compactMap { record -> String? in
            guard record.downloadState != .removed else { return nil }
            return Self.videoId(fromSongId: record.id)
        })
        // Clean up leftover verification files and any orphan files without a database row.
        if let urls = try? FileManager.default.contentsOfDirectory(at: downloadsDirectory, includingPropertiesForKeys: nil) {
            for url in urls {
                let name = url.lastPathComponent
                if name.hasSuffix(".verifying.m4a") {
                    try? FileManager.default.removeItem(at: url)
                } else if name.hasSuffix(".m4a.partial") {
                    let vid = String(name.dropLast(".m4a.partial".count))
                    if vid.isEmpty || !knownVideoIds.contains(vid) {
                        try? FileManager.default.removeItem(at: url)
                    }
                } else if name.hasSuffix(".m4a") {
                    let vid = String(name.dropLast(".m4a".count))
                    if vid.isEmpty || !knownVideoIds.contains(vid) {
                        try? FileManager.default.removeItem(at: url)
                    }
                }
            }
        }

        var toResume: [String] = []
        var repairs: [DownloadRecord] = []
        for record in records.values {
            guard let videoId = Self.videoId(fromSongId: record.id) else { continue }
            switch record.downloadState {
            case .ready:
                let url = downloadsDirectory.appendingPathComponent(videoId + ".m4a")
                let size = Self.fileSize(url)
                let sizeMatches = size > 0 && (record.total <= 0 || size == record.total)
                if !FileManager.default.fileExists(atPath: url.path) || !sizeMatches {
                    Self.removeFileIfExists(url)
                    repairs.append(DownloadRecord(
                        id: record.id,
                        state: DownloadState.error.rawValue,
                        bytes: 0,
                        total: record.total,
                        hash: nil,
                        error: "Falta el archivo descargado. Puedes reintentar.",
                        updatedAt: Self.nowMs()
                    ))
                }
            case .downloading, .verifying:
                let have = Self.fileSize(downloadsDirectory.appendingPathComponent(videoId + ".m4a.partial"))
                repairs.append(DownloadRecord(
                    id: record.id,
                    state: DownloadState.queued.rawValue,
                    bytes: have,
                    total: record.total,
                    hash: nil,
                    error: nil,
                    updatedAt: Self.nowMs()
                ))
                toResume.append(record.id)
            case .queued:
                toResume.append(record.id)
            case .paused, .error, .removing, .removed:
                break
            }
        }
        return (repairs, toResume)
    }

    func close() {
        reconciliation?.cancel()
        reconciliation = nil
        queueOrder.removeAll()
        for token in activeTokens.values { token.invalidate() }
        for task in activeTasks.values { task.cancel() }
        activeTokens.removeAll()
        activeTasks.removeAll()
        onReady = nil
    }

    func fileURL(forSongId id: String) -> URL? {
        readyURL(forSongId: id)
    }

    /// Playback opens the asset asynchronously. Do not stat every entry on a queue change.
    func readyURL(forSongId id: String) -> URL? {
        guard let record = library.downloads[id], record.downloadState == .ready,
              let videoId = Self.videoId(fromSongId: id)
        else { return nil }
        return finalFileURL(forVideoId: videoId)
    }

    // MARK: - Queue execution

    private func pumpQueue() {
        guard reconciliation == nil else { return }
        while activeTasks.count < Self.maxConcurrent, !queueOrder.isEmpty {
            let id = queueOrder.removeFirst()
            guard activeTasks[id] == nil, !pausedIds.contains(id), !removedIds.contains(id) else { continue }
            let token = CancellationToken()
            activeTokens[id] = token
            activeTasks[id] = Task { [weak self] in
                guard let self else { return }
                await self.runDownload(songId: id, token: token)
            }
        }
    }

    private func isCurrent(songId: String, token: CancellationToken) -> Bool {
        activeTokens[songId]?.id == token.id
            && !token.isRemoved
            && !pausedIds.contains(songId)
            && !removedIds.contains(songId)
            && !Task.isCancelled
    }

    private func runDownload(songId: String, token: CancellationToken) async {
        defer {
            if activeTokens[songId]?.id == token.id {
                activeTokens.removeValue(forKey: songId)
                activeTasks.removeValue(forKey: songId)
                pumpQueue()
            }
        }

        guard isCurrent(songId: songId, token: token) else { return }
        guard let videoId = Self.videoId(fromSongId: songId) else {
            await recordFailure(songId: songId, token: token, total: 0, message: DownloadManagerError.invalidSong.localizedDescription)
            return
        }

        let partialURL = partialFileURL(forVideoId: videoId)
        let verifyingURL = verifyingFileURL(forVideoId: videoId)
        let finalURL = finalFileURL(forVideoId: videoId)
        var expectedTotal: Int64? = library.downloads[songId]?.total.nonZero

        do {
            var resolved = try await resolver(videoId, false)
            guard isCurrent(songId: songId, token: token) else { return }

            try validateResolved(resolved)
            var loudnessDb = resolved.loudnessDb

            if let resolvedBytes = resolved.bytes, resolvedBytes > 0 {
                if let prior = expectedTotal, prior != resolvedBytes {
                    await Self.onFiles { Self.removeFileIfExists(partialURL) }
                }
                expectedTotal = resolvedBytes
            }

            var have = await Self.onFiles { Self.fileSize(partialURL) }
            guard isCurrent(songId: songId, token: token) else { return }
            if let total = expectedTotal, have > total {
                await Self.onFiles { Self.removeFileIfExists(partialURL) }
                have = 0
            }

            var lastPersist = Date.distantPast
            try await updateProgress(songId: songId, token: token, bytes: have, total: expectedTotal ?? 0, force: true, lastPersist: &lastPersist)

            var renewed = false

            while let range = Self.nextRange(have: have, total: expectedTotal, chunk: Self.chunkSize) {
                guard isCurrent(songId: songId, token: token) else { return }

                if Self.isExpired(resolved.expires), !renewed {
                    renewed = true
                    let (nextResolved, restarted) = try await renewResolved(
                        videoId: videoId,
                        prior: resolved,
                        partialURL: partialURL
                    )
                    guard isCurrent(songId: songId, token: token) else { return }
                    resolved = nextResolved
                    loudnessDb = resolved.loudnessDb ?? loudnessDb
                    expectedTotal = resolved.bytes ?? expectedTotal
                    if restarted {
                        have = 0
                        expectedTotal = resolved.bytes
                        try await updateProgress(songId: songId, token: token, bytes: 0, total: expectedTotal ?? 0, force: true, lastPersist: &lastPersist)
                        continue
                    }
                }

                guard let url = URL(string: resolved.url), Self.isAllowedAudioURL(url) else {
                    throw DownloadManagerError.hostRejected
                }

                let response: (Data, HTTPURLResponse)
                do {
                    response = try await fetchChunk(url: url, range: range)
                } catch DownloadManagerError.httpError(let code) where (code == 403 || code == 410) && !renewed {
                    renewed = true
                    let (nextResolved, restarted) = try await renewResolved(
                        videoId: videoId,
                        prior: resolved,
                        partialURL: partialURL
                    )
                    guard isCurrent(songId: songId, token: token) else { return }
                    resolved = nextResolved
                    loudnessDb = resolved.loudnessDb ?? loudnessDb
                    if restarted {
                        have = 0
                        expectedTotal = resolved.bytes
                        try await updateProgress(songId: songId, token: token, bytes: 0, total: expectedTotal ?? 0, force: true, lastPersist: &lastPersist)
                    } else if let resolvedBytes = resolved.bytes, resolvedBytes > 0 {
                        expectedTotal = resolvedBytes
                    }
                    continue
                }

                guard isCurrent(songId: songId, token: token) else { return }

                let (data, http) = response
                if http.statusCode == 416, expectedTotal == nil, have > 0 {
                    expectedTotal = have
                    break
                }

                let requestedCount = range.upperBound - range.lowerBound + 1
                let parsedContentRange: (start: Int64, end: Int64, total: Int64?)?
                if http.statusCode == 200 {
                    guard !data.isEmpty else {
                        throw DownloadManagerError.networkFailed
                    }
                    if have > 0 {
                        await Self.onFiles { Self.removeFileIfExists(partialURL) }
                        have = 0
                    }
                    parsedContentRange = nil
                } else if http.statusCode == 206 {
                    guard let contentRange = Self.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")),
                          contentRange.start == range.lowerBound,
                          Int64(data.count) <= requestedCount
                    else {
                        await Self.onFiles { Self.removeFileIfExists(partialURL) }
                        throw DownloadManagerError.networkFailed
                    }
                    guard !data.isEmpty else {
                        if expectedTotal == nil, have > 0 {
                            expectedTotal = have
                            break
                        }
                        throw DownloadManagerError.networkFailed
                    }
                    parsedContentRange = contentRange
                } else {
                    throw DownloadManagerError.httpError(http.statusCode)
                }

                let writeOffset = have
                let dir = downloadsDirectory
                try await Self.runDetached(priority: .utility) {
                    try Self.writeChunk(data, to: partialURL, in: dir, at: writeOffset, token: token)
                }

                if removedIds.contains(songId) || token.isRemoved {
                    if removedIds.contains(songId) {
                        await Self.onFiles { Self.removeFileIfExists(partialURL) }
                    }
                    return
                }
                guard isCurrent(songId: songId, token: token) else { return }

                have += Int64(data.count)

                if http.statusCode == 200 {
                    expectedTotal = have
                } else if expectedTotal == nil {
                    if let parsedTotal = parsedContentRange?.total {
                        expectedTotal = parsedTotal
                    } else if Int64(data.count) < requestedCount {
                        expectedTotal = have
                    }
                }

                if have != expectedTotal {
                    try await updateProgress(songId: songId, token: token, bytes: have, total: expectedTotal ?? have, force: false, lastPersist: &lastPersist)
                }
            }

            guard isCurrent(songId: songId, token: token) else { return }

            // Verification phase (hash in place so pausing never loses downloaded bytes).
            if progress[songId] != nil { progress.removeValue(forKey: songId) }
            try await library.persistTransfer(DownloadRecord(
                id: songId,
                state: DownloadState.verifying.rawValue,
                bytes: have,
                total: expectedTotal ?? have,
                hash: nil,
                error: nil,
                updatedAt: Self.nowMs()
            ), isValid: { token.isValid })

            let targetExpected = expectedTotal
            let verified: VerifiedDownload
            do {
                verified = try await Self.runDetached(priority: .utility) {
                    try await Self.verifyAndHash(
                        partialURL: partialURL,
                        verifyingURL: verifyingURL,
                        expectedTotal: targetExpected
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent(songId: songId, token: token) else { return }
                await Self.onFiles { Self.removeFileIfExists(partialURL) }
                throw DownloadManagerError.verificationFailed
            }

            guard isCurrent(songId: songId, token: token) else { return }

            if let loudnessDb, loudnessDb.isFinite, let database = AudioEffects.shared.database {
                let measurement = Loudness.youtube(loudnessDb)
                if (try? await measurement.save(songId: songId, database: database)) == true {
                    AudioEffects.shared.cache(loudnessDb, for: videoId)
                }
                guard isCurrent(songId: songId, token: token) else { return }
            }
            try await Self.runDetached(priority: .utility) {
                try Self.finalizeFile(from: partialURL, to: finalURL)
            }

            guard isCurrent(songId: songId, token: token) else {
                if removedIds.contains(songId) || token.isRemoved {
                    await Self.onFiles { Self.removeFileIfExists(finalURL) }
                } else if pausedIds.contains(songId) {
                    await Self.onFiles {
                        if !FileManager.default.fileExists(atPath: partialURL.path) {
                            try? FileManager.default.moveItem(at: finalURL, to: partialURL)
                        }
                    }
                }
                return
            }

            try await library.persistTransfer(DownloadRecord(
                id: songId,
                state: DownloadState.ready.rawValue,
                bytes: verified.bytes,
                total: verified.bytes,
                hash: verified.hash,
                error: nil,
                updatedAt: Self.nowMs()
            ), isValid: { token.isValid })
            if let onReady { Task { await onReady(songId) } }
        } catch is CancellationError {
            // Pause or removal already updated state.
        } catch {
            guard isCurrent(songId: songId, token: token) else { return }
            if (error as? URLError)?.code == .cancelled { return }
            let message = Self.userFacingMessage(for: error)
            DiagnosticsLog.warn("Downloads", "Transfer failed: \((error as NSError).domain) \((error as NSError).code)")
            if error as? DownloadManagerError == .verificationFailed {
                await Self.onFiles { Self.removeFileIfExists(partialURL) }
                await Self.onFiles { Self.removeFileIfExists(verifyingURL) }
            }
            await recordFailure(songId: songId, token: token, total: expectedTotal ?? 0, message: message)
        }
    }

    private func validateResolved(_ resolved: ResolvedAudio) throws {
        guard resolved.mime.lowercased().hasPrefix("audio/mp4") else {
            throw DownloadManagerError.unsupportedFormat
        }
        guard let url = URL(string: resolved.url), Self.isAllowedAudioURL(url) else {
            throw DownloadManagerError.hostRejected
        }
    }

    private func renewResolved(videoId: String, prior: ResolvedAudio, partialURL: URL) async throws -> (ResolvedAudio, restarted: Bool) {
        let replacement = try await resolver(videoId, true)
        try validateResolved(replacement)
        let sameBytes = prior.bytes == replacement.bytes
        let sameResource: Bool
        if let before = prior.resource, let after = replacement.resource, !before.isEmpty {
            sameResource = before == after
        } else {
            sameResource = false
        }
        if !sameBytes || !sameResource {
            await Self.onFiles { Self.removeFileIfExists(partialURL) }
            return (replacement, true)
        }
        return (replacement, false)
    }

    private func fetchChunk(url: URL, range: ClosedRange<Int64>) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request, delegate: redirectBlocker)
        guard let http = response as? HTTPURLResponse else {
            throw DownloadManagerError.networkFailed
        }
        if (300..<400).contains(http.statusCode) {
            throw DownloadManagerError.hostRejected
        }
        if let finalURL = http.url, !Self.isAllowedAudioURL(finalURL) {
            throw DownloadManagerError.hostRejected
        }
        if http.statusCode == 403 || http.statusCode == 410 {
            throw DownloadManagerError.httpError(http.statusCode)
        }
        return (data, http)
    }

    private func updateProgress(songId: String, token: CancellationToken, bytes: Int64, total: Int64, force: Bool, lastPersist: inout Date) async throws {
        let fraction = total > 0 ? min(1.0, max(0.0, Double(bytes) / Double(total))) : 0.0
        if force && bytes == 0 {
            if progress[songId] != nil { progress.removeValue(forKey: songId) }
        } else if progress[songId] != fraction {
            progress[songId] = fraction
        }
        let now = Date()
        guard force || now.timeIntervalSince(lastPersist) >= 1.0 else { return }
        lastPersist = now
        try await library.persistTransfer(DownloadRecord(
            id: songId,
            state: DownloadState.downloading.rawValue,
            bytes: bytes,
            total: total,
            hash: nil,
            error: nil,
            updatedAt: Self.nowMs()
        ), isValid: { token.isValid })
    }

    private func recordFailure(songId: String, token: CancellationToken, total: Int64, message: String) async {
        guard isCurrent(songId: songId, token: token) else { return }
        if progress[songId] != nil { progress.removeValue(forKey: songId) }
        try? await library.persistTransfer(DownloadRecord(
            id: songId,
            state: DownloadState.error.rawValue,
            bytes: 0,
            total: total,
            hash: nil,
            error: message,
            updatedAt: Self.nowMs()
        ), isValid: { token.isValid })
    }

    // MARK: - File helpers

    private func finalFileURL(forVideoId videoId: String) -> URL {
        downloadsDirectory.appendingPathComponent("\(videoId).m4a")
    }

    private func partialFileURL(forVideoId videoId: String) -> URL {
        downloadsDirectory.appendingPathComponent("\(videoId).m4a.partial")
    }

    private func verifyingFileURL(forVideoId videoId: String) -> URL {
        downloadsDirectory.appendingPathComponent("\(videoId).verifying.m4a")
    }

    nonisolated private static func ensureDownloadsDirectory(_ directory: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        excludeFromBackup(directory)
    }

    nonisolated private static func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    nonisolated private static func fileSize(_ url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize
        else { return 0 }
        return Int64(size)
    }

    nonisolated private static func removeFileIfExists(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private struct VerifiedDownload: Sendable {
        let bytes: Int64
        let hash: String
    }

    private final class CancellationToken: @unchecked Sendable {
        let id = UUID()
        private let lock = NSLock()
        private var removed = false
        private var invalidated = false

        var isValid: Bool { lock.withLock { !removed && !invalidated } }

        func invalidate() {
            lock.withLock { invalidated = true }
        }

        var isRemoved: Bool {
            lock.withLock { removed }
        }

        func markRemoved() {
            lock.withLock { removed = true }
        }
    }

    nonisolated private static func runDetached<T: Sendable>(
        priority: TaskPriority = .utility,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let task = Task.detached(priority: priority, operation: operation)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    nonisolated private static func writeChunk(
        _ data: Data,
        to partialURL: URL,
        in directory: URL,
        at offset: Int64,
        token: CancellationToken
    ) throws {
        if token.isRemoved || Task.isCancelled {
            throw CancellationError()
        }
        ensureDownloadsDirectory(directory)
        let fm = FileManager.default
        if !fm.fileExists(atPath: partialURL.path) {
            if token.isRemoved || Task.isCancelled {
                throw CancellationError()
            }
            guard fm.createFile(atPath: partialURL.path, contents: nil) else {
                throw DownloadManagerError.networkFailed
            }
            excludeFromBackup(partialURL)
        }
        do {
            let handle = try FileHandle(forWritingTo: partialURL)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
        } catch {
            if isOutOfSpaceError(error) {
                throw DownloadManagerError.outOfSpace
            }
            throw error
        }
    }

    nonisolated private static func verifyAndHash(
        partialURL: URL,
        verifyingURL: URL,
        expectedTotal: Int64?
    ) async throws -> VerifiedDownload {
        try Task.checkCancellation()
        let fm = FileManager.default
        let size = fileSize(partialURL)
        guard size > 0 else { throw DownloadManagerError.verificationFailed }
        if let expectedTotal, expectedTotal > 0, size != expectedTotal {
            throw DownloadManagerError.verificationFailed
        }

        let handle = try FileHandle(forReadingFrom: partialURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        var counted: Int64 = 0
        let blockSize = 1 << 20 // 1 MiB
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: blockSize), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
            counted += Int64(chunk.count)
        }
        guard counted == size else { throw DownloadManagerError.verificationFailed }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()

        try Task.checkCancellation()
        removeFileIfExists(verifyingURL)
        try fm.linkItem(at: partialURL, to: verifyingURL)
        defer { removeFileIfExists(verifyingURL) }

        let asset = AVURLAsset(url: verifyingURL)
        let duration = try await asset.load(.duration)
        try Task.checkCancellation()
        guard duration.seconds.isFinite, duration.seconds > 0 else {
            throw DownloadManagerError.verificationFailed
        }
        return VerifiedDownload(bytes: counted, hash: digest)
    }

    nonisolated private static func finalizeFile(from sourceURL: URL, to finalURL: URL) throws {
        let fm = FileManager.default
        removeFileIfExists(finalURL)
        do {
            try fm.moveItem(at: sourceURL, to: finalURL)
            excludeFromBackup(finalURL)
        } catch {
            if isOutOfSpaceError(error) {
                throw DownloadManagerError.outOfSpace
            }
            throw error
        }
    }

    nonisolated private static func isOutOfSpaceError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOSPC) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isOutOfSpaceError(underlying)
        }
        return false
    }

    nonisolated private static func userFacingMessage(for error: Error) -> String {
        if let downloadError = error as? DownloadManagerError, let description = downloadError.errorDescription {
            return description
        }
        if isOutOfSpaceError(error) {
            return DownloadManagerError.outOfSpace.errorDescription ?? "No queda espacio en el iPhone."
        }
        if error is URLError {
            return "Sin conexión durante la descarga. Puedes reintentar."
        }
        return "No se pudo completar la descarga. Puedes reintentar."
    }

    nonisolated private static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if DownloadManager.isAllowedAudioURL(request.url) {
                completionHandler(request)
            } else {
                completionHandler(nil)
            }
        }
    }
}

private extension Int64 {
    var nonZero: Int64? { self > 0 ? self : nil }
}
