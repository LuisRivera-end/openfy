import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum AudioStreamError: LocalizedError, Equatable {
    case resolveFailed
    case verificationRequired
    case loginRequired
    case rateLimited
    /// Only this song is unavailable: private, members-only, age-restricted or not playable.
    case restricted
    case renewFailed
    case formatChanged
    case missingLength
    case positionOutside
    case truncated
    case badStatus(Int)
    case hostRejected

    var errorDescription: String? {
        switch self {
        case .verificationRequired: "YouTube pide verificar el acceso. Puedes escuchar tus descargas mientras tanto."
        case .loginRequired: "YouTube pide iniciar sesión para reproducir este contenido. Tus descargas siguen disponibles."
        case .rateLimited: "YouTube ha limitado las solicitudes. Espera un poco antes de volver a intentarlo."
        case .restricted: "Canción no disponible"
        case .resolveFailed: "No se pudo resolver el audio de YouTube"
        case .renewFailed: "No se pudo renovar el audio"
        // An identity change (resource = id:itag:lmt:bytes:mime) uses the same message as a
        // byte/mime change: the bytes already handed to AVPlayer belong to another encoding.
        case .formatChanged: "Audio format changed; restart playback"
        case .missingLength: "Missing audio length"
        case .positionOutside: "Position outside audio"
        case .truncated: "Truncated audio range"
        case let .badStatus(status): "Audio request failed (HTTP \(status))"
        case .hostRejected: "Audio host rejected"
        }
    }
}

/// Bounded GoogleVideo ranges, including seek and a single URL renewal at the same byte: the
/// iOS twin of YouTubeDataSource.kt, kept free of AVFoundation so it can be tested directly.
final class YouTubeAudioStream: @unchecked Sendable {
    static let partSize: Int64 = 1 << 20

    typealias Resolver = @Sendable (_ videoId: String, _ renew: Bool) async throws -> ResolvedAudio
    typealias Fetcher = @Sendable (_ url: URL, _ range: Range<Int64>) async throws -> Data

    let videoId: String
    private let resolver: Resolver
    typealias VideoChunks = @Sendable (URL, Range<Int64>) throws -> AsyncThrowingStream<Data, Error>
    private enum Transport {
        case buffered(Fetcher)
        case progressive(VideoChunks)
    }
    private let transport: Transport
    private let lock = NSLock()
    private static let headerSize: Int64 = 32 * 1024
    let trace: AudioStartupTrace?
    private var header: Data?
    private var audio: ResolvedAudio?
    private var renewing: Task<ResolvedAudio, Error>?
    private var denial: AudioStreamError?
    var accessFailure: AudioStreamError? { lock.withLock { denial } }
    private var opening: Task<ResolvedAudio, Error>?
    private var failureKind: PlaybackFailureKind?
    /// Why the last request failed; nil after a successful one.
    var lastFailure: PlaybackFailureKind? { lock.withLock { failureKind } }

    private func note(_ error: Error) {
        guard let kind = PlaybackFailureKind(error) else { return }
        lock.withLock { failureKind = kind }
    }

    init(videoId: String, trace: AudioStartupTrace? = nil, resolve: @escaping Resolver, fetch: @escaping Fetcher) {
        self.videoId = videoId
        self.trace = trace
        self.resolver = resolve
        self.transport = .buffered(fetch)
    }

    init(videoId: String, resolve: @escaping Resolver, videoChunks: @escaping VideoChunks) {
        self.videoId = videoId
        self.trace = nil
        self.resolver = resolve
        self.transport = .progressive(videoChunks)
    }

    var current: ResolvedAudio? { lock.withLock { audio } }

    /// Resolves the stream once; later calls reuse it (renewals replace it).
    /// Concurrent loading requests (content info + data) share one resolution.
    func open() async throws -> ResolvedAudio {
        if let audio = current, accessFailure == nil { return audio }
        let task: Task<ResolvedAudio, Error> = try lock.withLock {
            if let denial { throw denial }
            if let audio { return Task { audio } }
            if let opening { return opening }
            let created = Task { [self] () throws -> ResolvedAudio in
                let resolved = try await resolve(renew: false)
                guard let bytes = resolved.bytes, bytes > 0 else { throw AudioStreamError.missingLength }
                if !resolved.mime.hasPrefix("video/") { await AudioEffects.shared.cache(resolved.loudnessDb, for: videoId) }
                return resolved
            }
            opening = created
            return created
        }
        do {
            let resolved = try await task.value
            return lock.withLock {
                if audio == nil { audio = resolved }
                opening = nil
                return audio ?? resolved
            }
        } catch {
            lock.withLock { if opening == task { opening = nil } }
            throw error
        }
    }

    private typealias Part = (bytes: Data, id: Int?)

