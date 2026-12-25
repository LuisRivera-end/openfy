import Foundation
import GRDB

/// Analyzes the BPM, key and cues of every local or downloaded song while nothing is playing, so
/// smart shuffle knows the whole library. Same job as Android's `MixScanWorker` and the server scan.
@MainActor
final class MixLibraryScan {
    struct Pending: Decodable, FetchableRecord, Equatable, Sendable {
        let id: String
        /// Empty for downloads.
        let path: String

        static func all(_ db: Database) throws -> [Pending] {
            try fetchAll(db, sql: """
                SELECT id, CASE WHEN source = 'local' THEN path ELSE '' END AS path
                FROM songs WHERE (mixScanned = 0 OR (mixScanned = 1 AND mixAnalyzerVersion IS NOT ?)) AND (
                    (source = 'local' AND path IS NOT NULL AND path != '') OR
                    (source = 'youtube' AND id IN (SELECT id FROM downloads WHERE state = 'ready'))
                ) ORDER BY mixScanned, rowid
                """, arguments: [MixStore.analyzerVersion])
        }

        func fileURL(root: URL) -> URL? {
            guard path.isEmpty else {
                return path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)
            }
            return DownloadManager.videoId(fromSongId: id).map { root.appendingPathComponent("downloads/\($0).m4a") }
        }
    }

    private let store: MixStore
    private let root: URL
    private var pending: [Pending] = []
    /// One attempt per song and launch.
    private var attempted: Set<String> = []
    private var observation: (any DatabaseCancellable)?
    private var task: Task<Void, Never>?

    init(database: LibraryDatabase, store: MixStore, root: URL) {
        self.store = store
        self.root = root
        observation = ValueObservation.tracking(Pending.all).removeDuplicates().start(
            in: database.writer, scheduling: .async(onQueue: .main), onError: { _ in },
            onChange: { [weak self] pending in
                MainActor.assumeIsolated {
                    self?.pending = pending
                    self?.resume()
                }
            })
    }

    private func resume() {
        guard task == nil, next != nil else { return }
        task = Task(priority: .background) { [weak self] in
            while let self, let song = self.next {
                guard await Self.waitForIdle() else { break }
                self.attempted.insert(song.id)
                guard let url = song.fileURL(root: self.root) else { continue }
                await self.store.correctLength(songId: song.id, url: url)
                let analysis = try? await MixAnalysisScheduler.analyzeLocalFile(at: url)
                if let analysis {
                    _ = try? await self.store.save(songId: song.id, analysis: analysis)
                } else {
                    _ = try? await self.store.markFailed(songId: song.id)
                }
            }
            self?.task = nil
        }
    }

    private var next: Pending? { pending.first { !attempted.contains($0.id) } }

    private static func waitForIdle() async -> Bool {
        while AudioEffects.shared.rendering || ProcessInfo.processInfo.isLowPowerModeEnabled {
            do { try await Task.sleep(for: .seconds(5)) } catch { return false }
        }
        return !Task.isCancelled
    }
}
