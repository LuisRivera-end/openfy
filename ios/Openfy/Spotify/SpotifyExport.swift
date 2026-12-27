import Foundation
import ZIPFoundation

/// A track parsed from a Spotify data export (`YourLibrary.json` or `Playlist*.json`).
struct SpotifyTrack: Codable, Hashable, Sendable {
    let title: String
    let artists: [String]
    let album: String?
    let uri: String?
    let durationMs: Int64?
    let isrc: String?
    let saved: Bool

    init(
        title: String,
        artists: [String],
        album: String? = nil,
        uri: String? = nil,
        durationMs: Int64? = nil,
        isrc: String? = nil,
        saved: Bool = false
    ) {
        self.title = title
        self.artists = artists
        self.album = album
        self.uri = uri
        self.durationMs = durationMs
        self.isrc = isrc
        self.saved = saved
    }
}

/// A Spotify playlist referencing deduplicated indices into `SpotifyLibrary.tracks`.
struct SpotifyPlaylist: Codable, Hashable, Sendable {
    let name: String
    let tracks: [Int]
}

/// Parsed and deduplicated Spotify export ready for catalog matching.
struct SpotifyLibrary: Codable, Hashable, Sendable {
    let tracks: [SpotifyTrack]
    let playlists: [SpotifyPlaylist]

    /// Spanish summary matching Android's `SpotifyLibrary.summary()`.
    var summary: String {
        let saved = tracks.filter(\.saved).count
        let songsLabel = saved == 1 ? "canción guardada" : "canciones guardadas"
        let playlistsLabel = playlists.count == 1 ? "playlist" : "playlists"
        return "\(saved) \(songsLabel) · \(playlists.count) \(playlistsLabel)"
    }
}

/// Errors produced when reading or validating a Spotify export file.
enum SpotifyExportError: LocalizedError, Equatable, Sendable {
    case unsupported
    case tooLarge
    case unreadable

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "El archivo no contiene canciones guardadas ni playlists de Spotify."
        case .tooLarge:
            return "El archivo supera el límite de tamaño de la importación."
        case .unreadable:
            return "No se pudo leer el archivo. Elígelo de nuevo."
        }
    }
}

/// Reads Spotify account data exports (`.zip` or standalone `.json`) in place without copying
/// the archive to disk. Twin of Android's `SpotifyExport.kt` with identical limits and deduplication.
enum SpotifyExport {
    static let entryLimit: Int64 = 50 * 1024 * 1024
    static let archiveLimit: Int64 = 200 * 1024 * 1024
    static let entryCountLimit: Int = 1024

    private static let readBufferSize: Int = 32 * 1024
    private static let playlistFileRegex = try! NSRegularExpression(pattern: "^Playlist\\d*\\.json$", options: [.caseInsensitive])
    private static let trackUriRegex = try! NSRegularExpression(pattern: "^spotify:track:[A-Za-z0-9]+$", options: [])
    private static let marksRegex = try! NSRegularExpression(pattern: "\\p{M}+", options: [])
    private static let separatorsRegex = try! NSRegularExpression(pattern: "[^\\p{L}\\p{N}]+", options: [])

    /// Reads a ZIP or JSON export directly from a file URL (with security-scoped resource access).
    static func read(url: URL) throws -> SpotifyLibrary {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let header = try readHeader(url: url, count: 4)
        if isZipSignature(header) {
            let archive: Archive
            do {
                archive = try Archive(url: url, accessMode: .read)
            } catch {
                throw SpotifyExportError.unreadable
            }
            return try readArchive(archive)
        } else {
            let data = try readBoundedFile(url: url, limit: entryLimit)
            var builder = ExportBuilder()
            if let json = parseJSON(data) {
                builder.add(value: json, libraryFile: true, playlistFile: true)
            }
            return try builder.build()
        }
    }

