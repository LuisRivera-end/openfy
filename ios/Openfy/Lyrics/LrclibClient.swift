import Foundation

enum LrclibError: LocalizedError, Equatable, Sendable {
    case hostRejected
    case tooLarge
    case cooldownActive
    case unavailable(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .hostRejected:
            return "LRCLIB host rejected"
        case .tooLarge:
            return "LRCLIB response exceeds 2 MiB limit"
        case .cooldownActive:
            return "LRCLIB cooldown active"
        case let .unavailable(status):
            return "LRCLIB unavailable (\(status))"
        case .invalidResponse:
            return "Invalid LRCLIB response"
        }
    }
}

/// HTTPS-only LRCLIB API client (`https://lrclib.net/api/...`), 15 s timeout, 2 MiB response cap,
/// 300 ms request spacing, and `Retry-After` cooldown on 429/503 responses.
struct LrclibClient: Sendable {
    static let allowedHost = "lrclib.net"
    static let responseLimit = 2 * 1024 * 1024
    static let requestTimeout: TimeInterval = 15
    static let minSpacingMs: Int64 = 300
    static let defaultGetURL = URL(string: "https://lrclib.net/api/get")!
    static let defaultSearchURL = URL(string: "https://lrclib.net/api/search")!

    static func isAllowed(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil,
              url.host?.lowercased() == allowedHost,
              url.path.hasPrefix("/api/")
        else { return false }
        return true
    }

