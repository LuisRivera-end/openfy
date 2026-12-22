import AVFoundation
import Combine
import Foundation
import Network

/// Owns the video mode across player presentations. Audio always stays on PlaybackController.
@MainActor
final class MusicVideoPlayer: ObservableObject {
    enum NetworkState: Equatable { case checking, offline, constrained, cellular, unrestricted }
    enum Access: Equatable { case checking, offline, constrained, consent, stream(cellular: Bool) }
    enum Stage: Equatable { case song, loading, clip(String), failed }

    let catalog: Catalog
    let streamCatalog: Catalog
    @Published private(set) var isEnabled = false
    @Published var captionsEnabled = false
    @Published private(set) var presentationID = UUID()
    @Published private(set) var network: NetworkState = .checking
    @Published private(set) var allowsCellular: Bool
    @Published private(set) var stage: Stage = .song
    @Published private var matches: [String: MusicVideoMatch] = [:]
    @Published private var misses: [String: Date] = [:]
    private var failed = Set<String>()
    private var requests: [String: Task<Void, Never>] = [:]
    private var selection: Task<Void, Never>?
    var benchmarkOriginal = false
    private var warmedSession = false
    private(set) weak var renderer: MusicVideoRenderer?
    private(set) var expectsStage = false

    func warmSession() async {
        guard !warmedSession, !ScreenshotFixtures.active, access == .stream(cellular: false),
              playback?.isPlaying != true else { return }
        warmedSession = true
        // A disappearing search view must not tear down the VM during a tap.
        let warmup = Task { [streamCatalog] in try await streamCatalog.runtime.call("prepareVideo", timeout: 5) }
        do { _ = try await warmup.value }
        catch { warmedSession = false }
    }

    func attach(_ stage: MusicVideoRenderer) {
        renderer = stage
        expectsStage = true
    }

    func detach(_ stage: MusicVideoRenderer) {
        guard renderer === stage else { return }
        renderer = nil
        expectsStage = false
    }

    private struct Preparation: Decodable { let fallback: Bool? }
    private(set) var fallbackID: String?

    func prepareSelection(_ id: String) {
        fallbackID = nil
        if id.hasPrefix("lab0000000") {
            if !benchmarkOriginal { fallbackID = id }
            return
        }
        guard clipID == id, case let .stream(cellular) = access, expectsStage,
              !ScreenshotFixtures.active else { return }
        // Do not cancel an evaluation in flight: that would discard the shared JavaScriptCore VM.
        Task { @MainActor [weak self] in
            guard let self, self.clipID == id, self.access == .stream(cellular: cellular) else { return }
            let result = try? await self.streamCatalog.runtime.call("prepareVideo",
                params: ["id": id, "quality": cellular ? 360 : 1080, "fallback": !cellular && !self.benchmarkOriginal],
                timeout: Catalog.resolveTimeout, as: Preparation.self)
            if result?.fallback == true, self.clipID == id, self.access == .stream(cellular: false) {
                self.fallbackID = id
            }
        }
    }
    private weak var playback: PlaybackController?
    private let monitor = NWPathMonitor()
    private let defaults: UserDefaults
    private static let consentKey = "openfy.musicVideo.cellularConsent"

    init(catalog: Catalog, streamCatalog: Catalog? = nil, defaults: UserDefaults = .standard, network: NetworkState? = nil) {
        self.catalog = catalog
        self.streamCatalog = streamCatalog ?? catalog
        self.defaults = defaults
        allowsCellular = defaults.bool(forKey: Self.consentKey)
        if let network {
            self.network = network
            return
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let state: NetworkState
            if path.status != .satisfied { state = .offline }
            else if path.isConstrained { state = .constrained }
            else if path.usesInterfaceType(.cellular) || path.isExpensive { state = .cellular }
            else { state = .unrestricted }
            Task { @MainActor in self?.networkChanged(state) }
        }
        monitor.start(queue: DispatchQueue(label: "app.openfy.video.path"))
    }

    deinit {
        monitor.cancel()
        selection?.cancel()
        for request in requests.values { request.cancel() }
    }

    nonisolated static func access(for network: NetworkState, consent: Bool) -> Access {
        switch network {
        case .checking: return .checking
        case .offline: return .offline
        case .constrained: return .constrained
        case .cellular: return consent ? .stream(cellular: true) : .consent
        case .unrestricted: return .stream(cellular: false)
        }
    }