    /// Reads a ZIP or JSON export from in-memory data (primarily for unit tests).
    static func read(data: Data) throws -> SpotifyLibrary {
        if isZipSignature(data.prefix(4)) {
            let archive: Archive
            do {
                archive = try Archive(data: data, accessMode: .read)
            } catch {
                throw SpotifyExportError.unreadable
            }
            return try readArchive(archive)
        } else {
            if Int64(data.count) > entryLimit {
                throw SpotifyExportError.tooLarge
            }
            var builder = ExportBuilder()
            if let json = parseJSON(data) {
                builder.add(value: json, libraryFile: true, playlistFile: true)
            }
            return try builder.build()
        }
    }

    // MARK: - Archive & file reading

    private static func readArchive(_ archive: Archive) throws -> SpotifyLibrary {
        var builder = ExportBuilder()
        var entryCount = 0
        var totalExpanded: Int64 = 0

        for entry in archive {
            try Task.checkCancellation()
            entryCount += 1
            if entryCount > entryCountLimit || entry.uncompressedSize > UInt64(entryLimit) {
                throw SpotifyExportError.tooLarge
            }
            guard entry.type == .file else { continue }

            let name = basename(of: entry.path)
            let libraryFile = name.caseInsensitiveCompare("YourLibrary.json") == .orderedSame
            let playlistFile = matches(playlistFileRegex, in: name)
            let shouldParse = libraryFile || playlistFile

            var entryBytes: Int64 = 0
            var payload = Data()
            if shouldParse {
                payload.reserveCapacity(Int(min(entry.uncompressedSize, UInt64(entryLimit))))
            }

            do {
                _ = try archive.extract(entry, bufferSize: readBufferSize, skipCRC32: false, progress: nil) { chunk in
                    try Task.checkCancellation()
                    let chunkCount = Int64(chunk.count)
                    entryBytes += chunkCount
                    totalExpanded += chunkCount
                    if entryBytes > entryLimit || totalExpanded > archiveLimit {
                        throw SpotifyExportError.tooLarge
                    }
                    if shouldParse {
                        payload.append(chunk)
                    }
                }
            } catch let error as SpotifyExportError {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Ignore corrupted entries if they are not fatal budget errors; check archive validity via builder.
                if shouldParse {
                    payload.removeAll(keepingCapacity: false)
                }
            }

            if shouldParse, !payload.isEmpty, let json = parseJSON(payload) {
                builder.add(value: json, libraryFile: libraryFile, playlistFile: playlistFile)
            }
        }

        return try builder.build()
    }

