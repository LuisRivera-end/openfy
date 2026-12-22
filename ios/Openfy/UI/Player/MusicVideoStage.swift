import AVFoundation
import SwiftUI
import UIKit

/// Used by both the expanded player and Big Picture.
struct MusicVideoToggle: View {
    var compact = false
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Discovery: Equatable {
        let track: Track?
        let access: MusicVideoPlayer.Access
    }

    var body: some View {
        let request = Discovery(track: playback.current, access: video.access)
        HStack(spacing: 0) {
            if video.canOffer(request.track) { toggle }
        }
        .task(id: request) {
            if !video.isEnabled, let track = request.track { await video.resolve(track) }
        }
    }

    private var toggle: some View {
        let icon = video.isEnabled ? "music.note" : "play.rectangle"
        let label = video.isEnabled ? String(localized: "Cambiar a canción") : String(localized: "Cambiar a vídeo")
        return Group {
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
                Button { video.setEnabled(!video.isEnabled) } label: {
                    Label(label, systemImage: icon)
                        .openfyFont(.labelSmall)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.14), in: Capsule())
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(label)
            }
        }
        .accessibilityIdentifier("openfy.video.toggle")
    }
}

struct VideoCaptionsButton: View {
    @EnvironmentObject private var lyrics: LyricsModel
    @EnvironmentObject private var video: MusicVideoPlayer
    @Environment(\.openfyColors) private var colors

    var body: some View {
        if case let .loaded(result) = lyrics.state, result.status == .synced, !result.lines.isEmpty {
            Button {
                video.captionsEnabled.toggle()
            } label: {
                Image(systemName: video.captionsEnabled ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(video.captionsEnabled ? colors.accentText : .white)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Subtítulos")
            .accessibilityAddTraits(video.captionsEnabled ? .isSelected : [])
        }
    }
}

struct MusicVideoStage: View {
    var captionInset: CGFloat = 12
    @EnvironmentObject private var lyrics: LyricsModel
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.openfyColors) private var colors
    @StateObject private var renderer = MusicVideoRenderer()

    private struct Request: Equatable {
        let active: Bool
        let clipID: String?
        let access: MusicVideoPlayer.Access
        let presentation: UUID
    }

    var body: some View {
        let request = Request(active: phase == .active && video.isEnabled, clipID: video.clipID,
                              access: video.access, presentation: video.presentationID)
        ZStack {
            Color.black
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
                    if video.stage == .failed {
                        notice("No se pudo cargar el vídeo.", action: "Reintentar") { video.retry() }
                    } else if request.clipID == nil || renderer.state == .loading {
                        loading
                    } else {
                        if video.captionsEnabled, case let .loaded(result) = lyrics.state,
                           result.status == .synced,
                           let index = activeLyricsLine(lines: result.lines, time: playback.songPosition),
                           !result.lines[index].text.isEmpty {
                            Text(result.lines[index].text)
                                .openfyFont(.titleSmall)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6))
                                .padding(.horizontal, 16)
                                .padding(.bottom, captionInset)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .clipped()
        .task(id: request) {
            guard !Task.isCancelled else { return }
            guard request.active, let id = request.clipID, case .stream(let cellular) = request.access else {
                renderer.stop()
                return
            }
            await renderer.run(id: id, cellular: cellular, video: video, playback: playback)
        }
        .onChange(of: playback.position) { old, new in
            if playback.status == .paused || abs(new - old) > 1 { renderer.synchronize(playback) }
        }
        .onChange(of: playback.status) { _, _ in renderer.synchronize(playback) }
        .onChange(of: phase) { _, phase in if phase != .active { renderer.stop() } }
        .onDisappear { renderer.stop() }
    }

    private var loading: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * 0.8
            ZStack {
                Color.black
                ArtworkView(source: playback.current?.artwork, resolution: .large, cornerRadius: 12)
                    .frame(width: side, height: side)
                    .accessibilityHidden(true)
                ProgressView()
                    .tint(.white)
                    .padding(12)
                    .background(.black.opacity(0.75), in: Circle())
                    .accessibilityLabel("Cargando vídeo")
            }
        }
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
        .background(Color.black)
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


struct VideoCardMetadata {
    let subtitle: String
    let duration: String?

    init(_ song: YouTubeSong, artistShelf: Bool) {
        let artists = song.artists.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let views = song.views?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        subtitle = artistShelf && !views.isEmpty ? views
            : [artists, views].filter { !$0.isEmpty }.joined(separator: " · ")
        duration = song.duration.flatMap { seconds in
            guard seconds >= 1, seconds < Double(Int.max) else { return nil }
            return Theme.TimeFormat.mmss(seconds)
        }
    }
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
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 400 : 232),
                                                  spacing: Theme.Spacing.md, alignment: .top)], spacing: 18) {
                        ForEach(clips) { song in
                            card(song, artistShelf: false)
                        }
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
                        OpenfySectionHeader("Vídeos musicales")
                            .padding(.horizontal, OpenfyLayout.gutter)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                                ForEach(clips) { song in
                                    card(song, artistShelf: true)
                                        .frame(width: max(1, min(width - 2 * OpenfyLayout.gutter, typeSize.isAccessibilitySize ? 300 : 224)))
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
        .task(id: video.access) { await video.warmSession() }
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

    private func card(_ song: YouTubeSong, artistShelf: Bool) -> some View {
        let prefix = artistShelf ? "openfy.artist.video" : "openfy.search.video"
        let meta = VideoCardMetadata(song, artistShelf: artistShelf)
        let current = playback.current?.songId == SongRecord.youtubeId(song.videoId)
        let framed = colors.style == .glass || colors.style == .clay
        let label = ["Reproducir vídeo de \(song.title)", meta.subtitle, meta.duration ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        return Button {
            onOpen()
            video.open(song, in: clips, playback: playback)
        } label: {
            let content = VStack(alignment: .leading, spacing: 8) {
                ArtworkView(source: song.artwork, resolution: .large,
                            cornerRadius: framed ? colors.radii.art : colors.radii.card, aspectRatio: 16.0 / 9.0)
                    .overlay(alignment: .bottomTrailing) {
                        if let duration = meta.duration {
                            Text(duration)
                                .openfyFont(.labelSmall, monospacedDigits: true)
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6))
                                .padding(artistShelf ? 6 : 8)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        if current {
                            Image(systemName: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(colors.onAccent)
                                .frame(width: 32, height: 32)
                                .background(colors.accent, in: Circle())
                                .padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .openfyFont(.titleSmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(current ? colors.accentText : colors.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if !meta.subtitle.isEmpty {
                        Text(meta.subtitle)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            if framed {
                content.padding(artistShelf ? 8 : 10)
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .contentShape(Rectangle())
            } else {
                content.contentShape(Rectangle())
            }
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(current ? "Sonando ahora" : "")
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
