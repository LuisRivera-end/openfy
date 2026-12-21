import AVFoundation
import Combine
import Foundation
import Network

/// Owns the video mode across player presentations. Audio always stays on PlaybackController.
@MainActor
final class MusicVideoPlayer: ObservableObject {
    enum NetworkState: Equatable { case checking, offline, constrained, cellular, unrestricted }
    enum Access: Equatable { case checking, offline, constrained, consent, stream(cellular: Bool) }

    let catalog: Catalog
    @Published private(set) var isEnabled = false
    @Published var captionsEnabled = false
    @Published private(set) var presentationID = UUID()
    @Published private(set) var network: NetworkState = .checking
    @Published private(set) var allowsCellular: Bool
    private(set) var explicitVideoId: String?
    private let monitor = NWPathMonitor()
    private let defaults: UserDefaults
    private static let consentKey = "openfy.musicVideo.cellularConsent"

    init(catalog: Catalog, defaults: UserDefaults = .standard) {
        self.catalog = catalog
        self.defaults = defaults
        allowsCellular = defaults.bool(forKey: Self.consentKey)
        monitor.pathUpdateHandler = { [weak self] path in
            let state: NetworkState
            if path.status != .satisfied { state = .offline }
            else if path.isConstrained { state = .constrained }
            else if path.usesInterfaceType(.cellular) || path.isExpensive { state = .cellular }
            else { state = .unrestricted }
            Task { @MainActor in self?.network = state }
        }
        monitor.start(queue: DispatchQueue(label: "app.openfy.video.path"))
    }

    deinit { monitor.cancel() }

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
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
    }

    func open(_ video: YouTubeSong, playback: PlaybackController) {
        guard ListeningEntryCodec.isValidYouTubeVideoId(video.videoId) else { return }
        explicitVideoId = video.videoId
        // The screenshot harness restores a paused fixture queue; never request real audio for it.
        if !ScreenshotFixtures.active {
            playback.play([Track(song: video)], context: "Vídeos")
        }
        isEnabled = true
        presentationID = UUID()
    }
}

/// A stage owns its muted deck. Removing it, locking the phone, or switching networks
/// cancels the current run and releases all video buffers without changing audio.
@MainActor
final class MusicVideoRenderer: ObservableObject {
    enum State: Equatable { case loading, displaying, unavailable, failed }
    @Published private(set) var state: State = .loading
    let layer = AVPlayerLayer()
    private let deck = AVPlayer()
    private var loader: YouTubeResourceLoader?
    private var generation = UUID()
    private var matchDuration: Double?
    private var seeking = false
    private var updateAfterSeek = false

    init() {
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
        matchDuration = nil
    }

    func stop() {
        generation = UUID()
        clear()
        state = .loading
    }

