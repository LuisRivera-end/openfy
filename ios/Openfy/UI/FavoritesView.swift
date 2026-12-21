import SwiftUI

/// Dedicated live view for the user's favorite songs with a theme-aware tinted backdrop,
/// unified `CollectionHeader` controls, in-collection search/filter, and non-clipping swipe actions.
struct FavoritesView: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var filterState = CollectionFilterState()
    @State private var showFilterSheet = false
    @State private var showOptionsSheet = false
    @State private var showDownloadConfirmation = false
    @State private var enableKeepOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var activeColors: OpenfyColors {
        colors.isDark ? colors.resolvedFavoritesTintedDark() : colors
    }

    private var filteredFavorites: [SongRecord] {
        CollectionFilterEngine.apply(
            records: library.favorites,
            state: filterState,
            downloads: library.downloads
        )
    }

    private var downloadableFavorites: [SongRecord] {
        CollectionRules.downloadableSongs(library.favorites, downloads: library.downloads)
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: library.favorites.map(\.id),
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: library.keepFavoritesDownloaded
        )
    }

    private var isFavoritesPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return library.favorites.contains(where: { $0.id == currentId })
    }

    private var headerMeta: String {
        var parts = ["Playlist", songCountText(library.favorites.count)]
        let totalSeconds = library.favorites
            .map { Double(max(0, $0.duration)) / 1000.0 }
            .reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let active = activeColors
        let visible = filteredFavorites

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionHeader(
                    artwork: .favorites,
                    title: "Tus favoritas",
                    meta: headerMeta,
                    appearance: .standard,
                    isPlaying: isFavoritesPlaying,
                    canPlay: !visible.isEmpty,
                    downloadState: downloadState,
                    searchText: $filterState.query,
                    hasActiveFilters: filterState.hasActiveFilters,
                    filteredCount: filterState.isFilteringOrSearching ? visible.count : nil,
                    onPlay: { if isFavoritesPlaying { playback.pause() } else { playVisible(startingAt: 0) } },
                    onShuffle: { playShuffled() },
                    onDownload: { handleDownloadButtonTap() },
                    onMore: { showOptionsSheet = true },
                    onFilter: { showFilterSheet = true }
                )

                if library.favorites.isEmpty {
                    VStack(spacing: Theme.Spacing.sm) {
                        Text("Aquí van las que más te gustan.")
                            .openfyFont(.titleMedium)
                            .foregroundStyle(active.text)
                            .multilineTextAlignment(.center)

                        Text("Toca el corazón de cualquier canción para guardarla aquí.")
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(active.secondaryForeground)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.Spacing.xl)
                } else if visible.isEmpty {
                    DetailEmptyMatchesState {
                        filterState.reset()
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                            // Keep one stable lazy child per song, including its divider.
                            VStack(spacing: 0) {
                                CollectionSongRow(
                                    target: .record(song),
                                    isCurrent: playback.current?.songId == song.id,
                                    isPlaying: playback.isPlaying(songId: song.id),
                                    leading: .artwork,
                                    playlistContext: nil,
                                    swipeEnabled: true,
                                    onRemoveFromPlaylist: nil,
                                    onSelect: { playVisible(startingAt: index) },
                                    onError: { errorMessage = $0 }
                                )

                                if index < visible.count - 1 {
                                    OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background {
            ZStack(alignment: .top) {
                active.bg
                LinearGradient(
                    colors: [active.isDark ? active.raised : active.accent.opacity(0.22), active.bg],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 380)
            }
            .ignoresSafeArea()
        }
        .detailSurface(active, darkChrome: false)
        .aboveOpenfyDock()
        .navigationTitle("Tus favoritas")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DetailNavigationBarChrome(
            colors: active,
            isTransparentHero: true,
            isAlwaysDark: active.isDark,
            reduceTransparency: reduceTransparency
        ))
        .onAppear {
            wireKeepDownloadedEnqueuer()
        }
        .sheet(isPresented: $showFilterSheet) {
            CollectionFilterSheet(state: $filterState)
                .environment(\.openfyColors, active)
                .environment(\.colorScheme, active.isDark ? .dark : .light)
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: "Tus favoritas",
                subtitle: songCountText(library.favorites.count),
                artwork: .favorites,
                isCircularArtwork: false
            ),
            items: favoritesMenuItems
        )
        .environment(\.openfyColors, active)
        .environment(\.colorScheme, active.isDark ? .dark : .light)
        .confirmationDialog(
            "¿Descargar \(songCountText(downloadableFavorites.count))?",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                if enableKeepOnConfirm {
                    enableKeepOnConfirm = false
                    library.setKeepFavoritesDownloaded(true)
                } else {
                    downloads.enqueue(songIds: downloadableFavorites.map(\.id))
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepOnConfirm = false
            }
        }
        .confirmationDialog(
            "Descarga de Favoritas",
            isPresented: $showKeepDownloadedDialog,
            titleVisibility: .visible
        ) {
            if library.keepFavoritesDownloaded {
                Button("Dejar de mantener descargadas") {
                    library.setKeepFavoritesDownloaded(false)
                }
            } else {
                Button("Mantener descargadas") {
                    requestToggleKeepDownloaded()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(
                library.keepFavoritesDownloaded
                    ? "Las canciones ya descargadas seguirán disponibles sin conexión."
                    : "Descargará automáticamente las canciones nuevas que marques como favoritas."
            )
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

    private var favoritesMenuItems: [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = [
            OpenfySheetMenuItem(
                id: "favorites.keepDownloaded",
                title: "Mantener descargadas",
                subtitle: library.keepFavoritesDownloaded ? "Sincronización automática activa" : nil,
                systemImage: library.keepFavoritesDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle",
                role: library.keepFavoritesDownloaded ? .accent : .standard,
                isChecked: library.keepFavoritesDownloaded
            ) {
                requestToggleKeepDownloaded()
            }
        ]

        let tracks = filteredFavorites.compactMap(\.track)
        if !tracks.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "favorites.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                recents.record(.favorites)
                playback.playNext(tracks)
            })

            items.append(OpenfySheetMenuItem(
                id: "favorites.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                recents.record(.favorites)
                playback.addToQueue(tracks)
            })
        }

        return items
    }

    private func wireKeepDownloadedEnqueuer() {
        guard library.keepDownloadedEnqueuer == nil else { return }
        let manager = downloads
        library.keepDownloadedEnqueuer = { [weak manager] songIds in
            manager?.enqueue(songIds: songIds)
        }
    }

    private func playVisible(startingAt index: Int) {
        let visible = filteredFavorites
        guard visible.indices.contains(index) else { return }
        let selected = visible[index]
        let tracks = visible.compactMap(\.track)
        guard let trackIndex = tracks.firstIndex(where: { $0.songId == selected.id }) else { return }
        recents.record(.favorites)
        playback.play(tracks, startAt: trackIndex, context: "Tus favoritas")
    }

    private func playShuffled() {
        let tracks = filteredFavorites.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        recents.record(.favorites)
        playback.playShuffled(tracks, context: "Tus favoritas")
    }

    private func handleDownloadButtonTap() {
        switch downloadState {
        case .downloaded, .keptDownloaded, .queued, .downloading:
            showKeepDownloadedDialog = true
        case .idle:
            let pending = downloadableFavorites
            guard !pending.isEmpty else {
                showKeepDownloadedDialog = true
                return
            }
            if pending.count > 10 {
                enableKeepOnConfirm = false
                showDownloadConfirmation = true
            } else {
                downloads.enqueue(songIds: pending.map(\.id))
            }
        }
    }

    private func requestToggleKeepDownloaded() {
        wireKeepDownloadedEnqueuer()
        if library.keepFavoritesDownloaded {
            library.setKeepFavoritesDownloaded(false)
            return
        }
        if downloadableFavorites.count > 10 {
            enableKeepOnConfirm = true
            showDownloadConfirmation = true
        } else {
            library.setKeepFavoritesDownloaded(true)
        }
    }
}

/// Shared batch confirmation retained for compatibility with callers outside collection headers.
struct LibraryBatchDownloadButton: View {
    let songs: [SongRecord]
    var favorites = false

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @State private var confirm = false
    @State private var maintain = false

    private var pending: [String] {
        CollectionRules.downloadableSongs(songs, downloads: library.downloads).map(\.id)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Button {
                request(keep: false)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3.weight(.semibold))
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                    .modifier(SecondaryActionCircleBackground())
            }
            .buttonStyle(.plain)
            .foregroundStyle(colors.accentText)
            .opacity(pending.isEmpty ? 0.5 : 1)
            .disabled(pending.isEmpty)
            .accessibilityLabel("Descargar")
            .accessibilityHint("Descarga las canciones que faltan en esta colección")

            if favorites {
                Toggle("Mantener descargadas", isOn: Binding(
                    get: { library.keepFavoritesDownloaded },
                    set: { enabled in
                        if enabled { request(keep: true) }
                        else { library.setKeepFavoritesDownloaded(false) }
                    }
                ))
                .tint(colors.accent)
                .frame(minHeight: Theme.Size.minTouchTarget)
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
        .alert("¿Descargar \(pending.count) canciones?", isPresented: $confirm) {
            Button("Cancelar", role: .cancel) {}
            Button("Descargar") { perform(keep: maintain) }
        }
    }

    private func request(keep: Bool) {
        if pending.count > 10 {
            maintain = keep
            confirm = true
        } else {
            perform(keep: keep)
        }
    }

    private func perform(keep: Bool) {
        if keep { library.setKeepFavoritesDownloaded(true) }
        else { downloads.enqueue(songIds: pending) }
    }
}
