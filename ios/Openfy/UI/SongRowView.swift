import SwiftUI

/// Shared song row used across Search, Detail, Library, Playlists, and Downloads.
struct SongRowView: View {
    let target: SongActionTarget
    let isCurrent: Bool
    let isPlaying: Bool
    let onSelect: () -> Void

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var showPlaylistSheet = false
    @State private var errorMessage: String?

    init(
        song: YouTubeSong,
        isCurrent: Bool,
        isPlaying: Bool,
        onSelect: @escaping () -> Void
    ) {
        self.target = .youtube(song)
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.onSelect = onSelect
    }

    init(
        record: SongRecord,
        isCurrent: Bool,
        isPlaying: Bool,
        onSelect: @escaping () -> Void
    ) {
        self.target = .record(record)
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.onSelect = onSelect
    }

    private var isFavorite: Bool {
        library.favoriteIds.contains(target.songId)
    }

    private var downloadState: DownloadState? {
        library.downloads[target.songId]?.downloadState
    }

    private var accessibilityValueText: String {
        guard isCurrent else { return "" }
        return isPlaying ? "En reproducción" : "En pausa"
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
                    ArtworkView(
                        source: target.artwork,
                        resolution: .sized(Theme.Size.rowArtwork),
                        cornerRadius: colors.radii.art
                    )
                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        HStack(spacing: Theme.Spacing.xs) {
                            if isCurrent {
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

                        if !target.artistLine.isEmpty {
                            Text(target.artistLine)
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(colors.textMuted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }

                    Spacer(minLength: Theme.Spacing.xs)

                    SongStatusIndicators(
                        songId: target.songId,
                        canDownload: target.canDownload
                    )

                    if let duration = target.durationSeconds, duration > 0 {
                        Text(Theme.TimeFormat.mmss(duration))
                            .font(Theme.Typography.duration)
                            .foregroundStyle(isCurrent ? colors.accentText : colors.textMuted)
                            .fixedSize()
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
            .accessibilityAction(named: isFavorite ? "Quitar de favoritas" : "Añadir a favoritas") {
                toggleFavorite()
            }
            .accessibilityAction(named: "Añadir a una lista") {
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
                onError: { errorMessage = $0 }
            )
            .padding(.trailing, Theme.Spacing.xxs)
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
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: { showPlaylistSheet = true },
                onError: { errorMessage = $0 }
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
