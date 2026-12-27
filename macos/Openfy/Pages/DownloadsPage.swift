import SwiftUI

/// macOS Downloads page ("Descargas") showing storage usage on this Mac, maintained collections,
/// queue controls, per-row live transfer progress, and individual/bulk removal dialogs.
struct DownloadsPage: View {
    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var playback: PlaybackController
    @ObservedObject private var keptAlbums = AlbumKeepDownloadedStore.shared
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.requestDownloadRemoval) private var requestDownloadRemoval
    @Environment(\.locale) private var locale

    @State private var snapshot = DownloadListSnapshot()
    @State private var hasLoaded = false
    @State private var usedBytes: Int64 = 0
    @State private var lastStorageScan: ContinuousClock.Instant?
    @State private var showRemoveAllConfirmation = false
    @State private var isRemovingAll = false
    @State private var updateError: String?
    @State private var playlistTarget: SongActionTarget?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var maintainedPlaylists: [PlaylistRecord] {
        library.playlists.filter(\.keepDownloaded)
    }

    private var maintainedAlbums: [KeptAlbumEntry] {
        keptAlbums.keptAlbums.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var hasMaintainedCollections: Bool {
        library.keepFavoritesDownloaded || !maintainedPlaylists.isEmpty || !maintainedAlbums.isEmpty
    }

    private var usedSpaceText: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    private var headerSubtitle: String {
        let ready = snapshot.readySongs.count
        let readyText = ready == 1
            ? AppearancePreferences.localized("1 canción lista", locale: locale)
            : String(format: AppearancePreferences.localized("%lld canciones listas", locale: locale), ready)
        let spaceText = String(format: AppearancePreferences.localized("%@ en esta Mac", locale: locale), usedSpaceText)
        let note = AppearancePreferences.localized("Continúan al cerrar la ventana", locale: locale)
        return "\(readyText) · \(spaceText) · \(note)"
    }

    private var listVersion: [UInt64] {
        isPageVisible ? [library.downloadRevision, library.songRevision] : []
    }

    private var updateErrorBinding: Binding<Bool> {
        Binding(get: { updateError != nil }, set: { if !$0 { updateError = nil } })
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(
                    title: AppearancePreferences.localized("Descargas", locale: locale),
                    subtitle: hasLoaded ? headerSubtitle : nil
                )

                if !hasLoaded {
                    SongRowsSkeleton(count: 5, label: "Cargando descargas…")
                } else if snapshot.entries.isEmpty && !hasMaintainedCollections {
                    emptyDownloadsView
                } else {
                    actionsBar

                    if hasMaintainedCollections {
                        maintainedCollectionsCard
                    }

                    if !snapshot.entries.isEmpty {
                        downloadsRowsCard
                    }
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: listVersion) {
            guard isPageVisible else { return }
            let records = library.downloads
            let songs = library.songsById
            let next = await Task.detached(priority: .userInitiated) {
                DownloadListSnapshot(records: records, songs: songs)
            }.value
            guard !Task.isCancelled else { return }
            snapshot = next
            hasLoaded = true
        }
        .task(id: isPageVisible ? library.downloadRevision : nil) {
            guard isPageVisible else { return }
            if let lastStorageScan {
                try? await Task.sleep(until: lastStorageScan.advanced(by: .seconds(2)), clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            lastStorageScan = .now
            let measured = await downloads.usedBytes()
            if !Task.isCancelled {
                usedBytes = measured
            }
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environment(\.openfyColors, colors)
        }
        .confirmationDialog(
            "¿Borrar todas las descargas de esta Mac?",
            isPresented: $showRemoveAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Borrar todas", role: .destructive) {
                removeAllDownloads()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(verbatim: String(
                format: AppearancePreferences.localized(
                    "Se liberarán %@ en esta Mac. Tus canciones seguirán en tu biblioteca y playlists.",
                    locale: locale
                ),
                usedSpaceText
            ))
        }
        .alert("No se pudo actualizar la lista", isPresented: updateErrorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: updateError ?? "")
        }
    }

    // MARK: - Actions Bar

    private var actionsBar: some View {
        let states = snapshot.states
        let canPause = states.contains(.queued) || states.contains(.downloading)

        return HStack(spacing: 8) {
            if !snapshot.readySongs.isEmpty {
                MacActionPill("Reproducir", systemImage: "play.fill", style: .primary) {
                    playback.play(snapshot.readySongs.compactMap(\.track), startAt: 0)
                }
            }

            if canPause {
                MacActionPill("Pausar todo", systemImage: "pause.circle") {
                    downloads.pauseAll()
                }
            }

            if states.contains(.paused) {
                MacActionPill("Reanudar todo", systemImage: "play.circle") {
                    downloads.resumeAll()
                }
            }

            if states.contains(.error) {
                MacActionPill("Reintentar todo", systemImage: "arrow.clockwise") {
                    downloads.retryFailed()
                }
            }

            Spacer(minLength: 8)

            if !snapshot.entries.isEmpty {
                MacActionPill("Borrar todas", systemImage: "trash", style: .destructive) {
                    showRemoveAllConfirmation = true
                }
                .disabled(isRemovingAll)
            }
        }
    }

    // MARK: - Maintained Collections Card (F042)

    private var maintainedCollectionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Se mantienen descargadas")
                .appFont(.footnote.weight(.bold))
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 8) {
                if library.keepFavoritesDownloaded {
                    maintainedRow(
                        title: AppearancePreferences.localized("Tus favoritas", locale: locale),
                        detail: MacPageFormat.songCount(library.favorites.count, locale: locale)
                    ) {
                        library.setKeepFavoritesDownloaded(false)
                    }
                }

                ForEach(maintainedPlaylists) { playlist in
                    maintainedRow(
                        title: playlist.name,
                        detail: MacPageFormat.songCount(playlist.entryIds.count, locale: locale)
                    ) {
                        do {
                            try library.setPlaylistKeepDownloaded(id: playlist.id, keepDownloaded: false)
                        } catch {
                            updateError = libraryErrorMessage(error)
                        }
                    }
                }

                ForEach(maintainedAlbums) { album in
                    maintainedRow(
                        title: album.title,
                        detail: MacPageFormat.songCount(album.songIds.count, locale: locale)
                    ) {
                        _ = keptAlbums.setKeepDownloaded(
                            albumId: album.albumId,
                            title: album.title,
                            artwork: album.artwork,
                            songs: [],
                            enabled: false,
                            library: library,
                            downloads: downloads
                        )
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private func maintainedRow(title: String, detail: String, onStop: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(colors.text)
                Text(verbatim: detail)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            Spacer(minLength: 8)
            MacActionPill("Dejar de actualizar", action: onStop)
                .accessibilityLabel(
                    Text(verbatim: String(
                        format: AppearancePreferences.localized("Dejar de actualizar %@", locale: locale),
                        title
                    ))
                )
        }
    }

    // MARK: - Downloads Rows

    private var downloadsRowsCard: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(snapshot.entries.enumerated()), id: \.element.id) { index, entry in
                VStack(spacing: 0) {
                    MacDownloadEntryRow(
                        entry: entry,
                        onPlay: { playEntry(entry) },
                        onAddToPlaylist: { playlistTarget = .record(entry.song) },
                        onError: { updateError = $0 }
                    )

                    if index < snapshot.entries.count - 1 {
                        OpenfyDivider(leadingInset: 66)
                    }
                }
            }
        }
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private var emptyDownloadsView: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Aún no hay descargas")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Descarga canciones desde su menú para escucharlas sin conexión en esta Mac.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            MacActionPill("Buscar música", systemImage: "magnifyingglass", style: .primary) {
                navigation.focusSearch()
            }
            .padding(.top, 4)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func playEntry(_ entry: DownloadListSnapshot.Entry) {
        guard entry.record.downloadState == .ready else {
            if let track = entry.song.track {
                playback.play([track], startAt: 0)
            }
            return
        }
        let tracks = snapshot.readySongs.compactMap(\.track)
        guard let index = tracks.firstIndex(where: { $0.songId == entry.song.id }) else { return }
        playback.play(tracks, startAt: index)
    }

    private func removeAllDownloads() {
        guard !isRemovingAll else { return }
        isRemovingAll = true
        Task { @MainActor in
            defer { isRemovingAll = false }
            await downloads.removeAll()
            usedBytes = await downloads.usedBytes()
        }
    }
}