    private static func readHeader(url: URL, count: Int) throws -> Data {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try handle.read(upToCount: count) ?? Data()
        } catch {
            throw SpotifyExportError.unreadable
        }
    }

    private static func readBoundedFile(url: URL, limit: Int64) throws -> Data {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw SpotifyExportError.unreadable
        }
        defer { try? handle.close() }

        var data = Data()
        var total: Int64 = 0
        while true {
            try Task.checkCancellation()
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: readBufferSize)
            } catch {
                throw SpotifyExportError.unreadable
            }
            guard let chunk, !chunk.isEmpty else { break }
            total += Int64(chunk.count)
            if total > limit {
                throw SpotifyExportError.tooLarge
            }
            data.append(chunk)
        }
        return data
    }

    private static func isZipSignature(_ header: Data) -> Bool {
        guard header.count >= 4 else { return false }
        let start = header.startIndex
        return header[start] == 0x50 && header[header.index(after: start)] == 0x4B
    }

    private static func basename(of path: String) -> String {
        if let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last {
            return String(last)
        }
        return path
    }

    private static func parseJSON(_ data: Data) -> Any? {
        let cleaned: Data
        if data.count >= 3 {
            let i0 = data.startIndex
            let i1 = data.index(after: i0)
            let i2 = data.index(after: i1)
            if data[i0] == 0xEF && data[i1] == 0xBB && data[i2] == 0xBF {
                cleaned = data.subdata(in: data.index(after: i2)..<data.endIndex)
            } else {
                cleaned = data
            }
        } else {
            cleaned = data
        }
        return try? JSONSerialization.jsonObject(with: cleaned, options: [.fragmentsAllowed])
    }

    // MARK: - Builder & deduplication

    private struct TrackMetadataKey: Hashable {
        let title: String
        let artists: [String]
    }

    private struct ExportBuilder {
        private var tracks: [SpotifyTrack] = []
        private var playlists: [SpotifyPlaylist] = []
        private var byUri: [String: Int] = [:]
        private var byMetadata: [TrackMetadataKey: Int] = [:]
        private var recognized = false

        mutating func add(value: Any, libraryFile: Bool, playlistFile: Bool) {
            let root = value as? [String: Any]
            if libraryFile, let root, let list = root["tracks"] as? [Any] {
                recognized = true
                for item in list {
                    if let track = SpotifyExport.parseTrack(item as? [String: Any], saved: true) {
                        _ = addTrack(track)
                    }
                }
            }
            if playlistFile {
                let list = (root?["playlists"] as? [Any]) ?? (value as? [Any])
                if let list {
                    if root != nil || list.contains(where: { ($0 as? [String: Any])?["items"] is [Any] }) {
                        recognized = true
                    }
                    for item in list {
                        addPlaylist(item as? [String: Any])
                    }
                } else if let root, root["items"] is [Any], SpotifyExport.text(root, "name") != nil {
                    recognized = true
                    addPlaylist(root)
                }
            }
        }

        private mutating func addPlaylist(_ value: [String: Any]?) {
            guard let value, let rawName = SpotifyExport.text(value, "name", "playlistName") else { return }
            let name = SpotifyExport.trimEnd(LibraryRepository.clampedName(rawName))
            guard !name.isEmpty else { return }
            let items = (value["items"] as? [Any]) ?? []
            var refs: [Int] = []
            var seen = Set<Int>()
            for entry in items {
                guard let item = entry as? [String: Any] else { continue }
                if SpotifyExport.isLocal(item)
                    || item["episode"] is [String: Any]
                    || SpotifyExport.nonEmptyString(item["episode"]) != nil {
                    continue
                }
                let trackDict: [String: Any]?
                if let nested = item["track"] as? [String: Any] {
                    trackDict = nested
                } else if SpotifyExport.text(item, "trackName", "track", "title") != nil {
                    trackDict = item
                } else {
                    trackDict = nil
                }
                if let track = SpotifyExport.parseTrack(trackDict, saved: false) {
                    let index = addTrack(track)
                    if seen.insert(index).inserted {
                        refs.append(index)
                    }
                }
            }
            playlists.append(SpotifyPlaylist(name: name, tracks: refs))
        }

        private mutating func addTrack(_ track: SpotifyTrack) -> Int {
            let key = SpotifyExport.trackKey(track)
            let sameMetadata: Int? = byMetadata[key].flatMap { existingIndex in
                (track.uri == nil || tracks[existingIndex].uri == nil) ? existingIndex : nil
            }
            let index = track.uri.flatMap { byUri[$0] } ?? sameMetadata ?? tracks.count
            let previous = index < tracks.count ? tracks[index] : nil
            let combined: SpotifyTrack
            if let previous {
                combined = SpotifyTrack(
                    title: previous.title,
                    artists: previous.artists.isEmpty ? track.artists : previous.artists,
                    album: previous.album ?? track.album,
                    uri: previous.uri ?? track.uri,
                    durationMs: previous.durationMs ?? track.durationMs,
                    isrc: previous.isrc ?? track.isrc,
                    saved: previous.saved || track.saved
                )
                tracks[index] = combined
            } else {
                combined = track
                tracks.append(combined)
            }
            if let uri = combined.uri {
                byUri[uri] = index
            }
            if byMetadata[key] == nil {
                byMetadata[key] = index
            }
            let combinedKey = SpotifyExport.trackKey(combined)
            if byMetadata[combinedKey] == nil {
                byMetadata[combinedKey] = index
            }
            return index
        }

        func build() throws -> SpotifyLibrary {
            guard recognized else { throw SpotifyExportError.unsupported }
            return SpotifyLibrary(tracks: tracks, playlists: playlists)
        }
    }

    // MARK: - Field parsing & normalization

    private static func parseTrack(_ value: [String: Any]?, saved: Bool) -> SpotifyTrack? {
        guard let value, !isLocal(value) else { return nil }
        guard let rawTitle = text(value, "trackName", "track", "title", "name") else { return nil }
        let title = trimEnd(String(rawTitle.prefix(300)))
        guard !title.isEmpty else { return nil }

        let uri = text(value, "trackUri", "uri").map { String($0.prefix(100)) }
        if let uri, uri.hasPrefix("spotify:"), !matches(trackUriRegex, in: uri) {
            return nil
        }

        var parsedArtists: [String] = []
        if let artistArray = value["artists"] as? [Any] {
            for element in artistArray {
                if let dict = element as? [String: Any], let name = text(dict, "name") {
                    parsedArtists.append(name)
                } else if let name = nonEmptyString(element) {
                    parsedArtists.append(name)
                }
            }
        }
        if parsedArtists.isEmpty {
            let fallback = text(value, "artistName", "artist")
                ?? (value["artist"] as? [String: Any]).flatMap { text($0, "name") }
            if let fallback {
                parsedArtists.append(fallback)
            }
        }
        let artists = parsedArtists.prefix(12).map { trimEnd(String($0.prefix(200))) }

        let album = (text(value, "albumName", "album")
            ?? (value["album"] as? [String: Any]).flatMap { text($0, "name") })
            .map { String($0.prefix(300)) }
        let validUri = uri.flatMap { matches(trackUriRegex, in: $0) ? $0 : nil }
        let durationMs = positiveInt64(value["durationMs"] ?? value["duration_ms"])
        let isrc = (text(value, "isrc")
            ?? (value["external_ids"] as? [String: Any]).flatMap { text($0, "isrc") })
            .map { String($0.prefix(32)) }

        return SpotifyTrack(
            title: title,
            artists: artists,
            album: album,
            uri: validUri,
            durationMs: durationMs,
            isrc: isrc,
            saved: saved
        )
    }

    private static func isLocal(_ dict: [String: Any]) -> Bool {
        if dict["localTrack"] is [String: Any] || nonEmptyString(dict["localTrack"]) != nil {
            return true
        }
        return ["localTrack", "isLocal", "is_local"].contains { isTrueBool(dict[$0]) }
    }

    private static func text(_ dict: [String: Any], _ names: String...) -> String? {
        for name in names {
            if let value = nonEmptyString(dict[name]) {
                return value
            }
        }
        return nil
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let string = raw as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func positiveInt64(_ raw: Any?) -> Int64? {
        guard let number = raw as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let value = number.int64Value
        return value > 0 ? value : nil
    }

    private static func isTrueBool(_ raw: Any?) -> Bool {
        guard let number = raw as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
    }

    private static func trimEnd(_ value: String) -> String {
        var result = value
        while let last = result.last, last.isWhitespace {
            result.removeLast()
        }
        return result
    }

    private static func matches(_ regex: NSRegularExpression, in value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, options: [], range: range) != nil
    }

    private static func normalizedKey(_ value: String) -> String {
        let decomposed = value.decomposedStringWithCompatibilityMapping.lowercased()
        let withoutMarks = replacing(marksRegex, in: decomposed)
        return replacing(separatorsRegex, in: withoutMarks)
    }

    private static func replacing(_ regex: NSRegularExpression, in value: String) -> String {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: "")
    }

    private static func trackKey(_ track: SpotifyTrack) -> TrackMetadataKey {
        TrackMetadataKey(title: normalizedKey(track.title), artists: track.artists.map(normalizedKey))
    }
}
