import AVFoundation
import Combine
import Foundation
import Observation
import OSLog

/// SwiftUI tracks each value only where it is read. As `@Published` in the controller, every change
/// would redraw all the tabs and song rows that stay mounted under the player, freezing the mix.
@MainActor
@Observable
final class PlaybackClock {
    var position: Double = 0
    var status: PlaybackController.Status = .idle
    var duration: Double = 0
    var mixScene: MixSceneSnapshot?
    var isTransitionActive = false
    var queueRevision = 0
    var queue: [Track] = []
    var index = 0
    var queueEntryKeys: [String] = []
    var manualKeys: Set<String> = []
    var counterpart: Track?
    var hasCurrent = false
    var shuffleMode: ShuffleMode = .off
    var queueContext: String?
    var repeatMode: RepeatMode = .off
    var sleepTimerEnd: Date?
    var sleepAtTrackEnd = false
}

/// Tells one song whether it is the current one, so a song change redraws two rows and not the whole list.
@MainActor
@Observable
private final class SongMarker {
    var isCurrent = false
}

struct MixSceneSnapshot {
    let hostStart: Double
    let outgoing, incoming: Track
    let input: MixScene.DescribeInput
    var duration: Double { input.durationSec }
}

extension Track {
    private var catalogSeconds: Double? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        return duration
    }

    /// YouTube's fragmented MP4 can report an inflated item duration, even after readiness.
    /// Limit both decks on the media timeline so the normal end notification drives the queue.
    var playbackEndSeconds: Double? { isLocal ? nil : catalogSeconds }

    static let playbackEndMarginSeconds: Double = 1.5

    func playbackPosition(_ seconds: Double) -> Double {
        min(max(0, seconds), playbackEndSeconds ?? .infinity)
    }

    func playbackSeconds(itemSeconds: @autoclosure () -> Double?) -> Double {
        if let playbackEndSeconds { return playbackEndSeconds }
        if let seconds = itemSeconds(), seconds.isFinite, seconds > 0 { return seconds }
        return catalogSeconds ?? 0
    }
}

/// Persisted paused session: restored at launch without asking YouTube (as on Android).
struct PlaybackSession: Codable, Equatable {
    // The evaluator sees a linear timeline. Append one virtual slot when wrapping,
    // but always address the real entry for analysis, preloading and playback.
    static func mixTarget(after index: Int, count: Int, repeatMode: RepeatMode,
                          sleeping: Bool) -> (index: Int, timelineCount: Int)? {
        guard count > 1, repeatMode != .one,
              let target = nextIndex(after: index, count: count, repeatMode: repeatMode,
                                     sleepAtTrackEnd: sleeping) else { return nil }
        return (target, target == 0 ? count + 1 : count)
    }

    static func nextIndex(after index: Int, count: Int, repeatMode: RepeatMode = .off,
                          sleepAtTrackEnd: Bool = false) -> Int? {
        guard !sleepAtTrackEnd, index >= 0, index < count else { return nil }
        if repeatMode == .one { return index }
        if index + 1 < count { return index + 1 }
        return repeatMode == .all ? 0 : nil
    }

    var queue: [Track]
    var index: Int
    var position: Double
    var queueContext: String?
    var repeatMode: RepeatMode?
    var shuffleMode: ShuffleMode?
    var queueEntryKeys: [String]?
    var originalOrder: [String]?
    var manualKeys: [String]?
    /// Where the queue was started from, and the entries the user added to it one by one.
    var origin: ListeningContextWire?
    var addedKeys: [String]?

    init(
        queue: [Track],
        index: Int,
        position: Double,
        shuffleMode: ShuffleMode? = nil,
        queueEntryKeys: [String]? = nil,
        originalOrder: [String]? = nil,
        repeatMode: RepeatMode? = nil,
        queueContext: String? = nil,
        manualKeys: [String]? = nil,
        origin: ListeningContextWire? = nil,
        addedKeys: [String]? = nil
    ) {
        self.queue = queue
        self.index = index
        self.position = position
        self.shuffleMode = shuffleMode
        self.queueEntryKeys = queueEntryKeys
        self.originalOrder = originalOrder
        self.repeatMode = repeatMode
        self.queueContext = queueContext
        self.manualKeys = manualKeys
        self.origin = origin
        self.addedKeys = addedKeys
    }
}

struct PlaybackSessionStore {
    private static let writer = DispatchQueue(label: "app.openfy.queue-persistence", qos: .utility)
    // Explicitly seeded queues (including screenshot fixtures) are already
    // decoded. Cold launches read the persisted queue on the serial writer.
    private final class Seed: @unchecked Sendable {
        private let lock = NSLock()
        private var value: PlaybackSession?
        var session: PlaybackSession? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
        /// Last complete record on disk, with position zero. Confined to `writer`.
        var written: PlaybackSession?
    }
    private let seed = Seed()
    var initial: PlaybackSession? { seed.session }
    let defaults: UserDefaults
    let key: String

    init(defaults: UserDefaults = .standard, key: String = "openfy.playback.session.v1") {
        self.defaults = defaults
        self.key = key
    }

    func restore() async -> PlaybackSession? {
        await withCheckedContinuation { continuation in
            Self.writer.async { continuation.resume(returning: readSession()) }
        }
    }

    private func readSession() -> PlaybackSession? {
        guard let data = defaults.data(forKey: key),
              var session = try? JSONDecoder().decode(PlaybackSession.self, from: data),
              session.queue.indices.contains(session.index)
        else { return nil }
        if let position = defaults.object(forKey: positionKey) as? Double, position.isFinite { session.position = position }
        return session
    }

    func save(_ session: PlaybackSession?) {
        enqueue(session)
    }

    /// Serialize large queues away from remote commands and scene transitions.
    /// The serial writer preserves order across rapid skips, clears and restores.
    func enqueue(_ session: PlaybackSession?) {
        seed.session = session
        Self.writer.async { write(session) }
    }

    private var positionKey: String { key + ".position" }

    private func write(_ session: PlaybackSession?) {
        guard let session, !session.queue.isEmpty else {
            seed.written = nil
            defaults.removeObject(forKey: positionKey)
            defaults.removeObject(forKey: key)
            return
        }
        var record = session
        record.position = 0
        // While a song plays only its position changes. Do not encode a long queue again every ten seconds.
        if seed.written == record {
            defaults.set(session.position, forKey: positionKey)
            return
        }
        guard let data = try? JSONEncoder().encode(session) else { return }
        defaults.removeObject(forKey: positionKey)
        defaults.set(data, forKey: key)
        seed.written = record
    }
}

/// Dual-deck playback controller over two `AVPlayer` instances with crossfade, AutoMix beatmatch,
/// 3-state Smart Shuffle, lock screen controls, listening telemetry, and audio session rules.
@MainActor
final class PlaybackController: ObservableObject {
    enum Status: Equatable {
        case idle
        case loading
        case playing
        case paused
        case failed(String)
    }

    var queueRevision: Int { clock.queueRevision }
    private(set) var queue: [Track] {
        get { clock.queue }
        set {
            MixStallTrace.shared.event("set.queue")
            clock.queueRevision &+= 1
            clock.queue = newValue
            currentChanged()
        }
    }
    private(set) var index: Int {
        get { clock.index }
        set {
            guard clock.index != newValue else { return }
            MixStallTrace.shared.event("set.index")
            clock.queueRevision &+= 1
            clock.index = newValue
            currentChanged()
        }
    }
    /// Fires on subscription and after the queue, the index or a playback mode changes, for observers outside SwiftUI.
    let queueChanges = CurrentValueSubject<Void, Never>(())
    let socialChanges = PassthroughSubject<Void, Never>()
    private(set) var socialManual: UInt64 = 0
    private func manualControl() {
        socialManual &+= 1
        socialChanges.send(())
    }
    private var markers: [String: SongMarker] = [:]
    private var markedSongId: String?

    private func currentChanged() {
        let id = current?.songId
        if id != markedSongId {
            if let markedSongId { markers[markedSongId]?.isCurrent = false }
            if let id { markers[id]?.isCurrent = true }
            markedSongId = id
        }
        if clock.hasCurrent != (id != nil) { clock.hasCurrent = id != nil }
        queueChanges.send()
    }

    private func update<Value: Equatable>(_ path: ReferenceWritableKeyPath<PlaybackClock, Value>,
                                          _ value: Value, _ name: String) {
        guard clock[keyPath: path] != value else { return }
        MixStallTrace.shared.event("set.\(name)")
        clock[keyPath: path] = value
    }

    /// Prefer these two in lists: reading `current` there redraws every row when the song changes.
    func isCurrent(songId: String) -> Bool {
        if let marker = markers[songId] { return marker.isCurrent }
        let marker = SongMarker()
        marker.isCurrent = markedSongId == songId
        markers[songId] = marker
        return marker.isCurrent
    }

    func isPlaying(songId: String) -> Bool {
        isCurrent(songId: songId) && isPlaying
    }

    var hasCurrent: Bool { clock.hasCurrent }
    // Only views that render transport state should refresh on pause or resume.
    private(set) var status: Status {
        get { clock.status }
        set {
            guard clock.status != newValue else { return }
            clock.status = newValue
            socialChanges.send(())
            #if os(macOS)
            updateActivity()
            nowPlaying.setPlaybackState(newValue)
            #endif
        }
    }
    private(set) var pauseRevision: UInt64 = 0
    /// Seconds into the current track.
    private let clock = PlaybackClock()
    private(set) var position: Double {
        get { clock.position }
        set { if clock.position != newValue { clock.position = newValue } }
    }
    /// Shared timeline in seconds for progress, Now Playing, transitions and listening.
    private(set) var duration: Double {
        get { clock.duration }
        set { if clock.duration != newValue { clock.duration = newValue } }
    }
    /// 3-state shuffle mode (`off` -> `shuffle` -> `smart`).
    private(set) var shuffleMode: ShuffleMode {
        get { clock.shuffleMode }
        set {
            guard clock.shuffleMode != newValue else { return }
            clock.queueRevision &+= 1
            update(\.shuffleMode, newValue, "shuffleMode")
            queueChanges.send()
        }
    }
    private(set) var queueContext: String? {
        get { clock.queueContext }
        set { update(\.queueContext, newValue, "queueContext") }
    }
    private(set) var repeatMode: RepeatMode {
        get { clock.repeatMode }
        set {
            guard clock.repeatMode != newValue else { return }
            clock.queueRevision &+= 1
            update(\.repeatMode, newValue, "repeatMode")
            queueChanges.send()
        }
    }
    private(set) var sleepTimerEnd: Date? {
        get { clock.sleepTimerEnd }
        set { update(\.sleepTimerEnd, newValue, "sleepTimerEnd") }
    }
    private(set) var sleepAtTrackEnd: Bool {
        get { clock.sleepAtTrackEnd }
        set { update(\.sleepAtTrackEnd, newValue, "sleepAtTrackEnd") }
    }
    private var sleepTask: Task<Void, Never>?
    private var isFadingToSleep = false
    /// When the current song started by itself, by a mix or by loading it.
    private var handoffHost: Double?
    private var handoffResume: Task<Void, Never>?
    var mixScene: MixSceneSnapshot? { clock.mixScene }
    var isTransitionActive: Bool { clock.isTransitionActive }

    /// Internal so tests can check that a mix does not invalidate every view observing the controller.
    func publishMix(_ scene: MixSceneSnapshot?, active: Bool) {
        if clock.mixScene != nil || scene != nil { clock.mixScene = scene }
        if clock.isTransitionActive != active { clock.isTransitionActive = active }
    }

    var transitionLabel: String {
        activeTransition?.plan.kind == .beatmatch ? "AutoMix" : "Fundido"
    }

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var isPlaying: Bool { status == .playing || status == .loading }

    // The queue, history, favorites and lyrics retain the song identity. Only the
    // active asset, duration, effects and transport use the selected recording.
    private let musicVideo: MusicVideoPlayer?
    private var counterpart: Track? {
        get { clock.counterpart }
        set { update(\.counterpart, newValue, "counterpart") }
    }
    func sceneClock() -> (position: Double, playing: Bool, bands: WordPulse) {
        let time = activeDeck.currentTime().seconds
        let running = status == .playing && !needsItem && activeDeck.timeControlStatus == .playing && time.isFinite
        guard running else { return (max(0, position), false, .zero) }
        let bands = AudioEffects.shared.sceneBands(of: activeDeck.currentItem, at: time)
        return (max(0, audibleTrack?.playbackPosition(time) ?? time), true, bands)
    }

    var audibleTrack: Track? { counterpart ?? current }
    var songPosition: Double {
        guard counterpart != nil else { return position }
        return MusicVideoSync.mapPosition(position, from: duration, to: current?.duration)
    }

    /// Read the real audio clock, not the half-second UI samples. A pending replacement
    /// must never drive an image from the previous item.
    func videoClock(for id: String) -> (position: Double, playing: Bool, rate: Float)? {
        guard audibleTrack?.videoId == id, musicVideo?.clipID == id else { return nil }
        // A paused seek has a defined target even before AVFoundation finishes
        // opening the new item. Pausing during indexed preparation can cancel
        // that item entirely until play() resumes. Never wait on it to draw a still.
        if status == .paused || ScreenshotFixtures.active { return (position, false, 1) }
        guard !needsItem, let item = activeDeck.currentItem, item.status == .readyToPlay else { return nil }
        let playing = status == .playing && activeDeck.timeControlStatus == .playing
        let time = activeDeck.currentTime().seconds
        return (playing && time.isFinite ? time : position, playing, playing ? activeDeck.rate : 1)
    }

    // Explicit skips bypass repeat-one. Only natural completion loops the current song.
    private var nextIndex: Int? {
        PlaybackSession.nextIndex(after: index, count: queue.count, repeatMode: repeatMode == .all ? .all : .off)
    }
    private var mixTarget: (index: Int, timelineCount: Int)? {
        PlaybackSession.mixTarget(after: index, count: queue.count, repeatMode: repeatMode,
                                  sleeping: shouldStopForSleep())
    }
    private func shouldStopForSleep(after delay: Double = 0) -> Bool {
        sleepAtTrackEnd || isFadingToSleep || MixTransitionEvaluator.shouldStopForSleep(
            remaining: sleepTimerEnd?.timeIntervalSinceNow, startDelay: delay)
    }