    /// Both players reuse a validated header. Only audio overlaps successive full ranges.
    func read(from offset: Int64, length: Int64, playback: Bool = false, deliver: (Data) throws -> Void) async throws {
        do {
            try await readRanges(from: offset, length: length, playback: playback, deliver: deliver)
            lock.withLock { failureKind = nil }
        } catch {
            // Denials were classified when they were recorded.
            if accessFailure == nil { note(error) }
            throw error
        }
    }

    private func readRanges(from offset: Int64, length: Int64, playback: Bool, deliver: (Data) throws -> Void) async throws {
        let resolved = try await open()
        guard let total = resolved.bytes else { throw AudioStreamError.missingLength }
        guard offset >= 0, offset < total else { throw AudioStreamError.positionOutside }
        let end = offset + min(total - offset, max(0, length))
        let video = resolved.mime.hasPrefix("video/")
        let startup = playback && (video || resolved.mime.hasPrefix("audio/")) && offset < Self.partSize
        let readID = trace?.beginRead() ?? 0
        var position = offset
        var renewed = false
        var overlapped = false

        func send(_ part: Part) throws {
            try Task.checkCancellation()
            try deliver(part.bytes)
            if let id = part.id { trace?.delivered(id, bytes: part.bytes.count) }
            position += Int64(part.bytes.count)
        }

        // AVPlayer commonly probes bytes 0–1 and immediately asks for the beginning again.
        // Keep a small, validated prefix in this stream, never on disk.
        if startup, position < end, let prefix = lock.withLock({ header }), position < Int64(prefix.count) {
            let range = position..<min(end, Int64(prefix.count))
            let bytes = prefix.subdata(in: Int(position)..<Int(range.upperBound))
            try send((bytes, trace?.cached(range, read: readID)))
        }

        while position < end {
            try Task.checkCancellation()
            let probe = startup && position == 0 && end <= 2
            let size = Self.partSize
            let upper = probe ? min(total, Self.headerSize) : position + min(end - position, size)
            let range = position..<upper
            if video {
                if probe {
                    // Keep the probe atomic. Never cache an incomplete header.
                    var bytes = Data()
                    try await readVideoPart(range) { bytes.append($0) }
                    lock.withLock { header = bytes }
                    try send((Data(bytes.prefix(Int(end))), nil))
                } else {
                    try await readVideoPart(range) { try send(($0, nil)) }
                }
                continue
            }
            // Once a full part has succeeded, overlap just the next two requested ranges.
            // Structured cancellation drains the sibling before any same-byte renewal.
            let pair = startup && !overlapped && !renewed && position - offset >= Self.partSize && upper < end
            guard let source = current, let url = URL(string: source.url) else { throw AudioStreamError.resolveFailed }
            var fetching = true
            do {
                if pair {
                    overlapped = true
                    let next = upper..<(upper + min(end - upper, Self.partSize))
                    async let following = fetchPart(next, url: url, read: readID)
                    let first = try await fetchPart(range, url: url, read: readID)
                    fetching = false
                    try send(first)
                    fetching = true
                    let second = try await following
                    fetching = false
                    try send(second)
                } else {
                    let part = try await fetchPart(range, url: url, read: readID)
                    fetching = false
                    if probe {
                        lock.withLock { header = part.bytes }
                        try send((part.bytes.prefix(Int(end)), part.id))
                    } else {
                        try send(part)
                    }
                }
            } catch {
                if error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                guard fetching, !renewed else { throw error }
                if case AudioStreamError.badStatus(429) = error { throw recordDenial(.rateLimited) }
                renewed = true
                let renewal = trace?.beginRenewal(read: readID, offset: position)
                do {
                    try await renew(after: source.url)
                    if let renewal { trace?.endRenewal(renewal, success: true) }
                } catch {
                    if let renewal { trace?.endRenewal(renewal, success: false) }
                    throw error
                }
                // Position advances only after delivery. Retry sequentially from the failed byte.
            }
        }
    }