// MARK: - Individual Download Row (Isolated Live Progress Observation)

private struct MacDownloadEntryRow: View {
    let entry: DownloadListSnapshot.Entry
    let onPlay: () -> Void
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void

    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.requestDownloadRemoval) private var requestDownloadRemoval
    @Environment(\.locale) private var locale
    @State private var isHovered = false

    private var record: DownloadRecord { entry.record }
    private var state: DownloadState { record.downloadState }

    private var progressFraction: Double? {
        if let live = downloads.progress[record.id], live.isFinite {
            return min(max(live, 0), 1)
        }
        if record.total > 0 {
            return min(max(Double(record.bytes) / Double(record.total), 0), 1)
        }
        return nil
    }

    private var statusText: String {
        switch state {
        case .queued:
            return AppearancePreferences.localized("En cola", locale: locale)
        case .downloading:
            if let fraction = progressFraction {
                return String(
                    format: AppearancePreferences.localized("Descargando %lld %%", locale: locale),
                    Int((fraction * 100).rounded())
                )
            }
            return AppearancePreferences.localized("Descargando…", locale: locale)
        case .paused:
            if let fraction = progressFraction {
                return String(
                    format: AppearancePreferences.localized("En pausa · %lld %%", locale: locale),
                    Int((fraction * 100).rounded())
                )
            }
            return AppearancePreferences.localized("En pausa", locale: locale)
        case .verifying:
            return AppearancePreferences.localized("Verificando…", locale: locale)
        case .error:
            if let error = record.error, !error.isEmpty {
                return error
            }
            return AppearancePreferences.localized("Error al descargar", locale: locale)
        case .removing:
            return AppearancePreferences.localized("Eliminando descarga…", locale: locale)
        case .ready:
            let size = record.bytes > 0
                ? ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)
                : nil
            if let size {
                return String(
                    format: AppearancePreferences.localized("Descargada · %@ · Portada y letra sin conexión", locale: locale),
                    size
                )
            }
            return AppearancePreferences.localized("Descargada · Portada y letra sin conexión", locale: locale)
        case .removed:
            return ""
        }
    }

    private var statusColor: Color {
        switch state {
        case .error: return colors.danger
        case .ready: return colors.accentText
        default: return colors.secondaryForeground
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(
                source: entry.song.artwork,
                resolution: .sized(40),
                cornerRadius: colors.style == .minimal ? 4 : 8
            )
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: entry.song.title)
                        .appFont(Theme.Typography(size: 13, relativeTo: .body, emphasis: .semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    if !entry.song.artist.isEmpty {
                        Text(verbatim: "·")
                            .foregroundStyle(colors.secondaryForeground)
                        Text(verbatim: entry.song.artist)
                            .appFont(.footnote)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                }

                Text(verbatim: statusText)
                    .appFont(.caption.monospacedDigit())
                    .foregroundStyle(statusColor)
                    .lineLimit(1)

                if state == .downloading || state == .paused || state == .verifying {
                    progressBar
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            rowControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isHovered ? colors.overlay.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onPlay() }
        .onHover { isHovered = $0 }
        .contextMenu {
            SongActionsMenuContent(
                target: .record(entry.song),
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(entry.song.title), \(entry.song.artist), \(statusText)"))
    }

    @ViewBuilder
    private var progressBar: some View {
        if let fraction = progressFraction, state != .verifying {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.line)
                    Capsule()
                        .fill(state == .paused ? colors.secondaryForeground : colors.accent)
                        .frame(width: max(4, proxy.size.width * fraction))
                }
            }
            .frame(maxWidth: 320, maxHeight: 4)
            .frame(height: 4)
        } else {
            ProgressView()
                .controlSize(.small)
                .tint(colors.accent)
        }
    }

    private var rowControls: some View {
        HStack(spacing: 8) {
            switch state {
            case .queued, .downloading:
                MacActionPill("Pausar") { downloads.pause(record.id) }
            case .paused:
                MacActionPill("Reanudar", style: .primary) { downloads.resume(record.id) }
            case .error:
                MacActionPill("Reintentar", style: .primary) { downloads.retry(record.id) }
            case .ready, .verifying, .removing, .removed:
                EmptyView()
            }

            if state != .removing && state != .removed {
                let isDestructive = state == .ready
                MacActionPill(
                    LocalizedStringKey(DownloadRemoval.title(for: state)),
                    style: isDestructive ? .destructive : .secondary
                ) {
                    requestDownloadRemoval(record.id)
                }
            }
        }
    }
}
