import AVFoundation
import SwiftUI
import UIKit

/// Keep the diagnostic independent of the user's queue, downloads and listening history.
private actor AccessFailure {
    private(set) var code: String?

    func record(_ error: Error) {
        guard case let ProviderError.provider(label, _, _, _, _) = error, let label,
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
                    Text("Se reproducirán 35 segundos de la primera canción y tres de cada una de las demás por internet. La prueba se detiene ante el primer fallo. Tu cola y tu historial se conservan.")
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
            .background(NavigationTitleFont().frame(width: 0, height: 0))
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
        report += "Bloques por lectura (L). Posición+tamaño en bytes, inicio→fin y entrega al cargador en ms. Los envíos HLS se indican aparte. Recuperación desde el fallo hasta entregar el mismo tramo.\n"
        let songs = reverseOrder ? Array(Self.songs.reversed()) : Self.songs
        for (index, song) in songs.enumerated() {
            let (id, title, artist) = song
            guard !Task.isCancelled, !playback.isPlaying else { report += "Interrumpida\n"; return }
            current = "\(title) · \(artist)"
            let failure = AccessFailure()
            let trace = AudioStartupTrace()
            let loader = YouTubeResourceLoader { videoID in
                YouTubeAudioStream(videoId: videoID, trace: trace, resolve: { key, renew in
                    trace.mark(.resolve)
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
                    let data = try await YouTubeAudioStream.fetch(url: url, range: range, metrics: metrics)
                    trace.received(bytes: data.count, metrics: metrics.summary)
                    return data
                })
            }
            let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: id))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            var origin: IndexedAudioOrigin?
            var mode = "MP4"
            var selected = asset
            do {
                if let prepared = try await IndexedAudioOrigin.prepare(loader.stream(for: id)) {
                    origin = prepared.origin
                    selected = AVURLAsset(url: prepared.url)
                    mode = "HLS"
                }
            } catch {
                if Task.isCancelled { report += "Interrumpida\n"; return }
                let reason = await failure.code ?? "ERROR_AUDIO"
                report += "\(id) / — / \(reason)\n\(trace.summary())\nProveedor: \(calls.drain())\n"
                return
            }
            defer { origin?.stop() }
            guard !Task.isCancelled, !playback.isPlaying else { report += "Interrumpida\n"; return }
            var item = AVPlayerItem(asset: selected)
            item.preferredForwardBufferDuration = 30
            player.replaceCurrentItem(with: item)
            player.play()
            var first: Int?
            var lastProgress = 0
            var maxGap = 0
            var previousTime = 0.0
            let target = index == 0 ? 35.05 : 3.05
            var result = "TIEMPO_AGOTADO"
            while !Task.isCancelled {
                let ms = trace.elapsed
                if item.status == .readyToPlay { trace.mark(.ready, at: ms) }
                if player.timeControlStatus == .playing { trace.mark(.playing, at: ms) }
                if let reason = await failure.code { result = reason; break }
                if item.status == .failed {
                    if first == nil, let current = origin, !current.upstreamFailed {
                        current.stop()
                        origin = nil
                        mode = "MP4-respaldo"
                        item = AVPlayerItem(asset: asset)
                        item.preferredForwardBufferDuration = 30
                        player.replaceCurrentItem(with: item)
                        player.play()
                        continue
                    }
                    result = "ERROR_AUDIO"
                    break
                }
                let time = player.currentTime().seconds
                if player.timeControlStatus == .playing && time.isFinite && time >= 0.02 {
                    if first == nil { first = ms; lastProgress = ms }
                    if time > previousTime {
                        maxGap = max(maxGap, ms - lastProgress)
                        previousTime = time
                        lastProgress = ms
                    }
                    if time >= target { result = "OK"; break }
                }
                if ms > 35000 + Int(target * 1000) { break }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            let stalls = item.accessLog()?.events.reduce(0) { $0 + max(0, $1.numberOfStalls) }
            let continuity = "ruta=\(mode) avanceMs=\(Int(previousTime * 1000)) intervaloMáximoMs=\(maxGap) cortesAV=\(stalls.map(String.init) ?? "—")"
            player.pause()
            player.replaceCurrentItem(with: nil)
            withExtendedLifetime(loader) {}
            if Task.isCancelled { report += "Interrumpida\n"; return }
            report += "\(id) / \(first.map { String($0) } ?? "—") / \(result)\n"
            report += "\(trace.summary())\n\(continuity)\nProveedor: \(calls.drain())\n\n"
            if result != "OK" { return }
        }
        report += "Serie completa\n"
    }
}
