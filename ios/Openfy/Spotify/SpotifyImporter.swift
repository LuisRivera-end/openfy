import CryptoKit
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Foreground, resumable Spotify import coordinator for iOS.
/// Runs catalog matching with >= 700 ms spacing, saves an atomic checkpoint after each track,
/// requests brief background grace via `UIApplication.beginBackgroundTask` when backgrounded,
/// and mutates the library exclusively through `LibraryRepository`'s public API so LAN sync picks up changes.
@MainActor
final class SpotifyImporter: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loading
        case preview(SpotifyLibrary)
        case running(processed: Int, total: Int, waitingRetry: Bool)
        case paused(processed: Int, total: Int)
        case completed
    }

    typealias Matcher = @Sendable (SpotifyTrack) async throws -> SpotifyMatchResponse

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var plan: SpotifyImportPlan?
    @Published private(set) var results: [Int: SpotifyTrackResult] = [:]
    @Published private(set) var errorMessage: String?
    @Published private(set) var isBusy = false

    private let library: LibraryRepository
    private let store: SpotifyImportStore
    private let matcher: Matcher
    private let searchSpacingNanoseconds: UInt64
    private let maxAttempts = 5

    private var importTask: Task<Void, Never>?
    private var hasRestored = false
    private var shouldResumeOnActive = false
    #if canImport(UIKit)
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    #endif

    private static let videoIdRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$", options: [])

    convenience init(
        catalog: Catalog,
        library: LibraryRepository,
        store: SpotifyImportStore = .persistent()
    ) {
        self.init(library: library, store: store) { track in
            try await catalog.spotifyMatch(
                title: track.title,
                artists: track.artists,
                album: track.album,
                durationMs: track.durationMs,
                isrc: track.isrc
            )
        }
    }

    init(
        library: LibraryRepository,
        store: SpotifyImportStore,
        searchSpacingNanoseconds: UInt64 = 700_000_000,
        matcher: @escaping Matcher
    ) {
        self.library = library
        self.store = store
        self.searchSpacingNanoseconds = searchSpacingNanoseconds
        self.matcher = matcher
    }

    // MARK: - Derived UI state

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var matchedIndices: [Int] {
        indices(with: .matched)
    }

    var reviewIndices: [Int] {
        indices(with: .review)
    }

    var missingIndices: [Int] {
        indices(with: .missing)
    }

    var omittedCount: Int {
        results.values.filter { $0.status == .omitted }.count
    }

    var processedCount: Int {
        results.values.filter { $0.status != .accepted }.count
    }

    var totalCount: Int {
        plan?.library.tracks.count ?? 0
    }

    // MARK: - Restoration & lifecycle

    /// Restores any saved plan/checkpoints from disk and resumes an unfinished import automatically.
    func restoreIfNeeded() async {
        guard !hasRestored else {
            resumeIfPausedByBackground()
            return
        }
        hasRestored = true
        guard !isRunning else { return }

        phase = .loading
        errorMessage = nil

        let store = self.store
        do {
            let loaded: (SpotifyImportPlan?, [Int: SpotifyTrackResult], Bool) = try await Task.detached(priority: .userInitiated) {
                guard let plan = try store.loadPlan() else {
                    return (nil, [:], false)
                }
                let results = try store.loadResults(for: plan)
                let complete = try store.isComplete(for: plan)
                return (plan, results, complete)
            }.value

            guard let savedPlan = loaded.0 else {
                plan = nil
                results = [:]
                phase = .idle
                return
            }

            plan = savedPlan
            results = loaded.1

            if loaded.2 {
                // Finish any review decision interrupted right before persisting to SQLite.
                var currentResults = loaded.1
                for (index, decision) in currentResults where decision.status == .accepted {
                    if let finished = try? await finishAcceptedReview(
                        plan: savedPlan,
                        results: &currentResults,
                        trackIndex: index,
                        decision: decision
                    ) {
                        currentResults[index] = finished
                    }
                }
                results = currentResults
                phase = .completed
            } else {
                startProcessing(plan: savedPlan, initialResults: loaded.1)
            }
        } catch {
            errorMessage = "No se pudo recuperar la importación anterior."
            phase = .idle
        }
    }

    /// Requests extra background execution time when the app enters the background while importing.
    func handleScenePhase(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .background:
            if isRunning {
                beginBackgroundGrace()
            }
        case .active:
            endBackgroundGrace()
            resumeIfPausedByBackground()
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    // MARK: - User actions

    /// Parses a user-selected Spotify `.zip` or `.json` export off the main thread.
    func loadFile(url: URL) async {
        guard !isRunning, !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            let parsed = try await Task.detached(priority: .userInitiated) {
                try SpotifyExport.read(url: url)
            }.value
            phase = .preview(parsed)
        } catch let error as SpotifyExportError {
            errorMessage = error.errorDescription
        } catch is CancellationError {
            // Ignored.
        } catch {
            errorMessage = SpotifyExportError.unreadable.errorDescription
        }
    }

    /// Dismisses the file preview and returns to the existing plan (if any) or idle state.
    func dismissPreview() {
        guard case .preview = phase else { return }
        errorMessage = nil
        if let currentPlan = plan {
            let processed = results.values.filter { $0.status != .accepted }.count
            if processed >= currentPlan.library.tracks.count {
                phase = .completed
            } else {
                phase = .paused(processed: processed, total: currentPlan.library.tracks.count)
            }
        } else {
            phase = .idle
        }
    }

    /// Starts importing the currently previewed Spotify library, replacing any previous checkpoint.
    func startImport() async {
        guard case let .preview(parsedLibrary) = phase, !isRunning, !isBusy else { return }
        isBusy = true
        errorMessage = nil

        let newPlan = SpotifyImportPlan(id: UUID().uuidString.lowercased(), library: parsedLibrary)
        let previousPlan = plan
        let store = self.store

        do {
            try await Task.detached(priority: .userInitiated) {
                try store.savePlan(newPlan)
                if let previousPlan {
                    try? store.discard(plan: previousPlan)
                }
            }.value
            plan = newPlan
            results = [:]
            isBusy = false
            startProcessing(plan: newPlan, initialResults: [:])
        } catch {
            isBusy = false
            errorMessage = "No se pudo iniciar la importación. Reintenta."
        }
    }

    /// Resumes a paused import from its saved checkpoint.
    func resume() {
        guard let currentPlan = plan, !isRunning, !isBusy else { return }
        errorMessage = nil
        startProcessing(plan: currentPlan, initialResults: results)
    }

    /// Cancels an active or paused import and deletes its checkpoint files.
    func cancelAndDiscard() async {
        shouldResumeOnActive = false
        importTask?.cancel()
        importTask = nil
        endBackgroundGrace()
        errorMessage = nil

        let store = self.store
        await Task.detached(priority: .utility) {
            try? store.clearPlan()
        }.value

        plan = nil
        results = [:]
        phase = .idle
    }

    /// Resolves a track in "Por revisar" by accepting a candidate or omitting (`candidate == nil`).
    func resolveReview(trackIndex: Int, candidate: YouTubeSong?) async {
        guard let currentPlan = plan, !isRunning, !isBusy else { return }
        guard let current = results[trackIndex],
              current.status == .review || current.status == .accepted else {
            return
        }

        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        let store = self.store
        do {
            if let chosen = candidate {
                guard current.candidates.contains(chosen) || current.status == .accepted else { return }
                let decision = SpotifyTrackResult(status: .accepted, candidates: [chosen])
                try await Task.detached(priority: .userInitiated) {
                    try store.saveResult(decision, for: currentPlan, at: trackIndex)
                }.value

                var updatedResults = results
                let finished = try await finishAcceptedReview(
                    plan: currentPlan,
                    results: &updatedResults,
                    trackIndex: trackIndex,
                    decision: decision
                )
                updatedResults[trackIndex] = finished
                results = updatedResults
            } else {
                let omitted = SpotifyTrackResult(status: .omitted)
                try await Task.detached(priority: .userInitiated) {
                    try store.saveResult(omitted, for: currentPlan, at: trackIndex)
                }.value
                results[trackIndex] = omitted
            }
        } catch {
            errorMessage = "No se pudo guardar la decisión. Reintenta."
        }
    }

    // MARK: - Processing loop

    private func startProcessing(plan: SpotifyImportPlan, initialResults: [Int: SpotifyTrackResult]) {
        shouldResumeOnActive = false
        importTask?.cancel()
        let total = plan.library.tracks.count
        let initialProcessed = initialResults.values.filter { $0.status != .accepted }.count
        phase = .running(processed: initialProcessed, total: total, waitingRetry: false)

        importTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(plan: plan, initialResults: initialResults)
        }
    }

    private func runLoop(plan: SpotifyImportPlan, initialResults: [Int: SpotifyTrackResult]) async {
        defer {
            if !isRunning {
                endBackgroundGrace()
            }
        }

        let total = plan.library.tracks.count
        var currentResults = initialResults
        var processed = currentResults.values.filter { $0.status != .accepted }.count
        phase = .running(processed: processed, total: total, waitingRetry: false)

        var searched = false
        let store = self.store

        do {
            for (index, track) in plan.library.tracks.enumerated() {
                try Task.checkCancellation()

                if let existing = currentResults[index], existing.status != .accepted {
                    continue
                }

                let decision: SpotifyTrackResult
                if let existing = currentResults[index] {
                    decision = existing
                } else {
                    if searched && searchSpacingNanoseconds > 0 {
                        try await Task.sleep(nanoseconds: searchSpacingNanoseconds)
                    }
                    searched = true
                    guard let matched = try await searchWithRetry(
                        track: track,
                        processed: processed,
                        total: total
                    ) else {
                        phase = .paused(processed: processed, total: total)
                        errorMessage = "La importación se detuvo por un error de conexión. Se conservaron las coincidencias."
                        return
                    }
                    decision = matched
                }

                try await Task.detached(priority: .userInitiated) {
                    try store.saveResult(decision, for: plan, at: index)
                }.value

                let outcome: SpotifyTrackResult
                if decision.status == .accepted, let candidate = decision.candidates.first {
                    let songId = try persistSpotifySong(track: track, candidate: candidate)
                    let matchedResult = SpotifyTrackResult(status: .matched, songId: songId)
                    try await Task.detached(priority: .userInitiated) {
                        try store.saveResult(matchedResult, for: plan, at: index)
                    }.value
                    outcome = matchedResult
                } else {
                    outcome = decision
                }

                currentResults[index] = outcome
                results = currentResults
                processed += 1
                phase = .running(processed: processed, total: total, waitingRetry: false)
            }

            try createSpotifyPlaylists(plan: plan, results: currentResults)
            try await Task.detached(priority: .userInitiated) {
                try store.setComplete(for: plan)
            }.value
            phase = .completed
        } catch is CancellationError {
            // Preserves checkpoint on pause/background expiration; `cancelAndDiscard` resets phase itself.
            if case .running = phase {
                phase = .paused(processed: processed, total: total)
            }
        } catch {
            phase = .paused(processed: processed, total: total)
            errorMessage = "No se pudo completar la importación. Se conservaron las coincidencias."
        }
    }

    private func searchWithRetry(
        track: SpotifyTrack,
        processed: Int,
        total: Int
    ) async throws -> SpotifyTrackResult? {
        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            if let result = try await searchOnce(track: track) {
                return result
            }
            if attempt + 1 < maxAttempts {
                phase = .running(processed: processed, total: total, waitingRetry: true)
                let delaySeconds = min(16, 1 << (attempt + 1))
                try await Task.sleep(nanoseconds: UInt64(delaySeconds) * 1_000_000_000)
                phase = .running(processed: processed, total: total, waitingRetry: false)
            }
        }
        return nil
    }

    private func searchOnce(track: SpotifyTrack) async throws -> SpotifyTrackResult? {
        do {
            let response = try await matcher(track)
            switch response.status {
            case .matched:
                guard let song = response.song, Self.isValidVideoId(song.videoId) else {
                    return nil
                }
                return SpotifyTrackResult(status: .accepted, candidates: [song])
            case .review:
                let validCandidates = response.candidates.filter { Self.isValidVideoId($0.videoId) }
                guard !validCandidates.isEmpty else { return nil }
                return SpotifyTrackResult(status: .review, candidates: Array(validCandidates.prefix(3)))
            case .missing:
                return SpotifyTrackResult(status: .missing)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    // MARK: - Library persistence (via public LibraryRepository API)

    private func persistSpotifySong(track: SpotifyTrack, candidate: YouTubeSong) throws -> String {
        let savedSong = try library.saveRemote(candidate)
        if track.saved && !library.isFavorite(savedSong.id) {
            try library.toggleFavorite(id: savedSong.id)
        }
        return savedSong.id
    }

    private func createSpotifyPlaylists(
        plan: SpotifyImportPlan,
        results: [Int: SpotifyTrackResult]
    ) throws {
        for (playlistIndex, playlist) in plan.library.playlists.enumerated() {
            try Task.checkCancellation()
            let playlistId = Self.deterministicPlaylistId(planId: plan.id, index: playlistIndex)
            if library.playlists.contains(where: { $0.id == playlistId }) {
                continue
            }

            let name = uniquePlaylistName(for: playlist.name)
            let songIds = CollectionRules.portable(
                playlist.tracks.compactMap { results[$0]?.songId }
            )
            try library.createPlaylist(id: playlistId, name: name, songIds: songIds)
        }
    }

    private func finishAcceptedReview(
        plan: SpotifyImportPlan,
        results: inout [Int: SpotifyTrackResult],
        trackIndex: Int,
        decision: SpotifyTrackResult
    ) async throws -> SpotifyTrackResult {
        guard let candidate = decision.candidates.first else {
            return SpotifyTrackResult(status: .omitted)
        }
        let songId = try persistSpotifySong(track: plan.library.tracks[trackIndex], candidate: candidate)

        let store = self.store
        for (playlistIndex, playlist) in plan.library.playlists.enumerated() {
            let playlistId = Self.deterministicPlaylistId(planId: plan.id, index: playlistIndex)
            guard let position = playlist.tracks.firstIndex(of: trackIndex),
                  let row = library.playlists.first(where: { $0.id == playlistId }) else {
                continue
            }
            let entries = row.entryIds
            guard !entries.contains(songId) else { continue }

            let followingTargetIndex: Int? = playlist.tracks[(position + 1)...]
                .compactMap { results[$0]?.songId }
                .compactMap { entries.firstIndex(of: $0) }
                .first

            try library.addToPlaylist(id: playlistId, songId: songId)
            if let target = followingTargetIndex {
                try library.movePlaylistEntry(id: playlistId, from: entries.count, to: target)
            }
        }

        let matched = SpotifyTrackResult(status: .matched, songId: songId)
        try await Task.detached(priority: .userInitiated) {
            try store.saveResult(matched, for: plan, at: trackIndex)
        }.value
        results[trackIndex] = matched
        return matched
    }

    private func uniquePlaylistName(for original: String) -> String {
        let existingNames = Set(library.playlists.map { $0.name.lowercased() })
        var candidate = LibraryRepository.clampedName(original)
        var duplicate = 0
        while existingNames.contains(candidate.lowercased()) {
            duplicate += 1
            let suffix = duplicate == 1 ? " (Spotify)" : " (Spotify \(duplicate))"
            let maxPrefix = max(0, 100 - suffix.utf16.count)
            var prefix = LibraryRepository.clampedName(original, maxUTF16: maxPrefix)
            while let last = prefix.last, last.isWhitespace {
                prefix.removeLast()
            }
            candidate = prefix + suffix
        }
        return candidate
    }

    // MARK: - Background grace

    private func beginBackgroundGrace() {
        #if canImport(UIKit)
        guard backgroundTaskId == .invalid else { return }
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "OpenfySpotifyImport") { [weak self] in
            MainActor.assumeIsolated {
                self?.handleBackgroundExpiration()
            }
        }
        #endif
    }

    func handleBackgroundExpiration() {
        importTask?.cancel()
        importTask = nil
        if case let .running(processed, total, _) = phase {
            phase = .paused(processed: processed, total: total)
            shouldResumeOnActive = true
        }
        endBackgroundGrace()
    }

    private func resumeIfPausedByBackground() {
        guard shouldResumeOnActive else { return }
        shouldResumeOnActive = false
        if case .paused = phase {
            resume()
        }
    }

    private func endBackgroundGrace() {
        #if canImport(UIKit)
        guard backgroundTaskId != .invalid else { return }
        let id = backgroundTaskId
        backgroundTaskId = .invalid
        UIApplication.shared.endBackgroundTask(id)
        #endif
    }

    // MARK: - Helpers

    /// Deterministic UUIDv3 matching Android's `UUID.nameUUIDFromBytes("spotify-import:$id:$index")`.
    nonisolated static func deterministicPlaylistId(planId: String, index: Int) -> String {
        var digest = Array(Insecure.MD5.hash(data: Data("spotify-import:\(planId):\(index)".utf8)))
        digest[6] = (digest[6] & 0x0f) | 0x30
        digest[8] = (digest[8] & 0x3f) | 0x80
        let uuid: uuid_t = (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15]
        )
        return UUID(uuid: uuid).uuidString.lowercased()
    }

    private func indices(with status: SpotifyTrackStatus) -> [Int] {
        results
            .filter { $0.value.status == status }
            .map(\.key)
            .sorted()
    }

    private static func isValidVideoId(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return videoIdRegex.firstMatch(in: value, options: [], range: range) != nil
    }
}
