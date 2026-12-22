import AVFoundation
import SwiftUI
import UIKit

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
    @State private var control = false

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
                    control = false
                    work = Task { @MainActor in await start() }
                }.accessibilityIdentifier("trial.start")
                Button("Medir control local") {
                    results = []
                    finished = false
                    control = true
                    work = Task { @MainActor in await start() }
                }.accessibilityIdentifier("trial.control")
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
        let ids = control ? ["lab00000001", "lab00000002", "lab00000003"] : ["kJQP7kiw5Fk", "JGwWNGJdvx8", "4NRXx6U8ABQ"]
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

    private func recording(seconds: Int) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
            ])
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100), let data = buffer.floatChannelData else { throw URLError(.unknown) }
            buffer.frameLength = buffer.frameCapacity
            data[0].update(repeating: 0, count: 44100)
            for _ in 0..<seconds { try file.write(from: buffer) }
        }
        return try Data(contentsOf: url)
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
        let audioLoader: YouTubeResourceLoader
        if control {
            let audio = try recording(seconds: 16)
            audioLoader = YouTubeResourceLoader { key in
                YouTubeAudioStream(videoId: key, resolve: { _, _ in
                    try await Task.sleep(for: .milliseconds(100))
                    return ResolvedAudio(url: "https://fixture.googlevideo.com/audio", mime: "audio/mp4",
                                         bytes: Int64(audio.count), expires: 0, resource: key)
                }, fetch: { _, range in audio.subdata(in: Int(range.lowerBound)..<Int(range.upperBound)) })
            }
        } else { audioLoader = YouTubeResourceLoader(catalog: catalog) }
        let playback = PlaybackController(loader: audioLoader, store: PlaybackSessionStore(defaults: defaults), musicVideo: video)
        playback.muteForTrial()
        let renderer = MusicVideoRenderer()
        renderer.benchmarkOriginal = original
        displaying = false
        layer = renderer.layer
        try await Task.sleep(for: .milliseconds(150))
        let song = YouTubeSong(videoId: id, title: "Timing", artists: ["Openfy"], duration: 240, videoType: "OMV")
        var result: [String: Any] = ["id": id, "local": control, "baseline": original]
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
            guard let picture = renderer.layer.player else { throw URLError(.unknown) }
            let seconds = picture.currentTime().seconds
            if renderer.layer.isReadyForDisplay && result["frame"] == nil { result["frame"] = ms }
            if renderer.state == .displaying && result["visible"] == nil { result["visible"] = ms; displaying = true }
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
        let code = await access.result
        result["provider"] = control ? "local" : code
        result["fallbackAvailable"] = video.fallbackID == id
        result["fallbackStarted"] = renderer.attemptedForTrial
        result["fallbackUsed"] = renderer.usedFallback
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
