import SwiftUI

private struct OpenSocialPlaylistKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> Void)? = nil
}

extension EnvironmentValues {
    var openSocialPlaylist: (@MainActor (String) -> Void)? {
        get { self[OpenSocialPlaylistKey.self] }
        set { self[OpenSocialPlaylistKey.self] = newValue }
    }
}

/// Playlist detail screen with `CollectionHeader` (2x2 cover mosaic, consistent play/shuffle/download/more
/// controls), in-collection search & filter, native swipe actions, and an explicit
/// drag-to-reorder editing mode triggered from the ⋯ sheet menu.
struct PlaylistDetailView: View {
    let playlistId: String

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSocialPlaylist) private var openSocialPlaylist

    @State private var entries: [PlaylistEntry] = []
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var isReordering = false
    @State private var showFilterSheet = false
    @State private var showOptionsSheet = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false
    @State private var showDownloadConfirmation = false
    @State private var enableKeepDownloadedOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var playlist: PlaylistRecord? {
        library.playlists.first(where: { $0.id == playlistId })
    }

    private var songs: [SongRecord] {
        entries.map(\.song)
    }

    /// Up to four distinct cover URLs for the 2x2 mosaic header, falling back cleanly when empty.
    private var mosaicArtworks: [String] {
        var result: [String] = []
        var seen = Set<String>()
        for song in songs {
            if let art = song.artwork, !art.isEmpty, seen.insert(art).inserted {
                result.append(art)
                if result.count == 4 { return result }
            }
        }
        if result.isEmpty, let entryIds = playlist?.entryIds {
            for entryId in entryIds {
                if let art = library.songsById[entryId]?.artwork, !art.isEmpty, seen.insert(art).inserted {
                    result.append(art)
                    if result.count == 4 { break }
                }
            }
        }
        return result
    }

    private var primaryArtwork: String? {
        mosaicArtworks.first
    }

    private var playlistName: String {
        playlist?.name ?? "Lista"
    }

    private var downloadableSongs: [SongRecord] {
        CollectionRules.downloadableSongs(songs, downloads: library.downloads)
    }

    private var isKeepDownloaded: Bool {
        playlist?.keepDownloaded ?? false
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: songs.map(\.id),
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: isKeepDownloaded
        )
    }

    private var filteredEntries: [PlaylistEntry] {
        CollectionFilterEngine.apply(
            items: entries,
            state: filterState,
            title: { $0.song.title },
            artists: { $0.song.artists.isEmpty ? [$0.song.artist] : $0.song.artists },
            album: { $0.song.album },
            isDownloaded: { entry in
                entry.song.isLocal
                    || entry.song.offlineReady
                    || library.downloads[entry.song.id]?.downloadState == .ready
            },
            addedAt: { $0.song.addedAt },
            stableId: \.id,
            record: { $0.song },
            duration: { Double($0.song.duration) },
            stats: filterStats
        )
    }

    private var isPlaylistPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return songs.contains(where: { $0.id == currentId })
    }

    private var headerMeta: String {
        var parts = ["Playlist", songCountText(songs.count)]
        let totalSeconds = songs.map { Double(max(0, $0.duration)) / 1000.0 }.reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("playlist")
        Group {
            if isReordering {
                reorderListView
            } else {
                standardCollectionView
            }
        }
        .background(OpenfyScreenBackground())
        .aboveOpenfyDock()
        .navigationTitle(playlistName)
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DetailNavigationBarChrome(
            colors: colors,
            isTransparentHero: false,
            isAlwaysDark: false,
            reduceTransparency: reduceTransparency
        ))
        .toolbar {
            if isReordering {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Listo") {
                        isReordering = false
                    }
                }
            }
        }
        .task(id: playlistId) {
            wireKeepDownloadedEnqueuer()
            reloadEntries()
        }
        .onChange(of: playlist) { _, _ in
            reloadEntries()
            syncKeepDownloadedIfActive()
            if entries.isEmpty {
                isReordering = false
            }
        }
        .onChange(of: library.songsById) { _, _ in
            reloadEntries()
        }
        .remembersFilters($filterState, stats: $filterStats, key: "playlist:\(playlistId)")
        .sheet(isPresented: $showFilterSheet) {
            CollectionFilterSheet(
                state: $filterState, forPlaylist: true, songs: songs.map(SongFilterOptions.Song.init(record:))
            )
                .environment(\.openfyColors, colors)
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: playlistName,
                subtitle: "Playlist · \(songCountText(songs.count))",
                artwork: .mosaic(mosaicArtworks),
                isCircularArtwork: false
            ),
            items: playlistMenuItems
        )
        .alert("Cambiar nombre", isPresented: $showRenameAlert) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") {
                renamePlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe el nuevo nombre de la lista.")
        }
        .confirmationDialog(
            "¿Eliminar «\(playlistName)»?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) {
                deletePlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Tus canciones seguirán en tu biblioteca.")
        }
        .confirmationDialog(
            "¿Descargar \(songCountText(downloadableSongs.count))?",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                if enableKeepDownloadedOnConfirm {
                    enableKeepDownloadedOnConfirm = false
                    enableKeepDownloadedAndEnqueue()
                } else {
                    enqueueDownloadableSongs()
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepDownloadedOnConfirm = false
            }
        }
        .confirmationDialog(
            "Descarga de la playlist",
            isPresented: $showKeepDownloadedDialog,
            titleVisibility: .visible
        ) {
            if isKeepDownloaded {
                Button("Dejar de mantener descargada") {
                    toggleKeepDownloaded()
                }
            } else {
                Button("Mantener descargada") {
                    toggleKeepDownloaded()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(
                isKeepDownloaded
                    ? "Las canciones ya descargadas seguirán disponibles sin conexión."
                    : "Descargará automáticamente las canciones nuevas que añadas a esta playlist."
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

    // MARK: - Standard Non-Bleeding Collection View

    private var standardCollectionView: some View {
        let visible = filteredEntries
        let rawCount = playlist?.entryIds.count ?? entries.count

        return SongList {
            PlayingScope({ isPlaylistPlaying }) { isPlaying in
                CollectionHeader(
                    artwork: .mosaic(mosaicArtworks),
                    title: playlistName,
                    meta: headerMeta,
                    appearance: .standard,
                    isPlaying: isPlaying,
                    canPlay: !visible.isEmpty,
                    downloadState: downloadState,
                    searchText: $filterState.query,
                    hasActiveFilters: filterState.hasActiveFilters,
                    filteredCount: filterState.isFilteringOrSearching ? visible.count : nil,
                    onPlay: { if isPlaying { playback.pause() } else { playVisible(startingAt: 0) } },
                    onShuffle: { playShuffled() },
                    onDownload: { handleDownloadButtonTap() },
                    onMore: playlist != nil ? { showOptionsSheet = true } : nil,
                    onFilter: { showFilterSheet = true }
                )
            }

            if entries.isEmpty {
                VStack(spacing: Theme.Spacing.sm) {
                    Text("Esta lista está esperando su primera canción.")
                        .openfyFont(.titleMedium)
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.center)

                    Text("Abre las opciones de una canción y añádela a esta lista.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.xl)
            } else if visible.isEmpty {
                DetailEmptyMatchesState {
                    filterState.reset()
                }
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                    VStack(spacing: 0) {
                        SongRowView(
                            record: entry.song,
                            leading: .artwork,
                            playlistContext: PlaylistActionContext(
                                id: playlistId,
                                index: entry.index,
                                count: rawCount
                            ),
                            onSelect: { playVisible(startingAt: index) }
                        )

                        if index < visible.count - 1 {
                            OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Explicit Drag-to-Reorder Edit Mode

    private var reorderListView: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    SongRowView(
                        record: entry.song,
                        playlistContext: PlaylistActionContext(
                            id: playlistId,
                            index: entry.index,
                            count: playlist?.entryIds.count ?? entries.count
                        ),
                        swipeActions: .none
                    ) {
                        play(startingAt: entry)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)
                }
                .onMove(perform: moveSongs)
                .onDelete(perform: deleteSongs)
            } header: {
                Text("Arrastra para reordenar o elimina canciones")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
                    .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }

    // MARK: - Playlist Sheet Menu Items

    private var playlistMenuItems: [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = [
            OpenfySheetMenuItem(
                id: "playlist.rename",
                title: "Cambiar nombre",
                systemImage: "pencil"
            ) {
                renameText = playlistName
                showRenameAlert = true
            },
            OpenfySheetMenuItem(
                id: "playlist.keepDownloaded",
                title: "Mantener descargada",
                subtitle: isKeepDownloaded ? "Sincronización automática activa" : nil,
                systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle",
                role: isKeepDownloaded ? .accent : .standard,
                isChecked: isKeepDownloaded
            ) {
                toggleKeepDownloaded()
            },
            OpenfySheetMenuItem(
                id: "playlist.edit",
                title: "Editar",
                subtitle: entries.isEmpty ? nil : "Reordenar o quitar canciones",
                systemImage: "arrow.up.arrow.down",
                isDisabled: entries.isEmpty
            ) {
                filterState.reset()
                isReordering = true
            },
        ]

        if let openSocialPlaylist {
            items.append(OpenfySheetMenuItem(
                id: "playlist.share",
                title: "Compartir playlist",
                systemImage: "square.and.arrow.up"
            ) { openSocialPlaylist(playlistId) })
        }

        let visibleTracks = filteredEntries.compactMap(\.song.track)
        if !visibleTracks.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "playlist.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                recordRecentContext()
                playback.userPlayNext(visibleTracks)
            })

            items.append(OpenfySheetMenuItem(
                id: "playlist.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                recordRecentContext()
                playback.userAddToQueue(visibleTracks)
            })
        }

        items.append(OpenfySheetMenuItem(
            id: "playlist.delete",
            title: "Eliminar",
            systemImage: "trash",
            role: .destructive
        ) {
            showDeleteConfirmation = true
        })

        return items
    }

    // MARK: - Actions

    private func reloadEntries() {
        entries = library.playlistEntries(id: playlistId)
    }

    /// Remembers this playlist for Home's quick access and recents.
    private var recentContext: RecentContext? {
        playlist.map { RecentContext(kind: .playlist, id: $0.id, title: $0.name, artwork: primaryArtwork) }
    }

    private func recordRecentContext() {
        if let recentContext { recents.record(recentContext) }
    }

    private func playVisible(startingAt index: Int) {
        let visible = filteredEntries
        guard visible.indices.contains(index) else { return }
        guard visible[index].song.track != nil else { return }
        let tracks = visible.compactMap(\.song.track)
        let trackIndex = visible.prefix(index).compactMap(\.song.track).count
        recordRecentContext()
        playback.play(tracks, startAt: trackIndex, context: playlistName, origin: recentContext)
    }

    private func playShuffled() {
        let tracks = filteredEntries.compactMap(\.song.track)
        guard !tracks.isEmpty else { return }
        recordRecentContext()
        playback.playShuffled(tracks, context: playlistName, origin: recentContext)
    }

    private func play(startingAt entry: PlaylistEntry) {
        guard entry.song.track != nil else { return }
        let tracks = entries.compactMap(\.song.track)
        let startIndex = entries
            .prefix(while: { $0.id != entry.id })
            .compactMap(\.song.track)
            .count
        guard tracks.indices.contains(startIndex) else { return }
        recordRecentContext()
        playback.play(tracks, startAt: startIndex, context: playlistName, origin: recentContext)
    }

    private func handleDownloadButtonTap() {
        switch downloadState {
        case .downloaded, .keptDownloaded, .queued, .downloading:
            showKeepDownloadedDialog = true
        case .idle:
            let pending = downloadableSongs
            guard !pending.isEmpty else {
                showKeepDownloadedDialog = true
                return
            }
            if pending.count > 10 {
                enableKeepDownloadedOnConfirm = false
                showDownloadConfirmation = true
            } else {
                enqueueDownloadableSongs()
            }
        }
    }

    private func enqueueDownloadableSongs() {
        downloads.enqueue(songIds: downloadableSongs.map(\.id))
    }

    private func toggleKeepDownloaded() {
        let nextValue = !isKeepDownloaded
        if nextValue {
            if downloadableSongs.count > 10 {
                enableKeepDownloadedOnConfirm = true
                showDownloadConfirmation = true
            } else {
                enableKeepDownloadedAndEnqueue()
            }
            return
        }
        do {
            try library.setPlaylistKeepDownloaded(id: playlistId, keepDownloaded: false)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func enableKeepDownloadedAndEnqueue() {
        do {
            try library.setPlaylistKeepDownloaded(id: playlistId, keepDownloaded: true)
            enqueueDownloadableSongs()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func wireKeepDownloadedEnqueuer() {
        guard library.keepDownloadedEnqueuer == nil else { return }
        let manager = downloads
        library.keepDownloadedEnqueuer = { [weak manager] songIds in
            manager?.enqueue(songIds: songIds)
        }
    }

    private func syncKeepDownloadedIfActive() {
        guard isKeepDownloaded else { return }
        downloads.enqueue(songIds: library.pendingKeepDownloadedSongIds(playlistId: playlistId))
    }

    private func moveSongs(from source: IndexSet, to destination: Int) {
        guard let fromVisible = source.first, entries.indices.contains(fromVisible) else { return }
        let toVisible = destination > fromVisible ? destination - 1 : destination
        guard entries.indices.contains(toVisible), fromVisible != toVisible else { return }
        let fromRaw = entries[fromVisible].index
        let toRaw = entries[toVisible].index
        guard fromRaw != toRaw else { return }
        do {
            try library.movePlaylistEntry(id: playlistId, from: fromRaw, to: toRaw)
            reloadEntries()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func deleteSongs(at offsets: IndexSet) {
        let rawIndices = offsets
            .compactMap { entries.indices.contains($0) ? entries[$0].index : nil }
            .sorted(by: >)
        do {
            for rawIndex in rawIndices {
                try library.removeFromPlaylist(id: playlistId, at: rawIndex)
            }
            reloadEntries()
            if !rawIndices.isEmpty { NoticeCenter.shared.show(.removedFromPlaylist) }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func renamePlaylist() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Escribe un nombre para la lista."
            return
        }
        do {
            try library.renamePlaylist(id: playlistId, name: trimmed)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func deletePlaylist() {
        do {
            try library.deletePlaylist(id: playlistId)
            dismiss()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}

/// Retained for compatibility with legacy circular secondary buttons.
struct SecondaryActionCircleBackground: ViewModifier {
    @Environment(\.openfyColors) private var colors

    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            content
                .openfyGlass(Circle(), interactive: true)
                .contentShape(Circle())
        } else {
            let cornerRadius: CGFloat = colors.style == .minimal ? 4 : 999
            content
                .openfySurface(.control, cornerRadius: cornerRadius)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}
