import AppKit
import AVFoundation
import Combine
import SwiftUI

/// A presentation borrows the one renderer. Moving its layer never changes the
/// audio item, seeks, or re-enters MusicVideoRenderer.run for the same request.
@MainActor
final class VideoStageOwner: NSObject {
    static let shared = VideoStageOwner()

    struct Request: Equatable {
        let id: String
        let cellular: Bool
        let presentation: UUID
    }

    private weak var expanded: VideoSurfaceView?
    private weak var full: VideoSurfaceView?
    private var request: Request?
    private var run: Task<Void, Never>?
    private var retirement: Task<Void, Never>?
    private(set) var renderer: MusicVideoRenderer?

    func attach(_ view: VideoSurfaceView, fills: Bool, request next: Request,
                video: MusicVideoPlayer, playback: PlaybackController) {
        retirement?.cancel()
        retirement = nil
        if expanded === view { expanded = nil }
        if full === view { full = nil }
        if fills { full = view } else { expanded = view }
        if renderer == nil {
            NotificationCenter.default.addObserver(self, selector: #selector(terminate),
                                                   name: NSApplication.willTerminateNotification, object: nil)
        }
        let stage = renderer ?? MusicVideoRenderer()
        renderer = stage
        mount(stage.layer)
        guard request != next else { return }
        request = next
        run?.cancel()
        stage.stop()
        run = Task { @MainActor [weak stage, weak video, weak playback] in
            guard !Task.isCancelled, let stage, let video, let playback else { return }
            await stage.run(id: next.id, cellular: next.cellular, video: video, playback: playback)
        }
    }

    private func mount(_ layer: AVPlayerLayer) {
        let destination = full ?? expanded
        if destination?.picture === layer, layer.superlayer === destination?.layer { return }
        expanded?.picture = nil
        full?.picture = nil
        layer.removeFromSuperlayer()
        destination?.picture = layer
        destination?.layer?.addSublayer(layer)
        destination?.needsLayout = true
    }

    func detach(_ view: VideoSurfaceView) {
        guard expanded === view || full === view else { return }
        if expanded === view { expanded = nil }
        if full === view { full = nil }
        view.picture = nil
        guard let renderer else { return }
        mount(renderer.layer)
        guard full == nil, expanded == nil else { return }
        // SwiftUI may dismantle the old surface before installing its replacement
        // in the same transaction. The layer is already off screen.
        retirement = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self, self.full == nil, self.expanded == nil else { return }
            self.stop()
        }
    }

    @objc private func terminate(_ notification: Notification) { stop() }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        retirement?.cancel()
        retirement = nil
        run?.cancel()
        run = nil
        request = nil
        expanded?.picture = nil
        full?.picture = nil
        expanded = nil
        full = nil
        renderer?.layer.removeFromSuperlayer()
        renderer?.stop()
        renderer = nil
    }
}

final class VideoSurfaceView: NSView {
    weak var picture: AVPlayerLayer?

    override func layout() {
        super.layout()
        guard let picture, picture.superlayer === layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }
}

private struct VideoSurface: NSViewRepresentable {
    let request: VideoStageOwner.Request
    let fills: Bool
    let video: MusicVideoPlayer
    let playback: PlaybackController

    func makeNSView(context: Context) -> VideoSurfaceView {
        let view = VideoSurfaceView(frame: .zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: VideoSurfaceView, context: Context) {
        VideoStageOwner.shared.attach(view, fills: fills, request: request, video: video, playback: playback)
    }

    static func dismantleNSView(_ view: VideoSurfaceView, coordinator: ()) {
        VideoStageOwner.shared.detach(view)
    }
}

struct VideoStage: View {
    var fills = false
    @Environment(PictureSession.self) private var presentation: PictureSession?
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.bigPictureResting) private var resting
    @Environment(\.openfyColors) private var colors
    private let mac = MacServices.shared

    static func draws(active: Bool, enabled: Bool, local: Bool) -> Bool { active && enabled && local }

    var body: some View {
        ZStack {
            colors.scrim
            if Self.draws(active: phase == .active, enabled: video.isEnabled, local: mac.link.target == nil) {
                switch video.access {
                case .checking: loading
                case .constrained: notice("Vídeo desactivado en el modo de datos reducidos.")
                case .offline: notice("Se necesita conexión para ver el vídeo.")
                case .consent:
                    notice("¿Permitir el uso de datos móviles para los vídeos?", action: "Permitir") {
                        video.authorizeCellular()
                    }
                case .stream(let cellular): stream(cellular: cellular)
                }
            }
        }
        .clipped()
    }

    @ViewBuilder private func stream(cellular: Bool) -> some View {
        if video.stage == .failed {
            notice("No se pudo cargar el vídeo.", action: "Reintentar") { video.retry() }
        } else if let id = video.clipID, playback.audibleTrack?.videoId == id {
            let request = VideoStageOwner.Request(id: id, cellular: cellular, presentation: video.presentationID)
            VideoSurface(request: request, fills: presentation != nil, video: video, playback: playback)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Vídeo de \(playback.current?.title ?? "")")
                .accessibilityIdentifier("openfy.video.playing")
            VideoOverlay(inset: fills ? (resting ? 24 : 134) : 12, captions: video.captionsEnabled)
        } else {
            loading
        }
    }

    private var loading: some View {
        ProgressView().tint(colors.overlay).accessibilityLabel("Cargando vídeo")
    }

    private func notice(_ message: LocalizedStringKey, action: LocalizedStringKey? = nil,
                        perform: @escaping () -> Void = {}) -> some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text(message).multilineTextAlignment(.center).foregroundStyle(colors.overlay)
            if let action { Button(action, action: perform) }
            Button("Volver a canción") { mac.intent.perform(.video(false)) }
        }
        .controlSize(.large)
        .padding()
    }
}

private struct VideoOverlay: View {
    let inset: CGFloat
    let captions: Bool
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var lyrics: LyricsModel
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var displaying = false

    var body: some View {
        ZStack {
            if !displaying {
                ProgressView().tint(colors.overlay).accessibilityLabel("Cargando vídeo")
            } else if captions, case .loaded(let result) = lyrics.state, result.status == .synced,
                      let index = activeLyricsLine(lines: result.lines, time: playback.songPosition),
                      result.lines.indices.contains(index), !result.lines[index].text.isEmpty {
                Text(result.lines[index].text)
                    .openfyFont(.titleSmall)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(colors.overlay)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(colors.scrim.opacity(opaque ? 1 : 0.78),
                                in: RoundedRectangle(cornerRadius: colors.radii.control))
                    .padding(.horizontal, 16).padding(.bottom, inset)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .allowsHitTesting(false)
        .task(id: playback.audibleTrack?.videoId) {
            await Task.yield()
            guard !Task.isCancelled, let renderer = VideoStageOwner.shared.renderer else { return }
            for await state in renderer.$state.values {
                guard !Task.isCancelled else { return }
                displaying = state == .displaying
            }
        }
        .onChange(of: playback.position) { old, next in
            if playback.status == .paused || abs(next - old) > 1 {
                VideoStageOwner.shared.renderer?.synchronize(playback)
            }
        }
        .onChange(of: playback.status) { _, _ in VideoStageOwner.shared.renderer?.synchronize(playback) }
    }
}