    // MARK: - Repeat-all rounds

    /// Repeat-all with shuffle plays a freshly shuffled round after the last song, never the same order again.
    private var reshufflesOnWrap: Bool { repeatMode == .all && shuffleMode != .off && queue.count > 1 }

    /// The round shown in the queue is the one transport adopts, so it stays put until the queue or mode changes.
    private var nextRoundEntries: [QueueEntry] {
        if let cached = roundCache, cached.mode == shuffleMode, cached.keys == queueEntryKeys { return cached.entries }
        let round = SmartQueue.mixNextRound(
            entries: zip(queueEntryKeys, queue).map { QueueEntry(key: $0.0, track: $0.1) },
            mode: shuffleMode,
            entryKeyOf: \.key,
            analysisFor: { [mixStore] in mixStore.cachedAnalysis(songId: $0.track.songId, videoId: $0.track.videoId) }
        )
        roundCache = (queueEntryKeys, shuffleMode, round)
        return round
    }

    /// What repeat-all plays after the current round: the reshuffled one, or the same queue in order.
    var nextRound: [QueueItem] {
        guard repeatMode == .all else { return [] }
        let entries = reshufflesOnWrap ? nextRoundEntries : zip(queueEntryKeys, queue).map { QueueEntry(key: $0.0, track: $0.1) }
        return entries.map { QueueItem(id: $0.key, track: $0.track) }
    }

    func jumpToNextRound(_ offset: Int) {
        guard repeatMode == .all, queue.indices.contains(offset) else { return }
        shuffleTask?.cancel()
        load(index: offset, from: 0, autoplay: true, adopting: reshufflesOnWrap ? nextRoundEntries : nil)
    }

    private func wrapRound(for target: Int) -> [QueueEntry]? {
        reshufflesOnWrap && target == 0 && index == queue.count - 1 ? nextRoundEntries : nil
    }

    private func upcomingEntry(_ target: Int) -> QueueEntry? {
        if let round = wrapRound(for: target) { return round.first }
        guard queue.indices.contains(target), queueEntryKeys.indices.contains(target) else { return nil }
        return QueueEntry(key: queueEntryKeys[target], track: queue[target])
    }

    private func adopt(_ round: [QueueEntry]?) {
        guard let round else { return }
        shuffleTask?.cancel()
        queue = round.map(\.track)
        queueEntryKeys = round.map(\.key)
        roundCache = nil
    }

    private func canStartStandby(after delay: Double = 0) -> Bool {
        guard let target = mixIndex, target == preloadedIndex,
              let entry = upcomingEntry(target), entry.key == preloadedEntryID else { return false }
        return !shouldStopForSleep(after: delay)
    }

    private var mixIndex: Int? { mixTarget?.index }
    var hasNext: Bool { nextIndex != nil }
    var hasPrevious: Bool { index > 0 }

    // Dual-deck AVPlayer instances (swapped when a transition begins, matching Android).
    private let deckA = AVPlayer()
    private let deckB = AVPlayer()
    private(set) var activeDeck: AVPlayer
    private var standbyDeck: AVPlayer
    private var fadingOutDeck: AVPlayer?

    private let loader: YouTubeResourceLoader
    private let library: LibraryRepository?
    private let downloads: DownloadManager?
    private let store: PlaybackSessionStore
    let mixSettings: MixSettings
    let mixStore: MixStore
    /// Real length in seconds, by song, of those whose catalog gives none or twice as much.
    private var indexedLengths: [String: Double] = [:]
    private let analysisScheduler: MixAnalysisScheduler
    private let audioSession = SystemAudioRoute()
    @Published private(set) var volume: Float = 1
    @Published private(set) var isMuted = false
    var outputVolume: Float { isMuted ? 0 : volume }
    private var gainA: Float = 1
    private var gainB: Float = 1

    func setVolume(_ value: Float) {
        #if os(macOS)
        guard value.isFinite else { return }
        volume = min(1, max(0, value))
        store.defaults.set(volume, forKey: "openfy.player.volume")
        applyVolume()
        #endif
    }

    func setMuted(_ muted: Bool) {
        #if os(macOS)
        isMuted = muted
        store.defaults.set(muted, forKey: "openfy.player.muted")
        applyVolume()
        #endif
    }

    // Keep the mix envelope independent of the final fader, even at zero.
    private func setGain(_ gain: Float, on deck: AVPlayer) {
        if deck === deckA { gainA = gain } else { gainB = gain }
        deck.volume = gain * outputVolume
    }

    private func applyVolume() {
        deckA.volume = gainA * outputVolume
        deckB.volume = gainB * outputVolume
        musicVideo?.renderer?.applyVolume(outputVolume)
    }

    #if os(macOS)
    private var activity: NSObjectProtocol?
    var hasPlaybackActivity: Bool { activity != nil }

    private func updateActivity() {
        if status == .playing {
            if activity == nil {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep], reason: "Audio playback")
            }
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
    #endif

    private var recognitionRevision: UInt64 = 0

    func pauseForRecognition() -> (() -> Void)? {
        guard isPlaying, let id = current?.songId else { return nil }
        pause()
        let revision = recognitionRevision
        return { [weak self] in
            guard let self, self.current?.songId == id, self.status == .paused,
                  self.recognitionRevision == revision else { return }
            self.play()
        }
    }

    #if os(iOS)
    func beginRecognition() throws { try audioSession.beginRecognition() }
    func endRecognition() { audioSession.endRecognition() }
    #endif
    private let nowPlaying = NowPlaying()
    private let audioLog = Logger(subsystem: "app.openfy.ios", category: "Playback")
    private var requestedAt: Double?
    private var upcomingFile: AVURLAsset?
    private var upcomingFileTask: Task<Void, Never>?
    private var upcomingVideoTask: Task<Void, Never>?
    private var analysisWarmTask: Task<Void, Never>?
    private var lengthTasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    private var activeItemObservation: NSKeyValueObservation?
    private var standbyItemObservation: NSKeyValueObservation?
    private var controlObservationA: NSKeyValueObservation?
    private var controlObservationB: NSKeyValueObservation?
    private var activeEndObserver: NSObjectProtocol?
    private var failedEndObserver: NSObjectProtocol?
    private var fadingOutEndObserver: NSObjectProtocol?
    nonisolated(unsafe) private var timeObserverA: Any?
    nonisolated(unsafe) private var timeObserverB: Any?
    private var cancellables: Set<AnyCancellable> = []

    private var resumeAfterInterruption = false
    private var lastSaved = Date.distantPast
    /// True while the restored session waits for the first play to create its player item.
    private var needsItem = false

    // Queue order tracking for 3-state Shuffle / Smart Shuffle.
    private(set) var queueEntryKeys: [String] {
        get { clock.queueEntryKeys }
        set { update(\.queueEntryKeys, newValue, "queueEntryKeys") }
    }
    private var originalOrder: [String] = []
    private var manualKeys: Set<String> {
        get { clock.manualKeys }
        set { update(\.manualKeys, newValue, "manualKeys") }
    }
    private var origin: ListeningContextWire?
    private var addedKeys: Set<String> = []
    private var queueRecovery = QueueRecovery()
    private var recoveryTask: Task<Void, Never>?
    private var confirmTask: Task<Void, Never>?
    private var recoveryNotice: RecoveryNotice?
    private var roundCache: (keys: [String], mode: ShuffleMode, entries: [QueueEntry])?
    private var shuffleTask: Task<Void, Never>?

    // Preload & active overlap state.
    private var preloadedKey: String?
    private var preloadedPlan: TransitionPlan?
    private var endingListener = EndingListener()
    private var preloadedEntryID: String?
    private var preloadedIndex: Int?
    private var preloadedTrack: Track?
    private var isStandbyReady = false
    private var failedPreloadKey: String?
    private var transitionTask: Task<Void, Never>?
    private var activeTransition: ActiveTransition?
    private var preparationTask: Task<Void, Never>?
    private var handoffTask: Task<Void, Never>?
    /// A beatmatched song still playing at the transition tempo, and when to return it to its own.
    private var tempoReset: (dueHost: Double, attempts: Int)?
    private var tempoTask: Task<Void, Never>?
    private var isTempoFading = false
    private var indexedOrigin: IndexedAudioOrigin?
    private var playTask: Task<Void, Never>?
    private(set) var waitingForVideo = false
    private var scheduledStart: (host: Double, hold: Double)?
    private var transitionMetadata: [String: TransitionTrackInput] = [:]