    /// Keep one bounded retry budget per requested range, even after partial progress.
    /// AVFoundation can decode a frame before the enclosing HTTP range finishes.
    /// A retry starts at the first undelivered byte, including after a mid-body disconnect.
    private func readVideoPart(_ range: Range<Int64>, deliver: (Data) throws -> Void) async throws {
        var received = 0
        var renewed = false
        let delays = [50, 100, 200, 400]
        for attempt in 0...delays.count {
            try Task.checkCancellation()
            guard let audio = current, let url = URL(string: audio.url) else { throw AudioStreamError.resolveFailed }
            let remaining = (range.lowerBound + Int64(received))..<range.upperBound
            var delivering = false
            func accept(_ part: Data) throws {
                try Task.checkCancellation()
                guard part.count <= range.count - received else { throw ProviderHTTPError.tooLarge }
                guard !part.isEmpty else { return }
                delivering = true
                try deliver(part)
                delivering = false
                received += part.count
            }
            do {
                switch transport {
                case .buffered(let fetch):
                    try accept(try await fetch(url, remaining))
                case .progressive(let chunks):
                    for try await part in try chunks(url, remaining) { try accept(part) }
                }
                try Task.checkCancellation()
                if received == range.count { return }
                throw AudioStreamError.truncated
            } catch {
                try Task.checkCancellation()
                guard !delivering, received < range.count else { throw error }
                guard attempt < delays.count else { throw error }
                let expired: Bool
                switch error {
                case AudioStreamError.badStatus(429): throw recordDenial(.rateLimited)
                case let AudioStreamError.badStatus(status):
                    expired = [401, 403, 410].contains(status)
                    guard expired ? !renewed : (status == 408 || (500...599).contains(status)) else { throw error }
                case AudioStreamError.truncated:
                    expired = false
                case let network as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost,
                                                   .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed].contains(network.code):
                    expired = false
                default: throw error
                }
                if !renewed && (expired || attempt >= 1) {
                    try await renew(after: audio.url)
                    renewed = true
                }
                if !expired { try await Task.sleep(for: .milliseconds(delays[attempt])) }
            }
        }
        throw AudioStreamError.truncated
    }

    private func fetchPart(_ range: Range<Int64>, url: URL, read: Int) async throws -> Part {
        try Task.checkCancellation()
        let id = trace?.beginBlock(range, read: read)
        do {
            guard case .buffered(let fetch) = transport else { throw AudioStreamError.formatChanged }
            let data = try await fetch(url, range)
            guard Int64(data.count) == Int64(range.count) else { throw AudioStreamError.truncated }
            if let id { trace?.endBlock(id) }
            return (data, id)
        } catch {
            if let id { trace?.endBlock(id, error: error) }
            throw error
        }
    }

    /// HLS, analysis and AVFoundation may hit the same expired URL concurrently.
    /// A late failure of an old request must not invalidate a newer signed URL.
    private func renew(after failedURL: String) async throws {
        let task: Task<ResolvedAudio, Error>? = try lock.withLock {
            guard let prior = audio else { throw AudioStreamError.renewFailed }
            guard prior.url == failedURL else { return nil }
            if let denial { throw denial }
            if let renewing { return renewing }
            let created = Task { [self] in try await self.replacement(for: prior) }
            renewing = created
            return created
        }
        guard let task else { return }
        defer { lock.withLock { if renewing == task { renewing = nil } } }
        let replacement = try await task.value
        lock.withLock { if renewing == task { audio = replacement } }
    }

    private func replacement(for prior: ResolvedAudio) async throws -> ResolvedAudio {
        let replacement = try await resolve(renew: true)
        guard replacement.bytes == prior.bytes, replacement.mime == prior.mime else { throw AudioStreamError.formatChanged }
        // Same rule as AudioResource.requireSame with bytes already delivered: both identities known and equal.
        guard let before = prior.resource, let after = replacement.resource, !before.isEmpty, before == after else {
            throw AudioStreamError.formatChanged
        }
        if !replacement.mime.hasPrefix("video/") { await AudioEffects.shared.cache(replacement.loudnessDb, for: videoId) }
        return replacement
    }

    private func recordDenial(_ failure: AudioStreamError) -> AudioStreamError {
        lock.withLock { denial = failure }
        return failure
    }

    private func resolve(renew: Bool) async throws -> ResolvedAudio {
        do {
            return try await resolver(videoId, renew)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ProviderError {
            note(error)
            guard case let .provider(code, _, status, _, _) = error else { throw AudioStreamError.resolveFailed }
            if PlaybackFailureKind(error) == .restriction { throw recordDenial(.restricted) }
            if code == "HUMAN_CHECK" { throw recordDenial(.verificationRequired) }
            if code == "LOGIN_REQUIRED" { throw recordDenial(.loginRequired) }
            if status == 429 { throw recordDenial(.rateLimited) }
            throw AudioStreamError.resolveFailed
        } catch {
            note(error)
            throw AudioStreamError.resolveFailed
        }
    }

    /// Ranged GET with the headers Android sends; only HTTPS GoogleVideo/YouTube hosts.
    static func fetch(url: URL, range: Range<Int64>, metrics: URLSessionTaskDelegate? = nil) async throws -> Data {
        guard ProviderHTTP.isAllowed(url) else { throw AudioStreamError.hostRejected }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await audioSession.data(for: request, delegate: metrics)
        guard let http = response as? HTTPURLResponse else { throw AudioStreamError.truncated }
        guard http.statusCode == 206 || (http.statusCode == 200 && range.lowerBound == 0) else {
            throw AudioStreamError.badStatus(http.statusCode)
        }
        return http.statusCode == 200 ? data.prefix(range.count) : data
    }

    private static let audioSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()
}

