import AVFoundation
import Foundation
import Network

/// Only resume the pause owned by this story. A second pause command cancels
/// that intent even if the main player's observable status is still paused.
struct RecapMainPause: Equatable {
    let songID: String
    let revision: UInt64

    func canResume(songID: String?, revision: UInt64, status: PlaybackController.Status) -> Bool {
        self.songID == songID && self.revision == revision && status == .paused
    }
}

/// Dedicated preview audio engine for annual Recap stories.
///
/// Uses an isolated `AVPlayer` instance that never mutates `PlaybackController`'s decks,
/// queue, `NowPlaying`, or `ListeningClock` telemetry. When a preview snippet starts playing,
/// it pauses active main playback to avoid mixing and restores it on mute, metered fallback or dismiss unless the user
/// resumed main playback manually. Completely inert when `disabled` (e.g., `ScreenshotFixtures.active`).
@MainActor
final class RecapAudioPlayer {
    private enum Status {
        case idle
        case pending
        case playing
        case failed
    }

    private static let fadeInDuration: TimeInterval = 0.6
    private static let fadeOutDuration: TimeInterval = 0.4
    private static let resumeFadeDuration: TimeInterval = 0.2
    private static let defaultSnippetDuration: TimeInterval = 20.0
    private static let startOffsetRatio: Double = 0.35
    private static let fadeStepNanoseconds: UInt64 = 20_000_000

    private let library: LibraryRepository
    private let downloads: DownloadManager
    private let disabled: Bool
    private weak var mainPlayback: PlaybackController?

    private var ratio = RecapAudioPlayer.startOffsetRatio
    private var position: Double = 0
    private var player: AVPlayer?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    nonisolated(unsafe) private var endObserver: NSObjectProtocol?

    // Lazily created only if a non-downloaded remote YouTube preview is actually requested.
    private var remoteLoader: YouTubeResourceLoader?

