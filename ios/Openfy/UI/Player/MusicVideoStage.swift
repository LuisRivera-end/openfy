import AVFoundation
import SwiftUI
import UIKit

/// Used by both the expanded player and Big Picture.
struct MusicVideoToggle: View {
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        let constrained = video.access == .constrained
        let local = playback.current?.source != "youtube"
        let disabled = !video.isEnabled && (constrained || local)
        OpenfyPill(
            video.isEnabled ? "Canción" : "Vídeo",
            systemImage: video.isEnabled ? "music.note" : "play.rectangle",
            accessibilityLabel: video.isEnabled ? "Cambiar a canción" : "Cambiar a vídeo"
        ) {
            video.setEnabled(!video.isEnabled)
        }
        .disabled(disabled)
        .accessibilityValue(disabled ? (local ? "Solo audio" : "Modo de datos reducidos") : "")
        .accessibilityIdentifier("openfy.video.toggle")
    }
}

struct MusicVideoStage: View {
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.openfyColors) private var colors
    @StateObject private var renderer = MusicVideoRenderer()
    @State private var retry = 0

    private struct Request: Equatable {
        let active: Bool
        let track: Track?
        let access: MusicVideoPlayer.Access
        let presentation: UUID
        let retry: Int
    }

    var body: some View {
        let request = Request(active: phase == .active && video.isEnabled, track: playback.current,
                              access: video.access, presentation: video.presentationID, retry: retry)
        ZStack {
            colors.surface
            VideoSurface(playerLayer: renderer.layer)
                .accessibilityHidden(true)
            if request.active {
                switch request.access {
                case .checking:
                    loading
                case .constrained:
                    notice("Vídeo desactivado en el modo de datos reducidos.")
                case .offline:
                    notice("Se necesita conexión para ver el vídeo.")
                case .consent:
                    notice("¿Permitir el uso de datos móviles para los vídeos?", action: "Permitir") {
                        video.authorizeCellular()
                    }
                case .stream:
                    switch renderer.state {
                    case .loading: loading
                    case .unavailable: notice("Esta canción no tiene vídeo disponible.")
                    case .failed: notice("No se pudo cargar el vídeo.", action: "Reintentar") { retry += 1 }
                    case .displaying:
                        Color.clear
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Vídeo de \(playback.current?.title ?? "")")
                            .accessibilityIdentifier("openfy.video.playing")
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: colors.radii.player, style: .continuous))
        .task(id: request) {
            guard !Task.isCancelled else { return }
            guard request.active, let track = request.track, case .stream(let cellular) = request.access else {
                renderer.stop()
                return
            }
            await renderer.run(track: track, explicit: video.explicitVideoId == track.videoId,
                               cellular: cellular, catalog: video.catalog, playback: playback)
        }
        .onChange(of: playback.position) { _, _ in renderer.synchronize(playback) }
        .onChange(of: playback.status) { _, _ in renderer.synchronize(playback, force: true) }
        .onChange(of: phase) { _, phase in if phase != .active { renderer.stop() } }
        .onDisappear { renderer.stop() }
    }

    private var loading: some View {
        ProgressView("Cargando vídeo")
            .tint(colors.accent)
            .foregroundStyle(colors.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.surface)
    }

    private func notice(_ text: String, action: String? = nil, perform: @escaping () -> Void = {}) -> some View {
        let content = VStack(spacing: Theme.Spacing.sm) {
            Text(text)
                .openfyFont(.bodyMedium)
                .multilineTextAlignment(.center)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
            if let action { OpenfyPill(action, action: perform) }
            OpenfyPill("Volver a canción", systemImage: "music.note") { video.setEnabled(false) }
        }
        .padding(Theme.Spacing.md)
        return ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content.frame(maxWidth: .infinity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.surface)
    }
}

private struct VideoSurface: UIViewRepresentable {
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
