import AVFoundation
import SwiftUI

/// Keeps the YouTube access diagnostic independent of the user's queue, downloads, and listening history.
private actor MacAccessFailure {
    private(set) var code: String?

    func record(_ error: Error) {
        guard case let ProviderError.provider(label, _, _, _, _) = error, let label,
              ["HUMAN_CHECK", "LOGIN_REQUIRED", "UNAVAILABLE", "UNSUPPORTED_FORMAT"].contains(label)
        else { return }
        if code == nil { code = label }
    }
}

/// macOS twin of iOS's `AccessSeriesView`: measures startup and playback continuity for 10 fixed YouTube
/// tracks using an isolated `AVPlayer`, stopping on the first failure, cancellation, or window hide.
struct AudioTestPage: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var report = ""
    @State private var current = ""
    @State private var running = false
    @State private var reverseOrder = false
    @State private var copied = false
    @State private var worker: Task<Void, Never>?

    static let songs: [(id: String, title: String, artist: String)] = [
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
        VStack(spacing: 0) {
            headerBar
            OpenfyDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    controlsCard
                    if !report.isEmpty {
                        resultsCard
                    }
                }
                .padding(Theme.Spacing.lg)
            }
        }
        .background(OpenfyScreenBackground())
        .frame(minWidth: 560, minHeight: 460)
        .onChange(of: phase) { _, value in
            if value != .active { cancelDiagnostic() }
        }
        .onChange(of: playback.isPlaying) { _, value in
            if value { cancelDiagnostic() }
        }
        .onDisappear {
            cancelDiagnostic()
        }
    }

    private var headerBar: some View {
        HStack {
            Text("Prueba de YouTube")
                .appFont(.title3.weight(.bold))
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Cerrar") {
                cancelDiagnostic()
                dismiss()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.sm)
    }

    private var controlsCard: some View {
        SettingsSectionCard("Diagnóstico de 10 canciones") {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Se reproducirán 35 segundos de la primera canción y tres de cada una de las demás por internet. La prueba se detiene ante el primer fallo. Tu cola y tu historial se conservan.")
                    .appFont(.footnote)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)

                if running {
                    HStack(spacing: Theme.Spacing.sm) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(colors.accent)
                        Text(current)
                            .appFont(.rowTitle.weight(.semibold))
                            .foregroundStyle(colors.text)
                        Spacer()
                        Button("Detener", role: .destructive) {
                            cancelDiagnostic()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier(SettingsIdentifiers.audioTestStop)
                    }
                } else {
                    if playback.isPlaying {
                        Text("Pausa la música antes de empezar.")
                            .appFont(.footnote.weight(.medium))
                            .foregroundStyle(colors.danger)
                    }

                    Toggle("Invertir el orden", isOn: $reverseOrder)
                        .toggleStyle(.switch)
                        .tint(colors.accent)
                        .accessibilityIdentifier(SettingsIdentifiers.audioTestReverse)

                    HStack(spacing: Theme.Spacing.sm) {
                        Button(report.isEmpty ? "Probar 10 canciones" : "Ejecutar de nuevo") {
                            startDiagnostic()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(colors.accent)
                        .disabled(playback.isPlaying)
                        .accessibilityIdentifier(SettingsIdentifiers.audioTestRun)

                        if !report.isEmpty {
                            Button {
                                PlatformActions.share([report])
                            } label: {
                                Label("Compartir informe", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)

                            Button(copied ? "Copiado" : "Copiar informe") {
                                PlatformActions.copy(report)
                                copied = true
                                PlatformFeedback.announce(AppearancePreferences.localized("Informe copiado.", locale: locale))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(Theme.Spacing.md)
        }
    }

    private var resultsCard: some View {
        SettingsSectionCard("Resultados locales") {
            Text(verbatim: report)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(colors.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
        }
    }

    private func startDiagnostic() {
        copied = false
        report = ""
        running = true
        worker?.cancel()
        worker = Task { @MainActor in
            await measure()
        }
    }

    private func cancelDiagnostic() {
        worker?.cancel()
        worker = nil
    }

    private func measure() async {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleSystemSleepDisabled, .userInitiated],
            reason: "Openfy YouTube audio diagnostic"
        )
        let player = AVPlayer()
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
            ProcessInfo.processInfo.endActivity(activity)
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
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        report = "Openfy \(build) · macOS \(osVersion)\nID / inicio ms / resultado\n"
        report += "Orden \(reverseOrder ? "inverso" : "normal"). Hitos desde la selección en ms. Duraciones de red en ms, TLS incluido en conexión. — indica dato no disponible.\n"
        report += "Bloques por lectura (L). Posición+tamaño en bytes, inicio→fin y entrega al cargador en ms. Los envíos HLS se indican aparte. Recuperación desde el fallo hasta entregar el mismo tramo.\n"

        let songs = reverseOrder ? Array(Self.songs.reversed()) : Self.songs
        for (index, song) in songs.enumerated() {
            guard !Task.isCancelled, !playback.isPlaying else {
                report += "Interrumpida\n"
                return
            }
            current = "\(song.title) · \(song.artist)"
            let failure = MacAccessFailure()
            let trace = AudioStartupTrace()
            let loader = YouTubeResourceLoader { videoID in
                YouTubeAudioStream(videoId: videoID, trace: trace, resolve: { key, renew in
                    trace.mark(.resolve)
                    do {
                        if index == 0 && !renew {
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

            let asset = AVURLAsset(url: YouTubeResourceLoader.url(for: song.id))
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
            var origin: IndexedAudioOrigin?
            var mode = "MP4"
            var selected = asset
            do {
                if let prepared = try await IndexedAudioOrigin.prepare(loader.stream(for: song.id)) {
                    origin = prepared.origin
                    selected = AVURLAsset(url: prepared.url)
                    mode = "HLS"
                }
            } catch {
                loader.close()
                if Task.isCancelled {
                    report += "Interrumpida\n"
                    return
                }
                let reason = await failure.code ?? "ERROR_AUDIO"
                report += "\(song.id) / — / \(reason)\n\(trace.summary())\nProveedor: \(calls.drain())\n"
                return
            }
            defer {
                origin?.stop()
                loader.close()
            }

            guard !Task.isCancelled, !playback.isPlaying else {
                report += "Interrumpida\n"
                return
            }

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
                    if first == nil, let currentOrigin = origin, !currentOrigin.upstreamFailed {
                        currentOrigin.stop()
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

            if Task.isCancelled {
                report += "Interrumpida\n"
                return
            }
            report += "\(song.id) / \(first.map(String.init) ?? "—") / \(result)\n"
            report += "\(trace.summary())\n\(continuity)\nProveedor: \(calls.drain())\n\n"
            if result != "OK" { return }
        }
        report += "Serie completa\n"
    }
}
