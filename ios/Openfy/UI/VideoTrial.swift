import AVFoundation
import SwiftUI
import UIKit

@MainActor
private protocol TrialStage: AnyObject {
    var layer: AVPlayerLayer { get }
    var visible: Bool { get }
    func run(id: String, cellular: Bool, video: MusicVideoPlayer, playback: PlaybackController) async
    func synchronize(_ playback: PlaybackController, force: Bool)
    func stop()
}
extension OriginalVideoRenderer: TrialStage { fileprivate var visible: Bool { state == .displaying } }
extension MusicVideoRenderer: TrialStage { fileprivate var visible: Bool { state == .displaying } }

@MainActor
struct VideoTrial: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var status = "Listo"
    @State private var results = [String]()
    @State private var work: Task<Void, Never>?
    @State private var layer: AVPlayerLayer?
    @State private var displaying = false
    @State private var finished = false
    @State private var round = 0

    var body: some View {
        VStack(spacing: 12) {
            Text("Prueba de vídeo en iPhone").font(.headline)
            Text("Se comparan tres vídeos de YouTube por Wi-Fi, con sonido silenciado y sin modificar la cola.").font(.footnote)
            if let layer {
                TrialSurface(playerLayer: layer).id(ObjectIdentifier(layer)).aspectRatio(16/9, contentMode: .fit)
                    .opacity(displaying ? 1 : 0.01)
            }
            Text(status).accessibilityIdentifier("trial.status")
            if work == nil {
                Button("Medir vídeos") {
                    results = []
                    finished = false
                    work = Task { @MainActor in await start() }
                }.accessibilityIdentifier("trial.start")
                Button("Cerrar") { dismiss() }.accessibilityIdentifier("trial.close")
            } else {
                Button("Detener") { work?.cancel() }
            }
            ScrollView {
                VStack {
                    ForEach(results.indices, id: \.self) { i in
                        Text(verbatim: results[i]).font(.caption2.monospaced()).textSelection(.enabled)
                            .accessibilityIdentifier("trial.result.\(i)")
                    }
                }
            }
            if finished {
                Text("Medición terminada").accessibilityIdentifier("trial.done")
                Text(verbatim: results.joined(separator: "\n"))
                    .font(.caption2).lineLimit(1)
                    .accessibilityLabel(results.joined(separator: "\n"))
                    .accessibilityIdentifier("trial.all")
            }
        }
        .padding()
        .interactiveDismissDisabled(work != nil)
        .onChange(of: phase) { _, new in if new != .active { work?.cancel() } }
        .onDisappear { work?.cancel() }
    }

    private func start() async {
        defer { finished = true; work = nil; layer = nil }
        guard !AppServices.shared.playback.isPlaying else { status = "Pausa primero la reproducción."; return }
        let access = VideoAccessProbe()
        func makeCatalog() -> Catalog {
            Catalog(runtime: ProviderRuntime(http: { request in
                let response = try await ProviderHTTP.shared.perform(request)
                if request.contains("/player") { await access.observe(response) }
                return response
            }))
        }
        let baseline = makeCatalog()
        let optimized = makeCatalog()
        let ids = ["4NRXx6U8ABQ", "kJQP7kiw5Fk", "JGwWNGJdvx8"]
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do {
            round += 1
            for (i, id) in ids.enumerated() {
                for original in ((i + round) % 2 == 1 ? [true, false] : [false, true]) {
                    try Task.checkCancellation()
                    await access.reset()
                    status = "\(i + 1) de 3 · " + (original ? "Antes" : "Después")
                    let record = try await measure(id: id, catalog: original ? baseline : optimized, original: original, access: access)
                    results.append(record)
                    if await access.result == "LOGIN_REQUIRED" {
                        status = "YouTube solicita iniciar sesión."
                        return
                    }
                    try await Task.sleep(for: .milliseconds(500))
                }
            }
            status = "Comparación completa"
        } catch { status = Task.isCancelled ? "Prueba detenida" : "Se requiere Wi-Fi sin ahorro de datos." }
    }

    private func measure(id: String, catalog: Catalog, original: Bool, access: VideoAccessProbe) async throws -> String {
        let key = "openfy.timing.\(UUID())"
        guard let defaults = UserDefaults(suiteName: key) else { throw URLError(.unknown) }
        defer { defaults.removePersistentDomain(forName: key) }
        let video = MusicVideoPlayer(catalog: catalog, defaults: defaults)
        for _ in 0..<100 {
            if video.network != .checking { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard video.access == .stream(cellular: false) else { throw URLError(.notConnectedToInternet) }
        video.benchmarkOriginal = original
        let playback = PlaybackController(loader: YouTubeResourceLoader(catalog: catalog), store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        playback.muteForTrial()
        let renderer: any TrialStage
        if original { renderer = OriginalVideoRenderer() } else { renderer = MusicVideoRenderer() }
        guard let picture = renderer.layer.player else { throw URLError(.unknown) }
        displaying = false
        layer = renderer.layer
        try await Task.sleep(for: .milliseconds(150))
        let song = YouTubeSong(videoId: id, title: "Timing", artists: ["Openfy"], duration: 240, videoType: "OMV")
        var result: [String: Any] = ["id": id, "local": false, "baseline": original]
        var drift: [Int] = []
        var jointDrift: [Int] = []
        let start = ProcessInfo.processInfo.systemUptime
        video.open(song, in: [song], playback: playback)
        let task = Task { @MainActor in
            await renderer.run(id: id, cellular: false, video: video, playback: playback)
        }
        defer { task.cancel(); renderer.stop(); playback.pause(); layer = nil }
        var previous = playback.status
        while true {
            let ms = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
            if ms >= 25000 { break }
            guard video.access == .stream(cellular: false) else { throw URLError(.notConnectedToInternet) }
            if playback.status != previous {
                previous = playback.status
                renderer.synchronize(playback, force: false)
            }
            if case .failed = playback.status { result["audioFailure"] = true; break }
            if video.stage == .failed { result["videoFailure"] = true; break }
            let seconds = picture.currentTime().seconds
            if renderer.layer.isReadyForDisplay && result["frame"] == nil { result["frame"] = ms }
            if renderer.visible && result["visible"] == nil { result["visible"] = ms; displaying = true }
            if picture.timeControlStatus == .playing && seconds > 0 && result["video"] == nil { result["video"] = ms }
            if let audio = playback.videoClock(for: id), audio.playing && audio.position > 0 {
                if result["audio"] == nil { result["audio"] = ms }
                if let t = result["audio"] as? Int {
                    let diff = seconds.isFinite ? Int(abs(audio.position - seconds) * 1000) : nil
                    if let diff, (500...4000).contains(ms - t) { drift.append(diff) }
                    if let display = result["visible"] as? Int, let motion = result["video"] as? Int {
                        let since = ms - max(t, max(display, motion))
                        if let diff, since >= 500 { jointDrift.append(diff) }
                        if since >= 4000 { break }
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        result["provider"] = await access.result
        result["duration"] = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
        result["samples"] = drift.count
        if !drift.isEmpty {
            drift.sort()
            result["median"] = drift[drift.count / 2]
            result["p95"] = drift[drift.count * 95 / 100]
        }
        if !jointDrift.isEmpty {
            jointDrift.sort()
            result["jointMedian"] = jointDrift[jointDrift.count / 2]
            result["jointP95"] = jointDrift[jointDrift.count * 95 / 100]
            result["jointSamples"] = jointDrift.count
        }
        let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        return String(decoding: json, as: UTF8.self)
    }
}

private struct TrialSurface: UIViewRepresentable {
    let playerLayer: AVPlayerLayer

    final class Surface: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayers?.first?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.layer.addSublayer(playerLayer)
        return view
    }

    func updateUIView(_ uiView: Surface, context: Context) {}
}


private actor VideoAccessProbe {
    private(set) var result = "noResponse"
    func observe(_ response: String) {
        guard let outer = try? JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any],
              let encoded = outer["base64"] as? String, let bytes = Data(base64Encoded: encoded),
              let body = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let playability = body["playabilityStatus"] as? [String: Any],
              let code = playability["status"] as? String else { return }
        result = ["OK", "LOGIN_REQUIRED", "ERROR", "UNPLAYABLE", "AGE_CHECK_REQUIRED"].contains(code) ? code : "other"
    }
    func reset() { result = "noResponse" }
}

@MainActor
final class OriginalVideoRenderer: ObservableObject {
    enum State: Equatable { case loading, displaying }
    @Published private(set) var state: State = .loading
    let layer = AVPlayerLayer()
    private let deck = AVPlayer()
    private let localClip: URL?
    private var loader: YouTubeResourceLoader?
    private var generation = UUID()
    private var clipID: String?
    private var lastSeek: ContinuousClock.Instant?
    private var seeking = false
    private var updateAfterSeek = false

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
        lastSeek = nil
    }

    func stop() {
        generation = UUID()
        clear()
        state = .loading
    }

    func run(id: String, cellular: Bool, video: MusicVideoPlayer, playback: PlaybackController) async {
        stop()
        let token = generation
        defer { if generation == token { clear() } }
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
                    try await Task.sleep(for: .milliseconds(MusicVideoSync.retryDelaysMs[attempt - 1]))
                }
                guard generation == token, !Task.isCancelled, video.clipID == id,
                      playback.audibleTrack?.videoId == id else { return }
                clipID = id
                let asset: AVURLAsset
                if let clipURL {
                    asset = AVURLAsset(url: clipURL)
                } else {
                    let transport = cellular ? OriginalRangeTransport.mobile : OriginalRangeTransport.wifi
                    let loader = YouTubeResourceLoader { _ in
                        YouTubeAudioStream(videoId: id, originalVideo: true, resolve: { _, renew in
                            try await catalog.resolveVideo(id, cellular: cellular || attempt > 0, renew: renew || attempt > 0)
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
                var deadline = ContinuousClock.now.advanced(by: .milliseconds(timeout))
                var started = false
                while generation == token && !Task.isCancelled {
                    if item.status == .failed { throw AudioStreamError.resolveFailed }
                    guard playback.videoClock(for: id) != nil else {
                        // Audio preparation and an intentional pause during preparation are
                        // not first-frame failures. The stage may still be dismissed.
                        deadline = ContinuousClock.now.advanced(by: .milliseconds(timeout))
                        try await Task.sleep(for: .milliseconds(100))
                        continue
                    }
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
        let playing = audio.playing
        if !playing { deck.pause() }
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

private final class OriginalRangeTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let mobile = OriginalRangeTransport(cellular: true)
    static let wifi = OriginalRangeTransport(cellular: false)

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
