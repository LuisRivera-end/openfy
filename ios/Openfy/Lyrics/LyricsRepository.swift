import Foundation

protocol LyricsCache: Sendable {
    func load(_ songId: String) async -> LyricsResult?
    func save(_ songId: String, _ result: LyricsResult) async
}

struct InMemoryLyricsCache: LyricsCache {
    private actor Storage {
        var entries: [String: LyricsResult]

        init(initial: [String: LyricsResult]) {
            self.entries = initial
        }

        func load(_ songId: String) -> LyricsResult? {
            entries[songId]
        }

        func save(_ songId: String, _ result: LyricsResult) {
            entries[songId] = result
        }
    }

    private let storage: Storage

    init(initial: [String: LyricsResult] = [:]) {
        self.storage = Storage(initial: initial)
    }

    func load(_ songId: String) async -> LyricsResult? {
        await storage.load(songId)
    }

    func save(_ songId: String, _ result: LyricsResult) async {
        await storage.save(songId, result)
    }
}

struct LyricsQuery: Sendable {
    let songId: String
    let videoId: String?
    let title: String
    let artists: [String]
    let album: String?
    let durationSeconds: Double?
    let localFileURL: URL?
    let offlineReady: Bool

    init(
        songId: String,
        videoId: String? = nil,
        title: String,
        artists: [String],
        album: String? = nil,
        durationSeconds: Double? = nil,
        localFileURL: URL? = nil,
        offlineReady: Bool = false
    ) {
        self.songId = songId
        self.videoId = videoId
        self.title = title
        self.artists = artists
        self.album = album
        self.durationSeconds = durationSeconds
        self.localFileURL = localFileURL
        self.offlineReady = offlineReady
    }
}

