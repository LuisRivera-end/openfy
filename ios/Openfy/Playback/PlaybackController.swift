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
        flushListening()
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
        listeningClock.rebase()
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

    /// Forces pending listening deltas and the active session to the library (e.g. on backgrounding).
    func flushListening() {
        if current != nil {
            sampleListening(forceFlush: true)
        } else {
            flushListening(at: Date(), monotonicMs: Self.monotonicMs())
        }
    }

    // MARK: - Listening telemetry

    private struct ActiveListeningSession {
        let id: String
        let songId: String
        let trackKey: String?
        let entryJson: String?
        var startedAt: Int64 = 0
        var updatedAt: Int64 = 0
        var durationMs: Int64?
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
        let song = library.song(id: track.songId)
        let initialDurationMs = Self.validDurationMs(from: track.duration)
            ?? song.flatMap { Self.validDurationMs($0.duration) }
        let entry = ListeningEntryCodec.trackEntry(for: track, song: song, durationOverrideMs: initialDurationMs)
        return ActiveListeningSession(
            id: UUID().uuidString.lowercased(),
            songId: track.songId,
            trackKey: entry?.trackKey,
            entryJson: entry?.entryJson,
            durationMs: initialDurationMs
        )
    }

    private func sampleListening(forceFlush: Bool) {
        guard let library, let track = current else { return }
        if activeSession?.songId != track.songId {
            if activeSession != nil {
                flushListening(at: Date(), monotonicMs: Self.monotonicMs())
            }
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

        if let validDurMs = Self.validDurationMs(durMs), var session = activeSession {
            session.durationMs = validDurMs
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

        if var mutable = activeSession,
           mutable.dirty,
           mutable.listenedMs > 0,
           mutable.startedAt > 0,
           let trackKey = mutable.trackKey,
           let entryJson = mutable.entryJson {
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
                deviceId: library.listeningDeviceId(),
                sequence: mutable.sequence,
                trackKey: trackKey,
                entryJson: entryJson,
                startedAt: mutable.startedAt,
                updatedAt: max(mutable.startedAt, mutable.updatedAt),
                durationMs: mutable.durationMs.flatMap(Self.validDurationMs),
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

    private static func validDurationMs(_ value: Int64) -> Int64? {
        (1...86_400_000).contains(value) ? value : nil
    }

    private static func validDurationMs(from seconds: Double?) -> Int64? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        let ms = Int64((seconds * 1000.0).rounded())
        return validDurationMs(ms)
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

/// Encodes listening session `entryJson` payloads matching Android's `TelemetryCodec.trackEntryForSong`
/// and `tests/fixtures/listening-contract.json` (never emitting local file paths).
enum ListeningEntryCodec {
    private static let validVideoTypes: Set<String> = ["ATV", "OMV", "UGC"]

    static func isValidYouTubeVideoId(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
                || scalar == "-"
        }
    }

    static func isValidYouTubeArtwork(_ url: String?) -> Bool {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw.count <= 4000,
              let parsed = URL(string: raw),
              parsed.scheme?.lowercased() == "https",
              let host = parsed.host?.lowercased(),
              !host.isEmpty
        else { return false }
        return host == "ytimg.com" || host.hasSuffix(".ytimg.com")
            || host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com")
            || host == "ggpht.com" || host.hasSuffix(".ggpht.com")
    }

    static func trackEntry(
        for track: Track,
        song: SongRecord? = nil,
        durationOverrideMs: Int64? = nil
    ) -> (trackKey: String, entryJson: String)? {
        let isYouTube = !track.isLocal && (
            song?.source == "youtube"
                || track.source == "youtube"
                || track.songId.hasPrefix("youtube:")
        )
        if isYouTube {
            let videoId: String
            if let song, song.id.hasPrefix("youtube:") {
                videoId = String(song.id.dropFirst("youtube:".count))
            } else if track.songId.hasPrefix("youtube:") {
                videoId = String(track.songId.dropFirst("youtube:".count))
            } else {
                videoId = track.videoId
            }
            guard isValidYouTubeVideoId(videoId),
                  let object = youtubeSongEntry(videoId: videoId, track: track, song: song),
                  let json = serialize(object)
            else { return nil }
            return ("youtube:\(videoId)", json)
        }

        guard let rawHash = song?.hash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawHash.isEmpty
        else { return nil }

        let validDuration: Int64? = {
            if let override = durationOverrideMs, (1...86_400_000).contains(override) {
                return override
            }
            if let songDuration = song?.duration, (1...86_400_000).contains(songDuration) {
                return songDuration
            }
            if let trackDuration = track.duration, trackDuration.isFinite, trackDuration > 0 {
                let ms = Int64((trackDuration * 1000.0).rounded())
                if (1...86_400_000).contains(ms) { return ms }
            }
            return nil
        }()

        let title = song?.title ?? track.title
        let artist = song?.artist ?? track.artistLine
        let album = song?.album ?? track.album
        let object = portableEntry(
            hash: rawHash,
            title: title,
            artist: artist,
            album: album,
            durationMs: validDuration
        )
        guard let json = serialize(object) else { return nil }
        return ("portable:\(rawHash)", json)
    }

    static func portableEntry(
        hash: String,
        title: String,
        artist: String,
        album: String?,
        durationMs: Int64?
    ) -> [String: Any] {
        let cleanHash = hash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = String((trimmedTitle.isEmpty ? "Sin título" : trimmedTitle).prefix(1000))
        let cleanArtist = String(artist.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        let trimmedAlbum = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = trimmedAlbum.flatMap { $0.isEmpty ? nil : String($0.prefix(1000)) }
        let cleanDuration = durationMs.flatMap { (1...86_400_000).contains($0) ? $0 : nil }
        return [
            "source": "portable",
            "hash": cleanHash,
            "title": cleanTitle,
            "artist": cleanArtist,
            "album": cleanAlbum ?? NSNull(),
            "durationMs": cleanDuration ?? NSNull(),
        ]
    }

    private static func youtubeSongEntry(
        videoId: String,
        track: Track,
        song: SongRecord?
    ) -> [String: Any]? {
        let meta = parseJsonObject(song?.metadata)

        let metaTitle = (meta?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = (song?.title ?? track.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle: String
        if let metaTitle, !metaTitle.isEmpty {
            resolvedTitle = String(metaTitle.prefix(1000))
        } else if !fallbackTitle.isEmpty {
            resolvedTitle = String(fallbackTitle.prefix(1000))
        } else {
            resolvedTitle = videoId
        }

        let metaArtists: [String] = (meta?["artists"] as? [Any])?.compactMap { elem in
            guard let text = (elem as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { return nil }
            return String(text.prefix(1000))
        }.prefix(50).map { $0 } ?? []

        let artists: [String]
        if !metaArtists.isEmpty {
            artists = metaArtists
        } else {
            let trackArtists = track.artists.compactMap { elem -> String? in
                let trimmed = elem.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : String(trimmed.prefix(1000))
            }.prefix(50).map { $0 }
            if !trackArtists.isEmpty {
                artists = trackArtists
            } else if let songArtist = song?.artist.trimmingCharacters(in: .whitespacesAndNewlines),
                      !songArtist.isEmpty {
                artists = [String(songArtist.prefix(1000))]
            } else {
                artists = []
            }
        }

        let albumRaw: String?
        if let metaAlbum = meta?["album"] as? String {
            albumRaw = metaAlbum
        } else if let candidate = song?.album ?? track.album,
                  !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            albumRaw = candidate
        } else {
            albumRaw = nil
        }
        let album = albumRaw.map { String($0.prefix(1000)) }

        let rawArtwork = (meta?["artwork"] as? String) ?? song?.artwork ?? track.artwork
        let artwork: String? = rawArtwork.flatMap {
            isValidYouTubeArtwork($0) ? $0.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }

        let metaDuration = numberValue(meta?["duration"]).flatMap { value -> Double? in
            value.isFinite && (0.0...86_400.0).contains(value) ? value : nil
        }
        let duration: Double?
        if let metaDuration {
            duration = metaDuration
        } else if let songDuration = song?.duration, songDuration > 0 {
            duration = min(Double(songDuration) / 1000.0, 86_400.0)
        } else if let trackDuration = track.duration,
                  trackDuration.isFinite,
                  (0.0...86_400.0).contains(trackDuration) {
            duration = trackDuration
        } else {
            duration = nil
        }

        var songObj: [String: Any] = [
            "videoId": videoId,
            "title": resolvedTitle,
            "artists": artists,
            "album": album ?? NSNull(),
            "artwork": artwork ?? NSNull(),
            "duration": duration ?? NSNull(),
        ]

        if let rawGenres = meta?["genres"] as? [Any] {
            let genres = rawGenres.compactMap { elem -> String? in
                guard let text = (elem as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty
                else { return nil }
                return String(text.prefix(200))
            }.prefix(30).map { $0 }
            if !genres.isEmpty {
                songObj["genres"] = genres
            }
        }

        if let rawArtistRefs = meta?["artistRefs"] as? [Any] {
            let artistRefs: [[String: Any]] = rawArtistRefs.compactMap { elem in
                guard let dict = elem as? [String: Any],
                      let name = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty
                else { return nil }
                let id = (dict["id"] as? String).map { String($0.prefix(300)) }
                return [
                    "id": id ?? NSNull(),
                    "name": String(name.prefix(1000)),
                ]
            }.prefix(50).map { $0 }
            if !artistRefs.isEmpty {
                songObj["artistRefs"] = artistRefs
            }
        }

        let hasAlbumId = (meta?.keys.contains("albumId") == true) || song?.albumId != nil
        if hasAlbumId {
            let albumId = ((meta?["albumId"] as? String) ?? song?.albumId).map { String($0.prefix(300)) }
            songObj["albumId"] = albumId ?? NSNull()
        }

        if let videoType = meta?["videoType"] as? String, validVideoTypes.contains(videoType) {
            songObj["videoType"] = videoType
        }

        return [
            "source": "youtube",
            "song": songObj,
        ]
    }

    private static func parseJsonObject(_ raw: String?) -> [String: Any]? {
        guard let raw,
              let data = raw.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return parsed
    }

    private static func numberValue(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        return number.doubleValue
    }

    private static func serialize(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.sortedKeys, .withoutEscapingSlashes]
              )
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