    var access: Access {
        if ScreenshotFixtures.active { return .stream(cellular: false) }
        return Self.access(for: network, consent: allowsCellular)
    }

    func authorizeCellular() {
        defaults.set(true, forKey: Self.consentKey)
        allowsCellular = true
        reconcile(explicit: true)
    }

    func bind(_ playback: PlaybackController) { self.playback = playback }

    func networkChanged(_ state: NetworkState) {
        guard state != network else { return }
        network = state
        guard isEnabled else { return }
        if case .clip = stage, case .stream = access { return }
        reconcile(explicit: false)
    }

    func startQueue(videoMode: Bool) {
        selection?.cancel()
        isEnabled = videoMode
        expectsStage = videoMode
        stage = .song
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        expectsStage = enabled
        reconcile(explicit: true)
    }

    func open(_ video: YouTubeSong, in videos: [YouTubeSong], playback: PlaybackController) {
        let clips = videos.filter { $0.videoType != "UGC" && ListeningEntryCodec.isValidYouTubeVideoId($0.videoId) }
        guard let index = clips.firstIndex(where: { $0.videoId == video.videoId }) else { return }
        // The screenshot harness restores a paused fixture queue; never request real audio for it.
        if ScreenshotFixtures.active {
            setEnabled(true)
        } else {
            playback.playVideos(clips.map { Track(song: $0) }, startAt: index)
        }
        presentationID = UUID()
    }

    var clipID: String? {
        if case let .clip(id) = stage { return id }
        return nil
    }

    func canOffer(_ track: Track?) -> Bool {
        if isEnabled { return true }
        guard let track, eligible(track) else { return false }
        if access == .consent { return true }
        guard case .stream = access else { return false }
        return match(for: track) != nil
    }

    private func eligible(_ track: Track) -> Bool {
        track.source == "youtube" && track.videoType != "UGC" && ListeningEntryCodec.isValidYouTubeVideoId(track.videoId)
    }

    private func match(for track: Track) -> MusicVideoMatch? {
        let candidate = MusicVideoSync.isSelfVideo(track.videoType) || ScreenshotFixtures.active
            ? MusicVideoMatch(videoId: track.videoId, duration: track.duration, kind: "self")
            : matches[track.videoId]
        return MusicVideoSync.usableMatch(candidate, failed: failed)
    }

    private func needsResolution(_ track: Track) -> Bool {
        eligible(track) && !ScreenshotFixtures.active && !MusicVideoSync.isSelfVideo(track.videoType)
            && matches[track.videoId] == nil && (misses[track.videoId] ?? .distantPast) <= Date()
    }

    func queueCard(_ track: Track) -> MusicVideoSync.QueueCard {
        MusicVideoSync.queueCard(source: track.source, videoType: track.videoType, songVideoId: track.videoId,
                                 resolved: !needsResolution(track), matchVideoId: matches[track.videoId]?.videoId,
                                 failed: failed)
    }

    func resolveVisible(_ track: Track) async {
        guard needsResolution(track) else { return }
        // Leave room for playback and discard cards scrolled off screen before their turn.
        while requests.count >= 2, let pending = requests.values.first {
            await pending.value
            guard !Task.isCancelled else { return }
        }
        if !Task.isCancelled, isEnabled { await resolve(track) }
    }

    /// Shared by the expanded player, automatic advancement and the next queue entry.
    func resolve(_ track: Track) async {
        guard case .stream = access, needsResolution(track) else { return }
        let key = track.videoId
        if let pending = requests[key] {
            await pending.value
            return
        }
        let song = YouTubeSong(videoId: key, title: track.title, artists: track.artists, album: track.album,
                               artwork: track.artwork, duration: track.duration, artistRefs: track.artistRefs,
                               videoType: track.videoType)
        let task = Task { @MainActor [weak self, catalog] in
            defer { self?.requests[key] = nil }
            for attempt in 0...MusicVideoSync.retries {
                guard !Task.isCancelled, let access = self?.access, case .stream = access else { return }
                do {
                    let match = try await catalog.resolveMusicVideo(song)
                    guard let id = match.videoId, ListeningEntryCodec.isValidYouTubeVideoId(id),
                          (match.kind == "self" && id == key) || (match.kind == "counterpart" && id != key)
                    else { break }
                    self?.matches[key] = match
                    return
                } catch let ProviderError.provider(_, _, status) {
                    guard let status, [408, 425, 502, 503, 504].contains(status),
                          attempt < MusicVideoSync.retries else { break }
                    try? await Task.sleep(for: .milliseconds(1500))
                } catch { break }
            }
            self?.misses[key] = Date().addingTimeInterval(300)
        }
        requests[key] = task
        await task.value
    }

