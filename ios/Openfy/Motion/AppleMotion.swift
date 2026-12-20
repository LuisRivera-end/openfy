import Foundation
import CryptoKit

/// Names are sent only to Apple. Disk keys contain neither search terms nor signed URLs.
struct MotionRequest: Hashable, Sendable {
    enum Format: Sendable { case square, tall }
    let artist: String
    let album: String?
    let artistAlbums: Set<String>
    let format: Format

    init(artist: String, album: String?, artistAlbums: [String] = [], format: Format = .square) {
        self.format = format
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artistAlbums = Set(artistAlbums.map(Self.albumKey).filter { !$0.isEmpty })
    }

    var valid: Bool { !artist.isEmpty && (album.map { !$0.isEmpty } ?? !artistAlbums.isEmpty) }

    static func key(_ value: String) -> String {
        let normalized = value.decomposedStringWithCompatibilityMapping.lowercased()
        let key = [#"\p{M}"#, #"[\(\[](?:feat|ft|featuring|with|con)\b[^)\]]*[)\]]"#,
                   #"\s+(?:feat|ft|featuring)\.?\s.*$"#, #"\s+-\s+(?:single|ep)$"#, #"[^\p{L}\p{N}]+"#]
            .reduce(normalized) { $0.replacingOccurrences(of: $1, with: "", options: .regularExpression) }
        if !key.isEmpty { return key }
        let symbols = value.precomposedStringWithCompatibilityMapping.lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return symbols.isEmpty ? "" : "symbols:" + symbols
    }

    static func albumKey(_ name: String) -> String {
        key(name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)\s+-\s+(?:single|ep)$"#, with: "", options: .regularExpression))
    }

    func matches(artist name: String, album title: String) -> Bool {
        guard let album, Self.albumKey(title) == Self.albumKey(album) else { return false }
        if Self.key(name) == Self.key(artist) { return true }
        let parts = name.replacingOccurrences(
            of: #"(?i)\s*(?:,|&|/|\bx\b|\by\b|\band\b|\bfeat\.?|\bft\.?)\s*"#,
            with: "\n", options: .regularExpression
        )
        return parts.components(separatedBy: "\n").map(Self.key).contains(Self.key(artist))
    }

    var cacheKey: String {
        let name = Self.key(artist)
        // Keep namesakes separate even if they have the same display name.
        let text = album.map { name + "\n" + Self.albumKey($0) }
            ?? "artist\n" + name + "\n" + artistAlbums.sorted().joined(separator: "\n")
        let hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return format == .tall ? hash + "-3x4" : hash
    }
}

enum MotionFailure: Error { case invalid, unauthorized, unavailable }

enum MotionPlaylist {
    static let maxBytes = 64 * 1024 * 1024

    static func appleURL(_ value: String, base: URL? = nil) throws -> URL {
        guard let url = URL(string: value, relativeTo: base)?.absoluteURL,
              url.scheme == "https", let host = url.host?.lowercased(),
              host == "apple.com" || host.hasSuffix(".apple.com"),
              url.user == nil, url.password == nil, url.port == nil else { throw MotionFailure.invalid }
        return url
    }

