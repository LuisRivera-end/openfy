import Foundation

/// Persisted import session holding the immutable parsed Spotify library.
struct SpotifyImportPlan: Codable, Equatable, Sendable {
    let id: String
    let library: SpotifyLibrary
}

/// Resolution state for a single Spotify track. Matches Android's `SpotifyTrackStatus`.
enum SpotifyTrackStatus: String, Codable, Equatable, Sendable {
    case accepted = "ACCEPTED"
    case matched = "MATCHED"
    case review = "REVIEW"
    case missing = "MISSING"
    case omitted = "OMITTED"
}

/// Persisted matching outcome for one track index in a `SpotifyImportPlan`.
struct SpotifyTrackResult: Codable, Equatable, Sendable {
    let status: SpotifyTrackStatus
    let candidates: [YouTubeSong]
    let songId: String?

    init(
        status: SpotifyTrackStatus,
        candidates: [YouTubeSong] = [],
        songId: String? = nil
    ) {
        self.status = status
        self.candidates = candidates
        self.songId = songId
    }
}

/// Atomic JSON checkpoint store for Spotify imports.
/// Persists the active plan and per-track outcomes under `Application Support/Openfy/spotify-import/`,
/// excluded from iCloud backups. Twin of Android's `SpotifyImportStore.kt`.
final class SpotifyImportStore: Sendable {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    /// Returns `Application Support/Openfy/spotify-import/`, creating it and excluding it from iCloud backups.
    static func defaultRoot() throws -> URL {
        var directory = try LibraryDatabase.filesRoot()
            .appendingPathComponent("spotify-import", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    /// Convenience factory using the standard `Application Support/Openfy/spotify-import/` directory.
    static func persistent() -> SpotifyImportStore {
        let directory = (try? defaultRoot())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("openfy-spotify-import", isDirectory: true)
        return SpotifyImportStore(root: directory)
    }

    // MARK: - Plan

    func loadPlan() throws -> SpotifyImportPlan? {
        try load(SpotifyImportPlan.self, from: planFile)
    }

    func savePlan(_ plan: SpotifyImportPlan) throws {
        try save(plan, to: planFile)
    }

    func clearPlan() throws {
        if let existing = try? loadPlan() {
            try discard(plan: existing)
        }
        if FileManager.default.fileExists(atPath: planFile.path) {
            try FileManager.default.removeItem(at: planFile)
        }
    }

    // MARK: - Per-track results

    func loadResults(for plan: SpotifyImportPlan) throws -> [Int: SpotifyTrackResult] {
        let dir = try planDirectory(for: plan)
        guard FileManager.default.fileExists(atPath: dir.path) else { return [:] }
        let files = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        var results: [Int: SpotifyTrackResult] = [:]
        let validIndices = plan.library.tracks.indices
        for file in files {
            guard file.pathExtension == "json" else { continue }
            let stem = file.deletingPathExtension().lastPathComponent
            guard let index = Int(stem), validIndices.contains(index) else { continue }
            if let decoded = try? load(SpotifyTrackResult.self, from: file) {
                results[index] = decoded
            }
        }
        return results
    }

    func loadResult(for plan: SpotifyImportPlan, at index: Int) throws -> SpotifyTrackResult? {
        try load(SpotifyTrackResult.self, from: trackFile(for: plan, index: index))
    }

    func saveResult(_ result: SpotifyTrackResult, for plan: SpotifyImportPlan, at index: Int) throws {
        try save(result, to: trackFile(for: plan, index: index))
    }

    // MARK: - Playlist ID mapping

    func loadPlaylistIds(for plan: SpotifyImportPlan) throws -> [Int: String] {
        let raw = try load([String: String].self, from: playlistsFile(for: plan)) ?? [:]
        var mapped: [Int: String] = [:]
        for (key, value) in raw {
            if let index = Int(key) {
                mapped[index] = value
            }
        }
        return mapped
    }

    func savePlaylistIds(_ ids: [Int: String], for plan: SpotifyImportPlan) throws {
        var raw: [String: String] = [:]
        for (index, id) in ids {
            raw[String(index)] = id
        }
        try save(raw, to: playlistsFile(for: plan))
    }

    // MARK: - Completion & cleanup

    func isComplete(for plan: SpotifyImportPlan) throws -> Bool {
        try load(Bool.self, from: completionFile(for: plan)) == true
    }

    func setComplete(for plan: SpotifyImportPlan) throws {
        try save(true, to: completionFile(for: plan))
    }

    func discard(plan: SpotifyImportPlan) throws {
        let dir = try planDirectory(for: plan)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Paths & atomic I/O

    private var planFile: URL {
        root.appendingPathComponent("plan.json", isDirectory: false)
    }

    private func planDirectory(for plan: SpotifyImportPlan) throws -> URL {
        guard let uuid = UUID(uuidString: plan.id) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return root.appendingPathComponent(uuid.uuidString.lowercased(), isDirectory: true)
    }

    private func trackFile(for plan: SpotifyImportPlan, index: Int) throws -> URL {
        try planDirectory(for: plan).appendingPathComponent("\(index).json", isDirectory: false)
    }

    private func playlistsFile(for plan: SpotifyImportPlan) throws -> URL {
        try planDirectory(for: plan).appendingPathComponent("playlists.json", isDirectory: false)
    }

    private func completionFile(for plan: SpotifyImportPlan) throws -> URL {
        try planDirectory(for: plan).appendingPathComponent("complete.json", isDirectory: false)
    }

    private func load<T: Decodable>(_ type: T.Type, from file: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
        return try JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to file: URL) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(value)
        let tempFile = directory.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString).tmp", isDirectory: false)
        do {
            try data.write(to: tempFile, options: [])
            if FileManager.default.fileExists(atPath: file.path) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: tempFile)
            } else {
                try FileManager.default.moveItem(at: tempFile, to: file)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempFile)
            throw error
        }
    }
}