    static var defaultUserAgent: String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = (version?.isEmpty == false) ? version! : "0.0.0"
        return "Openfy/\(resolved) (https://github.com/LuisRivera-end/openfy)"
    }

    private struct RawLrcRecord: Decodable {
        let id: Int64
        let trackName: String
        let artistName: String
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let hasWordSync: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?

        func toLrcRecord() -> LrcRecord {
            LrcRecord(
                id: id,
                trackName: trackName,
                artistName: artistName,
                albumName: albumName ?? "",
                duration: duration.flatMap { $0.isFinite ? $0 : nil },
                instrumental: instrumental ?? false,
                hasWordSync: hasWordSync,
                plainLyrics: plainLyrics.map { String($0.prefix(200_000)) },
                syncedLyrics: syncedLyrics.map { String($0.prefix(200_000)) },
                lyricsfile: lyricsfile.flatMap { $0.utf16.count <= Lyricsfile.maxLength ? $0 : nil }
            )
        }
    }

    private struct FailableDecodable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws {
            value = try? T(from: decoder)
        }
    }

    private final class BoundedTransfer {
        let limit: Int
        var data = Data()
        var response: HTTPURLResponse?
        var failure: Error?
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?

        init(limit: Int) {
            self.limit = limit
        }

        func append(_ chunk: Data) throws {
            guard data.count + chunk.count <= limit else {
                throw LrclibError.tooLarge
            }
            data.append(chunk)
        }
    }

    private final class Transport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var transfers: [Int: BoundedTransfer] = [:]
        private var session: URLSession!

        init(configuration: URLSessionConfiguration) {
            super.init()
            self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        }

        func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard LrclibClient.isAllowed(request.url) else {
                throw LrclibError.hostRejected
            }
            let task = session.dataTask(with: request)
            let transfer = BoundedTransfer(limit: LrclibClient.responseLimit)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    transfer.continuation = continuation
                    lock.withLock {
                        transfers[task.taskIdentifier] = transfer
                    }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        }

        private func transfer(for task: URLSessionTask) -> BoundedTransfer? {
            lock.withLock { transfers[task.taskIdentifier] }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            transfer(for: dataTask)?.response = response as? HTTPURLResponse
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let transfer = transfer(for: dataTask) else { return }
            do {
                try transfer.append(data)
            } catch {
                transfer.failure = error
                dataTask.cancel()
            }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if LrclibClient.isAllowed(request.url) {
                completionHandler(request)
            } else {
                transfer(for: task)?.failure = LrclibError.hostRejected
                completionHandler(nil)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let transfer = lock.withLock({ transfers.removeValue(forKey: task.taskIdentifier) }) else {
                return
            }
            let continuation = transfer.continuation
            transfer.continuation = nil
            if let failure = transfer.failure {
                continuation?.resume(throwing: failure)
            } else if let error {
                continuation?.resume(throwing: error)
            } else if let response = transfer.response ?? task.response as? HTTPURLResponse {
                continuation?.resume(returning: (transfer.data, response))
            } else {
                continuation?.resume(throwing: LrclibError.invalidResponse)
            }
        }
    }

    private actor RequestGate {
        private let transport: Transport
        private let userAgent: String
        private let now: @Sendable () -> Int64
        private let sleep: @Sendable (Int64) async throws -> Void
        private let jitter: @Sendable () -> Double
        private var lastRequestAt: Int64?
        private var blockedUntil: Int64 = 0

        init(
            transport: Transport,
            userAgent: String,
            now: @escaping @Sendable () -> Int64,
            sleep: @escaping @Sendable (Int64) async throws -> Void,
            jitter: @escaping @Sendable () -> Double
        ) {
            self.transport = transport
            self.userAgent = userAgent
            self.now = now
            self.sleep = sleep
            self.jitter = jitter
        }

        func fetchData(url: URL) async throws -> Data? {
            guard LrclibClient.isAllowed(url) else {
                throw LrclibError.hostRejected
            }
            let checkNow = now()
            if blockedUntil > checkNow {
                throw LrclibError.cooldownActive
            }
            let slot: Int64
            if let previous = lastRequestAt {
                slot = max(checkNow, previous + LrclibClient.minSpacingMs)
            } else {
                slot = checkNow
            }
            lastRequestAt = slot
            let wait = slot - checkNow
            if wait > 0 {
                try await sleep(wait)
                if blockedUntil > now() {
                    throw LrclibError.cooldownActive
                }
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let (data, response) = try await transport.perform(request)
            if response.statusCode == 404 {
                return nil
            }
            if response.statusCode == 429 || response.statusCode == 503 {
                let retryNow = now()
                let retryHeader = response.value(forHTTPHeaderField: "Retry-After")
                let retrySeconds = LrclibClient.parseRetryAfterSeconds(retryHeader, nowMs: retryNow)
                let clampedJitter = min(0.3, max(0.0, jitter()))
                let delaySeconds = Int64(ceil(Double(retrySeconds) * (1.0 + clampedJitter)))
                blockedUntil = max(blockedUntil, retryNow + delaySeconds * 1000)
                throw LrclibError.unavailable(response.statusCode)
            }
            guard (200..<300).contains(response.statusCode) else {
                throw LrclibError.unavailable(response.statusCode)
            }
            return data
        }
    }

    private let gate: RequestGate
    private let getBaseURL: URL
    private let searchBaseURL: URL

    init() {
        self.init(configuration: nil)
    }

    internal init(
        configuration: URLSessionConfiguration?,
        getBaseURL: URL = LrclibClient.defaultGetURL,
        searchBaseURL: URL = LrclibClient.defaultSearchURL,
        userAgent: String = LrclibClient.defaultUserAgent,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        sleep: @escaping @Sendable (Int64) async throws -> Void = { ms in
            try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
        },
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0.0...0.3) }
    ) {
        let config: URLSessionConfiguration
        if let configuration {
            config = configuration
        } else {
            let ephemeral = URLSessionConfiguration.ephemeral
            ephemeral.timeoutIntervalForRequest = Self.requestTimeout
            ephemeral.timeoutIntervalForResource = Self.requestTimeout
            ephemeral.httpShouldSetCookies = false
            ephemeral.httpCookieAcceptPolicy = .never
            ephemeral.urlCache = nil
            ephemeral.requestCachePolicy = .reloadIgnoringLocalCacheData
            config = ephemeral
        }
        self.getBaseURL = getBaseURL
        self.searchBaseURL = searchBaseURL
        self.gate = RequestGate(
            transport: Transport(configuration: config),
            userAgent: userAgent,
            now: now,
            sleep: sleep,
            jitter: jitter
        )
    }

    func get(
        trackName: String,
        artistName: String,
        albumName: String? = nil,
        duration: Double? = nil
    ) async throws -> LrcRecord? {
        guard var components = URLComponents(url: getBaseURL, resolvingAgainstBaseURL: false) else {
            throw LrclibError.hostRejected
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: trackName),
            URLQueryItem(name: "artist_name", value: artistName),
        ]
        if let albumName, !albumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !LyricsMatching.placeholderAlbums.contains(LyricsMatching.foldLyricsText(albumName)) {
            items.append(URLQueryItem(name: "album_name", value: albumName))
        }
        if let duration, duration >= 1.0 && duration <= 3600.0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw LrclibError.hostRejected
        }
        guard let data = try await gate.fetchData(url: url) else {
            return nil
        }
        do {
            let raw = try JSONDecoder().decode(RawLrcRecord.self, from: data)
            return raw.toLrcRecord()
        } catch {
            throw LrclibError.invalidResponse
        }
    }

    func search(
        trackName: String? = nil,
        artistName: String? = nil,
        query: String? = nil
    ) async throws -> [LrcRecord] {
        guard var components = URLComponents(url: searchBaseURL, resolvingAgainstBaseURL: false) else {
            throw LrclibError.hostRejected
        }
        var items: [URLQueryItem] = []
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        } else {
            if let trackName, !trackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(URLQueryItem(name: "track_name", value: trackName))
            }
            if let artistName, !artistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                items.append(URLQueryItem(name: "artist_name", value: artistName))
            }
        }
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else {
            throw LrclibError.hostRejected
        }
        guard let data = try await gate.fetchData(url: url) else {
            return []
        }
        do {
            let decoded = try JSONDecoder().decode([FailableDecodable<RawLrcRecord>].self, from: data)
            return decoded.compactMap { $0.value?.toLrcRecord() }
        } catch {
            throw LrclibError.invalidResponse
        }
    }

    /// Runs the full LRCLIB resolution sequence matching Android `LyricsRepository.fetchLrc`:
    /// `/get` (stops on tier 4) -> `/search` (clean title + primary artist) -> `/search?q=` -> alternate artists.
    func resolve(signature: LyricsSignature, rawPrimaryArtist: String? = nil) async throws -> EvaluatedLrcCandidate? {
        guard !signature.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !signature.artists.isEmpty
        else { return nil }

        let strippedRaw = rawPrimaryArtist.map(LyricsMatching.stripArtistTopic) ?? ""
        let getArtist = strippedRaw.isEmpty ? signature.artists[0] : strippedRaw

        var candidatesById: [Int64: LrcRecord] = [:]
        var orderedRecords: [LrcRecord] = []
        func addCandidates(_ records: [LrcRecord]) -> EvaluatedLrcCandidate? {
            for record in records where candidatesById[record.id] == nil {
                candidatesById[record.id] = record
                orderedRecords.append(record)
            }
            return LyricsMatching.selectBestLrcCandidate(orderedRecords, signature: signature)
        }

        var best: EvaluatedLrcCandidate?
        if let exact = try await get(
            trackName: signature.title,
            artistName: getArtist,
            albumName: signature.album,
            duration: signature.duration
        ) {
            best = addCandidates([exact])
            if best?.tier == 4 { return best }
        }

        let titleInfo = LyricsMatching.parseTitleMetadata(signature.title, knownArtists: signature.artists)
        let searchTitle = titleInfo.searchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? signature.title
            : titleInfo.searchTitle
        let firstStripped = LyricsMatching.stripArtistTopic(signature.artists[0])
        let primaryCleaned = LyricsRegex.replacing(LyricsMatching.primaryArtistFeatSuffix, in: firstStripped, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryArtist = primaryCleaned.isEmpty ? signature.artists[0] : primaryCleaned

        func runSearch(trackName: String? = nil, artistName: String? = nil, query: String? = nil) async throws {
            do {
                let found = try await search(trackName: trackName, artistName: artistName, query: query)
                if !found.isEmpty {
                    best = addCandidates(found)
                }
            } catch {
                if error is CancellationError { throw error }
                if best == nil || best!.tier < 3 {
                    throw error
                }
            }
        }

        try await runSearch(trackName: searchTitle, artistName: primaryArtist)
        if best?.tier == 4 { return best }

        if best == nil || best!.tier < 4 {
            let keywordQuery = "\(searchTitle) \(primaryArtist)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !keywordQuery.isEmpty {
                try await runSearch(query: keywordQuery)
                if best?.tier == 4 { return best }
            }
        }

        if best == nil {
            var seen: Set<String> = [LyricsMatching.foldLyricsText(primaryArtist)]
            outer: for candidateArtist in signature.artists {
                let parts = [LyricsMatching.stripArtistTopic(candidateArtist)] + LyricsMatching.splitArtistNames(candidateArtist)
                for part in parts {
                    let folded = LyricsMatching.foldLyricsText(part)
                    if part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || folded.isEmpty
                        || !seen.insert(folded).inserted
                        || (folded.utf16.count < 2 && signature.artists.count > 1)
                        || LyricsMatching.artistStopwords.contains(folded) {
                        continue
                    }
                    try await runSearch(trackName: searchTitle, artistName: part)
                    if best != nil { break outer }
                }
            }
        }

        return best
    }

    internal static func parseRetryAfterSeconds(_ header: String?, nowMs: Int64) -> Int64 {
        guard let trimmed = header?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return 30
        }
        if let seconds = Int64(trimmed), seconds > 0 {
            return seconds
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: trimmed) {
            let targetMs = Int64(date.timeIntervalSince1970 * 1000)
            let delta = Int64(ceil(Double(targetMs - nowMs) / 1000.0))
            if delta > 0 { return delta }
        }
        return 30
    }
}