    private static func fields(_ line: String) -> [String: String] {
        var result = [String: String]()
        let format = #"([A-Z0-9_-]+)=("[^"]*"|[^,]*)"#
        guard let regex = try? NSRegularExpression(pattern: format) else { return result }
        let text = line as NSString
        for match in regex.matches(in: line, range: NSRange(location: 0, length: text.length)) {
            result[text.substring(with: match.range(at: 1))] = text.substring(with: match.range(at: 2))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return result
    }

    static func variant(_ text: String, base: URL, artist: Bool, format: MotionRequest.Format = .square) throws -> URL {
        var info: [String: String]?
        var options: [(size: Int, rate: Int, url: URL)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") { info = fields(line); continue }
            guard !line.isEmpty, !line.hasPrefix("#"), let entry = info else { continue }
            info = nil
            let size = (entry["RESOLUTION"] ?? "").components(separatedBy: "x")
            guard size.count == 2, let width = Int(size[0]), let height = Int(size[1]),
                  width > 0, height > 0, let rate = Int(entry["BANDWIDTH"] ?? ""), rate > 0,
                  entry["CODECS"]?.range(of: #"(^|,)\s*avc1\."#, options: .regularExpression) != nil,
                  width <= 2160 else { continue }
            if artist {
                guard width <= 1920 else { continue }
            } else if format == .tall {
                guard height <= 1440, width * 4 == height * 3,
                      (Double(entry["FRAME-RATE"] ?? "30") ?? 0) <= 60 else { continue }
            } else {
                guard height <= 1080 else { continue }
            }
            options.append((artist ? width : height, rate, try appleURL(line, base: base)))
        }
        guard let size = options.map(\.size).max() else { throw MotionFailure.invalid }
        let sorted = options.filter { $0.size == size }.sorted { $0.rate < $1.rate }
        return (sorted.last { $0.rate <= 6_000_000 } ?? sorted[0]).url
    }

    struct Part: Equatable {
        let url: URL
        let range: Range<Int>?
    }

    static func parts(_ text: String, base: URL) throws -> [Part] {
        var parts: [Part] = []
        var ends: [URL: Int] = [:]
        var pending: String?
        var total = 0
        func add(_ path: String, spec: String?) throws {
            guard !path.isEmpty else { throw MotionFailure.invalid }
            let url = try appleURL(path, base: base)
            guard let spec else { parts.append(Part(url: url, range: nil)); return }
            let pair = spec.components(separatedBy: "@")
            guard pair.count <= 2, let length = Int(pair[0]), length > 0, length <= maxBytes - total,
                  let start = pair.count == 2 ? Int(pair[1]) : ends[url],
                  start >= 0, start <= Int.max - length else { throw MotionFailure.invalid }
            let end = start + length
            total += length
            ends[url] = end
            if let last = parts.last, last.url == url, let range = last.range, range.upperBound == start {
                parts[parts.count - 1] = Part(url: url, range: range.lowerBound..<end)
            } else {
                parts.append(Part(url: url, range: start..<end))
            }
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-KEY:") {
                guard fields(line)["METHOD"] == "NONE" else { throw MotionFailure.invalid }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                let info = fields(line)
                try add(info["URI"] ?? "", spec: info["BYTERANGE"])
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pending = String(line.dropFirst("#EXT-X-BYTERANGE:".count))
            } else if !line.isEmpty && !line.hasPrefix("#") {
                try add(line, spec: pending)
                pending = nil
            }
            guard parts.count <= 400 else { throw MotionFailure.invalid }
        }
        guard !parts.isEmpty, pending == nil else { throw MotionFailure.invalid }
        return parts
    }
}

/// Check metadata before accepting any data and count actual bytes even without a declared length.
struct MotionResponse {
    let limit: Int
    let range: Range<Int>?
    private(set) var data = Data()

    func validate(_ response: HTTPURLResponse) throws {
        if response.statusCode == 401 || response.statusCode == 403 { throw MotionFailure.unauthorized }
        guard response.statusCode == (range == nil ? 200 : 206),
              response.expectedContentLength <= Int64(limit) else { throw MotionFailure.invalid }
        if let range {
            let prefix = "bytes \(range.lowerBound)-\(range.upperBound - 1)/"
            guard let header = response.value(forHTTPHeaderField: "Content-Range"),
                  header.hasPrefix(prefix), let total = Int(header.dropFirst(prefix.count)),
                  total >= range.upperBound, range.count <= limit else { throw MotionFailure.invalid }
        }
    }

    mutating func append(_ chunk: Data) throws {
        guard chunk.count <= (range?.count ?? limit) - data.count else { throw MotionFailure.invalid }
        data.append(chunk)
    }

    func finish() throws -> Data {
        guard !data.isEmpty, range == nil || range?.count == data.count else { throw MotionFailure.invalid }
        return data
    }
}

/// One per task. URLSession serializes all delegate callbacks on its default delegate queue.
private final class MotionTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var buffer: MotionResponse
    private let result: AsyncThrowingStream<Data, Error>.Continuation

