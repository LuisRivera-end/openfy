import SwiftUI
import UIKit

/// Device-only QA surface. Real provider and AVPlayer. No automatic retry or upload.
@MainActor
struct AccessSeriesView: View {
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.scenePhase) private var phase
    @State private var report = ""
    @State private var current = ""
    @State private var running = false
    @State private var worker: Task<Void, Never>?
    private static var denied: [String: String] = [:]
    static func record(_ code: String, id: String) { denied[id] = code }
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
                    Text("Usa Wi-Fi y mantén esta pantalla abierta. Se escucharán unos tres segundos por canción. La serie se detiene si YouTube deniega el acceso.")
                    if running {
                        Text(current).bold()
                        Button("Detener", role: .destructive) { worker?.cancel() }
                    } else if report.isEmpty {
                        Button("Probar 10 canciones") {
                            running = true
                            worker = Task { await measure() }
                        }
                    } else {
                        ShareLink(item: report) { Label("Compartir informe", systemImage: "square.and.arrow.up") }
                    }
                }
                if !report.isEmpty {
                    Section("Resultados locales") {
                        Text(report).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }.navigationTitle("Openfy QA")
        }.onChange(of: phase) { _, value in
            if value != .active { worker?.cancel() }
        }
    }

    private func measure() async {
        defer { player.pause(); running = false; worker = nil }
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        report = "iPhone · iOS \(UIDevice.current.systemVersion)\nID / inicio ms / resultado\n"
        for (id, title, artist) in Self.songs {
            guard !Task.isCancelled else { report += "Interrumpida\n"; return }
            current = "\(title) · \(artist)"
            let song = Track(videoId: id, title: title, artists: [artist], album: nil, artwork: nil, duration: nil)
            let start = ProcessInfo.processInfo.systemUptime
            player.play([song])
            var first: Int?
            var result = "TIEMPO_AGOTADO"
            while !Task.isCancelled {
                let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                if let reason = Self.denied[id] { result = reason; break }
                if case .failed = player.status { result = "ERROR_AUDIO"; break }
                guard player.current?.videoId == id else { result = "CAMBIO"; break }
                let time = player.qaPosition
                if time.isFinite && time >= 0.02 {
                    if first == nil { first = ms }
                    if time >= 3.05 { result = "OK"; break }
                }
                if ms > 35000 { break }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            player.pause()
            if Task.isCancelled { report += "Interrumpida\n"; return }
            report += "\(id) / \(first.map { String($0) } ?? "—") / \(result)\n"
            if result != "OK" { return }
        }
        report += "Serie completa\n"
    }
}