    /// A cached match is selected before creating the audio asset. An uncached next song
    /// may start as audio, but late discovery must never put unrelated images over it.
    func select(_ track: Track, explicit: Bool = false) -> MusicVideoMatch? {
        selection?.cancel()
        guard isEnabled, eligible(track) else { stage = .song; return nil }
        guard case .stream = access else {
            stage = access == .consent || access == .checking ? .loading : .song
            return nil
        }
        if let match = match(for: track), let id = match.videoId {
            stage = .clip(id)
            return match
        }
        guard needsResolution(track) else { stage = .song; return nil }
        stage = .loading
        selection = Task { @MainActor [weak self] in
            await self?.resolve(track)
            guard !Task.isCancelled, let self, let playback = self.playback,
                  self.isEnabled, playback.current == track, case .stream = self.access else { return }
            guard let match = self.match(for: track), let id = match.videoId,
                  explicit || id == track.videoId || MusicVideoSync.shouldLateSwitch(playback.position) else {
                self.stage = .song
                return
            }
            self.stage = .clip(id)
            playback.switchRecording(to: match)
        }
        return nil
    }

    private func reconcile(explicit: Bool) {
        guard let playback, let track = playback.current else { return }
        let match = select(track, explicit: explicit)
        if !explicit, match?.kind == "counterpart", !MusicVideoSync.shouldLateSwitch(playback.position) {
            stage = .song
            return
        }
        playback.switchRecording(to: match)
    }

    func failedPlayback(of id: String) {
        guard clipID == id else { return }
        failed.insert(id)
        stage = .failed
        if playback?.current?.videoId != id { playback?.switchRecording(to: nil) }
    }

    func retry() {
        guard stage == .failed, let playback, let track = playback.current else { return }
        failed.remove(matches[track.videoId]?.videoId ?? track.videoId)
        reconcile(explicit: true)
        // A direct video has no alternative audio to fall back to.
        if case .failed = playback.status, clipID == track.videoId { playback.play() }
    }
}

/// A stage owns its muted deck. Removing it, locking the phone, or switching networks
/// cancels the current run and releases all video buffers without changing audio.
@MainActor
final class MusicVideoRenderer: ObservableObject {
    enum State: Equatable { case loading, displaying }
    @Published private(set) var state: State = .loading
    let layer = AVPlayerLayer()
    var benchmarkOriginal = false
    var attemptedForTrial = false
    private var deck = AVPlayer()
    private(set) var usedFallback = false
    private let localClip: URL?
    private var loader: YouTubeResourceLoader?
    private var generation = UUID()
    private var clipID: String?
    private var lastSeek: ContinuousClock.Instant?
    private var seeking = false
    private var updateAfterSeek = false
    private weak var owner: MusicVideoPlayer?
    private var aligned = false

    func ready(for id: String) -> Bool {
        aligned && clipID == id && !seeking && deck.currentItem?.status == .readyToPlay && layer.isReadyForDisplay
    }

    private var scheduledHost: CMTime?