    init(buffer: MotionResponse, result: AsyncThrowingStream<Data, Error>.Continuation) {
        self.buffer = buffer
        self.result = result
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw MotionFailure.invalid }
            try buffer.validate(http)
            completionHandler(.allow)
        } catch {
            result.finish(throwing: error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try buffer.append(data) }
        catch {
            result.finish(throwing: error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        do {
            if let error { throw error }
            result.yield(try buffer.finish())
            result.finish()
        } catch {
            result.finish(throwing: error)
        }
    }

    // Redirects are allowed only within the public player, never on catalog or media requests.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard task.originalRequest?.url?.host == "music.apple.com",
              let url = request.url, url.host == "music.apple.com",
              (try? MotionPlaylist.appleURL(url.absoluteString)) != nil else { completionHandler(nil); return }
        completionHandler(request)
    }
}

protocol MotionProvider: Sendable {
    func video(for request: MotionRequest) async throws -> Data?
}

actor AppleMotion: MotionProvider {
    private let session: URLSession
    private var authorization: (value: String, expires: Date)?
    private static let player = "https://music.apple.com"

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = false
        config.allowsConstrainedNetworkAccess = false
        config.allowsExpensiveNetworkAccess = false
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config)
    }

    private func fetch(_ url: URL, limit: Int = 4 << 20, headers: [String: String] = [:],
                       range: Range<Int>? = nil) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let range {
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        }
        guard limit > 0, (range?.count ?? 0) <= limit else { throw MotionFailure.invalid }
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let task = session.dataTask(with: request)
        let transfer = MotionTransfer(buffer: MotionResponse(limit: limit, range: range), result: continuation)
        task.delegate = transfer
        defer {
            task.cancel()
            withExtendedLifetime(transfer) {}
        }
        task.resume()
        for try await data in stream { return data }
        try Task.checkCancellation()
        throw MotionFailure.unavailable
    }

    private func text(_ url: URL, limit: Int = 1 << 20) async throws -> String {
        let data = try await fetch(url, limit: limit)
        guard let value = String(data: data, encoding: .utf8) else { throw MotionFailure.invalid }
        return value
    }

    // Use only the public web player's anonymous catalog authorization, never user credentials.
    private func catalogAuthorization() async throws -> String {
        if let authorization, authorization.expires.timeIntervalSinceNow > 3600 { return authorization.value }
        let page = try await text(MotionPlaylist.appleURL(Self.player + "/us/browse"), limit: 4 << 20)
        let scripts = try NSRegularExpression(pattern: #"src="(/assets/index[^"]+?\.js)""#)
        let candidates = try NSRegularExpression(pattern: #"eyJ[\w-]+\.eyJ[\w-]+\.[\w-]+"#)
        for match in scripts.matches(in: page, range: NSRange(page.startIndex..., in: page)).prefix(3) {
            let path = (page as NSString).substring(with: match.range(at: 1))
            let script = try await text(MotionPlaylist.appleURL(Self.player + path), limit: 32 << 20)
            for item in candidates.matches(in: script, range: NSRange(script.startIndex..., in: script)) {
                let value = (script as NSString).substring(with: item.range)
                let pieces = value.split(separator: ".")
                func field(_ part: Substring) -> [String: Any]? {
                    var base = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                    base += String(repeating: "=", count: (4 - base.count % 4) % 4)
                    guard let data = Data(base64Encoded: base) else { return nil }
                    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                }
                guard pieces.count == 3, field(pieces[0])?["kid"] as? String == "WebPlayKid",
                      let expiry = field(pieces[1])?["exp"] as? Double,
                      expiry > Date().timeIntervalSince1970 else { continue }
                authorization = (value, Date(timeIntervalSince1970: expiry))
                return value
            }
        }
        throw MotionFailure.unavailable
    }

    private struct Search: Decodable {
        struct Row: Decodable {
            let wrapperType: String?
            let collectionId: Int?
            let collectionName, artistName: String?
        }
        let results: [Row]
    }

    struct Catalog: Decodable {
        struct Results: Decodable { let albums, artists: List? }
        // Album details can carry sparse artist references without any attributes.
        struct Relationships: Decodable { let albums: AlbumList? }
        struct AlbumList: Decodable { let data: [AlbumReference] }
        struct AlbumReference: Decodable {
            struct Metadata: Decodable { let name: String? }
            let attributes: Metadata?
        }
        struct List: Decodable { let data: [Row] }
        struct Row: Decodable {
            let type, id: String
            let attributes: Attributes
            let relationships: Relationships?
        }
        struct Attributes: Decodable {
            struct Video: Decodable { let video: String? }
            let name: String
            let artistName: String?
            let editorialVideo: [String: Video]?

            func albumVideo(_ format: MotionRequest.Format) -> String? {
                switch format {
                case .tall:
                    return editorialVideo?["motionDetailTall"]?.video ?? editorialVideo?["motionTallVideo3x4"]?.video
                case .square:
                    return editorialVideo?["motionDetailSquare"]?.video ?? editorialVideo?["motionSquareVideo1x1"]?.video
                }
            }
        }
        let results: Results?
        let data: [Row]?
    }

    private func endpoint(_ base: String, _ params: [String: String]) throws -> URL {
        guard var components = URLComponents(string: base) else { throw MotionFailure.invalid }
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw MotionFailure.invalid }
        return url
    }

    private func catalog(_ path: String, _ params: [String: String]) async throws -> Catalog {
        let url = try endpoint("https://amp-api.music.apple.com/v1/catalog/us/" + path, params)
        for attempt in 0...1 {
            let value = try await catalogAuthorization()
            do {
                let data = try await fetch(url, headers: [
                    "Authorization": "Bearer " + value, "Origin": Self.player, "Accept": "application/json"
                ])
                return try JSONDecoder().decode(Catalog.self, from: data)
            } catch MotionFailure.unauthorized where attempt == 0 {
                authorization = nil
            }
        }
        throw MotionFailure.unavailable
    }

    private func candidates(_ query: MotionRequest, itunes: Bool) async throws -> [Int] {
        let term = [query.artist, query.album].compactMap { $0 }.joined(separator: " ")
        if itunes {
            let url = try endpoint("https://itunes.apple.com/search", [
                "term": term, "media": "music", "entity": "album", "limit": "25", "country": "us"
            ])
            let result = try JSONDecoder().decode(Search.self, from: await fetch(url))
            return result.results.compactMap { row in
                guard row.wrapperType == "collection", let id = row.collectionId, id > 0,
                      query.matches(artist: row.artistName ?? "", album: row.collectionName ?? "") else { return nil }
                return id
            }
        }
        let artist = query.album == nil
        let kind = artist ? "artists" : "albums"
        let response = try await catalog("search", ["term": term, "types": kind, "limit": artist ? "10" : "25"])
        guard let results = response.results else { throw MotionFailure.invalid }
        let rows = artist ? results.artists?.data : results.albums?.data
        return (rows ?? []).compactMap { row in
            guard row.type == kind, let id = Int(row.id), id > 0 else { return nil }
            let attrs = row.attributes
            let matches = artist ? MotionRequest.key(attrs.name) == MotionRequest.key(query.artist)
                : query.matches(artist: attrs.artistName ?? "", album: attrs.name)
            return matches ? id : nil
        }
    }

    private func master(_ query: MotionRequest) async throws -> URL? {
        let artist = query.album == nil
        var checked = Set<Int>()
        var failed = false
        for itunes in artist ? [false] : [true, false] {
            do {
                let ids = try await candidates(query, itunes: itunes)
                var verified = 0
                var source: URL?
                var attempts = 0
                for id in ids {
                    guard attempts < 3 else { break }
                    guard checked.insert(id).inserted else { continue }
                    attempts += 1
                    do {
                        var params = ["extend": "editorialVideo"]
                        if artist { params["include"] = "albums" }
                        let path = (artist ? "artists/" : "albums/") + String(id)
                        let details = try await catalog(path, params)
                        guard let item = details.data?.first, item.id == String(id),
                              item.type == (artist ? "artists" : "albums") else { throw MotionFailure.invalid }
                        let attrs = item.attributes
                        let videos = attrs.editorialVideo
                        if artist {
                            let albums = item.relationships?.albums?.data.compactMap { $0.attributes?.name } ?? []
                            guard MotionRequest.key(attrs.name) == MotionRequest.key(query.artist),
                                  !query.artistAlbums.isDisjoint(with: albums.map(MotionRequest.albumKey)) else { continue }
                            verified += 1
                            let wide = videos?["motionArtistWide16x9"] ?? videos?["motionArtistFullscreen16x9"]
                            if let link = wide?.video { source = try MotionPlaylist.appleURL(link) }
                        } else if query.matches(artist: attrs.artistName ?? "", album: attrs.name) {
                            if let link = attrs.albumVideo(query.format) { return try MotionPlaylist.appleURL(link) }
                        }
                    } catch { try Task.checkCancellation(); failed = true }
                }
                if artist && !failed && verified == 1 { return source }
            } catch { try Task.checkCancellation(); failed = true }
        }
        if failed { throw MotionFailure.unavailable }
        return nil
    }

    func video(for request: MotionRequest) async throws -> Data? {
        guard request.valid, let master = try await master(request) else { return nil }
        let index = try await text(master)
        let rendition = try MotionPlaylist.variant(index, base: master, artist: request.album == nil, format: request.format)
        let playlist = try await text(rendition)
        let parts = try MotionPlaylist.parts(playlist, base: rendition)
        var output = Data()
        for part in parts {
            let data = try await fetch(part.url, limit: MotionPlaylist.maxBytes - output.count, range: part.range)
            output.append(data)
        }
        guard output.count > 8, output[4..<8] == Data("ftyp".utf8) else { throw MotionFailure.invalid }
        return output
    }
}
