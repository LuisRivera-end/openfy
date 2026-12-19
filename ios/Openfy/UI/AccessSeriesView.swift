import AVFoundation
import SwiftUI
import UIKit

/// Keep the diagnostic independent of the user's queue, downloads and listening history.
private actor AccessFailure {
    private(set) var code: String?

    func record(_ error: Error) {
        guard case let ProviderError.provider(label, _, _) = error, let label,
              ["HUMAN_CHECK", "LOGIN_REQUIRED", "UNAVAILABLE", "UNSUPPORTED_FORMAT"].contains(label)
        else { return }
        if code == nil { code = label }
    }
}

@MainActor
struct AccessSeriesView: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var report = ""
    @State private var current = ""
    @State private var running = false
    @State private var reverseOrder = false
    @State private var worker: Task<Void, Never>?

    static let songs = [
        ("MSBZaf-8gWc", "Get Lucky", "Bryson Andres"),
        ("4-D_Xos8frA", "GET LUCKY!", "YdBB"),
        ("D-cfH1V4RQ0", "Get Lucky (Metal Cover)", "Leo"),
        ("fOqZVUQi0Do", "Get Lucky", "8-Bit Misfits"),
        ("7FKmxYQf_zE", "LYTD (Vocoder Tests)", "Daft Punk y Pharrell Williams"),
        ("qe8Q7mjxjig", "Veridis Quo", "Daft Punk"),
        ("4D7u5KF7SP8", "Get Lucky", "Daft Punk, Pharrell Williams y Nile Rodgers"),
        ("URzOGF_QGls", "Something About Us", "Daft Punk"),
        ("kCOw3s4g0IQ", "Get Lucky (Radio Edit)", "Jayden Anthony"),
        ("ZFZM6jDTWd4", "Giorgio by Moroder", "Daft Punk"),
    ]
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Se reproducirán unos tres segundos de cada canción por internet. La prueba se detiene ante el primer fallo. Tu cola y tu historial se conservan.")
                    if running {
                        Text(current).bold()
                        Button("Detener", role: .destructive) { worker?.cancel() }
                    } else if report.isEmpty {
                        if playback.isPlaying { Text("Pausa la música antes de empezar.") }
                        Toggle("Invertir el orden", isOn: $reverseOrder)
                        Button("Probar 10 canciones") {
                            running = true
                            worker = Task { await measure() }
                        }.disabled(playback.isPlaying)
                    } else {
                        ShareLink(item: report) { Label("Compartir informe", systemImage: "square.and.arrow.up") }
                    }
                }
                if !report.isEmpty {
                    Section("Resultados locales") {
                        Text(report).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Prueba de YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() } } }
        }
        .onChange(of: phase) { _, value in if value != .active { worker?.cancel() } }
        .onChange(of: playback.isPlaying) { _, value in if value { worker?.cancel() } }
        .onDisappear { worker?.cancel() }
    }

    private func measure() async {
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        let player = AVPlayer()
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
            UIApplication.shared.isIdleTimerDisabled = previous
            running = false
            worker = nil
        }
        let calls = ProviderDurations()
        let catalog = Catalog(runtime: ProviderRuntime(http: { request in
            try await ProviderHTTP.shared.perform(request) { stage, duration in
                calls.add(stage, milliseconds: duration)
            }
        }))
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        report = "Openfy \(build) · iOS \(UIDevice.current.systemVersion)\nID / inicio ms / resultado\n"
        report += "Orden \(reverseOrder ? "inverso" : "normal"). Hitos desde la selección en ms. Duraciones de red en ms, TLS incluido en conexión. — indica dato no disponible.\n"
        let songs = reverseOrder ? Array(Self.songs.reversed()) : Self.songs
        for (index, song) in songs.enumerated() {
            let (id, title, artist) = song
            guard !Task.isCancelled, !playback.isPlaying else { report += "Interrumpida\n"; return }
            current = "\(title) · \(artist)"
            let failure = AccessFailure()
            let trace = AudioStartupTrace()
            let loader = YouTubeResourceLoader { videoID in
                YouTubeAudioStream(videoId: videoID, resolve: { key, renew in
                    trace.mark(.resolve)
                    if renew { trace.renewed() }
                    do {
                        if index == 0 && !renew {
                            // Count VM preparation inside the original cold-start interval.
                            let before = trace.elapsed
                            try await catalog.runtime.warm()
                            trace.recordEngine(trace.elapsed - before)
                        }
                        let audio = try await catalog.resolve(key, renew: renew)
                        trace.mark(.resolved)
                        return audio
                    } catch {
                        await failure.record(error)
                        throw error
                    }
                }, fetch: { url, range in
                    let metrics = AudioRequestMetrics()
                    if range.count > 2 { trace.mark(.request) }
                    do {
                        let data = try await YouTubeAudioStream.fetch(url: url, range: range, metrics: metrics)
                        trace.received(bytes: data.count, metrics: metrics.summary)
                        return data
                    } catch {
                        if case let AudioStreamError.badStatus(status) = error { trace.failed(status: status) }
                        throw error
                    }
                })
            }
            let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 30
            player.replaceCurrentItem(with: item)
            player.play()
            var first: Int?
            var result = "TIEMPO_AGOTADO"
            while !Task.isCancelled {
                let ms = trace.elapsed
                if item.status == .readyToPlay { trace.mark(.ready, at: ms) }
                if player.timeControlStatus == .playing { trace.mark(.playing, at: ms) }
                if let reason = await failure.code { result = reason; break }
                if item.status == .failed { result = "ERROR_AUDIO"; break }
                let time = player.currentTime().seconds
                if player.timeControlStatus == .playing && time.isFinite && time >= 0.02 {
                    if first == nil { first = ms }
                    if time >= 3.05 { result = "OK"; break }
                }
                if ms > 35000 { break }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            player.pause()
            player.replaceCurrentItem(with: nil)
            withExtendedLifetime(loader) {}
            if Task.isCancelled { report += "Interrumpida\n"; return }
            report += "\(id) / \(first.map { String($0) } ?? "—") / \(result)\n"
            report += "\(trace.summary())\nProveedor: \(calls.drain())\n\n"
            if result != "OK" { return }
        }
        report += "Serie completa\n"
    }
}
