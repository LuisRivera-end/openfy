import SwiftUI

/// macOS Local Collection page for a grouped local album or local artist in the library.
struct LocalCollectionPage: View {
    let kind: LocalCollectionGroup.Kind
    let title: String
    var albumArtist: String?

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dominantTintHex: String?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var isFilterPopoverPresented = false
    @State private var showDownloadConfirmation = false
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var songs: [SongRecord] {
        switch kind {
        case .album:
            return LibraryQuery.albumSongs(library.songs, name: title, artist: albumArtist)
        case .artist:
            let key = LibraryQuery.artistKey(title)
            return library.songs.filter { LibraryQuery.artistKey(LibraryQuery.primaryArtist($0)) == key }
        }
    }

    private var filteredSongs: [SongRecord] {
        CollectionFilterEngine.apply(
            records: songs,
            state: filterState,
            downloads: library.downloads,
            stats: filterStats
        )
    }

    private var artwork: String? {
        songs.compactMap(\.artwork).first(where: { !$0.isEmpty })
    }

    private var isTintedAlbum: Bool {
        kind == .album
    }

    private var activeColors: OpenfyColors {
        isTintedAlbum ? colors.resolvedTintedDark(tintHex: dominantTintHex) : colors
    }

    private var downloadableSongs: [SongRecord] {
        CollectionRules.downloadableSongs(songs, downloads: library.downloads)
    }

    private var subtitle: String {
        var parts: [String] = []
        if kind == .album, let albumArtist, !albumArtist.isEmpty {
            parts.append(albumArtist)
        } else {
            parts.append(kind == .album ? "Álbum" : "Artista")
        }
        parts.append(songCountText(songs.count))
        let totalSeconds = songs.map { Double(max(0, $0.duration)) / 1000.0 }.reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty { parts.append(duration) }
        return parts.joined(separator: " · ")
    }

    private var tableRows: [SongTableRowItem] {
        let mapped = filteredSongs.enumerated().map { idx, record in
            SongTableRowItem(
                record: record,
                number: idx + 1,
                downloads: library.downloads,
                stats: filterStats[record.id],
                genre: LibraryQuery.genres(for: record).first,
                showFormatBadge: true
            )
        }
        return SongTableSort.sort(mapped, by: tableSort)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let active = activeColors
        let songIds = Set(songs.map(\.id))

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                collectionHeader(colors: active, songIds: songIds)

                if !songs.isEmpty {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: filterState.isFilteringOrSearching
                            ? "\(filteredSongs.count) de \(songCountText(songs.count))"
                            : songCountText(songs.count),
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        CollectionFilterPopover(
                            state: $filterState,
                            songs: songs.map(SongFilterOptions.Song.init(record:))
                        )
                    }
                }

                if songs.isEmpty {
                    Text("No hay canciones en esta colección.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(active.secondaryForeground)
                        .frame(maxWidth: .infinity)
                        .padding(36)
                } else if tableRows.isEmpty {
                    DetailEmptyMatchesState { filterState.reset() }
                } else {
                    SongTable(
                        rows: tableRows,
                        mode: kind == .album ? .album : .standard,
                        sort: tableSort,
                        onSortChange: { column in tableSort.toggle(column) },
                        onPlay: { row, ordered in playRows(startingAt: row, ordered: ordered) },
                        onToggleFavorite: { items in toggleFavorites(items) },
                        onError: { errorMessage = $0 }
                    )
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.openfyColors, active)
        .macVisibleDetailSurface(
            isVisible: isPageVisible && isTintedAlbum,
            kind: .album,
            colors: active,
            sidebarBleedColor: active.raised
        )
        .remembersFilters(
            $filterState,
            stats: $filterStats,
            key: "\(kind):\(LibraryQuery.artistKey(title)):\(LibraryQuery.artistKey(albumArtist ?? ""))"
        )
        .task(id: isPageVisible ? library.listeningRevision : -1) {
            guard isPageVisible else { return }
            filterStats = await library.fetchListeningStatsBySong()
        }
        .task(id: artwork ?? "none") {
            guard isTintedAlbum else { return }
            if let cached = AlbumTint.cachedDominantHex(for: artwork) {
                dominantTintHex = cached
                return
            }
            let extracted = await AlbumTint.extractDominantHex(fromArtwork: artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                dominantTintHex = extracted
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    dominantTintHex = extracted
                }
            }
        }
        .confirmationDialog(
            "¿Descargar \(songCountText(downloadableSongs.count))?",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                downloads.enqueue(songIds: downloadableSongs.map(\.id))
            }
            Button("Cancelar", role: .cancel) {}
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func collectionHeader(colors active: OpenfyColors, songIds: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 116 : 144
        let canPlay = !tableRows.isEmpty

        return HStack(alignment: .bottom, spacing: 20) {
            OpenfyArtwork(
                kind: .remote(artwork),
                resolutionSize: coverSize,
                cornerRadius: kind == .artist ? 0 : active.radii.card,
                isCircular: kind == .artist
            )
            .frame(width: coverSize, height: coverSize)

            VStack(alignment: .leading, spacing: 8) {
                Text("Colección local · Archivos en esta Mac")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(active.secondaryForeground)

                Text(title)
                    .appFont(Theme.Typography(size: isNarrow ? 26 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(active.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                Text(subtitle)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(active.secondaryForeground)

                HStack(spacing: 8) {
                    MacPlayingScope(songIds: songIds) { isPlaying in
                        MacActionPill(
                            isPlaying ? "Pausar" : "Reproducir",
                            systemImage: isPlaying ? "pause.fill" : "play.fill",
                            style: .primary
                        ) {
                            if isPlaying { playback.pause() } else { playAll(shuffled: false) }
                        }
                        .disabled(!canPlay)
                    }

                    MacActionPill("Aleatorio", systemImage: "shuffle") {
                        playAll(shuffled: true)
                    }
                    .disabled(!canPlay)

                    MacActionPill("Reproducir a continuación", systemImage: "text.insert") {
                        playback.userPlayNext(tableRows.compactMap(\.track))
                    }
                    .disabled(!canPlay)

                    Menu {
                        let tracks = tableRows.compactMap(\.track)
                        if !tracks.isEmpty {
                            Button("Reproducir a continuación", systemImage: "text.insert") {
                                playback.userPlayNext(tracks)
                            }
                            Button("Añadir a la cola", systemImage: "text.append") {
                                playback.userAddToQueue(tracks)
                            }
                        }
                        if !downloadableSongs.isEmpty {
                            Divider()
                            Button("Descargar", systemImage: "arrow.down.to.line") {
                                requestDownloadAll()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active.text)
                            .frame(width: 34, height: 34)
                            .openfySurface(.control, cornerRadius: 17)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 34, height: 34)
                    .disabled(!canPlay)
                    .accessibilityLabel("Opciones de la colección")
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func playAll(shuffled: Bool) {
        let tracks = tableRows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        if shuffled {
            playback.playShuffled(tracks, context: title)
        } else {
            playback.play(tracks, startAt: 0, context: title)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        playback.play(tracks, startAt: idx, context: title)
    }

    private func toggleFavorites(_ items: [SongTableRowItem]) {
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }
        do {
            for item in items {
                let isFav = library.favoriteIds.contains(item.songId)
                if allFavorites == isFav {
                    try library.toggleFavorite(id: item.songId)
                }
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func requestDownloadAll() {
        let pending = downloadableSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            showDownloadConfirmation = true
        } else {
            downloads.enqueue(songIds: pending.map(\.id))
        }
    }
}