actor LyricsRepository {
    static let positiveTTLMs: Int64 = 30 * 86_400_000
    static let notFoundTTLMs: Int64 = 86_400_000
    static let unknownArtistName = "Artista desconocido"
    static let defaultErrorMessage = "No se pudieron consultar las letras. Reintenta cuando tengas conexión."

    private final class InFlightEntry: @unchecked Sendable {
        let id = UUID()
        let task: Task<LyricsResult, Never>
        private let lock = NSLock()
        private var waiters: Set<UUID>
        private var cancelled = false

        init(initialWaiter: UUID, task: Task<LyricsResult, Never>) {
            self.waiters = [initialWaiter]
            self.task = task
        }

        func addWaiter(_ waiterId: UUID) -> Bool {
            lock.withLock {
                guard !cancelled else { return false }
                waiters.insert(waiterId)
                return true
            }
        }

        @discardableResult
        func removeWaiter(_ waiterId: UUID, cancelIfEmpty: Bool) -> Bool {
            let shouldCancel: Bool = lock.withLock {
                guard waiters.remove(waiterId) != nil else { return false }
                if cancelIfEmpty && waiters.isEmpty && !cancelled {
                    cancelled = true
                    return true
                }
                return false
            }
            if shouldCancel {
                task.cancel()
            }
            return shouldCancel
        }
    }

    private let cache: LyricsCache
    private let lrclib: LrclibClient
    private let youtubeLyrics: (@Sendable (String) async throws -> String?)?
    private let isOnline: @Sendable () -> Bool
    private let embeddedReader: @Sendable (URL) async -> String?
    private let now: @Sendable () -> Int64
    private var inFlight: [String: InFlightEntry] = [:]

    init(
        cache: LyricsCache,
        lrclib: LrclibClient = LrclibClient(),
        youtubeLyrics: (@Sendable (String) async throws -> String?)?,
        isOnline: @escaping @Sendable () -> Bool,
        embeddedReader: @escaping @Sendable (URL) async -> String? = { url in await EmbeddedLyrics.read(from: url) },
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.cache = cache
        self.lrclib = lrclib
        self.youtubeLyrics = youtubeLyrics
        self.isOnline = isOnline
        self.embeddedReader = embeddedReader
        self.now = now
    }

    func resolve(_ query: LyricsQuery, refresh: Bool = false) async -> LyricsResult {
        let songId = query.songId
        let waiterId = UUID()
        let entry: InFlightEntry
        if let existing = inFlight[songId], existing.addWaiter(waiterId) {
            entry = existing
        } else {
            let task = Task { await self.resolveInternal(query, refresh: refresh) }
            let created = InFlightEntry(initialWaiter: waiterId, task: task)
            inFlight[songId] = created
            entry = created
        }

        let result = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            if entry.removeWaiter(waiterId, cancelIfEmpty: true) {
                Task { await self.clearInFlight(songId: songId, entryId: entry.id) }
            }
        }

        entry.removeWaiter(waiterId, cancelIfEmpty: false)
        clearInFlight(songId: songId, entryId: entry.id)
        return result
    }

    private func clearInFlight(songId: String, entryId: UUID) {
        if inFlight[songId]?.id == entryId {
            inFlight.removeValue(forKey: songId)
        }
    }

    private func resolveInternal(_ query: LyricsQuery, refresh: Bool) async -> LyricsResult {
        let currentNow = now()
        let previous = await cache.load(query.songId)
        if let previous, !refresh {
            if !isOnline() && previous.status != .error {
                return previous
            }
            if !Self.needsRefresh(previous, offlineReady: query.offlineReady, now: currentNow) {
                return previous
            }
        }

        let embedded: String?
        if let localURL = query.localFileURL {
            let raw = await embeddedReader(localURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            embedded = (raw?.isEmpty == false) ? raw : nil
        } else {
            embedded = nil
        }

        let embeddedLines = embedded.map(LrcParser.parse) ?? []
        if Task.isCancelled {
            return previous ?? LyricsResult(status: .notFound)
        }
        if !embeddedLines.isEmpty, let embedded {
            return await store(
                songId: query.songId,
                status: .synced,
                source: .embedded,
                text: embedded,
                lines: embeddedLines
            )
        }

        if !isOnline() {
            if let previous, Self.isUseful(previous) {
                return previous
            }
            if let embedded {
                return ephemeral(status: .plain, source: .embedded, text: embedded, format: 2)
            }
            return errorResult()
        }

        let hasValidLrcMetadata = Self.hasValidMetadataForLrc(query)
        if !hasValidLrcMetadata && (query.videoId?.isEmpty ?? true) {
            if let embedded {
                return await store(songId: query.songId, status: .plain, source: .embedded, text: embedded, lines: [])
            }
            if let previous, Self.isUseful(previous), (query.offlineReady || previous.format != LyricsResult.format) {
                return await preserveUseful(songId: query.songId, previous: previous)
            }
            return await store(songId: query.songId, status: .notFound, source: .none, text: "", lines: [])
        }

        do {
            let candidate: EvaluatedLrcCandidate?
            if hasValidLrcMetadata {
                let signature = Self.makeSignature(from: query)
                let rawPrimary = query.artists.first
                candidate = try await lrclib.resolve(signature: signature, rawPrimaryArtist: rawPrimary)
            } else {
                candidate = nil
            }
            try Task.checkCancellation()

            let chosenLines = candidate?.lines ?? []
            let plainText = candidate?.plainText ?? ""

            if !chosenLines.isEmpty {
                return await store(
                    songId: query.songId,
                    status: .synced,
                    source: .lrclib,
                    text: plainText,
                    lines: chosenLines
                )
            }
            if let embedded {
                return await store(
                    songId: query.songId,
                    status: .plain,
                    source: .embedded,
                    text: embedded,
                    lines: []
                )
            }
            if candidate?.instrumental == true {
                return await store(
                    songId: query.songId,
                    status: .instrumental,
                    source: .lrclib,
                    text: "",
                    lines: []
                )
            }
            if !plainText.isEmpty {
                if let previous, previous.status == .synced, query.offlineReady {
                    return await preserveUseful(songId: query.songId, previous: previous)
                }
                return await store(
                    songId: query.songId,
                    status: .plain,
                    source: .lrclib,
                    text: plainText,
                    lines: []
                )
            }

            if let videoId = query.videoId, !videoId.isEmpty, let youtubeLyrics {
                let ytText = (try await youtubeLyrics(videoId))?.trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                if let ytText, !ytText.isEmpty {
                    if let previous, previous.status == .synced, query.offlineReady {
                        return await preserveUseful(songId: query.songId, previous: previous)
                    }
                    return await store(
                        songId: query.songId,
                        status: .plain,
                        source: .youtube,
                        text: ytText,
                        lines: []
                    )
                }
            }

            if let previous, Self.isUseful(previous), (query.offlineReady || previous.format != LyricsResult.format) {
                return await preserveUseful(songId: query.songId, previous: previous)
            }
            return await store(
                songId: query.songId,
                status: .notFound,
                source: .none,
                text: "",
                lines: []
            )
        } catch is CancellationError {
            return previous ?? LyricsResult(status: .notFound)
        } catch {
            if Task.isCancelled {
                return previous ?? LyricsResult(status: .notFound)
            }
            if let previous, Self.isUseful(previous) {
                return previous
            }
            if let embedded {
                return ephemeral(status: .plain, source: .embedded, text: embedded, format: 2)
            }
            return errorResult()
        }
    }

    private func preserveUseful(songId: String, previous: LyricsResult) async -> LyricsResult {
        let currentNow = now()
        let updated = LyricsResult(
            status: previous.status,
            source: previous.source,
            plainText: previous.plainText,
            lines: previous.lines,
            fetchedAt: currentNow,
            expiresAt: Self.expiry(status: previous.status, now: currentNow),
            format: LyricsResult.format
        )
        await cache.save(songId, updated)
        return updated
    }

    private func store(
        songId: String,
        status: LyricsStatus,
        source: LyricsSource,
        text: String,
        lines: [LyricsLine]
    ) async -> LyricsResult {
        let currentNow = now()
        let plain = lines.isEmpty
            ? text
            : lines.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let result = LyricsResult(
            status: status,
            source: source,
            plainText: plain,
            lines: lines,
            fetchedAt: currentNow,
            expiresAt: Self.expiry(status: status, now: currentNow),
            format: LyricsResult.format
        )
        await cache.save(songId, result)
        return result
    }

    private func ephemeral(status: LyricsStatus, source: LyricsSource, text: String, format: Int) -> LyricsResult {
        let currentNow = now()
        return LyricsResult(
            status: status,
            source: source,
            plainText: text,
            lines: [],
            fetchedAt: currentNow,
            expiresAt: currentNow,
            format: format
        )
    }

    private func errorResult() -> LyricsResult {
        LyricsResult(
            status: .error,
            source: .none,
            plainText: Self.defaultErrorMessage,
            lines: [],
            fetchedAt: 0,
            expiresAt: 0,
            format: LyricsResult.format
        )
    }

    static func isUseful(_ result: LyricsResult?) -> Bool {
        guard let result else { return false }
        return result.status != .notFound && result.status != .error
    }

    static func needsRefresh(
        _ result: LyricsResult?,
        offlineReady: Bool = false,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        guard let result else { return true }
        if result.status == .error { return true }
        if result.format != LyricsResult.format { return true }
        if result.status == .notFound { return result.expiresAt <= now }
        if offlineReady { return false }
        return result.expiresAt <= now
    }

    static func expiry(status: LyricsStatus, now: Int64) -> Int64 {
        now + (status == .notFound ? notFoundTTLMs : positiveTTLMs)
    }

    private static func hasValidMetadataForLrc(_ query: LyricsQuery) -> Bool {
        let trimmedTitle = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return false }
        let cleanedArtists = query.artists
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != unknownArtistName }
        return !cleanedArtists.isEmpty
    }

    private static func makeSignature(from query: LyricsQuery) -> LyricsSignature {
        var artists: [String] = []
        for raw in query.artists {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == unknownArtistName { continue }
            let split = LyricsMatching.splitArtistNames(trimmed)
            if split.isEmpty {
                artists.append(trimmed)
            } else {
                artists.append(contentsOf: split)
            }
        }
        let album: String?
        if let rawAlbum = query.album?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawAlbum.isEmpty,
           !LyricsMatching.placeholderAlbums.contains(LyricsMatching.foldLyricsText(rawAlbum)) {
            album = rawAlbum
        } else {
            album = nil
        }
        let duration: Double? = if let d = query.durationSeconds, d.isFinite, d > 0 { d } else { nil }
        return LyricsSignature(title: query.title, artists: artists, album: album, duration: duration)
    }
}
