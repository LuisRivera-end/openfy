import AVFoundation
import SwiftUI
import UIKit

/// Used by both the expanded player and Big Picture.
struct MusicVideoToggle: View {
    var compact = false
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let constrained = video.access == .constrained
        let local = playback.current?.source != "youtube"
        let disabled = !video.isEnabled && (constrained || local)
        let icon = video.isEnabled ? "music.note" : "play.rectangle"
        let label = video.isEnabled ? "Cambiar a canción" : "Cambiar a vídeo"
        Group {
            if compact || typeSize.isAccessibilitySize {
                Button {
                    video.setEnabled(!video.isEnabled)
                } label: {
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .foregroundStyle(.white)
                        .background(Color.white.opacity(compact ? 0.14 : 0), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(label)
            } else {
                OpenfyPill(video.isEnabled ? "Canción" : "Vídeo", systemImage: icon, accessibilityLabel: label) {
                    video.setEnabled(!video.isEnabled)
                }
            }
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
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Vídeo de \(playback.current?.title ?? "")")
                .accessibilityIdentifier("openfy.video.playing")
                .accessibilityHidden(!(request.active && renderer.state == .displaying && {
                    if case .stream = request.access { return true }
                    return false
                }()))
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
                        EmptyView()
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


/// Identity is tied to the query or artist by the parent. Pagination never replaces existing rows.
struct MusicVideoResults: View {
    enum Source {
        case search(String)
        case artist(String, width: CGFloat)
    }

    let source: Source
    var onOpen: () -> Void = {}
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var clips: [YouTubeSong] = []
    @State private var cursor: String?
    @State private var request = 0
    @State private var completedRequest: Int?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        Group {
            switch source {
            case .search:
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(clips) { song in
                        card(song, prefix: "openfy.search.video")
                    }
                    if clips.isEmpty && !loading && error == nil {
                        Text("No se encontraron vídeos.")
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    footer
                }
            case .artist(_, let width):
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    if loading || !clips.isEmpty || error != nil {
                        OpenfySectionHeader("Vídeos")
                            .padding(.horizontal, OpenfyLayout.gutter)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                                ForEach(clips) { song in
                                    card(song, prefix: "openfy.artist.video")
                                        .frame(width: max(1, min(width - 2 * OpenfyLayout.gutter, typeSize.isAccessibilitySize ? 300 : 216)))
                                }
                                footer
                            }
                            .padding(.horizontal, OpenfyLayout.gutter)
                        }
                    }
                }
            }
        }
        .task(id: request) { await loadPage() }
    }

    @ViewBuilder
    private var footer: some View {
        if loading {
            ProgressView("Cargando vídeos")
        } else if let error {
            VStack(alignment: .leading) {
                Text(error).openfyFont(.bodySmall).foregroundStyle(colors.secondaryForeground)
                OpenfyPill("Reintentar") { request += 1 }
            }
        } else if cursor != nil {
            OpenfyPill("Cargar más vídeos") { request += 1 }
        }
    }

    private func card(_ song: YouTubeSong, prefix: String) -> some View {
        let byline = song.artists.joined(separator: ", ")
        return Button {
            onOpen()
            video.open(song, playback: playback)
        } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        ArtworkView(source: song.artwork, resolution: .sized(380), aspectRatio: 16.0 / 9.0)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: colors.radii.art))
                    .overlay {
                        Image(systemName: "play.fill")
                            .foregroundStyle(colors.text)
                            .frame(width: 44, height: 44)
                            .background(colors.surface.opacity(0.9), in: Circle())
                    }
                Text(song.title)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if !byline.isEmpty {
                    Text(byline)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("Reproducir vídeo de \(song.title), \(byline)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("\(prefix).\(song.videoId)")
        .disabled(video.access == .constrained)
        .accessibilityHint(video.access == .constrained ? "Modo de datos reducidos" : "")
    }

    @MainActor
    private func loadPage() async {
        guard request != completedRequest else { return }
        loading = true
        error = nil
        do {
            let page: VideoPage
            switch source {
            case let .search(query):
                if cursor == nil { try await Task.sleep(for: .milliseconds(300)) }
                page = try await video.catalog.searchVideos(query, cursor: cursor)
            case let .artist(id, _):
                page = try await video.catalog.artistVideos(id, cursor: cursor)
            }
            try Task.checkCancellation()
            var seen = Set(clips.map(\.videoId))
            clips += page.videos.filter {
                ListeningEntryCodec.isValidYouTubeVideoId($0.videoId) && seen.insert($0.videoId).inserted
            }
            cursor = page.nextCursor == cursor ? nil : page.nextCursor
        } catch {
            guard !Task.isCancelled else { return }
            self.error = catalogMessage(error)
        }
        completedRequest = request
        loading = false
    }
}