    func beginTogether(id: String, audio: AVPlayer, rate: Float) {
        guard ready(for: id), let sound = audio.currentItem, let picture = deck.currentItem else { return }
        let host = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 100, timescale: 1000)
        scheduledHost = host
        // Two immediate play calls can still start hundreds of milliseconds apart.
        // AVFoundation requires automatic stall waiting to be off for a host-time start.
        audio.automaticallyWaitsToMinimizeStalling = false
        deck.automaticallyWaitsToMinimizeStalling = false
        let time = audio.currentTime()
        let anchor = time.isNumeric ? time : CMTime.zero
        audio.setRate(rate, time: anchor, atHostTime: host)
        deck.setRate(rate, time: anchor, atHostTime: host)
        Task { @MainActor [weak audio, weak deck = self.deck, weak sound, weak picture] in
            try? await Task.sleep(for: .milliseconds(180))
            if let sound, audio?.currentItem === sound { audio?.automaticallyWaitsToMinimizeStalling = true }
            if let picture, deck?.currentItem === picture { deck?.automaticallyWaitsToMinimizeStalling = true }
        }
    }

    init(localClip: URL? = nil) {
        self.localClip = localClip
        deck.isMuted = true
        deck.allowsExternalPlayback = false
        deck.preventsDisplaySleepDuringVideoPlayback = false
        layer.videoGravity = .resizeAspect
        layer.player = deck
    }

    private func clear() {
        deck.pause()
        deck.currentItem?.cancelPendingSeeks()
        deck.replaceCurrentItem(with: nil)
        loader = nil
        seeking = false
        updateAfterSeek = false
        clipID = nil
        aligned = false
        scheduledHost = nil
        deck.automaticallyWaitsToMinimizeStalling = true
        lastSeek = nil
    }

    func stop() {
        generation = UUID()
        owner?.detach(self)
        owner = nil
        clear()
        state = .loading
    }

    private func remoteItem(id: String, catalog: Catalog, cellular: Bool, low: Bool, renew: Bool)
        -> (item: AVPlayerItem, loader: YouTubeResourceLoader) {
        if id.hasPrefix("lab0000000"), let url = Bundle.main.url(forResource: "ScreenshotVideo", withExtension: "mp4"),
           let bytes = try? Data(contentsOf: url) {
            let delay = low ? 300 : (id.hasSuffix("1") ? 500 : (id.hasSuffix("2") ? 4000 : 9500))
            let baseline = benchmarkOriginal
            let loader = YouTubeResourceLoader { _ in
                let resolve: YouTubeAudioStream.Resolver = { _, _ in
                    try await Task.sleep(for: .milliseconds(delay))
                    return ResolvedAudio(url: "https://fixture.googlevideo.com/picture", mime: "video/mp4",
                                         bytes: Int64(bytes.count), expires: 0, resource: id)
                }
                if baseline {
                    return YouTubeAudioStream(videoId: id, resolve: resolve, fetch: { _, range in
                        bytes.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
                    })
                }
                return YouTubeAudioStream(videoId: id, resolve: resolve, videoChunks: { _, range in
                    AsyncThrowingStream { continuation in
                        continuation.yield(bytes.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)))
                        continuation.finish()
                    }
                })
            }
            let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            return (AVPlayerItem(asset: asset), loader)
        }
        if benchmarkOriginal {
            let transport = cellular ? BaselineRangeTransport.mobile : BaselineRangeTransport.wifi
            let loader = YouTubeResourceLoader { _ in
                YouTubeAudioStream(videoId: id, resolve: { _, expired in
                    try await catalog.resolveVideo(id, cellular: low, renew: expired || renew)
                }, fetch: { url, range in try await transport.fetch(url, range: range) })
            }
            let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            return (AVPlayerItem(asset: asset), loader)
        }
        let transport = cellular ? VideoRangeTransport.mobile : VideoRangeTransport.wifi
        let loader = YouTubeResourceLoader { _ in
            YouTubeAudioStream(videoId: id, resolve: { _, expired in
                try await catalog.resolveVideo(id, cellular: low, renew: expired || renew)
            }, videoChunks: { url, range in try transport.chunks(url, range: range) })
        }
        let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return (AVPlayerItem(asset: asset), loader)
    }

    func run(id: String, cellular: Bool, video: MusicVideoPlayer, playback: PlaybackController) async {
        stop()
        let token = generation
        owner = video
        usedFallback = false
        video.attach(self)
        defer { if generation == token { stop() } }
        let catalog = video.streamCatalog
        let fixture = ScreenshotFixtures.active
        let clipURL = localClip ?? (fixture ? Bundle.main.url(forResource: "ScreenshotVideo", withExtension: "mp4") : nil)
        if fixture && clipURL == nil {
            video.failedPlayback(of: id)
            return
        }
        for attempt in 0...MusicVideoSync.retries {
            do {
                if attempt > 0 {
                    let wait = attempt == 1 && playback.waitingForVideo ? 100 : MusicVideoSync.retryDelaysMs[attempt - 1]
                    try await Task.sleep(for: .milliseconds(wait))
                }
                guard generation == token, !Task.isCancelled, video.clipID == id,
                      playback.audibleTrack?.videoId == id else { return }
                clipID = id
                var item: AVPlayerItem
                if let clipURL {
                    item = AVPlayerItem(url: clipURL)
                } else {
                    let remote = remoteItem(id: id, catalog: catalog, cellular: cellular,
                                            low: cellular || attempt > 0, renew: attempt > 0)
                    loader = remote.loader
                    item = remote.item
                }
                item.preferredForwardBufferDuration = 4
                deck.replaceCurrentItem(with: item)
                let began = ContinuousClock.now
                var attemptedAlternate = false
                var alternate: (layer: AVPlayerLayer, loader: YouTubeResourceLoader)?
                @MainActor func discardAlternate() {
                    alternate?.layer.player?.replaceCurrentItem(with: nil)
                    alternate?.layer.removeFromSuperlayer()
                    alternate = nil
                }
                defer { discardAlternate() }
                let timeout = attempt == 0 ? MusicVideoSync.firstFrameTimeoutMs : MusicVideoSync.retryFrameTimeoutMs
                var deadline = ContinuousClock.now.advanced(by: .milliseconds(timeout))
                var started = false
                while generation == token && !Task.isCancelled {
                    if item.status == .failed { throw AudioStreamError.resolveFailed }
                    guard let clock = playback.videoClock(for: id) else {
                        // Audio preparation and an intentional pause during preparation are
                        // not first-frame failures. The stage may still be dismissed.
                        deadline = ContinuousClock.now.advanced(by: .milliseconds(timeout))
                        try await Task.sleep(for: .milliseconds(25))
                        continue
                    }
                    // Give HD a head start. Race only on unrestricted Wi-Fi and
                    // only when the same player response supplied a lighter format.
                    if !attemptedAlternate, attempt == 0, clipURL == nil, !cellular,
                       video.fallbackID == id, video.access == .stream(cellular: false),
                       MusicVideoSync.shouldRaceVideo(waiting: playback.waitingForVideo,
                           ready: layer.isReadyForDisplay, elapsed: began.duration(to: .now)) {
                        attemptedAlternate = true
                        attemptedForTrial = true
                        let low = remoteItem(id: id, catalog: catalog, cellular: false, low: true, renew: false)
                        low.item.preferredForwardBufferDuration = 2
                        let player = AVPlayer(playerItem: low.item)
                        player.isMuted = true
                        player.allowsExternalPlayback = false
                        player.preventsDisplaySleepDuringVideoPlayback = false
                        let preview = AVPlayerLayer(player: player)
                        preview.frame = layer.bounds
                        preview.opacity = 0
                        layer.addSublayer(preview)
                        alternate = (preview, low.loader)
                    }
                    if let low = alternate {
                        if layer.isReadyForDisplay || !playback.waitingForVideo || video.access != .stream(cellular: false)
                            || low.layer.player?.currentItem?.status == .failed {
                            discardAlternate()
                        } else if low.layer.isReadyForDisplay, let player = low.layer.player,
                                  let readyItem = player.currentItem, readyItem.status == .readyToPlay {
                            low.layer.player = nil
                            low.layer.removeFromSuperlayer()
                            alternate = nil
                            deck.replaceCurrentItem(with: nil)
                            deck = player
                            layer.player = player
                            loader = low.loader
                            item = readyItem
                            usedFallback = true
                            started = false
                            aligned = false
                            seeking = false
                            updateAfterSeek = false
                        }
                    }
                    if !started, item.status == .readyToPlay {
                        started = true
                        // A fresh deck already points at zero. Avoid flushing its first buffered frame.
                        synchronize(playback, force: clock.position > 0.08)
                        aligned = true
                    }
                    if started && layer.isReadyForDisplay && !seeking {
                        if !playback.waitingForVideo {
                            if let scheduledHost, CMClockGetTime(CMClockGetHostTimeClock()) < scheduledHost {
                                try await Task.sleep(for: .milliseconds(8))
                                continue
                            }
                            state = .displaying
                            break
                        }
                    }
                    if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(16))
                }
                while generation == token && !Task.isCancelled {
                    if item.status == .failed { throw AudioStreamError.truncated }
                    synchronize(playback)
                    try await Task.sleep(for: .milliseconds(250))
                }
                return
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                clear()
                state = .loading
                if attempt == MusicVideoSync.retries { video.failedPlayback(of: id) }
            }
        }
    }

    /// Called on real deck ticks, seeks and pause/resume changes. Never extrapolate while audio buffers.
    func synchronize(_ playback: PlaybackController, force: Bool = false) {
        guard let item = deck.currentItem, item.status == .readyToPlay else { return }
        guard let clipID, let audio = playback.videoClock(for: clipID) else {
            deck.pause()
            return
        }
        if let scheduledHost {
            // A status observation can arrive before the common target time.
            if !force, playback.status != .paused,
               CMClockGetTime(CMClockGetHostTimeClock()) < scheduledHost { return }
            self.scheduledHost = nil
        }
        let playing = audio.playing
        if !playing {
            // Ignore the short gap before the audio KVO notification following a coordinated start.
            if playback.status == .loading && state == .displaying && deck.rate > 0 &&
                deck.currentTime().seconds < audio.position + 0.15 { return }
            deck.pause()
        }
        guard !seeking else {
            // Keep the last scrub or pause even when it arrives before an earlier seek completes.
            updateAfterSeek = true
            return
        }
        let length = item.duration.seconds
        // Both streams belong to this clip. Only switching recordings and locating
        // song lyrics require a proportional conversion.
        let end = length.isFinite && length > 0 ? max(0, length - 0.1) : Double.infinity
        let target = min(audio.position, end)
        let drift = MusicVideoSync.drift(audio: target, video: deck.currentTime().seconds)
        let decision: MusicVideoSync.Drift = force || (!playing && drift != .none) ? .seek(target) : drift
        switch decision {
        case .none:
            if playing && deck.rate != audio.rate { deck.rate = audio.rate }
        case .nudge(let rate):
            let speed = audio.rate * Float(rate)
            if playing && deck.rate != speed { deck.rate = speed }
        case .seek(let position):
            if !force, playing, let lastSeek, lastSeek.duration(to: .now) < .milliseconds(750) { return }
            lastSeek = .now
            seeking = true
            let adjusted = min(end, position + (playing ? MusicVideoSync.seekLeadSeconds : 0))
            let time = CMTime(seconds: adjusted, preferredTimescale: 600)
            deck.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item, weak playback] finished in
                Task { @MainActor in
                    guard let self, let item, self.deck.currentItem === item else { return }
                    self.seeking = false
                    guard let playback else { return }
                    if finished, let clock = playback.videoClock(for: clipID), clock.playing {
                        self.deck.rate = clock.rate
                    }
                    if self.updateAfterSeek {
                        self.updateAfterSeek = false
                        self.synchronize(playback)
                    }
                }
            }
        }
    }
}

