import SwiftUI

/// Shared song row used across Search, Detail, Library, Playlists, and Downloads.
struct SongRowView: View {
    enum Leading: Equatable, Hashable {
        case artwork
        case number(Int)
    }

    enum SwipeActionsMode {
        case `default`
        case playlist(onRemove: () -> Void)
        case none
    }

    let target: SongActionTarget
    let isCurrent: Bool
    let isPlaying: Bool
    let leading: Leading
    let playlistContext: PlaylistActionContext?
    let swipeActionsMode: SwipeActionsMode
    let onSelect: () -> Void

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var showPlaylistSheet = false
    @State private var errorMessage: String?

    init(
        song: YouTubeSong,
        isCurrent: Bool,
        isPlaying: Bool,
        leading: Leading = .artwork,
        playlistContext: PlaylistActionContext? = nil,
        swipeActions: SwipeActionsMode = .default,
        onSelect: @escaping () -> Void
    ) {
        self.target = .youtube(song)
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.leading = leading
        self.playlistContext = playlistContext
        self.swipeActionsMode = swipeActions
        self.onSelect = onSelect
    }

    init(
        record: SongRecord,
        isCurrent: Bool,
        isPlaying: Bool,
        leading: Leading = .artwork,
        playlistContext: PlaylistActionContext? = nil,
        swipeActions: SwipeActionsMode = .default,
        onSelect: @escaping () -> Void
    ) {
        self.target = .record(record)
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.leading = leading
        self.playlistContext = playlistContext
        self.swipeActionsMode = swipeActions
        self.onSelect = onSelect
    }

    private var isFavorite: Bool {
        library.favoriteIds.contains(target.songId)
    }

    private var downloadState: DownloadState? {
        target.resolvedDownloadState(library.downloadRow(target.songId)?.downloadState)
    }

    private var downloadProgress: Double? {
        downloads.progress[target.songId]
    }

    private var playableTrack: Track? {
        switch target {
        case let .youtube(song):
            return Track(song: song)
        case let .record(record):
            return record.track
        }
    }

    private var accessibilityValueText: String {
        var values: [String] = []
        if isCurrent { values.append(isPlaying ? "En reproducción" : "En pausa") }
        if isFavorite { values.append("Favorita") }
        if downloadState == .ready { values.append("Descargada") }
        return values.joined(separator: ", ")
    }