    nonisolated(unsafe) private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "app.openfy.recap-audio.network", qos: .utility)
    private var isMeteredNetwork = false

    private var muted: Bool
    private var mainPause: RecapMainPause?
    private var currentTrackKey: String?
    private var currentSong: SongRecord?
    private var status: Status = .idle
    private var snippetStarted = false
    private var seekApplied = false
    private var isHoldPaused = false
    private var currentGain: Float = 0
    private var lastRequestedDuration: TimeInterval = 0
    private var snippetRemaining: TimeInterval = 0
    private var snippetStartedAt: TimeInterval = 0
    private var playToken: UInt64 = 0

    private var fadeTask: Task<Void, Never>?
    private var snippetTimerTask: Task<Void, Never>?

    init(
        library: LibraryRepository,
        downloads: DownloadManager,
        initialMuted: Bool,
        disabled: Bool,
        mainPlayback: PlaybackController
    ) {
        self.library = library
        self.downloads = downloads
        self.muted = initialMuted
        self.disabled = disabled
        self.mainPlayback = mainPlayback

        if !disabled {
            startNetworkMonitor()
        }
    }

    deinit {
        pathMonitor?.cancel()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    // MARK: - Public API

    func play(trackKey: String?, song: SongRecord?, durationSeconds: TimeInterval?, cue: Int? = nil, positionMs: Int? = nil) {
        guard !disabled else { return }

        ratio = Double(max(0, min(950, cue ?? 350))) / 1000
        position = Double(max(0, min(12000, positionMs ?? 0))) / 1000
        if cue == nil, let trackKey, trackKey == currentTrackKey, status == .pending || status == .playing {
            if let durationSeconds, durationSeconds > 0 {
                lastRequestedDuration = max(lastRequestedDuration, durationSeconds)
                if status == .pending {
                    snippetRemaining = max(snippetRemaining, Self.defaultSnippetDuration, durationSeconds)
                } else if snippetTimerTask != nil {
                    let elapsed = max(0, ProcessInfo.processInfo.systemUptime - snippetStartedAt)
                    let currentRem = max(0, snippetRemaining - elapsed)
                    if durationSeconds > currentRem {
                        if isHoldPaused {
                            snippetRemaining = durationSeconds
                        } else {
                            scheduleSnippetStop(token: playToken, delay: durationSeconds)
                        }
                    }
                } else if isHoldPaused {
                    snippetRemaining = max(snippetRemaining, durationSeconds)
                }
            }
            return
        }

        if trackKey == nil && currentTrackKey == nil && status == .idle {
            return
        }

        playToken &+= 1
        let token = playToken
        let wasPlaying = player != nil && status == .playing && !isHoldPaused
        currentTrackKey = trackKey
        currentSong = song
        isHoldPaused = false
        clearSnippetTimer()
        lastRequestedDuration = max(0, durationSeconds ?? 0)
        snippetRemaining = trackKey != nil ? max(Self.defaultSnippetDuration, lastRequestedDuration) : 0

        if wasPlaying {
            #if os(macOS)
            switchingTrack = true
            #endif
            fade(to: 0, duration: Self.fadeOutDuration) { [weak self] in
                guard let self, self.playToken == token else { return }
                self.clearSource()
                self.status = .idle
                if let trackKey, !self.muted {
                    self.startTrackPlayback(trackKey: trackKey, song: song, token: token)
                }
            }
            return
        }

        clearSource()
        status = .idle
        if let trackKey, !muted {
            startTrackPlayback(trackKey: trackKey, song: song, token: token)
        }
    }

    #if os(macOS)
    private var switchingTrack = false

    // Do not restart the main transport while the app is shutting down.
    func prepareForTermination() { mainPause = nil }

    func syncOutputVolume() {
        player?.volume = (muted || isHoldPaused) ? 0 : currentGain * (mainPlayback?.outputVolume ?? 1)
    }
    #endif

    func pause() {
        guard !disabled else { return }
        #if os(macOS)
        // Interrupting a fade must not resume the previous slide's item.
        if switchingTrack {
            clearSource()
            status = .idle
            isHoldPaused = currentTrackKey != nil
            return
        }
        #endif
        guard !isHoldPaused, currentTrackKey != nil, status != .idle else { return }
        isHoldPaused = true
        if snippetTimerTask != nil {
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - snippetStartedAt)
            snippetRemaining = max(0, snippetRemaining - elapsed)
            clearSnippetTimer()
        }
        setImmediateGain(0)
        player?.pause()
    }

    func resume() {
        guard !disabled else { return }
        guard isHoldPaused else { return }
        isHoldPaused = false
        guard let key = currentTrackKey else { return }
        if muted || (isMeteredNetwork && isRemoteActiveTrack()) { return }
        if status == .failed || player == nil || player?.currentItem == nil {
            if snippetRemaining <= 0 {
                snippetRemaining = max(Self.defaultSnippetDuration, lastRequestedDuration)
            }
            playToken &+= 1
            startTrackPlayback(trackKey: key, song: currentSong, token: playToken)
            return
        }
        guard (status == .pending || status == .playing), snippetRemaining > 0 else { return }
        #if os(macOS)
        syncOutputVolume()
        #else
        player?.volume = currentGain
        #endif
        player?.play()
    }

    func setMuted(_ nextMuted: Bool) {
        guard muted != nextMuted else { return }
        muted = nextMuted
        guard !disabled else { return }
        if muted {
            dropCurrentPlayback()
            return
        }
        guard let key = currentTrackKey else { return }
        if isHoldPaused || (isMeteredNetwork && isRemoteActiveTrack()) { return }
        if status == .idle || status == .failed {
            if snippetRemaining <= 0 {
                snippetRemaining = max(Self.defaultSnippetDuration, lastRequestedDuration)
            }
            playToken &+= 1
            startTrackPlayback(trackKey: key, song: currentSong, token: playToken)
        } else if status == .playing {
            fade(to: 1, duration: Self.resumeFadeDuration)
        }
    }

    func onMainPlayerStateChanged(_ mainPlaying: Bool) {
        guard !disabled else { return }
        // If the user resumes main playback while stories are open, yield immediately so audio never mixes.
        if mainPlaying {
            mainPause = nil
            if status == .pending || status == .playing {
                dropCurrentPlayback()
            }
        }
    }

    func stopAndRelease() {
        playToken &+= 1
        clearSnippetTimer()
        cancelFade()
        currentTrackKey = nil
        currentSong = nil
        status = .idle
        isHoldPaused = false

        clearObservers()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        remoteLoader?.close()
        remoteLoader = nil

        pathMonitor?.cancel()
        pathMonitor = nil

        restoreMainIfNeeded()
    }

    private func restoreMainIfNeeded() {
        guard let pause = mainPause else { return }
        mainPause = nil
        guard let mainPlayback, pause.canResume(
            songID: mainPlayback.current?.songId,
            revision: mainPlayback.pauseRevision,
            status: mainPlayback.status
        ) else { return }
        mainPlayback.play()
    }

    // MARK: - Network metering

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let metered = path.isExpensive || path.isConstrained
            Task { @MainActor [weak self] in
                self?.updateMeteredState(metered)
            }
        }
        pathMonitor = monitor
        monitor.start(queue: pathQueue)
    }

    private func updateMeteredState(_ nowMetered: Bool) {
        let wasMetered = isMeteredNetwork
        isMeteredNetwork = nowMetered
        if !wasMetered && nowMetered && isRemoteActiveTrack() {
            dropCurrentPlayback()
        }
    }

    private func isRemoteActiveTrack() -> Bool {
        if let song = currentSong {
            if song.isLocal { return false }
            if downloads.fileURL(forSongId: song.id) != nil { return false }
            return true
        }
        guard let key = currentTrackKey else { return false }
        if downloads.fileURL(forSongId: key) != nil { return false }
        return key.hasPrefix("youtube:")
    }

    // MARK: - AVPlayer management

    private func ensurePlayer() -> AVPlayer {
        if let player { return player }
        let engine = AVPlayer()
        engine.automaticallyWaitsToMinimizeStalling = true
        engine.volume = 0

        timeControlObservation = engine.observe(\.timeControlStatus, options: [.new]) { [weak self] avPlayer, _ in
            let state = avPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                self?.handleTimeControlStatus(state)
            }
        }

        player = engine
        return engine
    }

    private func ensureRemoteLoader() -> YouTubeResourceLoader {
        if let remoteLoader { return remoteLoader }
        let loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
        remoteLoader = loader
        return loader
    }

    private func resolveAsset(trackKey: String, song: SongRecord?) -> AVURLAsset? {
        if let song, song.isLocal {
            guard let localURL = library.localFileURL(for: song) else { return nil }
            return AVURLAsset(url: localURL)
        }

        let songId = song?.id ?? trackKey
        if let downloadedURL = downloads.fileURL(forSongId: songId) {
            return AVURLAsset(url: downloadedURL)
        }

        guard !isMeteredNetwork, NetworkReachability.shared.isOnline else { return nil }

        let videoId: String? = {
            if let vid = song?.videoId, !vid.isEmpty { return vid }
            if trackKey.hasPrefix("youtube:") {
                let raw = String(trackKey.dropFirst("youtube:".count))
                return raw.isEmpty ? nil : raw
            }
            return nil
        }()

        guard let videoId, let url = YouTubeResourceLoader.checkedURL(for: videoId) else { return nil }
        let loader = ensureRemoteLoader()
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return asset
    }

    func exportClip(key: String, song: SongRecord?, cue: Int, durationMs: Int) async throws -> Data {
        guard let asset = resolveAsset(trackKey: key, song: song) else {
            throw URLError(.fileDoesNotExist)
        }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw URLError(.cannotDecodeContentData) }
        let length = min(duration, Double(durationMs) / 1000)
        let start = min(max(0, duration - length), duration * Double(cue) / 1000)
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48000),
                                duration: CMTime(seconds: length, preferredTimescale: 48000))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        return try await Self.exportData(asset, to: url, range: range)
    }

    private nonisolated static func exportData(_ asset: AVURLAsset, to url: URL, range: CMTimeRange) async throws -> Data {
        defer { try? FileManager.default.removeItem(at: url) }
        try await RecapMovieExport.export(asset, to: url, type: .m4a, preset: AVAssetExportPresetAppleM4A, range: range)
        return try Data(contentsOf: url)
    }

    private func startTrackPlayback(trackKey: String, song: SongRecord?, token: UInt64) {
        guard !disabled, !muted else { return }
        guard let asset = resolveAsset(trackKey: trackKey, song: song) else {
            clearSource()
            status = .idle
            return
        }

        activateAudioSession()
        let engine = ensurePlayer()
        clearItemObservers()
        setImmediateGain(0)
        snippetStarted = false
        seekApplied = false
        status = .pending

        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 6

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            Task { @MainActor [weak self] in
                guard let self, self.playToken == token else { return }
                switch itemStatus {
                case .readyToPlay:
                    if let currentPlayer = self.player, let currentItem = currentPlayer.currentItem {
                        self.applyStartOffsetIfNeeded(engine: currentPlayer, item: currentItem)
                    }
                case .failed:
                    self.clearSnippetTimer()
                    self.status = .failed
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.playToken == token else { return }
                self.clearSnippetTimer()
                self.status = .idle
                self.snippetRemaining = 0
            }
        }

        engine.replaceCurrentItem(with: item)

        if let song, song.duration > 0 {
            let knownSeconds = Double(song.duration) / 1000.0
            let target = clampedStartOffset(for: knownSeconds)
            seekApplied = true
            if target > 0 {
                engine.seek(
                    to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600),
                    toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
                )
            }
        }

        engine.play()
    }

    private func applyStartOffsetIfNeeded(engine: AVPlayer, item: AVPlayerItem) {
        guard !seekApplied else { return }
        let seconds = item.duration.seconds
        guard seconds.isFinite, seconds > 0 else { return }
        seekApplied = true
        let target = clampedStartOffset(for: seconds)
        if target > 0 {
            engine.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600),
                toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
            )
        }
    }

    private func clampedStartOffset(for durationSeconds: Double) -> Double {
        let maxOffset = max(0, durationSeconds - lastRequestedDuration)
        return min(maxOffset, max(0, durationSeconds * ratio)) + position
    }

    private func handleTimeControlStatus(_ controlStatus: AVPlayer.TimeControlStatus) {
        guard controlStatus == .playing, player?.currentItem != nil,
              status == .playing || status == .pending else { return }
        if isHoldPaused || muted || disabled {
            player?.pause()
            return
        }
        status = .playing
        if mainPause == nil, let mainPlayback, mainPlayback.isPlaying, let song = mainPlayback.current {
            mainPlayback.pause()
            mainPause = RecapMainPause(songID: song.songId, revision: mainPlayback.pauseRevision)
        }
        let fadeDuration = snippetStarted ? Self.resumeFadeDuration : Self.fadeInDuration
        snippetStarted = true
        if !muted {
            fade(to: 1, duration: fadeDuration)
        }
        if snippetRemaining > 0 && snippetTimerTask == nil {
            scheduleSnippetStop(token: playToken, delay: snippetRemaining)
        }
    }

    private func activateAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Preview audio still attempts foreground playback even if session configuration fails.
        }
        #endif
    }

    // MARK: - Gain & timers

    private func cancelFade() {
        fadeTask?.cancel()
        fadeTask = nil
    }

    private func setImmediateGain(_ gain: Float) {
        cancelFade()
        let clamped = min(1, max(0, gain))
        currentGain = clamped
        #if os(macOS)
        syncOutputVolume()
        #else
        player?.volume = muted ? 0 : clamped
        #endif
    }

    private func fade(to target: Float, duration: TimeInterval, onDone: (() -> Void)? = nil) {
        cancelFade()
        let clamped = min(1, max(0, target))
        let from = currentGain
        if duration <= 0 || abs(clamped - from) < 0.005 {
            setImmediateGain(clamped)
            onDone?()
            return
        }
        fadeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let progress = Float(min(1, max(0, elapsed / duration)))
                let next = from + (clamped - from) * progress
                self.currentGain = next
                #if os(macOS)
                self.syncOutputVolume()
                #else
                self.player?.volume = self.muted ? 0 : next
                #endif
                if progress >= 1 { break }
                try? await Task.sleep(nanoseconds: Self.fadeStepNanoseconds)
            }
            guard !Task.isCancelled else { return }
            self.currentGain = clamped
            #if os(macOS)
            self.syncOutputVolume()
            #else
            self.player?.volume = self.muted ? 0 : clamped
            #endif
            onDone?()
        }
    }

    private func clearSnippetTimer() {
        snippetTimerTask?.cancel()
        snippetTimerTask = nil
    }

    private func scheduleSnippetStop(token: UInt64, delay: TimeInterval) {
        clearSnippetTimer()
        guard delay > 0 else { return }
        snippetStartedAt = ProcessInfo.processInfo.systemUptime
        snippetRemaining = delay
        let sleepNs = UInt64(max(0, delay) * 1_000_000_000)
        snippetTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: sleepNs)
            guard !Task.isCancelled, let self else { return }
            self.snippetTimerTask = nil
            guard token == self.playToken, !self.isHoldPaused, self.status == .playing else { return }
            self.snippetRemaining = 0
            self.fade(to: 0, duration: Self.fadeOutDuration) { [weak self] in
                guard let self, self.playToken == token else { return }
                self.player?.pause()
                self.status = .idle
            }
        }
    }

    private func clearItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    private func clearObservers() {
        clearItemObservers()
        timeControlObservation?.invalidate()
        timeControlObservation = nil
    }

    private func clearSource() {
        #if os(macOS)
        switchingTrack = false
        #endif
        clearSnippetTimer()
        cancelFade()
        clearItemObservers()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        currentGain = 0
        seekApplied = false
        snippetStarted = false
    }

    private func dropCurrentPlayback() {
        playToken &+= 1
        clearSource()
        status = .idle
        restoreMainIfNeeded()
    }
}
