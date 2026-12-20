import SwiftUI

/// Local detail view for a grouped album or artist from the user's library,
/// using `CollectionHeader`, in-collection search/filter, and non-clipping Openfy swipe rows.
struct LocalCollectionView: View {
    let kind: LocalCollectionGroup.Kind
    let title: String

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dominantTintHex: String?
    @State private var filterState = CollectionFilterState()
    @State private var showFilterSheet = false
    @State private var showOptionsSheet = false
    @State private var showDownloadConfirmation = false
    @State private var errorMessage: String?

    private var songs: [SongRecord] {
        library.songs.filter { song in
            switch kind {
            case .album:
                let albumName = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (albumName.isEmpty ? "Sin álbum" : albumName) == title
            case .artist:
                return LibraryQuery.artistKey(LibraryQuery.primaryArtist(song)) == LibraryQuery.artistKey(title)
            }
        }
    }

    private var filteredSongs: [SongRecord] {
        CollectionFilterEngine.apply(
            records: songs,
            state: filterState,
            downloads: library.downloads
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

    private var hasRemoteSongs: Bool {
        songs.contains(where: { $0.source == "youtube" })
    }

    private var downloadState: CollectionDownloadState? {
        guard hasRemoteSongs else { return nil }
        return CollectionDownloadProgress.state(
            songIds: songs.map(\.id),
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: false
        )
    }

    private var isCollectionPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return songs.contains(where: { $0.id == currentId })
    }

    private var subtitle: String {
        let label = kind == .album ? "Álbum" : "Artista"
        var parts = [label, songCountText(songs.count)]
        let totalSeconds = songs.map { Double(max(0, $0.duration)) / 1000.0 }.reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let active = activeColors
        let visible = filteredSongs

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CollectionHeader(
                    artwork: .remote(artwork),
                    title: title,
                    meta: subtitle,
                    appearance: isTintedAlbum ? .tinted(tintHex: dominantTintHex) : .standard,
                    isPlaying: isCollectionPlaying,
                    canPlay: !visible.isEmpty,
                    downloadState: downloadState,
                    searchText: $filterState.query,
                    hasActiveFilters: filterState.hasActiveFilters,
                    filteredCount: filterState.isFilteringOrSearching ? visible.count : nil,
                    onPlay: { if isCollectionPlaying { playback.pause() } else { playVisible(startingAt: 0) } },
                    onShuffle: { playShuffled() },
                    onDownload: downloadState != nil ? { requestDownloadAll() } : nil,
                    onMore: !visible.isEmpty ? { showOptionsSheet = true } : nil,
                    onFilter: { showFilterSheet = true }
                )

                if songs.isEmpty {
                    Text("No hay canciones en esta colección.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(active.secondaryForeground)
                        .frame(maxWidth: .infinity)
                        .padding(Theme.Spacing.xl)
                } else if visible.isEmpty {
                    DetailEmptyMatchesState {
                        filterState.reset()
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                            CollectionSongRow(
                                target: .record(song),
                                isCurrent: playback.current?.songId == song.id,
                                isPlaying: playback.isPlaying(songId: song.id),
                                leading: kind == .album ? .number(index + 1) : .artwork,
                                playlistContext: nil,
                                swipeEnabled: true,
                                onRemoveFromPlaylist: nil,
                                onSelect: { playVisible(startingAt: index) },
                                onError: { errorMessage = $0 }
                            )

                            if index < visible.count - 1 {
                                let leadingWidth: CGFloat = kind == .album ? 28 : Theme.Size.rowArtwork
                                OpenfyDivider(leadingInset: Theme.Spacing.md + leadingWidth + Theme.Spacing.sm)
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
            if isTintedAlbum {
                active.bg.ignoresSafeArea()
            } else {
                OpenfyScreenBackground()
            }
        }
        .aboveOpenfyDock()
        .navigationTitle(title)
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DetailNavigationBarChrome(
            colors: active,
            isTransparentHero: false,
            isAlwaysDark: isTintedAlbum,
            reduceTransparency: reduceTransparency
        ))
        .sheet(isPresented: $showFilterSheet) {
            CollectionFilterSheet(state: $filterState)
                .environment(\.openfyColors, active)
                .environment(\.colorScheme, isTintedAlbum ? .dark : (colors.isDark ? .dark : .light))
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: title,
                subtitle: subtitle,
                artwork: .remote(artwork),
                isCircularArtwork: kind == .artist
            ),
            items: collectionMenuItems
        )
        .environment(\.openfyColors, active)
        .environment(\.colorScheme, isTintedAlbum ? .dark : (colors.isDark ? .dark : .light))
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
    }

    private var collectionMenuItems: [OpenfySheetMenuItem] {
        let tracks = filteredSongs.compactMap(\.track)
        var items: [OpenfySheetMenuItem] = []

        if !tracks.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "local.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                playback.playNext(tracks)
            })

            items.append(OpenfySheetMenuItem(
                id: "local.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                playback.addToQueue(tracks)
            })
        }

        if !downloadableSongs.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "local.download",
                title: "Descargar",
                subtitle: songCountText(downloadableSongs.count),
                systemImage: "arrow.down.to.line"
            ) {
                requestDownloadAll()
            })
        }

        return items
    }

    private func playVisible(startingAt index: Int) {
        let visible = filteredSongs
        guard visible.indices.contains(index) else { return }
        let selected = visible[index]
        let tracks = visible.compactMap(\.track)
        guard let trackIndex = tracks.firstIndex(where: { $0.songId == selected.id }) else { return }
        playback.play(tracks, startAt: trackIndex, context: title)
    }

    private func playShuffled() {
        let tracks = filteredSongs.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        playback.playShuffled(tracks, context: title)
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
