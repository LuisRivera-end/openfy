import Combine
import Foundation

/// Main-actor observable facade that tracks the active playback item and resolves its lyrics
/// through `LyricsRepository`, cancelling stale requests when the track changes.
@MainActor
final class LyricsModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded(LyricsResult)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private let repository: LyricsRepository
    private let playback: PlaybackController
    private let library: LibraryRepository
    private let networkRefreshDelayNanoseconds: UInt64
    private var cancellables: Set<AnyCancellable> = []
    private var currentSongId: String?
    private var loadTask: Task<Void, Never>?
    private var networkRefreshTask: Task<Void, Never>?

    init(
        repository: LyricsRepository,
        playback: PlaybackController,
        library: LibraryRepository,
        notificationCenter: NotificationCenter = .default,
        networkRefreshDelayNanoseconds: UInt64 = 1_500_000_000
    ) {
        self.repository = repository
        self.playback = playback
        self.library = library
        self.networkRefreshDelayNanoseconds = networkRefreshDelayNanoseconds

        Publishers.CombineLatest(playback.$queue, playback.$index)
            .map { queue, index -> Track? in
                queue.indices.contains(index) ? queue[index] : nil
            }
            .sink { [weak self] track in
                self?.handleTrackChange(track)
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: .openfyNetworkBecameOnline)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.scheduleNetworkLyricsRefresh()
            }
            .store(in: &cancellables)
    }

    /// Forces a fresh lookup for the currently playing track, bypassing the cache TTL.
    func refresh() {
        networkRefreshTask?.cancel()
        networkRefreshTask = nil
        guard let track = playback.current else {
            loadTask?.cancel()
            loadTask = nil
            currentSongId = nil
            state = .idle
            return
        }
        currentSongId = track.songId
        startLoading(for: track, forceRefresh: true)
    }

    private func handleTrackChange(_ track: Track?) {
        let nextSongId = track?.songId
        guard nextSongId != currentSongId else { return }

        networkRefreshTask?.cancel()
        networkRefreshTask = nil
        loadTask?.cancel()
        loadTask = nil
        currentSongId = nextSongId

        guard let track else {
            state = .idle
            return
        }
        startLoading(for: track, forceRefresh: false)
    }

    private func scheduleNetworkLyricsRefresh() {
        networkRefreshTask?.cancel()
        let delay = networkRefreshDelayNanoseconds
        networkRefreshTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, let self else { return }
            self.retryCurrentTrackIfNeededAfterReconnect()
        }
    }

    private func retryCurrentTrackIfNeededAfterReconnect() {
        guard let track = playback.current,
              currentSongId == track.songId
        else { return }

        switch state {
        case .loading:
            return
        case .failed:
            startLoading(for: track, forceRefresh: false)
        case let .loaded(result):
            if result.status == .error {
                startLoading(for: track, forceRefresh: false)
            } else if result.status == .notFound {
                startLoading(for: track, forceRefresh: true)
            } else {
                let query = makeQuery(for: track)
                if LyricsRepository.needsRefresh(result, offlineReady: query.offlineReady) {
                    startLoading(for: track, forceRefresh: false)
                }
            }
        case .idle:
            startLoading(for: track, forceRefresh: false)
        }
    }

    private func startLoading(for track: Track, forceRefresh: Bool) {
        loadTask?.cancel()
        state = .loading

        let query = makeQuery(for: track)
        let songId = track.songId
        let repository = self.repository

        loadTask = Task { [weak self] in
            let result = await repository.resolve(query, refresh: forceRefresh)
            guard !Task.isCancelled, let self, self.currentSongId == songId else { return }

            if result.status == .error {
                let message = result.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                self.state = .failed(message.isEmpty ? LyricsRepository.defaultErrorMessage : message)
            } else {
                self.state = .loaded(result)
            }
        }
    }

    private func makeQuery(for track: Track) -> LyricsQuery {
        let songRecord = library.song(id: track.songId)
        let localFileURL: URL?
        if track.isLocal {
            if let songRecord {
                localFileURL = library.localFileURL(for: songRecord)
            } else if let path = track.localPath, !path.isEmpty, path.hasPrefix("/") {
                localFileURL = URL(fileURLWithPath: path)
            } else {
                localFileURL = nil
            }
        } else {
            localFileURL = nil
        }

        let videoId: String? = (track.isLocal || track.videoId.isEmpty) ? nil : track.videoId
        let durationSeconds: Double? = {
            if let d = track.duration, d.isFinite, d > 0 { return d }
            if let ms = songRecord?.duration, ms > 0 { return Double(ms) / 1000.0 }
            if playback.duration.isFinite, playback.duration > 0 { return playback.duration }
            return nil
        }()
        let offlineReady = songRecord?.offlineReady ?? track.isLocal

        return LyricsQuery(
            songId: track.songId,
            videoId: videoId,
            title: track.title,
            artists: track.artists,
            album: track.album ?? songRecord?.album,
            durationSeconds: durationSeconds,
            localFileURL: localFileURL,
            offlineReady: offlineReady
        )
    }
}
