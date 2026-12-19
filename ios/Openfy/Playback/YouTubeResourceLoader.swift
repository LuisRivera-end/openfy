import AVFoundation
import Foundation
import UniformTypeIdentifiers

enum AudioStreamError: LocalizedError, Equatable {
    case resolveFailed
    case renewFailed
    case formatChanged
    case missingLength
    case positionOutside
    case truncated
    case badStatus(Int)
    case hostRejected

    var errorDescription: String? {
        switch self {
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
    private let fetcher: Fetcher
    private let lock = NSLock()
    private var audio: ResolvedAudio?
    private var opening: Task<ResolvedAudio, Error>?

    init(videoId: String, resolve: @escaping Resolver, fetch: @escaping Fetcher) {
        self.videoId = videoId
        self.resolver = resolve
        self.fetcher = fetch
    }

    var current: ResolvedAudio? { lock.withLock { audio } }

    /// Resolves the stream once; later calls reuse it (renewals replace it).
    /// Concurrent loading requests (content info + data) share one resolution.
    func open() async throws -> ResolvedAudio {
        let task: Task<ResolvedAudio, Error> = lock.withLock {
            if let audio { return Task { audio } }
            if let opening { return opening }
            let created = Task { [self] () throws -> ResolvedAudio in
                let resolved = try await resolve(renew: false)
                guard let bytes = resolved.bytes, bytes > 0 else { throw AudioStreamError.missingLength }
                await AudioEffects.shared.cache(resolved.loudnessDb, for: videoId)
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

    /// Delivers `[offset, offset + length)` in parts of at most 1 MiB, in order. A failing part
    /// renews the URL once and is retried at the same byte; a second failure is final.
    func read(from offset: Int64, length: Int64, deliver: (Data) throws -> Void) async throws {
        let resolved = try await open()
        guard let total = resolved.bytes else { throw AudioStreamError.missingLength }
        guard offset >= 0, offset < total else { throw AudioStreamError.positionOutside }
        let end = min(total, offset + max(0, length))
        var position = offset
        var renewed = false
        while position < end {
            try Task.checkCancellation()
            let range = position..<min(position + Self.partSize, end)
            let data: Data
            do {
                data = try await fetchPart(range)
            } catch {
                // AVFoundation cancels requests on seek/track change; URLSession reports that as URLError(.cancelled).
                if error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                if renewed { throw error }
                renewed = true
                try await renew()
                data = try await fetchPart(range)
            }
            try deliver(data)
            position = range.upperBound
        }
    }

    private func fetchPart(_ range: Range<Int64>) async throws -> Data {
        guard let audio = current, let url = URL(string: audio.url) else { throw AudioStreamError.resolveFailed }
        let data = try await fetcher(url, range)
        guard Int64(data.count) == Int64(range.count) else { throw AudioStreamError.truncated }
        return data
    }

    private func renew() async throws {
        guard let prior = current else { throw AudioStreamError.renewFailed }
        let replacement = try await resolve(renew: true)
        guard replacement.bytes == prior.bytes, replacement.mime == prior.mime else { throw AudioStreamError.formatChanged }
        // Same rule as AudioResource.requireSame with bytes already delivered: both identities known and equal.
        guard let before = prior.resource, let after = replacement.resource, !before.isEmpty, before == after else {
            throw AudioStreamError.formatChanged
        }
        lock.withLock { audio = replacement }
        await AudioEffects.shared.cache(replacement.loudnessDb, for: videoId)
    }

    private func resolve(renew: Bool) async throws -> ResolvedAudio {
        do {
            return try await resolver(videoId, renew)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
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

    static func url(for videoId: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = videoId
        return components.url!
    }

    let queue = DispatchQueue(label: "app.openfy.resource-loader")
    private let makeStream: (String) -> YouTubeAudioStream
    private let lock = NSLock()
    private var streams: [String: YouTubeAudioStream] = [:]
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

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
                    try await stream.read(from: start, length: length) { chunk in
                        if request.isCancelled { throw CancellationError() }
                        queue.sync { dataRequest.respond(with: chunk) }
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
