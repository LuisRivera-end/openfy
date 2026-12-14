import AVFoundation
import Combine
import Foundation

/// Persisted paused session: restored at launch without asking YouTube (as on Android).
struct PlaybackSession: Codable, Equatable {
    var queue: [Track]
    var index: Int
    var position: Double
}

struct PlaybackSessionStore {
    let defaults: UserDefaults
    let key: String

    init(defaults: UserDefaults = .standard, key: String = "openfy.playback.session.v1") {
        self.defaults = defaults
        self.key = key
    }

    func load() -> PlaybackSession? {
        guard let data = defaults.data(forKey: key),
              let session = try? JSONDecoder().decode(PlaybackSession.self, from: data),
              session.queue.indices.contains(session.index)
        else { return nil }
        return session
    }

    func save(_ session: PlaybackSession?) {
        guard let session, !session.queue.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: key) }
    }
}

/// The app's single player: an in-memory queue over AVPlayer, lock screen controls and the
/// audio session rules (resume only when iOS allows it, pause when the output disappears).
@MainActor
final class PlaybackController: ObservableObject {
    enum Status: Equatable {
        case idle
        case loading
        case playing
        case paused
        case failed(String)
    }

    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var status: Status = .idle
    /// Seconds into the current track.
    @Published private(set) var position: Double = 0
    /// Seconds; falls back to the catalog duration until AVPlayer knows it.
    @Published private(set) var duration: Double = 0

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var isPlaying: Bool { status == .playing || status == .loading }
    var hasNext: Bool { index + 1 < queue.count }
    var hasPrevious: Bool { index > 0 }

    private let player = AVPlayer()
    private let loader: YouTubeResourceLoader
    private let audioSession = AudioSessionCoordinator()
    private let nowPlaying = NowPlaying()
    private let store: PlaybackSessionStore
    private var itemObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    nonisolated(unsafe) private var timeObserver: Any?
    private var resumeAfterInterruption = false
    private var lastSaved = Date.distantPast
    /// True while the restored session waits for the first play to create its player item.
    private var needsItem = false

    init(loader: YouTubeResourceLoader, store: PlaybackSessionStore = PlaybackSessionStore()) {
        self.loader = loader
        self.store = store
        player.automaticallyWaitsToMinimizeStalling = true
        if let session = store.load() {
            queue = session.queue
            index = session.index
            position = session.position
            duration = session.queue[session.index].duration ?? 0
            status = .paused
            needsItem = true
        }
        audioSession.onEvent = { [weak self] event in self?.handle(event) }
        nowPlaying.configure(.init(
            play: { [weak self] in MainActor.assumeIsolated { self?.play() } },
            pause: { [weak self] in MainActor.assumeIsolated { self?.pause() } },
            toggle: { [weak self] in MainActor.assumeIsolated { self?.togglePlayPause() } },
            next: { [weak self] in MainActor.assumeIsolated { self?.next() } },
            previous: { [weak self] in MainActor.assumeIsolated { self?.previous() } },
            seek: { [weak self] seconds in MainActor.assumeIsolated { self?.seek(to: seconds) } }
        ))
        controlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let control = player.timeControlStatus
            Task { @MainActor in self?.apply(control) }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        refreshNowPlaying()
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    // MARK: - Commands

    /// Replaces the queue and starts `tracks[startAt]`.
    func play(_ tracks: [Track], startAt: Int = 0) {
        guard tracks.indices.contains(startAt) else { return }
        queue = tracks
        loader.retain(only: Set(tracks.map(\.videoId)))
        load(index: startAt, from: 0, autoplay: true)
    }

    func play() {
        guard current != nil else { return }
        if needsItem || player.currentItem == nil || status.isFailure {
            load(index: index, from: status.isFailure ? 0 : position, autoplay: true)
            return
        }
        audioSession.activate()
        player.play()
    }

    func pause() {
        resumeAfterInterruption = false
        player.pause()
        if current != nil, !status.isFailure { status = .paused }
        save(force: true)
        refreshNowPlaying()
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func next() {
        guard hasNext else { return }
        load(index: index + 1, from: 0, autoplay: true)
    }

    /// Restarts the song after 3 s, otherwise goes to the previous one.
    func previous() {
        if position > 3 || !hasPrevious {
            seek(to: 0)
        } else {
            load(index: index - 1, from: 0, autoplay: true)
        }
    }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        if needsItem || player.currentItem == nil {
            save(force: true)
            refreshNowPlaying()
            return
        }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        refreshNowPlaying()
    }

    // MARK: - Items

    private func load(index newIndex: Int, from start: Double, autoplay: Bool) {
        guard queue.indices.contains(newIndex) else { return }
        index = newIndex
        needsItem = false
        let track = queue[newIndex]
        position = start
        duration = track.duration ?? 0
        let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: track.videoId))
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            let ready = item.status == .readyToPlay
            let seconds = item.duration.seconds
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                if failed { self.fail(track) }
                if ready, seconds.isFinite, seconds > 0 { self.duration = seconds }
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
        player.replaceCurrentItem(with: item)
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        if autoplay {
            audioSession.activate()
            status = .loading
            player.play()
        } else {
            status = .paused
        }
        save(force: true)
        refreshNowPlaying()
    }

    private func finished() {
        if hasNext {
            load(index: index + 1, from: 0, autoplay: true)
        } else {
            player.pause()
            player.seek(to: .zero)
            position = 0
            status = .paused
            save(force: true)
            refreshNowPlaying()
        }
    }

    private func fail(_ track: Track) {
        player.pause()
        status = .failed("No se pudo reproducir «\(track.title)». Reintenta.")
        refreshNowPlaying()
    }

    // MARK: - Observers

    private func apply(_ control: AVPlayer.TimeControlStatus) {
        guard current != nil, !status.isFailure, !needsItem else { return }
        switch control {
        case .playing: status = .playing
        case .waitingToPlayAtSpecifiedRate: status = .loading
        case .paused: if status != .idle { status = .paused }
        @unknown default: break
        }
        refreshNowPlaying()
    }

    private func tick(_ time: CMTime) {
        guard !needsItem, player.currentItem != nil else { return }
        let seconds = time.seconds
        if seconds.isFinite { position = seconds }
        if let itemDuration = player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 { duration = itemDuration }
        save(force: false)
    }

    private func handle(_ event: AudioSessionCoordinator.Event) {
        switch event {
        case .interruptionBegan:
            resumeAfterInterruption = isPlaying
            player.pause()
            if current != nil, !status.isFailure { status = .paused }
        case let .interruptionEnded(shouldResume):
            if shouldResume && resumeAfterInterruption { play() }
            resumeAfterInterruption = false
        case .outputLost:
            pause()
        }
        refreshNowPlaying()
    }

    // MARK: - Persistence and lock screen

    /// Saves at most every 10 s while playing, immediately on structural changes.
    func save(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastSaved) >= 10 else { return }
        lastSaved = now
        store.save(queue.isEmpty ? nil : PlaybackSession(queue: queue, index: index, position: position))
    }

    private func refreshNowPlaying() {
        nowPlaying.update(track: current, position: position, duration: duration, playing: status == .playing,
                          hasNext: hasNext, hasPrevious: hasPrevious)
    }
}

private extension PlaybackController.Status {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