/// Serves `openfy-yt://<videoId>` to AVPlayer from YouTubeAudioStream. Audio is never written to disk.
final class YouTubeResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "openfy-yt"

    // The iOS diagnostic series uses fixed IDs and expects a nonoptional URL.
    // An invalid ID must fail locally without creating a network request.
    static func url(for videoId: String) -> URL {
        checkedURL(for: videoId) ?? URL(fileURLWithPath: "/dev/null")
    }

    static func checkedURL(for videoId: String) -> URL? {
        guard !videoId.isEmpty, videoId.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = videoId
        return components.url
    }

    let queue = DispatchQueue(label: "app.openfy.resource-loader")
    private let makeStream: (String) -> YouTubeAudioStream
    private let lock = NSLock()
    private var streams: [String: YouTubeAudioStream] = [:]
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    func close() {
        let pending = lock.withLock {
            let pending = Array(tasks.values)
            tasks.removeAll()
            streams.removeAll()
            return pending
        }
        for task in pending { task.cancel() }
    }

    init(makeStream: @escaping (String) -> YouTubeAudioStream) {
        self.makeStream = makeStream
    }

    convenience init(catalog: Catalog) {
        self.init { videoId in
            YouTubeAudioStream(videoId: videoId,
                               resolve: { id, renew in try await catalog.resolve(id, renew: renew) },
                               fetch: { url, range in try await YouTubeAudioStream.fetch(url: url, range: range) })
        }
    }

    /// Drops cached streams other than `keep` (signed URLs of songs no longer queued).
    func retain(only keep: Set<String>) {
        lock.withLock { streams = streams.filter { keep.contains($0.key) } }
    }

    func accessFailure(for videoId: String) -> AudioStreamError? {
        lock.withLock { streams[videoId]?.accessFailure }
    }

    func failureKind(for videoId: String) -> PlaybackFailureKind? {
        lock.withLock { streams[videoId]?.lastFailure }
    }

    /// A retry resolves the song again instead of reusing the URL that failed.
    func discard(_ videoId: String) {
        lock.withLock { streams[videoId] = nil }
    }

    /// A new playback item may try again. Pending requests keep their old denial.
    func beginPlayback(for videoId: String) {
        lock.withLock {
            if streams[videoId]?.accessFailure != nil { streams[videoId] = nil }
        }
    }

    /// Returns or creates the shared `YouTubeAudioStream` for `videoId` so in-memory analysis
    /// reuses the same resolved URL without extra YouTube API calls or disk writes.
    func stream(for videoId: String) -> YouTubeAudioStream {
        lock.withLock {
            if let existing = streams[videoId] { return existing }
            let created = makeStream(videoId)
            streams[videoId] = created
            return created
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme, let videoId = url.host, !videoId.isEmpty else { return false }
        let stream = stream(for: videoId)
        let key = ObjectIdentifier(loadingRequest)
        // Registered under the lock so a task that finishes immediately still removes its own entry.
        lock.withLock {
            tasks[key] = Task { [weak self] in
                await self?.serve(loadingRequest, from: stream)
                guard let self else { return }
                _ = self.lock.withLock { self.tasks.removeValue(forKey: key) }
            }
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let task = lock.withLock { tasks.removeValue(forKey: ObjectIdentifier(loadingRequest)) }
        task?.cancel()
    }

    private func serve(_ request: AVAssetResourceLoadingRequest, from stream: YouTubeAudioStream) async {
        do {
            let audio = try await stream.open()
            guard let total = audio.bytes else { throw AudioStreamError.missingLength }
            if let information = request.contentInformationRequest {
                let mime = audio.mime.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? audio.mime
                queue.sync {
                    information.contentType = UTType(mimeType: mime)?.identifier ?? UTType.mpeg4Audio.identifier
                    information.contentLength = total
                    information.isByteRangeAccessSupported = true
                }
            }
            if let dataRequest = request.dataRequest {
                let start = dataRequest.currentOffset
                let length = dataRequest.requestsAllDataToEndOfResource
                    ? total - start
                    : Int64(dataRequest.requestedLength) - (start - dataRequest.requestedOffset)
                if length > 0 {
                    try await stream.read(from: start, length: length, playback: true) { chunk in
                        try queue.sync {
                            if request.isCancelled { throw CancellationError() }
                            dataRequest.respond(with: chunk)
                        }
                    }
                }
            }
            queue.sync { if !request.isCancelled { request.finishLoading() } }
        } catch is CancellationError {
            // AVFoundation cancelled the request (seek, item replaced); nothing to report.
        } catch {
            let failure = NSError(domain: "app.openfy.audio", code: 1, userInfo: [NSLocalizedDescriptionKey: error.localizedDescription])
            queue.sync { if !request.isCancelled { request.finishLoading(with: failure) } }
        }
    }
}