    func run(track: Track, explicit: Bool, cellular: Bool, catalog: Catalog,
             playback: PlaybackController) async {
        stop()
        let token = generation
        defer { if generation == token { clear() } }
        guard track.source == "youtube", ListeningEntryCodec.isValidYouTubeVideoId(track.videoId) else {
            state = .unavailable
            return
        }
        let song = YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists,
                               album: track.album, artwork: track.artwork, duration: track.duration)
        let fixture = ScreenshotFixtures.active
        let clipURL = fixture ? Bundle.main.url(forResource: "ScreenshotVideo", withExtension: "mp4") : nil
        if fixture && clipURL == nil {
            state = .failed
            return
        }
        var match = (explicit || fixture) ? MusicVideoMatch(videoId: track.videoId, duration: track.duration, kind: "self") : nil
        for attempt in 0...MusicVideoSync.retries {
            do {
                if attempt > 0 {
                    try await Task.sleep(for: .milliseconds(MusicVideoSync.retryDelaysMs[attempt - 1]))
                }
                guard generation == token, !Task.isCancelled else { return }
                if match == nil { match = try await catalog.resolveMusicVideo(song) }
                guard generation == token, !Task.isCancelled else { return }
                guard let id = match?.videoId, ListeningEntryCodec.isValidYouTubeVideoId(id) else {
                    state = .unavailable
                    return
                }
                matchDuration = match?.duration
                let asset: AVURLAsset
                if let clipURL {
                    asset = AVURLAsset(url: clipURL)
                } else {
                    let transport = cellular ? VideoRangeTransport.mobile : VideoRangeTransport.wifi
                    let loader = YouTubeResourceLoader { _ in
                        YouTubeAudioStream(videoId: id, resolve: { _, renew in
                            try await catalog.resolveVideo(id, cellular: cellular, renew: renew || attempt > 0)
                        }, fetch: { url, range in
                            try await transport.fetch(url, range: range)
                        })
                    }
                    self.loader = loader
                    // A custom URL keeps signed CDN URLs and byte requests out of AVPlayer's HTTP cache.
                    asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
                    asset.resourceLoader.setDelegate(loader, queue: loader.queue)
                }
                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = 4
                deck.replaceCurrentItem(with: item)
                let timeout = attempt == 0 ? MusicVideoSync.firstFrameTimeoutMs : MusicVideoSync.retryFrameTimeoutMs
                let deadline = ContinuousClock.now.advanced(by: .milliseconds(timeout))
                var started = false
                while generation == token && !Task.isCancelled {
                    if item.status == .failed { throw AudioStreamError.resolveFailed }
                    if !started, item.status == .readyToPlay {
                        started = true
                        synchronize(playback, force: true)
                    }
                    if started && layer.isReadyForDisplay && !seeking {
                        state = .displaying
                        break
                    }
                    if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(75))
                }
                while generation == token && !Task.isCancelled {
                    if item.status == .failed { throw AudioStreamError.truncated }
                    try await Task.sleep(for: .milliseconds(500))
                }
                return
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                clear()
                state = attempt == MusicVideoSync.retries ? .failed : .loading
            }
        }
    }

    /// Called on real deck ticks, seeks and pause/resume changes. Never extrapolate while audio buffers.
    func synchronize(_ playback: PlaybackController, force: Bool = false) {
        guard let item = deck.currentItem, item.status == .readyToPlay else { return }
        let playing = playback.status == .playing
        if !playing { deck.pause() }
        guard !seeking else {
            // Keep the last scrub or pause even when it arrives before an earlier seek completes.
            updateAfterSeek = true
            return
        }
        let length = item.duration.seconds
        let videoDuration = length.isFinite && length > 0 ? length : matchDuration
        let audioDuration = playback.duration > 0 ? playback.duration : playback.current?.duration
        let target = MusicVideoSync.mapPosition(playback.position, from: audioDuration, to: videoDuration)
        let drift = MusicVideoSync.drift(audio: target, video: deck.currentTime().seconds)
        let decision: MusicVideoSync.Drift = force || (!playing && drift != .none) ? .seek(target) : drift
        switch decision {
        case .none:
            if playing && deck.rate != 1 { deck.rate = 1 }
        case .nudge(let rate):
            if playing { deck.rate = Float(rate) }
        case .seek(let position):
            seeking = true
            let adjusted = position + (playing ? MusicVideoSync.seekLeadSeconds : 0)
            let time = CMTime(seconds: adjusted, preferredTimescale: 600)
            deck.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item, weak playback] finished in
                Task { @MainActor in
                    guard let self, let item, self.deck.currentItem === item else { return }
                    self.seeking = false
                    guard let playback else { return }
                    if finished, playback.status == .playing { self.deck.play() }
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
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func fetch(_ url: URL, range: Range<Int64>) async throws -> Data {
        guard ProviderHTTP.isAllowed(url) else { throw AudioStreamError.hostRejected }
        guard range.lowerBound >= 0, !range.isEmpty, range.count <= YouTubeAudioStream.partSize else {
            throw AudioStreamError.positionOutside
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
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
        if let error { transfer.continuation.resume(throwing: error) }
        else { transfer.continuation.resume(with: Result { try transfer.buffer.completedVideoRange() }) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(ProviderHTTP.isAllowed(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = lock.withLock({ active[dataTask.taskIdentifier] }),
              let http = response as? HTTPURLResponse, ProviderHTTP.isAllowed(http.url),
              http.statusCode == 206,
              http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(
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