    private var downloadVoiceOverActionName: String {
        switch downloadState {
        case nil, .removed, .removing:
            return "Descargar"
        case .queued, .downloading:
            return "Pausar descarga"
        case .paused:
            return "Reanudar descarga"
        case .error:
            return "Reintentar descarga"
        case .ready, .verifying:
            return "Quitar descarga"
        }
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            Button(action: onSelect) {
                HStack(spacing: Theme.Spacing.sm) {
                    leadingAccessory

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        HStack(spacing: Theme.Spacing.xs) {
                            if isCurrent && leading == .artwork {
                                Image(systemName: isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                    .font(.caption)
                                    .foregroundStyle(colors.accent)
                                    .accessibilityHidden(true)
                            }
                            Text(target.title)
                                .font(isCurrent ? Theme.Typography.rowTitle.weight(.semibold) : Theme.Typography.rowTitle)
                                .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }

                        let artists = target.artistLine
                        if !artists.isEmpty {
                            Text(artists)
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(colors.textMuted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .layoutPriority(1)
                    .collectionSwipeText()

                    Spacer(minLength: Theme.Spacing.xs)

                    compactDownloadStatus
                        .collectionSwipeAccessory()

                    if let duration = target.durationSeconds, duration > 0 {
                        Text(Theme.TimeFormat.mmss(duration))
                            .font(Theme.Typography.duration)
                            .foregroundStyle(isCurrent ? colors.accentText : colors.textMuted)
                            .fixedSize()
                            .collectionSwipeAccessory()
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(accessibilityValueText)
            .accessibilityHint("Reproduce la canción")
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: "A la cola") {
                enqueueInPlayback()
            }
            .accessibilityAction(named: isFavorite ? "Quitar de favoritas" : "Añadir a favoritas") {
                toggleFavorite()
            }
            .accessibilityAction(named: "Añadir a playlist") {
                showPlaylistSheet = true
            }
            .modifier(
                ConditionalDownloadAccessibilityAction(
                    enabled: target.canDownload,
                    actionName: downloadVoiceOverActionName,
                    action: performPrimaryDownloadAction
                )
            )

            SongMoreButton(
                target: target,
                onAddToPlaylist: { showPlaylistSheet = true },
                onError: { errorMessage = $0 },
                playlist: playlistContext
            )
            .padding(.trailing, Theme.Spacing.xxs)
            .collectionSwipeAccessory()
        }
        .background(
            isCurrent && colors.style != .minimal && colors.style != .clay
                ? colors.surface
                : Color.clear
        )
        .overlay(alignment: .leading) {
            if isCurrent {
                Rectangle()
                    .fill(colors.accent)
                    .frame(width: 3)
                    .padding(.vertical, Theme.Spacing.xs)
                    .accessibilityHidden(true)
            }
        }
        .modifier(
            ConditionalSongSwipeActions(
                mode: swipeActionsMode,
                canEnqueue: playableTrack != nil,
                isFavorite: isFavorite,
                accent: colors.accent,
                danger: colors.danger,
                onEnqueue: enqueueInPlayback,
                onToggleFavorite: toggleFavorite
            )
        )
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: { showPlaylistSheet = true },
                onError: { errorMessage = $0 },
                playlist: playlistContext
            )
        }
        .sheet(isPresented: $showPlaylistSheet) {
            AddToPlaylistSheet(target: target)
        }
        .alert(
            "No se pudo completar",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var leadingAccessory: some View {
        switch leading {
        case .artwork:
            ArtworkView(
                source: target.artwork,
                resolution: .sized(Theme.Size.rowArtwork),
                cornerRadius: colors.radii.art
            )
            .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)
        case let .number(index):
            Group {
                if isCurrent {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.accent)
                } else {
                    Text("\(index)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(colors.textMuted)
                }
            }
            .frame(width: 28, alignment: .center)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var compactDownloadStatus: some View {
        if target.canDownload, let state = downloadState {
            switch state {
            case .ready:
                Image(systemName: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
            case .downloading:
                if let fraction = downloadProgress, fraction > 0, fraction < 1 {
                    ZStack {
                        Circle()
                            .stroke(colors.line, lineWidth: 1.75)
                        Circle()
                            .trim(from: 0, to: CGFloat(fraction))
                            .stroke(colors.accent, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 12, height: 12)
                    .accessibilityLabel("Descargando \(Int((fraction * 100).rounded())) por ciento")
                } else {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(colors.accent)
                        .accessibilityLabel("Descargando")
                }
            case .queued:
                Image(systemName: "clock")
                    .font(.caption)
                    .foregroundStyle(colors.textMuted)
                    .accessibilityLabel("Descarga en cola")
            case .verifying:
                ProgressView()
                    .controlSize(.mini)
                    .tint(colors.textMuted)
                    .accessibilityLabel("Verificando descarga")
            case .paused:
                Image(systemName: "pause.circle")
                    .font(.caption2)
                    .foregroundStyle(colors.textMuted)
                    .accessibilityLabel("Descarga en pausa")
            case .error:
                Image(systemName: "exclamationmark.circle")
                    .font(.caption2)
                    .foregroundStyle(colors.danger)
                    .accessibilityLabel("Error al descargar")
            case .removing, .removed:
                EmptyView()
            }
        }
    }

    private func enqueueInPlayback() {
        guard let track = playableTrack else { return }
        playback.addToQueue([track])
    }

    private func toggleFavorite() {
        do {
            switch target {
            case let .youtube(song):
                try library.toggleFavorite(song)
            case let .record(record):
                try library.toggleFavorite(id: record.id)
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func performPrimaryDownloadAction() {
        switch downloadState {
        case nil, .removed, .removing:
            switch target {
            case let .youtube(song):
                downloads.enqueue(song)
            case let .record(record):
                downloads.enqueue(songId: record.id)
            }
        case .queued, .downloading:
            downloads.pause(target.songId)
        case .paused:
            downloads.resume(target.songId)
        case .error:
            downloads.retry(target.songId)
        case .ready, .verifying:
            downloads.remove(target.songId)
        }
    }
}

private struct ConditionalSongSwipeActions: ViewModifier {
    let mode: SongRowView.SwipeActionsMode
    let canEnqueue: Bool
    let isFavorite: Bool
    let accent: Color
    let danger: Color
    let onEnqueue: () -> Void
    let onToggleFavorite: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        switch mode {
        case .none:
            content
        case .default:
            content
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if canEnqueue {
                        Button(action: onEnqueue) {
                            Label("A la cola", systemImage: "text.badge.plus")
                        }
                        .tint(accent)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(action: onToggleFavorite) {
                        Label(
                            isFavorite ? "Quitar de favoritas" : "Favorita",
                            systemImage: isFavorite ? "heart.slash.fill" : "heart.fill"
                        )
                    }
                    .tint(danger)
                }
        case let .playlist(onRemove):
            content
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if canEnqueue {
                        Button(action: onEnqueue) {
                            Label("A la cola", systemImage: "text.badge.plus")
                        }
                        .tint(accent)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive, action: onRemove) {
                        Label("Quitar de esta playlist", systemImage: "trash")
                    }
                    .tint(danger)
                }
        }
    }
}

private struct ConditionalDownloadAccessibilityAction: ViewModifier {
    let enabled: Bool
    let actionName: String
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: actionName, action)
        } else {
            content
        }
    }
}