    private static var hostSeconds: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private struct ActiveTransition {
        let plan: TransitionPlan
        let effectiveDurationSec: Double
        let outgoingDeck: AVPlayer
        let incomingDeck: AVPlayer
        let hostStart: Double
    }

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
        store: PlaybackSessionStore = PlaybackSessionStore(),
        mixSettings: MixSettings? = nil,
        mixStore: MixStore = MixStore(),
        musicVideo: MusicVideoPlayer? = nil
    ) {
        self.loader = loader
        self.musicVideo = musicVideo
        self.library = library
        self.downloads = downloads
        self.store = store
        // Built here, not as a default argument: defaults are evaluated outside the main actor.
        let mixSettings = mixSettings ?? MixSettings()
        self.mixSettings = mixSettings
        self.mixStore = mixStore
        self.activeDeck = deckA
        self.standbyDeck = deckB
        self.analysisScheduler = MixAnalysisScheduler(store: mixStore, loader: loader)
        self.shuffleMode = mixSettings.shuffleMode

        deckA.automaticallyWaitsToMinimizeStalling = true
        deckB.automaticallyWaitsToMinimizeStalling = true
        #if os(iOS)
        deckA.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        deckB.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #endif

        #if os(macOS)
        if let stored = store.defaults.object(forKey: "openfy.player.volume") as? NSNumber, stored.floatValue.isFinite {
            volume = min(1, max(0, stored.floatValue))
        }
        isMuted = store.defaults.bool(forKey: "openfy.player.muted")
        applyVolume()
        #endif

        if let initial = store.initial {
            restoreSession(initial)
        } else {
            let revision = queueRevision
            restoreTask = Task { [weak self] in
                let session = await store.restore()
                guard let self, !Task.isCancelled else { return }
                self.restoreTask = nil
                guard let session, self.queueRevision == revision, self.queue.isEmpty else { return }
                self.restoreSession(session)
                self.refreshNowPlaying()
            }
        }

        musicVideo?.bind(self)
        audioSession.onEvent = { [weak self] event in self?.handle(event) }
        nowPlaying.configure(.init(
            play: { [weak self] in MainActor.assumeIsolated { self?.play() } },
            pause: { [weak self] in MainActor.assumeIsolated { self?.pause() } },
            toggle: { [weak self] in MainActor.assumeIsolated { self?.togglePlayPause() } },
            next: { [weak self] in MainActor.assumeIsolated { self?.next() } },
            previous: { [weak self] in MainActor.assumeIsolated { self?.previous() } },
            seek: { [weak self] seconds in MainActor.assumeIsolated { self?.seek(to: seconds) } },
            shuffle: { [weak self] type in
                guard let self, self.current != nil else { return }
                let mode = self.shuffleMode.applying(type)
                if self.shuffleMode != mode { self.setShuffleMode(mode) }
            },
            setRepeat: { [weak self] mode in
                guard let self, self.current != nil else { return }
                self.setRepeatMode(mode)
            }
        ), library: library)

        controlObservationA = deckA.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let control = player.timeControlStatus
            Task { @MainActor in self?.apply(control, from: player) }
        }
        controlObservationB = deckB.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let control = player.timeControlStatus
            Task { @MainActor in self?.apply(control, from: player) }
        }

        // Why the system stopped a song that had just taken over: 1 asked by the app, 2 failed, 3 audio session,
        // 4 background.
        for deck in [deckA, deckB] {
            NotificationCenter.default.publisher(for: AVPlayer.rateDidChangeNotification, object: deck)
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak deck] notification in
                    let reason = notification.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason
                    let code = switch reason {
                    case .some(.setRateCalled): 1
                    case .some(.setRateFailed): 2
                    case .some(.audioSessionInterrupted): 3
                    case .some(.appBackgrounded): 4
                    default: 0
                    }
                    MainActor.assumeIsolated {
                        guard let self, let deck, deck === self.activeDeck, deck.rate == 0,
                              let host = self.handoffHost, Self.hostSeconds - host < 10 else { return }
                        let failure = (deck.error ?? deck.currentItem?.error) as NSError?
                        DiagnosticsLog.info("Mixup", "handoff stopped code=\(code) "
                            + "elapsedMs=\(Int((Self.hostSeconds - host) * 1000)) "
                            + "ready=\(deck.currentItem?.isPlaybackLikelyToKeepUp ?? false) "
                            + "status=\(abs(failure?.code ?? 0))")
                    }
                }
                .store(in: &cancellables)
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverA = deckA.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tick(time, from: self.deckA)
            }
        }
        timeObserverB = deckB.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tick(time, from: self.deckB)
            }
        }

        analysisScheduler.onAnalysisReady = { [weak self] _, _ in
            self?.monitorTransition()
        }

        mixSettings.$transitionMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode in
                guard let self else { return }
                if mode == .off {
                    self.cancelTransitionAndPreload()
                    self.analysisScheduler.cancelStreamingAnalysis()
                    self.monitorTransition()
                } else {
                    self.scheduleUpcomingAnalysis()
                    self.monitorTransition()
                }
            }
            .store(in: &cancellables)

        mixSettings.$smartDuration
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleUpcomingAnalysis()
                self.monitorTransition()
            }
            .store(in: &cancellables)

        mixSettings.$analyzeOnCellular
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.scheduleUpcomingAnalysis()
            }
            .store(in: &cancellables)

        refreshNowPlaying()
    }

    private var closed = false
    private var restoreTask: Task<Void, Never>?

    /// The app owns this controller, not a player window. Call only at shutdown.
    func close() {
        guard !closed else { return }
        closed = true
        restoreTask?.cancel()
        handoffResume?.cancel()
        handoffResume = nil
        cancelHandoff()
        pause()
        clearTimer()
        shuffleTask?.cancel()
        upcomingFileTask?.cancel()
        upcomingVideoTask?.cancel()
        analysisWarmTask?.cancel()
        for task in lengthTasks.values { task.cancel() }
        lengthTasks.removeAll()
        analysisScheduler.close()
        handoffFile = nil
        handoffStream = nil
        musicVideo?.close()
        indexedOrigin?.stop()
        indexedOrigin = nil
        activeItemObservation?.invalidate()
        standbyItemObservation?.invalidate()
        controlObservationA?.invalidate()
        controlObservationB?.invalidate()
        cancellables.removeAll()
        for token in [activeEndObserver, failedEndObserver, fadingOutEndObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(token)
        }
        activeEndObserver = nil
        failedEndObserver = nil
        fadingOutEndObserver = nil
        if let timeObserverA { deckA.removeTimeObserver(timeObserverA); self.timeObserverA = nil }
        if let timeObserverB { deckB.removeTimeObserver(timeObserverB); self.timeObserverB = nil }
        clearDeck(deckA)
        clearDeck(deckB)
        audioSession.onEvent = nil
        audioSession.deactivate()
        loader.close()
        nowPlaying.close()
        MixStallTrace.shared.stop()
    }

    deinit {
        restoreTask?.cancel()
        upcomingFileTask?.cancel()
        upcomingVideoTask?.cancel()
        analysisWarmTask?.cancel()
        for task in lengthTasks.values { task.cancel() }
        lengthTasks.removeAll()
        recoveryTask?.cancel()
        confirmTask?.cancel()
        shuffleTask?.cancel()
        transitionTask?.cancel()
        preparationTask?.cancel()
        handoffTask?.cancel()
        tempoTask?.cancel()
        playTask?.cancel()
        sleepTask?.cancel()
        #if os(macOS)
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        #endif
        if let activeEndObserver { NotificationCenter.default.removeObserver(activeEndObserver) }
        if let fadingOutEndObserver { NotificationCenter.default.removeObserver(fadingOutEndObserver) }
        if !closed {
            let route = audioSession
            let remote = nowPlaying
            let players = [deckA, deckB]
            let resourceLoader = loader
            Task { @MainActor in
                route.deactivate()
                remote.disconnect()
                resourceLoader.close()
                for player in players {
                    player.pause()
                    AudioEffects.shared.detach(player.currentItem)
                    player.replaceCurrentItem(with: nil)
                }
            }
        }
        indexedOrigin?.stop()
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        if let timeObserverA { deckA.removeTimeObserver(timeObserverA) }
        if let timeObserverB { deckB.removeTimeObserver(timeObserverB) }
    }

    // MARK: - Openfy Link

    private struct PendingHandoff {
        let token: UUID
        let offer: PlaybackHandoff
        let recording: Track
        let item: AVPlayerItem
        var ready = false
    }

    private var pendingHandoff: PendingHandoff?
    private var offerToken: UUID?
    private var inheritedMs: Int64 = 0
    private var inheritedQualified = false

    private func restoreSession(_ session: PlaybackSession) {
        guard session.queue.indices.contains(session.index) else { return }
        let keys: [String]
        if let saved = session.queueEntryKeys, saved.count == session.queue.count, Set(saved).count == saved.count {
            keys = saved
        } else {
            keys = Self.makeEntryKeys(count: session.queue.count)
        }
        queueEntryKeys = keys
        if let saved = session.originalOrder, saved.count == keys.count, Set(saved) == Set(keys) {
            originalOrder = saved
        } else {
            originalOrder = keys
        }
        manualKeys = Set(session.manualKeys ?? []).intersection(keys)
        addedKeys = Set(session.addedKeys ?? []).intersection(keys)
        origin = session.origin
        queueContext = session.queueContext
        repeatMode = session.repeatMode ?? .off
        if let mode = session.shuffleMode { applyQueueMode(mode) }
        roundCache = nil
        queue = session.queue
        index = session.index
        let song = session.queue[session.index]
        position = song.playbackPosition(session.position)
        duration = song.playbackSeconds(itemSeconds: nil)
        status = .paused
        needsItem = true
    }

    private func sessionSnapshot(at seconds: Double) -> PlaybackSession {
        PlaybackSession(queue: queue, index: index, position: seconds, shuffleMode: shuffleMode,
                        queueEntryKeys: queueEntryKeys, originalOrder: originalOrder,
                        repeatMode: repeatMode, queueContext: queueContext,
                        manualKeys: manualKeys.isEmpty ? nil : manualKeys.sorted(), origin: origin,
                        addedKeys: addedKeys.isEmpty ? nil : addedKeys.sorted())
    }

    private func sampleCurrentTime() {
        guard status == .playing, !needsItem, let track = audibleTrack else { return }
        let now = activeDeck.currentTime().seconds
        if now.isFinite { position = track.playbackPosition(now) }
    }

    func handoffSnapshot() -> PlaybackHandoff {
        // A crossfade promotes the incoming deck before publishing its position.
        sampleCurrentTime()
        sampleListening(forceFlush: false)
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        var session = sessionSnapshot(at: songPosition)
        session.origin = session.origin?.handoffOrigin
        session.queue = queue.map { $0.handoffTrack(hash: $0.isLocal ? library?.songsById[$0.songId]?.hash : nil) }
        return PlaybackHandoff(id: UUID(), session: session, playing: isPlaying, sampledAtMs: stamp,
                               videoMode: musicVideo?.isEnabled == true,
                               sleepEndsAtMs: sleepTimerEnd.flatMap { Int64(exactly: ($0.timeIntervalSince1970 * 1000).rounded()) },
                               sleepAtTrackEnd: sleepAtTrackEnd, carriedMs: inheritedMs + listeningClock.listenedMs,
                               carriedQualified: inheritedQualified || listeningClock.qualified)
    }

    // The Link driver supplies local files that are still being transferred.
    // Only a locally resolved URL can be opened, never a path from the offer.
    var handoffFile: ((String) -> URL?)?
    // The phone driver owns authentication and the range loader for remote files.
    var handoffStream: ((String) -> AVURLAsset?)?

    private static func handoffPosition(_ seconds: Double, song: Track, recording: Track) -> Double {
        guard recording != song else { return song.playbackPosition(seconds) }
        return MusicVideoSync.mapPosition(seconds, from: song.duration, to: recording.duration)
    }

    func prepareHandoff(_ handoff: PlaybackHandoff) async throws {
        cancelHandoff()
        guard !closed, handoff.isValid else { throw URLError(.cannotDecodeContentData) }
        let token = UUID()
        offerToken = token
        var offer = handoff
        var byHash: [String: SongRecord] = [:]
        if handoff.session.queue.contains(where: \.isLocal), let library {
            for record in library.songs where record.isLocal {
                if let hash = record.hash { byHash["portable:" + hash.lowercased()] = record }
            }
        }
        offer.session.queue = handoff.session.queue.map { track in
            if track.isLocal, let local = byHash[track.songId] { return local.track ?? track.handoffTrack() }
            return track.handoffTrack()
        }
        let song = offer.session.queue[offer.session.index]
        do {
            if offer.videoMode { await musicVideo?.resolve(song) }
            try Task.checkCancellation()
            guard offerToken == token else { throw CancellationError() }
            let match = offer.videoMode ? musicVideo?.preparedMatch(for: song) : nil
            let recording = song.counterpartRecording(match) ?? song
            guard (recording.isLocal || ListeningEntryCodec.isValidYouTubeVideoId(recording.videoId)),
                  let asset = makeAsset(for: recording) else { throw URLError(.resourceUnavailable) }
            // Reserve the existing spare deck. Never take the live item away
            // from the destination just because another peer made an offer.
            cancelTransitionAndPreload()
            offerToken = token
            let deck = standbyDeck
            let item = makeItem(asset: asset, track: recording, buffer: 4)
            pendingHandoff = PendingHandoff(token: token, offer: offer, recording: recording, item: item)
            setGain(0, on: deck)
            deck.replaceCurrentItem(with: item)
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            await AudioEffects.shared.preparation(for: item)?.value
            while item.status != .readyToPlay || deck.status != .readyToPlay {
                try Task.checkCancellation()
                guard pendingHandoff?.token == token, deck.currentItem === item else { throw CancellationError() }
                guard item.status != .failed, deck.status != .failed else { throw URLError(.cannotDecodeRawData) }
                guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled, pendingHandoff?.token == token, deck.currentItem === item else { throw CancellationError() }
            let start = Self.handoffPosition(offer.session.position, song: song, recording: recording)
            let cue = CMTime(seconds: start, preferredTimescale: 600)
            guard await deck.seek(to: cue, toleranceBefore: .zero, toleranceAfter: .zero),
                  !Task.isCancelled, pendingHandoff?.token == token, deck.currentItem === item,
                  deck.rate == 0, await deck.preroll(atRate: 1),
                  !Task.isCancelled, pendingHandoff?.token == token, deck.currentItem === item else {
                throw URLError(.cannotLoadFromNetwork)
            }
            pendingHandoff?.ready = true
        } catch {
            if offerToken == token { cancelHandoff() }
            throw error
        }
    }

    func commitHandoff(position seconds: Double, playing: Bool) async throws {
        guard !closed, let pending = pendingHandoff, pending.ready else { throw URLError(.resourceUnavailable) }
        let offer = pending.offer
        let deck = standbyDeck
        let item = pending.item
        let token = pending.token
        var committed = false
        defer { if !committed, offerToken == token { cancelHandoff() } }
        guard seconds.isFinite, (0...86_400).contains(seconds), deck.currentItem === item else {
            throw URLError(.cannotDecodeContentData)
        }
        pendingHandoff?.ready = false
        let song = offer.session.queue[offer.session.index]
        let target = Self.handoffPosition(seconds, song: song, recording: pending.recording)
        let started = Self.hostSeconds
        let cue = CMTime(seconds: target, preferredTimescale: 600)
        guard await deck.seek(to: cue, toleranceBefore: .zero, toleranceAfter: .zero),
              !Task.isCancelled, pendingHandoff?.token == token, deck.currentItem === item else { throw CancellationError() }
        let end = offer.sleepEndsAtMs.map { Date(timeIntervalSince1970: Double($0) / 1000) }
        var expired = end.map { $0 <= Date() } ?? false
        var shouldPlay = playing && !expired
        if shouldPlay {
            audioSession.activate()
            // Correct only local preparation latency. Link already applied the clock offset.
            deck.automaticallyWaitsToMinimizeStalling = false
            let adjusted = pending.recording.playbackPosition(target + Self.hostSeconds - started)
            deck.setRate(1, time: CMTime(seconds: adjusted, preferredTimescale: 600),
                         atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
            // A scheduled rate alone does not establish that the destination clock started.
            while true {
                try Task.checkCancellation()
                guard pendingHandoff?.token == token, deck.currentItem === item else { throw CancellationError() }
                guard Self.hostSeconds - started < 4, item.status != .failed else { throw URLError(.timedOut) }
                let current = deck.currentTime().seconds
                if deck.timeControlStatus == .playing, current.isFinite, current > adjusted { break }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        guard !Task.isCancelled, pendingHandoff?.token == token, deck.currentItem === item,
              item.status == .readyToPlay else { throw CancellationError() }
        if let end, end <= Date() {
            expired = true
            shouldPlay = false
            deck.pause()
        }
        pendingHandoff = nil
        offerToken = nil
        restoreTask?.cancel()
        restoreTask = nil
        sampleCurrentTime()
        flushListening()
        clearTimer()
        cancelRecovery()
        playTask?.cancel()
        shuffleTask?.cancel()
        waitingForVideo = false
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        failedEndObserver = nil
        activeItemObservation?.invalidate()
        clearDeck(activeDeck)
        indexedOrigin?.stop()
        indexedOrigin = nil
        standbyDeck = activeDeck
        activeDeck = deck
        deck.automaticallyWaitsToMinimizeStalling = true
        queueRecovery.newQueue()
        restoreSession(offer.session)
        musicVideo?.startQueue(videoMode: offer.videoMode)
        _ = musicVideo?.select(song)
        counterpart = pending.recording == song ? nil : pending.recording
        needsItem = false
        let time = deck.currentTime().seconds
        position = shouldPlay && time.isFinite ? pending.recording.playbackPosition(time) : target
        duration = playbackSeconds(for: pending.recording, item: item)
        observeActiveItem(item, track: pending.recording)
        resetListening(for: song, carriedMs: offer.carriedMs, carriedQualified: offer.carriedQualified)
        if !expired, let end {
            sleepTimerEnd = end
            sleepTask = SleepTimer.schedule(until: end) { [weak self] in self?.fadeToSleep() }
        }
        sleepAtTrackEnd = offer.sleepAtTrackEnd
        setGain(1, on: deck)
        status = shouldPlay ? .playing : .paused
        sampleListening(forceFlush: false)
        refreshQueue()
        committed = true
    }

    func cancelHandoff() {
        offerToken = nil
        guard let pending = pendingHandoff else { return }
        pendingHandoff = nil
        if standbyDeck.currentItem === pending.item {
            pending.item.cancelPendingSeeks()
            clearDeck(standbyDeck)
        }
    }

    func releaseForHandoff() {
        sampleCurrentTime()
        pause()
        clearTimer()
        activeSession = nil
        listeningClock.reset()
        inheritedMs = 0
        inheritedQualified = false
    }

    // MARK: - Commands

    /// Set by Openfy Link: a song chosen while controlling the other device plays there. Returns whether it was sent.
    var forward: (([RemoteCommand]) -> Bool)?

    /// Runs `body` on this device even if another one is selected (CarPlay and orders received from the other device).
    func locally(_ body: () -> Void) {
        let saved = forward
        forward = nil
        body()
        forward = saved
    }

    private func forwards(_ tracks: [Track], startAt: Int, then extra: [RemoteCommand] = []) -> Bool {
        guard let forward else { return false }
        let first = max(0, min(startAt, tracks.count - LinkLimits.queue))
        let window = Array(tracks[first...].prefix(LinkLimits.queue))
        return forward([.playTracks(window, startAt: startAt - first)] + extra)
    }

    /// Replaces the queue and starts `tracks[startAt]`.
    func play(_ tracks: [Track], startAt: Int = 0) {
        play(tracks, startAt: startAt, context: nil)
    }

    func play(_ tracks: [Track], startAt: Int = 0, context: String?, origin: RecentContext? = nil) {
        guard tracks.indices.contains(startAt) else { return }
        if forwards(tracks, startAt: startAt) { return }
        manualControl()
        flushListening()
        self.origin = origin?.listening
        queueContext = context
        applyQueueMode(.off)
        replaceQueue(tracks, startAt: startAt, shuffleFirst: false)
    }

    func playVideos(_ tracks: [Track], startAt: Int) {
        guard tracks.indices.contains(startAt) else { return }
        if forwards(tracks, startAt: startAt, then: [.video(true)]) { return }
        manualControl()
        flushListening()
        origin = nil
        queueContext = "Vídeos"
        applyQueueMode(.off)
        replaceQueue(tracks, startAt: startAt, shuffleFirst: false, videoMode: true)
    }

    func playShuffled(_ tracks: [Track]) {
        playShuffled(tracks, context: nil)
    }

    func playShuffled(_ tracks: [Track], context: String?, origin: RecentContext? = nil) {
        guard !tracks.isEmpty else { return }
        if forwards(tracks, startAt: Int.random(in: tracks.indices), then: [.shuffle(.shuffle)]) { return }
        manualControl()
        flushListening()
        self.origin = origin?.listening
        queueContext = context
        applyQueueMode(shuffleMode == .smart ? .smart : .shuffle)
        replaceQueue(tracks, startAt: 0, shuffleFirst: true)
    }

    /// A new queue sets its own order: normal playback turns shuffle off and shuffled playback keeps smart.
    private func applyQueueMode(_ mode: ShuffleMode) {
        guard mode != shuffleMode else { return }
        shuffleMode = mode
        mixSettings.setShuffleMode(mode)
    }

    func cycleRepeatMode() {
        setRepeatMode(repeatMode.next)
    }

    func setRepeatMode(_ mode: RepeatMode) {
        guard mode != repeatMode else { return }
        repeatMode = mode
        refreshQueue()
    }

    var upcoming: [QueueItem] {
        zip(queueEntryKeys.dropFirst(index + 1), queue.dropFirst(index + 1))
            .map { QueueItem(id: $0.0, track: $0.1) }
    }

    func addToQueue(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let playNext = store.defaults.string(forKey: "openfy.queuePlacement") == "next"
        let sent = Array(tracks.prefix(LinkLimits.queue))
        if forward?([playNext ? .queuePlayNext(sent) : .queueAdd(sent)]) == true { return }
        editQueue { $0.insert(tracks, playNext: playNext) }
    }

    func playNext(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        if forward?([.queuePlayNext(Array(tracks.prefix(LinkLimits.queue)))]) == true { return }
        editQueue { $0.insert(tracks, playNext: true) }
    }

    func moveUpcoming(fromOffsets: IndexSet, toOffset: Int) {
        editQueue { $0.moveUpcoming(fromOffsets: fromOffsets, toOffset: toOffset) }
    }

    func removeUpcoming(id: String) {
        editQueue { $0.removeUpcoming(id: id) }
    }

    func removeLocalSong(id: String) {
        let matches: (Track) -> Bool = { $0.isLocal && $0.songId == id }
        guard queue.contains(where: matches) else { return }
        shuffleTask?.cancel()
        let currentRemoved = queue.indices.contains(index) && matches(queue[index])
        let removedBefore = queue.prefix(max(0, index)).filter(matches).count
        var keptTracks: [Track] = []
        var keptKeys: [String] = []
        var removedKeys = Set<String>()
        for (offset, track) in queue.enumerated() {
            let key = queueEntryKeys.indices.contains(offset) ? queueEntryKeys[offset] : ""
            if matches(track) {
                removedKeys.insert(key)
            } else {
                keptTracks.append(track)
                keptKeys.append(key)
            }
        }
        queue = keptTracks
        queueEntryKeys = keptKeys
        manualKeys.subtract(removedKeys)
        addedKeys.subtract(removedKeys)
        originalOrder.removeAll { removedKeys.contains($0) }
        if queue.isEmpty {
            cancelPreloadOnly()
            clearDeck(activeDeck)
            clearDeck(standbyDeck)
            index = 0
            status = .idle
            position = 0
            duration = 0
            needsItem = false
            refreshQueue()
        } else if currentRemoved {
            cancelPreloadOnly()
            clearDeck(activeDeck)
            index = min(max(0, index - removedBefore), queue.count - 1)
            load(index: index, from: 0, autoplay: false)
        } else {
            index = max(0, index - removedBefore)
            refreshQueue()
        }
    }

    func jump(toEntry id: String) {
        guard let target = queueEntryKeys.firstIndex(of: id) else { return }
        manualControl()
        shuffleTask?.cancel()
        load(index: target, from: 0, autoplay: true)
    }

    private func editQueue(_ edit: (inout QueueState) -> Void) {
        var state = QueueState(queue: queue, keys: queueEntryKeys, originalOrder: originalOrder,
                               index: index, shuffleMode: shuffleMode, manual: manualKeys)
        edit(&state)
        let keys = state.entries.map(\.id)
        guard keys != queueEntryKeys else { return }
        shuffleTask?.cancel()
        let wasEmpty = queue.isEmpty
        addedKeys = addedKeys.intersection(keys).union(Set(keys).subtracting(queueEntryKeys))
        queueEntryKeys = keys
        originalOrder = state.originalOrder
        manualKeys = state.manual
        queue = state.entries.map(\.track)
        if wasEmpty, let track = current {
            needsItem = true
            status = .paused
            position = 0
            duration = track.playbackSeconds(itemSeconds: nil)
        }
        refreshQueue()
    }

    private func refreshQueue() {
        if let target = preloadedIndex,
           target != mixIndex || preloadedEntryID != upcomingEntry(target)?.key {
            cancelPreloadOnly()
        }
        failedPreloadKey = nil
        save(force: true)
        refreshNowPlaying()
        scheduleUpcomingAnalysis()
        monitorTransition()
    }

    func setSleepTimer(minutes: Int) {
        guard minutes > 0 else { cancelSleepTimer(); return }
        clearTimer()
        let end = SleepTimer.end(minutes: minutes)
        sleepTimerEnd = end
        if let scheduledStart, !canStartStandby(after: scheduledStart.host - Self.hostSeconds) {
            cancelPreloadOnly()
        }
        scheduleUpcomingAnalysis()
        monitorTransition()
        sleepTask = SleepTimer.schedule(until: end) { [weak self] in self?.fadeToSleep() }
    }

    func setSleepAtTrackEnd() {
        clearTimer()
        sleepAtTrackEnd = true
        cancelPreloadOnly()
        scheduleUpcomingAnalysis()
    }

    func cancelSleepTimer() {
        clearTimer()
        scheduleUpcomingAnalysis()
        monitorTransition()
    }

    private func clearTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        if isFadingToSleep { setGain(1, on: activeDeck) }
        isFadingToSleep = false
        sleepTimerEnd = nil
        sleepAtTrackEnd = false
    }

    private func fadeToSleep() {
        playTask?.cancel()
        cancelTransitionAndPreload()
        isFadingToSleep = true
        sleepTask = Task { [weak self] in
            for step in 1...SleepTimer.fadeSteps {
                do { try await Task.sleep(for: SleepTimer.fadeDuration / SleepTimer.fadeSteps) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.setGain(1 - Float(step) / Float(SleepTimer.fadeSteps), on: activeDeck)
            }
            self?.pause()
            self?.cancelSleepTimer()
        }
    }

    private func replaceQueue(_ tracks: [Track], startAt: Int, shuffleFirst: Bool, videoMode: Bool = false) {
        guard tracks.indices.contains(startAt) else { return }
        shuffleTask?.cancel()
        cancelTransitionAndPreload()
        flushListening()
        musicVideo?.startQueue(videoMode: videoMode)

        let keys = Self.makeEntryKeys(count: tracks.count)
        originalOrder = keys
        queueEntryKeys = keys
        manualKeys = []
        addedKeys = []
        queueRecovery.newQueue()
        queue = tracks

        if shuffleMode != .off && tracks.count > 1 {
            let paired = zip(keys, tracks).map { QueueEntry(key: $0.0, track: $0.1) }
            let reordered = SmartQueue.orderPending(
                entries: paired,
                index: shuffleFirst ? -1 : startAt,
                originalOrder: originalOrder,
                mode: shuffleMode,
                entryKeyOf: \.key,
                analysisFor: { [mixStore] entry in
                    mixStore.cachedAnalysis(songId: entry.track.songId, videoId: entry.track.videoId)
                }
            )
            queue = reordered.map(\.track)
            queueEntryKeys = reordered.map(\.key)
            if shuffleMode == .smart {
                refineSmartOrderAsync(expectedKeys: queueEntryKeys, anchorIndex: startAt)
            }
        }

        loader.retain(only: Set(queue.map(\.videoId).filter { !$0.isEmpty }))
        load(index: startAt, from: 0, autoplay: true)
    }

    func play() {
        recognitionRevision &+= 1
        guard !closed, current != nil else { return }
        if activeTransition != nil { return }
        if needsItem, let counterpart {
            loadRecording(counterpart, autoplay: true)
            return
        }
        if needsItem || activeDeck.currentItem == nil || status.isFailure {
            // An interrupted stream continues where it stopped.
            let start = status.isFailure && recoveryNotice == nil ? 0 : position
            if status.isFailure, let track = audibleTrack, !track.isLocal { loader.discard(track.videoId) }
            load(index: index, from: start, autoplay: true)
            return
        }
        audioSession.activate()
        playWhenPrepared()
    }

    private func playWhenPrepared() {
        playTask?.cancel()
        guard let item = activeDeck.currentItem else { return }
        guard let preparation = AudioEffects.shared.preparation(for: item) else {
            startPlayback(item)
            return
        }
        status = .loading
        playTask = Task { @MainActor [weak self] in
            await preparation.value
            guard !Task.isCancelled, let self, self.activeDeck.currentItem === item, !self.status.isFailure else { return }
            self.startPlayback(item)
        }
    }

    private func startPlayback(_ item: AVPlayerItem) {
        if waitingForVideo, let video = musicVideo, let id = video.clipID, audibleTrack?.videoId == id {
            playTask = Task { @MainActor [weak self, weak item] in
                var audioReady: ContinuousClock.Instant?
                var preroll: Task<Void, Never>?
                defer { preroll?.cancel() }
                while !Task.isCancelled {
                    guard let self, let item, self.activeDeck.currentItem === item, self.waitingForVideo,
                          !self.status.isFailure, item.status != .failed else { return }
                    if !video.expectsStage || video.clipID != id {
                        self.activeDeck.cancelPendingPrerolls()
                        self.waitingForVideo = false
                        self.startPlayback(item)
                        return
                    }
                    if item.status == .readyToPlay {
                        if audioReady == nil { audioReady = .now }
                        let deck = self.activeDeck
                        let rate = deck.defaultRate
                        if preroll == nil, deck.status == .readyToPlay, deck.rate == 0 {
                            preroll = Task { @MainActor [weak deck, weak item] in
                                guard !Task.isCancelled, let deck, let item, deck.currentItem === item,
                                      deck.status == .readyToPlay, deck.rate == 0 else { return }
                                _ = await deck.preroll(atRate: rate)
                            }
                        }
                        if let renderer = video.renderer, renderer.ready(for: id) {
                            self.waitingForVideo = false
                            deck.cancelPendingPrerolls()
                            renderer.beginTogether(id: id, audio: deck, rate: rate)
                            return
                        }
                        let limit = MusicVideoSync.startWaitMs(attached: video.renderer != nil)
                        if let audioReady, audioReady.duration(to: .now) >= .milliseconds(limit) {
                            deck.cancelPendingPrerolls()
                            self.waitingForVideo = false
                            self.startPlayback(item)
                            return
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(12))
                }
            }
            return
        }
        waitingForVideo = false
        if (item.asset as? AVURLAsset)?.url.isFileURL == true {
            activeDeck.playImmediately(atRate: activeDeck.defaultRate)
        } else {
            activeDeck.play()
        }
    }

    func pause() {
        recognitionRevision &+= 1
        pauseRevision &+= 1
        handoffHost = nil
        handoffResume?.cancel()
        handoffResume = nil
        if waitingForVideo { activeDeck.cancelPendingPrerolls() }
        waitingForVideo = false
        playTask?.cancel()
        cancelRecovery()
        sampleCurrentTime()
        sampleListening(forceFlush: true)
        resumeAfterInterruption = false
        cancelTransitionAndPreload()
        MixStallTrace.shared.measure("pause.deck") { activeDeck.pause() }
        if current != nil, !status.isFailure { status = .paused }
        save(force: true)
        refreshNowPlaying()
    }

    func togglePlayPause() {
        manualControl()
        isPlaying ? pause() : play()
    }

    func next() {
        guard let nextIndex else { return }
        manualControl()
        load(index: nextIndex, from: 0, autoplay: true, adopting: wrapRound(for: nextIndex))
    }

    /// Restarts the song after 3 s, otherwise goes to the previous one.
    func previous() {
        manualControl()
        cancelTransitionAndPreload()
        if position > 3 || !hasPrevious {
            seek(to: 0)
        } else {
            load(index: index - 1, from: 0, autoplay: true)
        }
    }

    /// The item that is moving to the position chosen last. Its samples from before the jump are discarded:
    /// the progress would go back to them for an instant.
    private weak var seekingItem: AVPlayerItem?
    private var seekRevision = 0

    func seek(to seconds: Double) {
        recognitionRevision &+= 1
        cancelTransitionAndPreload()
        if status == .playing {
            sampleListening(forceFlush: false)
        }
        listeningClock.rebase()
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        manualControl()
        if needsItem || activeDeck.currentItem == nil {
            save(force: true)
            refreshNowPlaying()
            return
        }
        seekRevision &+= 1
        let revision = seekRevision
        seekingItem = activeDeck.currentItem
        activeDeck.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            // Behind the samples that were already queued for the observer.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.seekRevision == revision else { return }
                    self.seekingItem = nil
                }
            }
        }
        refreshNowPlaying()
    }

    // MARK: - 3-state Shuffle & Smart Shuffle

    /// Cycles shuffle mode: `off` -> `shuffle` -> `smart` -> `off`, matching Android.
    func cycleShuffleMode() {
        setShuffleMode(MixAnalysis.nextShuffleMode(shuffleMode))
    }

    /// Applies an explicit `ShuffleMode`, reordering pending tracks strictly after `index`.
    func setShuffleMode(_ mode: ShuffleMode) {
        shuffleTask?.cancel()
        cancelTransitionAndPreload()
        shuffleMode = mode
        mixSettings.setShuffleMode(mode)
        nowPlaying.updateModes(shuffle: mode, repeatMode: repeatMode)

        guard queue.count > 1, index >= 0, index < queue.count - 1 else {
            save(force: true)
            return
        }

        if queueEntryKeys.count != queue.count {
            queueEntryKeys = Self.makeEntryKeys(count: queue.count)
            originalOrder = queueEntryKeys
        }

        let paired = zip(queueEntryKeys, queue).map { QueueEntry(key: $0.0, track: $0.1) }

        if mode != .smart {
            let reordered = SmartQueue.orderPending(
                entries: paired,
                index: index,
                originalOrder: originalOrder,
                mode: mode,
                entryKeyOf: \.key
            )
            queue = reordered.map(\.track)
            queueEntryKeys = reordered.map(\.key)
            refreshQueue()
            return
        }

        let snapshotKeys = queueEntryKeys
        let snapshotIndex = index
        let snapshotPaired = paired
        let snapshotOriginal = originalOrder
        let store = mixStore

        shuffleTask = Task { [weak self] in
            let songIds = snapshotPaired.map(\.track.songId)
            var videoIds: [String: String] = [:]
            for entry in snapshotPaired where !entry.track.videoId.isEmpty {
                videoIds[entry.track.songId] = entry.track.videoId
            }
            let analyses = await store.loadAnalyses(songIds: songIds, videoIdsBySongId: videoIds)
            guard !Task.isCancelled, let self else { return }
            guard self.shuffleMode == .smart,
                  self.index == snapshotIndex,
                  self.queueEntryKeys == snapshotKeys
            else { return }

            let reordered = SmartQueue.orderPending(
                entries: snapshotPaired,
                index: snapshotIndex,
                originalOrder: snapshotOriginal,
                mode: .smart,
                entryKeyOf: \.key,
                analysisFor: { analyses[$0.track.songId] }
            )
            self.queue = reordered.map(\.track)
            self.queueEntryKeys = reordered.map(\.key)
            self.refreshQueue()
        }
    }

    private func refineSmartOrderAsync(expectedKeys: [String], anchorIndex: Int) {
        let snapshotTracks = queue
        let snapshotOriginal = originalOrder
        let store = mixStore

        shuffleTask = Task { [weak self] in
            let songIds = snapshotTracks.map(\.songId)
            var videoIds: [String: String] = [:]
            for track in snapshotTracks where !track.videoId.isEmpty {
                videoIds[track.songId] = track.videoId
            }
            let analyses = await store.loadAnalyses(songIds: songIds, videoIdsBySongId: videoIds)
            guard !Task.isCancelled, let self, !analyses.isEmpty else { return }
            guard self.shuffleMode == .smart,
                  self.index == anchorIndex,
                  self.queueEntryKeys == expectedKeys
            else { return }

            let paired = zip(self.queueEntryKeys, self.queue).map { QueueEntry(key: $0.0, track: $0.1) }
            let reordered = SmartQueue.orderPending(
                entries: paired,
                index: anchorIndex,
                originalOrder: snapshotOriginal,
                mode: .smart,
                entryKeyOf: \.key,
                analysisFor: { analyses[$0.track.songId] }
            )
            self.queue = reordered.map(\.track)
            self.queueEntryKeys = reordered.map(\.key)
            self.refreshQueue()
        }
    }

    private struct QueueEntry {
        let key: String
        let track: Track
    }

    private static func makeEntryKeys(count: Int) -> [String] {
        (0..<count).map { _ in UUID().uuidString.lowercased() }
    }

    // MARK: - Items & Asset Resolution

    func downloadedPreviewURL(_ videoID: String) -> URL? {
        downloads?.readyURL(forSongId: "youtube:" + videoID)
    }

    private func localAudioURL(for track: Track) -> URL? {
        if track.isLocal {
            return library?.songsById[track.songId].flatMap { library?.localFileURL(for: $0) }
        }
        return downloads?.readyURL(forSongId: track.songId)
    }

    // Warm only the following file. No extra player, playback, or network stream.
    private func prepareUpcomingFile(_ url: URL?) {
        guard upcomingFile?.url != url else { return }
        upcomingFileTask?.cancel()
        upcomingFile = nil
        guard let url, url.isFileURL else { return }
        let asset = AVURLAsset(url: url)
        upcomingFile = asset
        upcomingFileTask = Task(priority: .utility) {
            _ = try? await asset.load(.isPlayable, .duration)
            guard !Task.isCancelled else { return }
            _ = try? await asset.loadTracks(withMediaType: .audio)
        }
    }

    private func makeAsset(for track: Track) -> AVURLAsset? {
        // Recheck the download before using the warmed asset. It may have been deleted.
        if let url = localAudioURL(for: track) {
            if let upcomingFile, upcomingFile.url == url { return upcomingFile }
            return AVURLAsset(url: url)
        }
        if let hash = track.portableHash {
            if let url = handoffFile?(hash), url.isFileURL { return AVURLAsset(url: url) }
            return handoffStream?(hash)
        }
        return streamAsset(for: track)
    }

    private func streamAsset(for track: Track) -> AVURLAsset? {
        guard !track.isLocal, let url = YouTubeResourceLoader.checkedURL(for: track.videoId) else { return nil }
        loader.beginPlayback(for: track.videoId)
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return asset
    }

    private func makeItem(asset: AVURLAsset, track: Track, buffer: Double) -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        if !asset.url.isFileURL { item.preferredForwardBufferDuration = buffer }
        item.audioTimePitchAlgorithm = .spectral
        if let end = track.playbackEndSeconds {
            // Catalog lengths are whole seconds; the margin keeps the real tail audible.
            item.forwardPlaybackEndTime = CMTime(seconds: end + Track.playbackEndMarginSeconds, preferredTimescale: 600)
        }
        measureLength(of: track, item: item, url: asset.url)
        if asset.url.host != "127.0.0.1" {
            AudioEffects.shared.attach(to: item, track: track,
                                       mixes: musicVideo?.isEnabled != true && mixSettings.transitionMode != .off)
        }
        return item
    }

    private func playbackSeconds(for track: Track, item: AVPlayerItem?) -> Double {
        indexedLengths[track.songId] ?? track.playbackSeconds(itemSeconds: item?.duration.seconds)
    }

    /// iOS can report twice the real length of YouTube audio, and a saved catalog length can carry the same mistake.
    /// The index at the start of the file gives the real one, which also ends the song on time.
    private func measureLength(of track: Track, item: AVPlayerItem, url: URL) {
        let catalog = track.playbackEndSeconds
        guard catalog == nil || url.isFileURL else { return }
        let stream = url.isFileURL || track.isLocal || track.videoId.isEmpty ? nil : loader.stream(for: track.videoId)
        let key = ObjectIdentifier(item)
        lengthTasks[key]?.cancel()
        lengthTasks[key] = Task(priority: .utility) { [weak self, weak item] in
            defer { if !Task.isCancelled { self?.lengthTasks[key] = nil } }
            let measured: Double?
            if let stream {
                var start = Data()
                try? await stream.read(from: 0, length: StreamMixAnalyzer.defaultInitSegmentBytes) { start.append($0) }
                measured = MixAnalysisScheduler.indexedDurationSec(start: start)
            } else if url.isFileURL {
                measured = await Task.detached { MixAnalysisScheduler.indexedDurationSec(of: url) }.value
            } else {
                measured = nil
            }
            guard !Task.isCancelled, let self, !self.closed, let item, let measured else { return }
            self.library?.correctLength(songId: track.songId, seconds: measured)
            guard catalog == nil || SongLength.isDoubled(catalog, known: measured) else { return }
            self.indexedLengths[track.songId] = measured
            item.forwardPlaybackEndTime = CMTime(seconds: measured, preferredTimescale: 600)
            if self.activeDeck.currentItem === item, self.audibleTrack == track { self.updateDuration(for: track, item: item) }
        }
    }

    private func updateDuration(for track: Track, item: AVPlayerItem) {
        let seconds = playbackSeconds(for: track, item: item)
        guard seconds > 0, seconds != duration else { return }
        duration = seconds
        refreshNowPlaying()
    }

    private func load(index newIndex: Int, from start: Double, autoplay: Bool, adopting round: [QueueEntry]? = nil) {
        guard queue.indices.contains(newIndex) else { return }
        cancelRecovery()
        cancelTransitionAndPreload()
        sampleListening(forceFlush: true)
        if newIndex != index || round != nil { queueRecovery.changedItem() }
        adopt(round)
        index = newIndex
        let song = queue[newIndex]
        let match = musicVideo?.select(song)
        counterpart = song.counterpartRecording(match)
        let track = counterpart ?? song
        position = track.playbackPosition(start)
        duration = track.playbackSeconds(itemSeconds: nil)
        resetListening(for: song)
        loadRecording(track, autoplay: autoplay)
    }

    private func captureVideoPosition() {
        guard musicVideo?.isEnabled == true || counterpart != nil,
              status == .playing, activeDeck.timeControlStatus == .playing else { return }
        let time = activeDeck.currentTime().seconds
        if time.isFinite, let track = audibleTrack { position = track.playbackPosition(time) }
    }

    func switchRecording(to match: MusicVideoMatch?) {
        guard let song = current else { return }
        cancelTransitionAndPreload()
        let replacement = song.counterpartRecording(match)
        guard replacement?.videoId != counterpart?.videoId else {
            scheduleUpcomingAnalysis()
            monitorTransition()
            return
        }
        let autoplay = isPlaying
        captureVideoPosition()
        sampleListening(forceFlush: true)
        listeningClock.rebase()
        let recording = replacement ?? song
        position = MusicVideoSync.mapPosition(position, from: duration, to: recording.duration)
        duration = recording.playbackSeconds(itemSeconds: nil)
        counterpart = replacement
        loadRecording(recording, autoplay: autoplay)
    }

    private func loadRecording(_ track: Track, autoplay: Bool) {
        recognitionRevision &+= 1
        requestedAt = autoplay ? Self.hostSeconds : nil
        waitingForVideo = autoplay && musicVideo?.expectsStage == true && musicVideo?.clipID == track.videoId
        if waitingForVideo { musicVideo?.prepareSelection(track.videoId) }
        playTask?.cancel()
        indexedOrigin?.stop()
        indexedOrigin = nil
        needsItem = false
        failedPreloadKey = nil
        if let failedEndObserver {
            NotificationCenter.default.removeObserver(failedEndObserver)
            self.failedEndObserver = nil
        }

        guard let asset = makeAsset(for: track) else {
            detachEffects(from: activeDeck)
            activeDeck.replaceCurrentItem(with: nil)
            fail(track, reason: track.isLocal ? .unavailable : .unknown)
            save(force: true)
            return
        }

        if autoplay, asset.url.scheme == YouTubeResourceLoader.scheme, canUseIndexedPlayback {
            // Resolve off the UI thread. A pause or new selection cancels the pending item.
            needsItem = true
            activeItemObservation = nil
            detachEffects(from: activeDeck)
            activeDeck.replaceCurrentItem(with: nil)
            status = .loading
            audioSession.activate()
            refreshNowPlaying()
            let stream = loader.stream(for: track.videoId)
            playTask = Task { @MainActor [weak self] in
                do {
                    let prepared = try await IndexedAudioOrigin.prepare(stream)
                    guard !Task.isCancelled, let self, self.audibleTrack == track else {
                        prepared?.origin.stop()
                        return
                    }
                    if let prepared, self.canUseIndexedPlayback {
                        self.indexedOrigin = prepared.origin
                        self.install(AVURLAsset(url: prepared.url), track: track, autoplay: true, fallback: asset)
                    } else {
                        prepared?.origin.stop()
                        self.install(asset, track: track, autoplay: true)
                    }
                } catch {
                    guard !Task.isCancelled, let self, self.audibleTrack == track else { return }
                    self.needsItem = false
                    self.fail(track)
                }
            }
            return
        }
        install(asset, track: track, autoplay: autoplay)
    }

    private var canUseIndexedPlayback: Bool {
        mixSettings.transitionMode == .off && !EqualizerSettings.shared.enabled && !EqualizerSettings.shared.normalizeVolume
    }

    private func install(_ asset: AVURLAsset, track: Track, autoplay: Bool, fallback: AVURLAsset? = nil) {
        needsItem = false
        handoffResume?.cancel()
        handoffResume = nil
        handoffHost = autoplay ? Self.hostSeconds : nil
        audioLog.info("Installing audio, local=\(asset.url.isFileURL), prepared=\(asset === self.upcomingFile)")
        let item = makeItem(asset: asset, track: track, buffer: waitingForVideo ? 4 : 30)
        setGain(1.0, on: activeDeck)
        activeDeck.defaultRate = 1.0

        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        if musicVideo?.clipID == track.videoId {
            failedEndObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self, weak item] _ in
                MainActor.assumeIsolated {
                    guard let self, let item, self.activeDeck.currentItem === item else { return }
                    self.fail(track)
                }
            }
        }
        activeItemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            let ready = item.status == .readyToPlay
            Task { @MainActor in
                guard let self, self.activeDeck.currentItem === item else { return }
                if failed {
                    // Only fall back for a local format/transport failure before playback.
                    // Never re-resolve a denial or replay an already advancing track.
                    if asset.url.isFileURL, !track.isLocal, !ready,
                       let stream = self.streamAsset(for: track) {
                        self.install(stream, track: track, autoplay: self.isPlaying)
                    } else if let fallback, let origin = self.indexedOrigin, !origin.upstreamFailed,
                       item.currentTime().seconds <= 0 {
                        origin.stop()
                        self.indexedOrigin = nil
                        self.install(fallback, track: track, autoplay: self.isPlaying)
                    } else {
                        self.fail(track)
                    }
                }
                if ready { self.updateDuration(for: track, item: item) }
            }
        }
        if let activeEndObserver { NotificationCenter.default.removeObserver(activeEndObserver) }
        activeEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.activeDeck.currentItem === item else { return }
                self.handleActiveItemEnded()
            }
        }

        activeDeck.automaticallyWaitsToMinimizeStalling = true
        detachEffects(from: activeDeck)
        activeDeck.replaceCurrentItem(with: item)
        if position > 0 {
            activeDeck.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autoplay {
            audioSession.activate()
            status = .loading
            playWhenPrepared()
        } else {
            status = .paused
        }
        refreshNowPlaying()
        save(force: true)
        scheduleUpcomingAnalysis()
    }

    private func handleActiveItemEnded() {
        // End notifications can race the host deadline or arrive before a rounded catalog end.
        if let plan = preloadedPlan, isStandbyReady, canStartStandby(),
           standbyDeck.currentItem?.status == .readyToPlay {
            let now = Self.hostSeconds
            let started = scheduledStart.flatMap { $0.host <= now ? $0 : nil }
            let end = activeDeck.currentTime().seconds
            let timing = MixTransitionEvaluator.startTiming(plan: plan, position: end.isFinite ? end : position)
            if started == nil {
                AudioEffects.shared.setBass(nil, on: standbyDeck.currentItem)
                setGain(1, on: standbyDeck)
                standbyDeck.setRate(Float(plan.initialPlaybackRate),
                                    time: CMTime(seconds: plan.kind == .none ? plan.incomingStartSec : timing.offset,
                                                 preferredTimescale: 1_000_000),
                                    atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
            }
            beginTransition(plan: plan, effectiveDurationSec: 0, hostStart: started?.host ?? now,
                            hold: started?.hold ?? timing.hold)
            return
        }
        finished()
    }

    private func finished() {
        cancelTransitionAndPreload()
        sampleListening(forceFlush: true)
        let stop = shouldStopForSleep()
        if stop { clearTimer() }
        // The sleep timer leaves the next song selected and paused, even with repeat-one.
        let target = stop ? nextIndex : PlaybackSession.nextIndex(after: index, count: queue.count, repeatMode: repeatMode)
        if let target {
            load(index: target, from: 0, autoplay: !stop, adopting: wrapRound(for: target))
        } else {
            activeDeck.pause()
            activeDeck.seek(to: .zero)
            position = 0
            status = .paused
            if let track = current {
                resetListening(for: track)
            }
            save(force: true)
            refreshNowPlaying()
        }
    }

    private func fail(_ track: Track, reason: AlertReason? = nil) {
        waitingForVideo = false
        if let musicVideo, musicVideo.clipID == track.videoId {
            let canRestoreSong = counterpart == track
            musicVideo.failedPlayback(of: track.videoId)
            if canRestoreSong { return }
        }
        let wasPlaying = isPlaying
        cancelRecovery()
        cancelTransitionAndPreload()
        activeDeck.pause()
        let online = !track.isLocal && localAudioURL(for: track) == nil
        let denial = online ? loader.accessFailure(for: track.videoId) : nil
        let notice = online ? recoveryDecision(for: track, wasPlaying: wasPlaying) : nil
        recoveryNotice = notice
        DiagnosticsLog.warn("Playback", "Failed online=\(online) "
            + "kind=\(loader.failureKind(for: track.videoId)?.rawValue ?? "none") action=\(notice?.action.rawValue ?? "none")")
        status = .failed(notice?.message ?? Alerts.text("play", reason ?? failureReason(for: track, denial: denial, online: online)))
        refreshNowPlaying()
        if wasPlaying, let notice, let delay = notice.delayMs { scheduleRecovery(notice, track: track, delayMs: delay) }
    }

    /// Why a song stopped when `QueueRecovery` has nothing to say about it.
    private func failureReason(for track: Track, denial: AudioStreamError?, online: Bool) -> AlertReason {
        guard online else { return track.isLocal ? .invalidFile : .damagedCopy }
        if let denial { return Alerts.classify(Alerts.failure(denial)) }
        if !NetworkReachability.shared.isOnline { return .offline }
        return loader.failureKind(for: track.videoId) == .transport ? .server : .unknown
    }

    /// Step the queue is taking after a failure; Retry is hidden while it already skips or reconnects.
    var recoveryAction: RecoveryAction? { recoveryNotice?.action }

    private func recoveryDecision(for track: Track, wasPlaying: Bool) -> RecoveryNotice? {
        let kind = loader.failureKind(for: track.videoId) ?? (NetworkReachability.shared.isOnline ? nil : .transport)
        switch kind {
        case .restriction:
            return queueRecovery.restricted(track.songId,
                                       hasNext: wasPlaying && recoveryTarget != nil && !shouldStopForSleep())
        case .transport:
            guard wasPlaying else { return nil }
            return queueRecovery.transport(track.songId, online: NetworkReachability.shared.isOnline)
        case .access, .other, nil:
            return nil
        }
    }

    private var recoveryTarget: Int? {
        queueRecovery.nextIndex(index, ids: queue.map(\.songId), repeatOne: repeatMode == .one)
    }

    /// Any user action, a pause or another song cancels the pending step.
    private func scheduleRecovery(_ notice: RecoveryNotice, track: Track, delayMs: Int) {
        recoveryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(delayMs)) } catch { return }
            guard let self, !Task.isCancelled, self.recoveryNotice == notice, self.audibleTrack == track else { return }
            if notice.action == .retry {
                self.recoveryNotice = nil
                self.loader.discard(track.videoId)
                self.listeningClock.rebase()
                self.loadRecording(track, autoplay: true)
            } else if let target = self.recoveryTarget, !self.shouldStopForSleep() {
                self.load(index: target, from: 0, autoplay: true)
            } else {
                let end = RecoveryNotice(mediaId: notice.mediaId, action: .end, number: notice.number)
                self.recoveryNotice = end
                self.status = .failed(end.message)
            }
        }
    }

    private func cancelRecovery() {
        recoveryTask?.cancel()
        recoveryTask = nil
        confirmTask?.cancel()
        confirmTask = nil
        recoveryNotice = nil
    }

    /// Three seconds of uninterrupted playback end the count of failures.
    private func confirmRecovery() {
        confirmTask?.cancel()
        guard queueRecovery.needsConfirmation else { return }
        confirmTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(QueueRecovery.confirmMs)) } catch { return }
            guard let self, !Task.isCancelled, self.status == .playing else { return }
            self.queueRecovery.confirmed()
        }
    }

    // MARK: - Dual-deck Preload, Crossfade & AutoMix

    private func scheduleUpcomingAnalysis() {
        guard !closed else { return }
        upcomingVideoTask?.cancel()
        analysisWarmTask?.cancel()
        let upcoming = nextIndex.flatMap { upcomingEntry($0)?.track }
        nowPlaying.prefetchArtwork(upcoming?.artwork)
        if let musicVideo, musicVideo.isEnabled {
            prepareUpcomingFile(nil)
            analysisScheduler.cancelAll()
            if let upcoming { upcomingVideoTask = Task { await musicVideo.resolve(upcoming) } }
            return
        }
        prepareUpcomingFile(upcoming.flatMap { localAudioURL(for: $0) })
        guard let currentTrack = current else {
            analysisScheduler.cancelAll()
            return
        }

        // Warm DB analyses for current and next track into memory cache.
        var idsToWarm = [currentTrack.songId]
        var videoIds: [String: String] = [:]
        if !currentTrack.videoId.isEmpty { videoIds[currentTrack.songId] = currentTrack.videoId }

        let nextTrack: Track? = mixIndex.flatMap { upcomingEntry($0)?.track }
        if let nextTrack {
            idsToWarm.append(nextTrack.songId)
            if !nextTrack.videoId.isEmpty { videoIds[nextTrack.songId] = nextTrack.videoId }
        }

        transitionMetadata = [:]
        for id in idsToWarm { transitionMetadata[id] = transitionInput(id) }

        let store = mixStore
        analysisWarmTask = Task { [weak self] in
            _ = await store.loadAnalyses(songIds: idsToWarm, videoIdsBySongId: videoIds)
            guard !Task.isCancelled, self?.current == currentTrack else { return }
            self?.monitorTransition()
        }

        // Local/downloaded files are analyzed in background for AutoMix & Smart Shuffle;
        // streaming tracks are analyzed one at a time, the current one first: its ending is needed sooner.
        func streamTarget(_ track: Track) -> MixAnalysisScheduler.StreamTarget {
            .init(songId: track.songId, videoId: track.videoId, transitionMode: mixSettings.transitionMode,
                  smartDuration: mixSettings.smartDuration, analyzeOnCellular: mixSettings.analyzeOnCellular)
        }
        var localTargets: [(songId: String, fileURL: URL)] = []
        var streamTargets: [MixAnalysisScheduler.StreamTarget] = []
        if let localURL = localAudioURL(for: currentTrack) {
            localTargets.append((songId: currentTrack.songId, fileURL: localURL))
        } else if !currentTrack.isLocal {
            streamTargets.append(streamTarget(currentTrack))
        }

        if let nextTrack {
            if let nextLocalURL = localAudioURL(for: nextTrack) {
                localTargets.append((songId: nextTrack.songId, fileURL: nextLocalURL))
            } else if !nextTrack.isLocal {
                streamTargets.append(streamTarget(nextTrack))
            }
        }

        analysisScheduler.scheduleUpcoming(localTargets: localTargets, streamTargets: streamTargets)
    }

    private func transitionInput(_ songId: String) -> TransitionTrackInput {
        guard let record = library?.songsById[songId], record.metadata.utf8.count <= 65_536 else { return .init() }
        var input = (try? JSONDecoder().decode(TransitionTrackInput.self, from: Data(record.metadata.utf8)))
            ?? TransitionTrackInput()
        input.albumId = record.albumId ?? input.albumId
        return input
    }

    private func monitorTransition() {
        guard !closed, offerToken == nil, musicVideo?.isEnabled != true else { return }
        if let scheduledStart {
            if !canStartStandby(after: scheduledStart.host - Self.hostSeconds) { cancelPreloadOnly() }
            return
        }
        guard !needsItem, activeTransition == nil, let currentTrack = current else { return }

        let target = mixTarget
        let nextEntry = target.flatMap { upcomingEntry($0.index) }
        let nextTrack = nextEntry?.track
        let currentKey = queueEntryKeys.indices.contains(index) ? queueEntryKeys[index] : currentTrack.songId
        let nextKey = nextEntry?.key

        let seconds = activeDeck.currentTime().seconds
        let endingHeard = seconds.isFinite && status == .playing && endingListener.poll(
            songKey: currentKey, durationSec: duration, positionSec: seconds,
            meter: AudioEffects.shared.levels(of: activeDeck.currentItem))
        let standbyDuration = nextTrack.map {
            playbackSeconds(for: $0, item: preloadedIndex == target?.index ? standbyDeck.currentItem : nil)
        }

        let snapshot = MixPlaybackSnapshot(
            currentIndex: index,
            queueCount: target?.timelineCount ?? queue.count,
            currentKey: currentKey,
            nextKey: nextKey,
            positionSec: position,
            currentDurationSec: duration,
            nextDurationSec: standbyDuration,
            currentAnalysis: mixStore.cachedAnalysis(songId: currentTrack.songId, videoId: currentTrack.videoId),
            nextAnalysis: nextTrack.flatMap { mixStore.cachedAnalysis(songId: $0.songId, videoId: $0.videoId) },
            mode: mixSettings.transitionMode,
            crossfadeSeconds: mixSettings.crossfadeSeconds,
            smartDuration: mixSettings.smartDuration,
            isPlaying: status == .playing,
            isTransitionActive: activeTransition != nil,
            isStandbyReady: isStandbyReady,
            preloadedKey: preloadedKey,
            preloadedPlan: preloadedPlan,
            failedPreloadKey: failedPreloadKey,
            outgoing: transitionMetadata[currentTrack.songId] ?? .init(),
            incoming: nextTrack.flatMap { transitionMetadata[$0.songId] } ?? .init(),
            inOrder: shuffleMode == .off
        )

        switch MixTransitionEvaluator.evaluate(snapshot) {
        case .none:
            // A song without cues that is already fading out: bring the prepared one in now.
            guard endingHeard, let plan = preloadedPlan, plan.watchEnding, isStandbyReady else { break }
            let early = MixAnalysis.watchedEndingPlan(plan, positionSec: seconds, durationSec: duration)
            guard early.durationSec >= MixTransitionEvaluator.minEffectiveDurationSec else { break }
            AudioEffects.shared.setBass(nil, on: standbyDeck.currentItem)
            scheduleHandoff(early)
        case .cancelPreload:
            cancelPreloadOnly()
        case let .preload(targetKey, plan):
            guard let target, let nextEntry else { return }
            prepareStandbyDeck(entry: nextEntry, nextIndex: target.index, targetKey: targetKey, plan: plan)
        case let .reconfigurePreload(plan):
            reconfigureStandbyDeck(plan: plan)
        case let .beginTransition(plan, _):
            scheduleHandoff(plan)
        }
    }

    private func prepareStandbyDeck(
        entry: QueueEntry,
        nextIndex: Int,
        targetKey: String,
        plan: TransitionPlan
    ) {
        cancelPreloadOnly()
        let nextTrack = entry.track
        guard let asset = makeAsset(for: nextTrack) else {
            failedPreloadKey = targetKey
            return
        }

        preloadedKey = targetKey
        preloadedPlan = plan
        preloadedEntryID = entry.key
        preloadedIndex = nextIndex
        preloadedTrack = nextTrack
        isStandbyReady = false

        let item = makeItem(asset: asset, track: nextTrack, buffer: 20)

        standbyDeck.pause()
        standbyDeck.automaticallyWaitsToMinimizeStalling = false
        setGain(0, on: standbyDeck)
        configureStandbyEffects(plan, item: item)

        standbyItemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            let ready = item.status == .readyToPlay
            Task { @MainActor in
                guard let self, self.standbyDeck.currentItem === item else { return }
                if failed {
                    // Incoming failure must never interrupt the outgoing track.
                    self.handleStandbyFailure(for: targetKey)
                } else if ready {
                    if let plan = self.preloadedPlan { self.reconfigureStandbyDeck(plan: plan) }
                }
            }
        }

        standbyDeck.replaceCurrentItem(with: item)
    }

    private func configureStandbyEffects(_ plan: TransitionPlan, item: AVPlayerItem) {
        let swap = plan.bassSwap && AudioEffects.shared.supportsBassSwap(activeDeck.currentItem)
        AudioEffects.shared.setBass(swap ? Float(MixConstants.bassSwapCutDb) : nil, on: item)
    }

    private func reconfigureStandbyDeck(plan: TransitionPlan) {
        guard let item = standbyDeck.currentItem else { return }
        preparationTask?.cancel()
        standbyDeck.cancelPendingPrerolls()
        isStandbyReady = false
        preloadedPlan = plan
        configureStandbyEffects(plan, item: item)
        guard item.status == .readyToPlay else { return }
        let deck = standbyDeck
        let rate = Float(plan.initialPlaybackRate)
        deck.defaultRate = rate
        preparationTask = Task { @MainActor [weak self] in
            await AudioEffects.shared.preparation(for: item)?.value
            guard !Task.isCancelled, deck.currentItem === item else { return }
            let cue = CMTime(seconds: plan.incomingStartSec, preferredTimescale: 1_000_000)
            let sought = await deck.seek(to: cue, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled, sought, deck.currentItem === item, item.status == .readyToPlay else { return }
            guard deck.status == .readyToPlay, deck.rate == 0 else { return }
            let ready = await deck.preroll(atRate: rate)
            guard !Task.isCancelled, let self, self.standbyDeck.currentItem === item else { return }
            if !ready {
                if let key = self.preloadedKey { self.handleStandbyFailure(for: key) }
                return
            }
            self.isStandbyReady = true
            self.monitorTransition()
        }
    }

    private func scheduleHandoff(_ plan: TransitionPlan) {
        guard activeDeck.timeControlStatus == .playing, standbyDeck.currentItem?.status == .readyToPlay else { return }
        let p = activeDeck.currentTime().seconds
        let now = Self.hostSeconds
        guard p.isFinite, activeDeck.rate > 0 else { return }
        let timing = MixTransitionEvaluator.startTiming(plan: plan, position: p)
        let delay = timing.delay / Double(activeDeck.rate)
        guard canStartStandby(after: delay) else {
            // Keep a valid preroll paused until the timer fires or is cancelled.
            if !canStartStandby() { cancelPreloadOnly() }
            return
        }
        let start = now + delay
        if plan.kind == .none, timing.delay > 0, current?.playbackEndSeconds != nil {
            // Do not let the catalog safety margin overlap the scheduled gapless start.
            activeDeck.currentItem?.forwardPlaybackEndTime = CMTime(seconds: plan.outgoingStartSec, preferredTimescale: 600)
        }
        scheduledStart = (start, timing.hold)
        if timing.duration == 0 { AudioEffects.shared.setBass(nil, on: standbyDeck.currentItem) }
        let trace = MixStallTrace.shared
        if timing.duration > 0 { trace.start(host: start) }
        setGain(timing.duration == 0 ? 1 : 0, on: standbyDeck)
        trace.measure("schedule.setRate") {
            standbyDeck.setRate(Float(plan.initialPlaybackRate),
                                time: CMTime(seconds: timing.offset, preferredTimescale: 1_000_000),
                                atHostTime: CMTime(seconds: start, preferredTimescale: 1_000_000_000))
        }
        // Audio is already scheduled. This task only promotes the deck and starts the UI ramp.
        handoffTask = Task { @MainActor [weak self] in
            let wait = max(0, start - Self.hostSeconds)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let self, self.scheduledStart?.host == start else { return }
            self.beginTransition(plan: plan, effectiveDurationSec: timing.duration, hostStart: start, hold: timing.hold)
        }
    }

    private func handleStandbyFailure(for targetKey: String) {
        failedPreloadKey = targetKey
        cancelPreloadOnly()
    }

    private func beginTransition(plan: TransitionPlan, effectiveDurationSec: Double, hostStart: Double, hold: Double) {
        let trace = MixStallTrace.shared
        trace.event("begin")
        defer { trace.event("begin.end") }
        handoffTask?.cancel()
        handoffTask = nil
        scheduledStart = nil
        guard canStartStandby(), let nextIndex = preloadedIndex,
              let nextTrack = preloadedTrack,
              standbyDeck.currentItem?.status == .readyToPlay
        else {
            cancelPreloadOnly()
            return
        }

        let outgoingDeck = activeDeck
        let incomingDeck = standbyDeck
        if effectiveDurationSec == 0 {
            setGain(0, on: outgoingDeck)
            setGain(1, on: incomingDeck)
        }
        let finalPosition = trace.measure("begin.outTime") { outgoingDeck.currentTime().seconds }
        if finalPosition.isFinite { position = current?.playbackPosition(finalPosition) ?? position }
        trace.measure("begin.flush") { sampleListening(forceFlush: true) }
        tempoReset = plan.rateRecoverSec > 0 && plan.initialPlaybackRate != plan.targetPlaybackRate
            ? (hostStart + hold, 0) : nil
        trace.measure("begin.autoWait") { incomingDeck.automaticallyWaitsToMinimizeStalling = true }

        // Swap decks immediately at transition start so UI, Now Playing, and listening telemetry
        // advance to the incoming track while the outgoing deck fades out (matching Android).
        activeDeck = incomingDeck
        standbyDeck = outgoingDeck
        fadingOutDeck = outgoingDeck
        handoffHost = Self.hostSeconds
        handoffResume?.cancel()
        handoffResume = nil

        // Move observers: outgoing item ends -> completeTransition; incoming item ends -> finished.
        if let fadingOutEndObserver { NotificationCenter.default.removeObserver(fadingOutEndObserver) }
        if let outgoingItem = outgoingDeck.currentItem {
            fadingOutEndObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification,
                object: outgoingItem,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.fadingOutDeck?.currentItem === outgoingItem else { return }
                    self.completeTransition()
                }
            }
        }

        standbyItemObservation = nil
        if let incomingItem = incomingDeck.currentItem {
            trace.measure("begin.observe") { observeActiveItem(incomingItem, track: nextTrack) }
        }

        activeTransition = ActiveTransition(
            plan: plan,
            effectiveDurationSec: effectiveDurationSec,
            outgoingDeck: outgoingDeck,
            incomingDeck: incomingDeck,
            hostStart: hostStart
        )
        var scene: MixSceneSnapshot?
        if effectiveDurationSec > 0, let outgoing = current {
            DiagnosticsLog.info("Mixup", mixLogLine(
                plan: plan,
                outgoing: mixStore.cachedAnalysis(songId: outgoing.songId, videoId: outgoing.videoId),
                incoming: mixStore.cachedAnalysis(songId: nextTrack.songId, videoId: nextTrack.videoId),
                lateSec: finalPosition.isFinite ? max(0, finalPosition - plan.outgoingStartSec) : 0,
                outgoingLevel: endingListener.level))
            func analysis(_ track: Track) -> MixScene.Analysis? {
                mixStore.cachedAnalysis(songId: track.songId, videoId: track.videoId).map {
                    MixScene.Analysis(bpm: $0.bpm, camelot: $0.camelot)
                }
            }
            let input = MixScene.DescribeInput(mode: mixSettings.transitionMode.wire, durationSec: effectiveDurationSec,
                                               planKind: plan.kind.wire, outgoing: analysis(outgoing),
                                               incoming: analysis(nextTrack))
            scene = MixSceneSnapshot(hostStart: hostStart, outgoing: outgoing, incoming: nextTrack, input: input)
        }
        trace.measure("begin.publishScene") { publishMix(scene, active: effectiveDurationSec > 0) }
        preloadedKey = nil
        preloadedPlan = nil
        preloadedEntryID = nil
        preloadedIndex = nil
        preloadedTrack = nil
        isStandbyReady = false
        failedPreloadKey = nil

        trace.measure("begin.adopt") { adopt(wrapRound(for: nextIndex)) }
        trace.measure("begin.publishIndex") { index = nextIndex }
        trace.measure("begin.status") { status = incomingDeck.timeControlStatus == .playing ? .playing : .loading }
        // A deck that stopped before it was the active one reports nothing more.
        if incomingDeck.timeControlStatus == .paused { _ = resumeHandoff(incomingDeck) }
        let incomingPos = trace.measure("begin.inTime") { incomingDeck.currentTime().seconds }
        position = nextTrack.playbackPosition((incomingPos.isFinite && incomingPos >= 0) ? incomingPos : plan.incomingStartSec)
        trace.measure("begin.duration") { duration = playbackSeconds(for: nextTrack, item: incomingDeck.currentItem) }

        trace.measure("begin.resetListening") { resetListening(for: nextTrack) }
        trace.measure("begin.sample") { sampleListening(forceFlush: false) }
        trace.measure("begin.save") { save(force: true) }
        trace.measure("begin.nowPlaying") { refreshNowPlaying() }
        trace.measure("begin.analysis") { scheduleUpcomingAnalysis() }
        if effectiveDurationSec == 0 {
            completeTransition()
        } else if !stepTransitionRamp() {
            startTransitionRampLoop()
        }
    }

    private func observeActiveItem(_ item: AVPlayerItem, track: Track) {
        if let activeEndObserver { NotificationCenter.default.removeObserver(activeEndObserver) }
        activeItemObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let failed = item.status == .failed
            let ready = item.status == .readyToPlay
            Task { @MainActor in
                guard let self, self.activeDeck.currentItem === item else { return }
                if failed { self.fail(track) }
                if ready { self.updateDuration(for: track, item: item) }
            }
        }
        activeEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.activeDeck.currentItem === item else { return }
                self.handleActiveItemEnded()
            }
        }
    }

    // MARK: - Return to the song's own tempo

    /// Opens the current song at normal speed on the idle deck once the overlap has finished.
    /// If it cannot be aligned the song keeps its tempo: a small difference beats an audible gap.
    private func startTempoHandoffIfDue() {
        guard offerToken == nil, let pending = tempoReset, tempoTask == nil, activeTransition == nil, preloadedKey == nil,
              scheduledStart == nil, status == .playing, activeDeck.timeControlStatus == .playing,
              Self.hostSeconds >= pending.dueHost, let track = audibleTrack else { return }
        guard activeDeck.rate != 1 else {
            tempoReset = nil
            return
        }
        guard let asset = makeAsset(for: track) else { return }
        let old = activeDeck
        let new = standbyDeck
        let item = makeItem(asset: asset, track: track, buffer: 20)
        new.pause()
        new.automaticallyWaitsToMinimizeStalling = false
        setGain(0, on: new)
        new.defaultRate = 1
        new.replaceCurrentItem(with: item)
        tempoTask = Task { @MainActor [weak self] in
            let aligned = await TempoHandoff.align(active: old, standby: new, attempt: pending.attempts) {
                await AudioEffects.shared.preparation(for: item)?.value
            }
            // Whoever cancels the task also clears the idle deck.
            guard !Task.isCancelled, let self else { return }
            guard aligned, self.activeDeck === old, self.standbyDeck === new else {
                self.tempoTask = nil
                self.clearDeck(self.standbyDeck)
                let attempts = pending.attempts + 1
                self.tempoReset = attempts < TempoHandoff.maxAttempts
                    ? (Self.hostSeconds + TempoHandoff.retrySec, attempts) : nil
                DiagnosticsLog.warn("Mixup", "Tempo handoff not aligned, attempt=\(attempts)")
                return
            }
            self.tempoReset = nil
            self.isTempoFading = true
            self.activeDeck = new
            self.standbyDeck = old
            new.automaticallyWaitsToMinimizeStalling = true
            self.observeActiveItem(item, track: track)
            self.refreshNowPlaying()
            await TempoHandoff.fade(from: old, to: new) { [weak self] deck, gain in self?.setGain(gain, on: deck) }
            guard !Task.isCancelled else { return }
            self.isTempoFading = false
            self.tempoTask = nil
            self.clearDeck(old)
            DiagnosticsLog.info("Mixup", "Tempo handoff done, attempt=\(pending.attempts + 1)")
            self.monitorTransition()
        }
    }

    /// The pending reset survives, so the next tick can try again after a cancelled preload.
    private func cancelTempoHandoff() {
        guard let tempoTask else { return }
        tempoTask.cancel()
        self.tempoTask = nil
        if isTempoFading { setGain(1, on: activeDeck) }
        isTempoFading = false
    }

    private func startTransitionRampLoop() {
        transitionTask?.cancel()
        transitionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000) // ~50 ms ramp step
                guard !Task.isCancelled, let self else { return }
                if MixStallTrace.shared.measure("ramp", { self.stepTransitionRamp() }) {
                    return
                }
            }
        }
    }

    /// Advances the active overlap ramp by one tick. Returns `true` when the loop should stop.
    private func stepTransitionRamp() -> Bool {
        guard let transition = activeTransition else { return true }
        let frame = MixTransitionEvaluator.rampFrame(
            elapsedSec: Self.hostSeconds - transition.hostStart,
            durationSec: transition.effectiveDurationSec,
            plan: transition.plan
        )
        setGain(frame.outgoingVolume, on: transition.outgoingDeck)
        setGain(frame.incomingVolume, on: transition.incomingDeck)
        if transition.plan.bassSwap, AudioEffects.shared.supportsBassSwap(transition.outgoingDeck.currentItem),
           AudioEffects.shared.supportsBassSwap(transition.incomingDeck.currentItem) {
            let gains = MixTransitionEvaluator.bassGains(progress: frame.progress)
            AudioEffects.shared.setBass(gains.outgoing, on: transition.outgoingDeck.currentItem)
            AudioEffects.shared.setBass(gains.incoming, on: transition.incomingDeck.currentItem)
        }
        if frame.isComplete { completeTransition() }
        return frame.isComplete
    }

    private func completeTransition() {
        let trace = MixStallTrace.shared
        trace.event("complete")
        defer {
            trace.event("complete.end")
            trace.settle()
        }
        transitionTask?.cancel()
        transitionTask = nil

        if let fadingOutEndObserver {
            NotificationCenter.default.removeObserver(fadingOutEndObserver)
            self.fadingOutEndObserver = nil
        }

        if let transition = activeTransition {
            clearDeck(transition.outgoingDeck)
            trace.measure("complete.volume") { setGain(1.0, on: transition.incomingDeck) }
            trace.measure("complete.bass") {
                AudioEffects.shared.setBass(nil, on: transition.incomingDeck.currentItem)
            }
        } else if let fadingOutDeck {
            clearDeck(fadingOutDeck)
        }

        fadingOutDeck = nil
        activeTransition = nil
        publishMix(nil, active: false)
    }

    private func cancelPreloadOnly() {
        cancelHandoff()
        cancelTempoHandoff()
        preparationTask?.cancel()
        preparationTask = nil
        handoffTask?.cancel()
        handoffTask = nil
        if scheduledStart != nil, preloadedPlan?.kind == TransitionKind.none, let track = current,
           let end = indexedLengths[track.songId] ?? track.playbackEndSeconds {
            activeDeck.currentItem?.forwardPlaybackEndTime = CMTime(seconds: end + Track.playbackEndMarginSeconds,
                                                                  preferredTimescale: 600)
        }
        scheduledStart = nil
        standbyItemObservation = nil
        if activeTransition == nil {
            AudioEffects.shared.setBass(nil, on: activeDeck.currentItem)
            if standbyDeck.currentItem != nil { clearDeck(standbyDeck) }
        }
        preloadedKey = nil
        preloadedPlan = nil
        preloadedEntryID = nil
        preloadedIndex = nil
        preloadedTrack = nil
        isStandbyReady = false
    }

    private func cancelTransitionAndPreload() {
        tempoReset = nil
        if activeTransition != nil { completeTransition() }
        activeDeck.defaultRate = 1
        if activeDeck.timeControlStatus == .playing && activeDeck.rate != 1 { activeDeck.rate = 1 }
        cancelPreloadOnly()
    }

    private func detachEffects(from deck: AVPlayer) {
        guard let item = deck.currentItem else { return }
        lengthTasks.removeValue(forKey: ObjectIdentifier(item))?.cancel()
        AudioEffects.shared.detach(item)
    }

    private func clearDeck(_ deck: AVPlayer) {
        let trace = MixStallTrace.shared
        trace.measure("clear.prerolls") { deck.cancelPendingPrerolls() }
        trace.measure("clear.pause") { deck.pause() }
        detachEffects(from: deck)
        trace.measure("clear.replaceItem") { deck.replaceCurrentItem(with: nil) }
        setGain(1.0, on: deck)
        deck.defaultRate = 1.0
    }

    // MARK: - Observers

    static let handoffResumeSeconds = 2.0
    /// Waits before each check, in milliseconds. The first one lets a pause of the system (headphones out, a call)
    /// arrive before; the rest cover a player that stops again.
    static let handoffResumeWaits = [120, 300, 800, 1600]

    /// A song can stop right after it starts by itself: the system pauses the deck of the previous one a moment after
    /// announcing its end, when the next is already in it. Nobody paused, so the song has to go on. A deck that
    /// stopped at its end or without a valid item is left alone.
    static func resumesHandoff(elapsed: Double?, ready: Bool, remaining: Double) -> Bool {
        guard let elapsed, ready else { return false }
        return elapsed >= 0 && elapsed < handoffResumeSeconds && !(remaining < 0.5)
    }

    private func resumeHandoff(_ deck: AVPlayer) -> Bool {
        if handoffResume == nil {
            let item = deck.currentItem
            let remaining = (item?.duration.seconds ?? .nan) - deck.currentTime().seconds
            guard Self.resumesHandoff(elapsed: handoffHost.map { Self.hostSeconds - $0 },
                                      ready: item.map { $0.status != .failed } ?? false, remaining: remaining) else { return false }
            handoffResume = Task { @MainActor [weak self, weak deck, weak item] in
                for (index, wait) in Self.handoffResumeWaits.enumerated() {
                    do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
                    // Starting before the equalizer is ready would skip it.
                    if let item { await AudioEffects.shared.preparation(for: item)?.value }
                    guard !Task.isCancelled, let self, let deck, let item, self.keepsHandoff(deck, item) else { break }
                    guard deck.timeControlStatus == .paused else { continue }
                    DiagnosticsLog.warn("Mixup", "handoff resume attempt=\(index + 1)")
                    if index > 0 {
                        // Playing alone was not enough: the seek makes the player prepare its audio again.
                        _ = await deck.seek(to: deck.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
                        guard !Task.isCancelled, self.keepsHandoff(deck, item) else { break }
                    }
                    deck.play()
                }
                guard !Task.isCancelled, let self else { return }
                self.handoffResume = nil
                guard let deck, let item, self.keepsHandoff(deck, item), deck.timeControlStatus == .paused else { return }
                DiagnosticsLog.warn("Mixup", "handoff resume status=0")
                self.status = .paused
                self.refreshNowPlaying()
            }
        }
        status = .loading
        return true
    }

    /// A pause of the user or the system moves the status away and ends the recovery.
    private func keepsHandoff(_ deck: AVPlayer, _ item: AVPlayerItem) -> Bool {
        !closed && deck === activeDeck && deck.currentItem === item && (status == .loading || status == .playing)
    }

    private func apply(_ control: AVPlayer.TimeControlStatus, from deck: AVPlayer) {
        guard !closed, deck === activeDeck, deck.timeControlStatus == control, current != nil, !status.isFailure, !needsItem else { return }
        if control == .waitingToPlayAtSpecifiedRate && scheduledStart != nil {
            cancelPreloadOnly()
        }
        switch control {
        case .playing:
            let resumed = status != .playing
            status = .playing
            if let requestedAt {
                let elapsed = Int((Self.hostSeconds - requestedAt) * 1000)
                audioLog.info("Player started after \(elapsed) ms")
                self.requestedAt = nil
            }
            if resumed {
                confirmRecovery()
                sampleListening(forceFlush: false)
                monitorTransition()
            }
        case .waitingToPlayAtSpecifiedRate:
            audioLog.info("Player waiting, reason=\(deck.reasonForWaitingToPlay?.rawValue ?? "unknown", privacy: .public)")
            status = .loading
            confirmTask?.cancel()
        case .paused:
            // pause() already reflected the change and published lock-screen metadata.
            guard !waitingForVideo, status != .paused else { return }
            // A failed AVPlayerItem can publish .paused before its failure observer.
            // Keep the play intent so the fallback starts unless the user paused.
            if deck.currentItem?.status == .failed { return }
            if resumeHandoff(deck) { break }
            audioLog.info("Player paused")
            if status != .idle { status = .paused }
        @unknown default: break
        }
        refreshNowPlaying()
    }

    private func tick(_ time: CMTime, from deck: AVPlayer) {
        guard !closed, deck === activeDeck, !needsItem, let item = deck.currentItem, let track = audibleTrack else { return }
        // A queued zero or a sample from a cancelled seek must not overwrite the
        // paused position mapped by switchRecording or selected by the user.
        if musicVideo?.clipID != nil, status == .paused { return }
        // Queued observer samples may still reference the previous recording.
        let seconds = musicVideo?.isEnabled == true || counterpart != nil ? deck.currentTime().seconds : time.seconds
        if seconds.isFinite, seekingItem !== item { position = track.playbackPosition(seconds) }
        updateDuration(for: track, item: item)
        if library != nil {
            let monotonicMs = Self.monotonicMs()
            if monotonicMs - lastSampleMonotonicMs >= 950 {
                sampleListening(forceFlush: false)
            }
        }
        let trace = MixStallTrace.shared
        trace.measure("tick.monitor") { monitorTransition() }
        trace.measure("tick.tempo") { startTempoHandoffIfDue() }
        trace.measure("tick.save") { save(force: false) }
    }

    private func handle(_ event: AudioRouteEvent) {
        audioLog.info("Audio session event: \(String(describing: event), privacy: .public)")
        switch event {
        case .interruptionBegan:
            let wasPlaying = isPlaying
            pause()
            resumeAfterInterruption = wasPlaying
        case let .interruptionEnded(shouldResume):
            if shouldResume && resumeAfterInterruption { play() }
            resumeAfterInterruption = false
        case .outputLost:
            guard isPlaying || offerToken != nil else { return }
            cancelHandoff()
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
        let contextJson: String?
        var startedAt: Int64 = 0
        var updatedAt: Int64 = 0
        var durationMs: Int64?
        var listenedMs: Int64 = 0
        var days: [String: Int64] = [:]
        var qualifiedAt: Int64?
        var sequence: Int64 = 0
        var dirty = false
    }

    private func resetListening(for track: Track, carriedMs: Int64 = 0, carriedQualified: Bool = false) {
        inheritedMs = carriedMs
        inheritedQualified = carriedQualified
        listeningClock.reset(carriedMs: carriedMs, carriedQualified: carriedQualified)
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
        let song = library.songsById[track.songId]
        let initialDurationMs = Self.validDurationMs(from: track.duration)
            ?? song.flatMap { Self.validDurationMs($0.duration) }
        let entry = ListeningEntryCodec.trackEntry(for: track, song: song, durationOverrideMs: initialDurationMs)
        return ActiveListeningSession(
            id: UUID().uuidString.lowercased(),
            songId: track.songId,
            trackKey: entry?.trackKey,
            entryJson: entry?.entryJson,
            contextJson: currentContextJson,
            durationMs: initialDurationMs
        )
    }

    /// Songs added to the queue by hand, or played outside a collection, count as single songs.
    private var currentContextJson: String? {
        let added = queueEntryKeys.indices.contains(index) && addedKeys.contains(queueEntryKeys[index])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let context: ListeningContextWire = added ? .song : (origin ?? .song)
        return (try? encoder.encode(context)).map { String(decoding: $0, as: UTF8.self) }
    }

    private func sampleListening(forceFlush: Bool) {
        guard let library, let track = current else { return }
        if activeSession?.songId != track.songId {
            inheritedMs = 0
            inheritedQualified = false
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

        guard position.isFinite, position >= 0, position < Double(Int64.max) / 1000 else { return }
        let posMs = Int64((position * 1000).rounded())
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
        let deltas = pendingListening
        let countedDay = pendingCounted
            ? (deltas.keys.max() ?? session.days.keys.max() ?? Self.dayString(for: now)) : nil
        pendingListening.removeAll()
        pendingCounted = false
        var record: ListeningSessionRecord?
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

            record = ListeningSessionRecord(
                id: mutable.id,
                deviceId: "", // Resolved inside the same writer transaction as the daily totals.
                sequence: mutable.sequence,
                trackKey: trackKey,
                entryJson: entryJson,
                startedAt: mutable.startedAt,
                updatedAt: max(mutable.startedAt, mutable.updatedAt),
                durationMs: mutable.durationMs.flatMap(Self.validDurationMs),
                listenedMs: mutable.listenedMs,
                daysJson: daysJson,
                qualifiedAt: mutable.qualifiedAt,
                contextJson: mutable.contextJson,
                synthetic: false,
                remote: false,
                syncedSequence: 0
            )
        }
        library.enqueueListening(songId: session.songId, deltas: deltas, countedDay: countedDay,
                                 at: now, session: record)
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
        guard seconds <= 86_400 else { return nil }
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
        guard restoreTask == nil || !queue.isEmpty else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastSaved) >= 10 else { return }
        lastSaved = now
        store.enqueue(queue.isEmpty ? nil : sessionSnapshot(at: songPosition))
    }

    private func refreshNowPlaying() {
        nowPlaying.updateModes(shuffle: shuffleMode, repeatMode: repeatMode)
        nowPlaying.update(track: current, position: position, duration: duration, playing: status == .playing,
                          hasNext: hasNext, hasPrevious: hasPrevious)
        #if os(macOS)
        nowPlaying.setPlaybackState(status)
        #endif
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

        guard let rawHash = song?.hash?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? track.portableHash,
              !rawHash.isEmpty
        else { return nil }

        let validDuration: Int64? = {
            if let override = durationOverrideMs, (1...86_400_000).contains(override) {
                return override
            }
            if let songDuration = song?.duration, (1...86_400_000).contains(songDuration) {
                return songDuration
            }
            if let trackDuration = track.duration, trackDuration.isFinite, trackDuration > 0, trackDuration <= 86_400 {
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
        guard let raw, raw.utf8.count <= 65_536,
              let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object
    }

    private static func numberValue(_ raw: Any?) -> Double? {
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            return number.doubleValue
        }
        return nil
    }

    private static func serialize(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text
    }
}