extension ProviderHTTP.BoundedBuffer {
    /// A 206 response can finish cleanly even if the server sent fewer bytes than requested.
    func completedVideoRange() throws -> Data {
        guard data.count == limit else { throw AudioStreamError.truncated }
        return data
    }
}

/// Only the transport differs from audio: forbid constrained networks at the request level,
/// enforce consent even during handover, and reject redirects or oversized range responses.
private final class VideoRangeTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let mobile = VideoRangeTransport(cellular: true)
    static let wifi = VideoRangeTransport(cellular: false)

    private final class Transfer {
        let range: Range<Int64>
        var remaining: Int
        let continuation: AsyncThrowingStream<Data, Error>.Continuation
        init(range: Range<Int64>, continuation: AsyncThrowingStream<Data, Error>.Continuation) {
            self.range = range
            self.remaining = range.count
            self.continuation = continuation
        }
    }

    private var session: URLSession!
    private let lock = NSLock()
    private var active: [Int: Transfer] = [:]

    private init(cellular: Bool) {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.allowsCellularAccess = cellular
        config.allowsExpensiveNetworkAccess = cellular
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func chunks(_ url: URL, range: Range<Int64>) throws -> AsyncThrowingStream<Data, Error> {
        guard ProviderHTTP.isAllowed(url) else { throw AudioStreamError.hostRejected }
        guard range.lowerBound >= 0, !range.isEmpty, range.count <= YouTubeAudioStream.partSize else {
            throw AudioStreamError.positionOutside
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        return AsyncThrowingStream { continuation in
            lock.withLock { active[task.taskIdentifier] = Transfer(range: range, continuation: continuation) }
            continuation.onTermination = { @Sendable [weak task] reason in
                if case .cancelled = reason { task?.cancel() }
            }
            task.resume()
        }
    }

    private func finish(_ task: URLSessionTask, error: Error?) {
        guard let transfer = lock.withLock({ active.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error { transfer.continuation.finish(throwing: error) }
        else { transfer.continuation.finish() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(ProviderHTTP.isAllowed(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }),
              let http = response as? HTTPURLResponse, ProviderHTTP.isAllowed(http.url) else {
            finish(dataTask, error: AudioStreamError.hostRejected)
            completionHandler(.cancel)
            return
        }
        guard http.statusCode == 206 else {
            finish(dataTask, error: AudioStreamError.badStatus(http.statusCode))
            completionHandler(.cancel)
            return
        }
        guard http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(
                "bytes \(transfer.range.lowerBound)-\(transfer.range.upperBound - 1)/"
              ) == true else {
            finish(dataTask, error: AudioStreamError.truncated)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }) else { return }
        // This session uses a serial delegate queue. Only an accepted 206 can
        // reach this point, and the total buffered by the stream is bounded by the range.
        guard data.count <= transfer.remaining else {
            finish(dataTask, error: ProviderHTTPError.tooLarge)
            dataTask.cancel()
            return
        }
        transfer.remaining -= data.count
        if case .terminated = transfer.continuation.yield(data) { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task, error: error)
    }
}

private final class BaselineRangeTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let mobile = BaselineRangeTransport(cellular: true)
    static let wifi = BaselineRangeTransport(cellular: false)

    private final class Transfer {
        let range: Range<Int64>
        var buffer: ProviderHTTP.BoundedBuffer
        let continuation: CheckedContinuation<Data, Error>
        init(range: Range<Int64>, continuation: CheckedContinuation<Data, Error>) {
            self.range = range
            self.continuation = continuation
            self.buffer = ProviderHTTP.BoundedBuffer(limit: range.count)
        }
    }

    private var session: URLSession!
    private let lock = NSLock()
    private var active: [Int: Transfer] = [:]

    private init(cellular: Bool) {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.allowsCellularAccess = cellular
        config.allowsExpensiveNetworkAccess = cellular
        config.allowsConstrainedNetworkAccess = false
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func fetch(_ url: URL, range: Range<Int64>) async throws -> Data {
        guard ProviderHTTP.isAllowed(url) else { throw AudioStreamError.hostRejected }
        guard range.lowerBound >= 0, !range.isEmpty, range.count <= YouTubeAudioStream.partSize else {
            throw AudioStreamError.positionOutside
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    active[task.taskIdentifier] = Transfer(range: range, continuation: continuation)
                }
                if Task.isCancelled { finish(task, error: CancellationError()) }
                else { task.resume() }
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ task: URLSessionTask, error: Error?) {
        guard let transfer = lock.withLock({ active.removeValue(forKey: task.taskIdentifier) }) else { return }
        // Only validated 206 responses reach the buffer. Preserve a short body on
        // connection loss so the stream can resume at the next missing byte.
        if let error {
            let code = (error as? URLError)?.code
            if !transfer.buffer.data.isEmpty && (code == .networkConnectionLost || code == .timedOut) {
                transfer.continuation.resume(returning: transfer.buffer.data)
            } else {
                transfer.continuation.resume(throwing: error)
            }
        } else {
            transfer.continuation.resume(returning: transfer.buffer.data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(ProviderHTTP.isAllowed(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }),
              let http = response as? HTTPURLResponse, ProviderHTTP.isAllowed(http.url) else {
            finish(dataTask, error: AudioStreamError.hostRejected)
            completionHandler(.cancel)
            return
        }
        guard http.statusCode == 206 else {
            finish(dataTask, error: AudioStreamError.badStatus(http.statusCode))
            completionHandler(.cancel)
            return
        }
        guard http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(
                "bytes \(transfer.range.lowerBound)-\(transfer.range.upperBound - 1)/"
              ) == true else {
            finish(dataTask, error: AudioStreamError.truncated)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }) else { return }
        do { try transfer.buffer.append(data) } catch {
            finish(dataTask, error: error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task, error: error)
    }
}
