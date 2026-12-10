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
    private let library: LibraryRepository?
    private let downloads: DownloadManager?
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

    // Listening telemetry state (inactive when `library` is nil).
    private var listeningClock = ListeningClock()
    private var activeSession: ActiveListeningSession?
    private var pendingListening: [String: Int64] = [:]
    private var pendingCounted = false
    private var lastSampleMonotonicMs: Int64 = 0
    private var lastFlushMonotonicMs: Int64 = 0
    private lazy var deviceId: String = Self.loadOrCreateDeviceId()

    init(
        loader: YouTubeResourceLoader,
        library: LibraryRepository? = nil,
        downloads: DownloadManager? = nil,
        store: PlaybackSessionStore = PlaybackSessionStore()
    ) {
        self.loader = loader
        self.library = library
        self.downloads = downloads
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
        loader.retain(only: Set(tracks.map(\.videoId).filter { !$0.isEmpty }))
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
        sampleListening(forceFlush: true)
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
        if status == .playing {
            sampleListening(forceFlush: false)
        }
        listeningClock.reset()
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
        sampleListening(forceFlush: true)
        index = newIndex
        needsItem = false
        let track = queue[newIndex]
        position = start
        duration = track.duration ?? 0
        resetListening(for: track)

        let asset: AVURLAsset
        if track.isLocal {
            let localURL = library?.song(id: track.songId).flatMap { library?.localFileURL(for: $0) }
            guard let localURL, FileManager.default.fileExists(atPath: localURL.path) else {
                player.replaceCurrentItem(with: nil)
                fail(track, message: "No se encontró el archivo de «\(track.title)».")
                save(force: true)
                return
            }
            asset = AVURLAsset(url: URL(fileURLWithPath: localURL.path))
        } else if let downloadedURL = downloads?.fileURL(forSongId: track.songId) {
            asset = AVURLAsset(url: downloadedURL)
        } else {
            asset = AVURLAsset(url: YouTubeResourceLoader.url(for: track.videoId))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        }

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
        sampleListening(forceFlush: true)
        if hasNext {
            load(index: index + 1, from: 0, autoplay: true)
        } else {
            player.pause()
            player.seek(to: .zero)
            position = 0
            status = .paused
            if let track = current {
                resetListening(for: track)
            }
            save(force: true)
            refreshNowPlaying()
        }
    }

    private func fail(_ track: Track, message: String? = nil) {
        player.pause()
        status = .failed(message ?? "No se pudo reproducir «\(track.title)». Reintenta.")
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
        if library != nil {
            let monotonicMs = Self.monotonicMs()
            if monotonicMs - lastSampleMonotonicMs >= 950 {
                sampleListening(forceFlush: false)
            }
        }
        save(force: false)
    }

    private func handle(_ event: AudioSessionCoordinator.Event) {
        switch event {
        case .interruptionBegan:
            sampleListening(forceFlush: true)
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

    // MARK: - Listening telemetry

    private struct ActiveListeningSession {
        let id: String
        let songId: String
        let trackKey: String
        let entryJson: String
        var startedAt: Int64 = 0
        var updatedAt: Int64 = 0
        var durationMs: Int64 = 0
        var listenedMs: Int64 = 0
        var days: [String: Int64] = [:]
        var qualifiedAt: Int64?
        var sequence: Int64 = 0
        var dirty = false
    }

    private func resetListening(for track: Track) {
        listeningClock = ListeningClock()
        listeningClock.reset()
        pendingListening.removeAll()
        pendingCounted = false
        lastSampleMonotonicMs = 0
        lastFlushMonotonicMs = Self.monotonicMs()
        guard let library else {
            activeSession = nil
            return
        }
        activeSession = makeSession(for: track, library: library)
    }

    private func makeSession(for track: Track, library: LibraryRepository) -> ActiveListeningSession {
        let trackKey: String
        if track.isLocal, let hash = library.song(id: track.songId)?.hash, !hash.isEmpty {
            trackKey = "portable:\(hash)"
        } else {
            trackKey = track.songId
        }
        let entryJson: String
        if let data = try? JSONEncoder().encode(track), let text = String(data: data, encoding: .utf8) {
            entryJson = text
        } else {
            entryJson = "{}"
        }
        return ActiveListeningSession(
            id: UUID().uuidString.lowercased(),
            songId: track.songId,
            trackKey: trackKey,
            entryJson: entryJson
        )
    }

    private func sampleListening(forceFlush: Bool) {
        guard let library, let track = current else { return }
        if activeSession?.songId != track.songId {
            activeSession = makeSession(for: track, library: library)
            listeningClock = ListeningClock()
            pendingListening.removeAll()
            pendingCounted = false
        }

        let now = Date()
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let monotonicMs = Self.monotonicMs()
        lastSampleMonotonicMs = monotonicMs

        let posMs = max(0, Int64((position * 1000).rounded()))
        let durMs = max(0, Int64((duration * 1000).rounded()))
        let previousDays = listeningClock.days
        let counted = listeningClock.sample(
            positionMs: posMs,
            durationMs: durMs,
            monotonicMs: monotonicMs,
            at: now,
            playing: status == .playing
        )

        var sampleMs: Int64 = 0
        for (day, total) in listeningClock.days {
            let delta = total - (previousDays[day] ?? 0)
            if delta > 0 {
                pendingListening[day, default: 0] += delta
                activeSession?.days[day, default: 0] += delta
                sampleMs += delta
            }
        }

        if sampleMs > 0, var session = activeSession {
            if session.startedAt == 0 {
                session.startedAt = min(nowMs, nowMs - sampleMs)
            }
            session.listenedMs = session.days.values.reduce(0, +)
            session.updatedAt = max(session.updatedAt, session.startedAt, nowMs, session.startedAt + session.listenedMs - 1_000)
            session.dirty = true
            activeSession = session
        }

        if durMs > 0, var session = activeSession {
            session.durationMs = durMs
            activeSession = session
        }

        if counted {
            pendingCounted = true
            if var session = activeSession, session.qualifiedAt == nil {
                if session.startedAt == 0 { session.startedAt = nowMs }
                session.updatedAt = max(session.updatedAt, session.startedAt, nowMs)
                session.qualifiedAt = max(session.startedAt, min(nowMs, session.updatedAt))
                session.dirty = true
                activeSession = session
            }
        }

        let hasPending = !pendingListening.isEmpty || pendingCounted || (activeSession?.dirty == true)
        if hasPending && (forceFlush || counted || monotonicMs - lastFlushMonotonicMs >= 15_000) {
            flushListening(at: now, monotonicMs: monotonicMs)
        }
    }

    private func flushListening(at now: Date, monotonicMs: Int64) {
        guard let library, let session = activeSession else { return }
        let sortedDays = pendingListening.keys.sorted()
        let lastDay = sortedDays.last
        if !sortedDays.isEmpty {
            for day in sortedDays {
                let deltaMs = pendingListening[day] ?? 0
                let isCounted = pendingCounted && day == lastDay
                try? library.recordListening(
                    songId: session.songId,
                    day: day,
                    deltaMs: deltaMs,
                    counted: isCounted,
                    at: now
                )
            }
        } else if pendingCounted {
            let fallbackDay = session.days.keys.sorted().last ?? Self.dayString(for: now)
            try? library.recordListening(
                songId: session.songId,
                day: fallbackDay,
                deltaMs: 0,
                counted: true,
                at: now
            )
        }
        pendingListening.removeAll()
        pendingCounted = false

        if var mutable = activeSession, mutable.dirty, mutable.listenedMs > 0, mutable.startedAt > 0 {
            mutable.sequence += 1
            mutable.dirty = false
            activeSession = mutable

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let daysJson: String
            if let data = try? encoder.encode(mutable.days), let text = String(data: data, encoding: .utf8) {
                daysJson = text
            } else {
                daysJson = "{}"
            }

            let record = ListeningSessionRecord(
                id: mutable.id,
                deviceId: deviceId,
                sequence: mutable.sequence,
                trackKey: mutable.trackKey,
                entryJson: mutable.entryJson,
                startedAt: mutable.startedAt,
                updatedAt: max(mutable.startedAt, mutable.updatedAt),
                durationMs: mutable.durationMs,
                listenedMs: mutable.listenedMs,
                daysJson: daysJson,
                qualifiedAt: mutable.qualifiedAt,
                contextJson: nil,
                synthetic: false,
                remote: false,
                syncedSequence: 0
            )
            try? library.upsertSession(record)
        }

        lastFlushMonotonicMs = monotonicMs
    }

    private static func monotonicMs() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1000)
    }

    private static func loadOrCreateDeviceId() -> String {
        let key = "openfy.device.id"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString.lowercased()
        UserDefaults.standard.set(created, forKey: key)
        return created
    }

    private static func dayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Mexico_City") ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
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
