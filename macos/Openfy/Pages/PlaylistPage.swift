import SwiftUI

/// macOS Playlist page with 2x2 mosaic header, rename/delete/keep-downloaded controls,
/// inline filter bar, and `SongTable` supporting drag-to-reorder, keyboard reorder (⌥↑/⌥↓),
/// and Supr/Backspace removal.
struct PlaylistPage: View {
    let playlistId: String
    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var entries: [PlaylistEntry] = []
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var isFilterPopoverPresented = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false
    @State private var showDownloadConfirmation = false
    @State private var enableKeepDownloadedOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var playlist: PlaylistRecord? {
        library.playlists.first(where: { $0.id == playlistId })
    }

    private var playlistName: String {
        playlist?.name ?? "Playlist"
    }

    private var songs: [SongRecord] {
        entries.map(\.song)
    }

    private var mosaicArtworks: [String] {
        var result: [String] = []
        var seen = Set<String>()
        for song in songs {
            if let art = song.artwork, !art.isEmpty, seen.insert(art).inserted {
                result.append(art)
                if result.count == 4 { return result }
            }
        }
        return result
    }

    private var isKeepDownloaded: Bool {
        playlist?.keepDownloaded ?? false
    }

    private var downloadableSongs: [SongRecord] {
        CollectionRules.downloadableSongs(songs, downloads: library.downloads)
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

    private var canReorder: Bool {
        !filterState.isFilteringOrSearching && tableSort == .original && entries.count > 1
    }

    private var tableRows: [SongTableRowItem] {
        let mapped = filteredEntries.enumerated().map { idx, entry in
            SongTableRowItem(
                record: entry.song,
                number: idx + 1,
                downloads: library.downloads,
                stats: filterStats[entry.song.id],
                genre: LibraryQuery.genres(for: entry.song).first,
                rowId: entry.id,
                playlistRawIndex: entry.index
            )
        }
        return SongTableSort.sort(mapped, by: tableSort)
    }

    private var headerMeta: String {
        var parts = [songCountText(songs.count)]
        let totalSeconds = songs.map { Double(max(0, $0.duration)) / 1000.0 }.reduce(0, +)
        let duration = DetailModel.formatCollectionDuration(totalSeconds)
        if !duration.isEmpty { parts.append(duration) }
        if isKeepDownloaded {
            parts.append(AppearancePreferences.localized("Se mantiene descargada en esta Mac", locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let songIds = Set(songs.map(\.id))

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                playlistHeader(songIds: songIds)

                if !entries.isEmpty {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: filterState.isFilteringOrSearching
                            ? "\(filteredEntries.count) de \(songCountText(entries.count))"
                            : songCountText(entries.count),
                        isFilterPopoverPresented: $isFilterPopoverPresented
                    ) {
                        CollectionFilterPopover(
                            state: $filterState,
                            forPlaylist: true,
                            songs: songs.map(SongFilterOptions.Song.init(record:))
                        )
                    }
                }

                if entries.isEmpty {
                    emptyPlaylistView
                } else if tableRows.isEmpty {
                    DetailEmptyMatchesState { filterState.reset() }
                } else {
                    SongTable(
                        rows: tableRows,
                        mode: .standard,
                        sort: tableSort,
                        onSortChange: { column in tableSort.toggle(column) },
                        playlist: SongTablePlaylistBehavior(
                            playlistId: playlistId,
                            totalCount: playlist?.entryIds.count ?? entries.count,
                            canReorder: canReorder,
                            onReorder: { fromRaw, toRaw in reorderEntry(from: fromRaw, to: toRaw) },
                            onRemoveIndices: { indices in removeEntries(at: indices) }
                        ),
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
        .remembersFilters($filterState, stats: $filterStats, key: "playlist:\(playlistId)")
        .task(id: playlistId) {
            wireKeepDownloadedEnqueuer()
            reloadEntries()
        }
        .task(id: isPageVisible ? library.listeningRevision : -1) {
            guard isPageVisible else { return }
            filterStats = await library.fetchListeningStatsBySong()
        }
        .onChange(of: playlist) { _, _ in
            reloadEntries()
            syncKeepDownloadedIfActive()
        }
        .onChange(of: library.songsById) { _, _ in
            reloadEntries()
        }
        .alert("Cambiar nombre", isPresented: $showRenameAlert) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") { renamePlaylist() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe el nuevo nombre de la lista.")
        }
        .confirmationDialog(
            "¿Eliminar «\(playlistName)»?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) { deletePlaylist() }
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
                Button("Dejar de mantener descargada") { toggleKeepDownloaded() }
            } else {
                Button("Mantener descargada") { toggleKeepDownloaded() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(
                isKeepDownloaded
                    ? "Las canciones ya descargadas seguirán disponibles sin conexión en esta Mac."
                    : "Descargará automáticamente las canciones nuevas que añadas a esta playlist en esta Mac."
            )
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Header

    private func playlistHeader(songIds: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 116 : 144
        let canPlay = !tableRows.isEmpty

        return HStack(alignment: .bottom, spacing: 20) {
            OpenfyArtwork(
                kind: .mosaic(mosaicArtworks),
                resolutionSize: coverSize,
                cornerRadius: colors.radii.card
            )
            .frame(width: coverSize, height: coverSize)

            VStack(alignment: .leading, spacing: 8) {
                Text("Playlist personal")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)

                Text(playlistName)
                    .appFont(Theme.Typography(size: isNarrow ? 26 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                Text(headerMeta)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)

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

                    MacActionPill(
                        isKeepDownloaded ? "Mantener descargada" : "Descargar en esta Mac",
                        systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.to.line"
                    ) {
                        handleDownloadButtonTap()
                    }
                    .disabled(songs.isEmpty)

                    MacActionPill("Renombrar", systemImage: "pencil") {
                        renameText = playlistName
                        showRenameAlert = true
                    }

                    Menu {
                        Button("Cambiar nombre", systemImage: "pencil") {
                            renameText = playlistName
                            showRenameAlert = true
                        }
                        Button(
                            isKeepDownloaded ? "Dejar de mantener descargada" : "Mantener descargada",
                            systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle"
                        ) {
                            toggleKeepDownloaded()
                        }

                        let visibleTracks = tableRows.compactMap(\.track)
                        if !visibleTracks.isEmpty {
                            Divider()
                            Button("Reproducir a continuación", systemImage: "text.insert") {
                                recordRecentContext()
                                playback.userPlayNext(visibleTracks)
                            }
                            Button("Añadir a la cola", systemImage: "text.append") {
                                recordRecentContext()
                                playback.userAddToQueue(visibleTracks)
                            }
                        }

                        Divider()
                        Button("Eliminar", systemImage: "trash", role: .destructive) {
                            showDeleteConfirmation = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(colors.text)
                            .frame(width: 34, height: 34)
                            .openfySurface(.control, cornerRadius: 17)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 34, height: 34)
                    .accessibilityLabel("Opciones de la colección")
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyPlaylistView: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Esta lista está esperando su primera canción.")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            Text("Abre las opciones de una canción o arrastra canciones aquí desde tu biblioteca.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(36)
    }

    // MARK: - Actions

    private var recentContext: RecentContext? {
        playlist.map { RecentContext(kind: .playlist, id: $0.id, title: $0.name, artwork: mosaicArtworks.first) }
    }

    private func recordRecentContext() {
        if let recentContext { recents.record(recentContext) }
    }

    private func reloadEntries() {
        entries = library.playlistEntries(id: playlistId)
    }

    private func playAll(shuffled: Bool) {
        let tracks = tableRows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        recordRecentContext()
        if shuffled {
            playback.playShuffled(tracks, context: playlistName, origin: recentContext)
        } else {
            playback.play(tracks, startAt: 0, context: playlistName, origin: recentContext)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        recordRecentContext()
        playback.play(tracks, startAt: idx, context: playlistName, origin: recentContext)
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

    private func reorderEntry(from fromRaw: Int, to toRaw: Int) {
        guard fromRaw != toRaw else { return }
        do {
            try library.movePlaylistEntry(id: playlistId, from: fromRaw, to: toRaw)
            reloadEntries()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func removeEntries(at rawIndices: [Int]) {
        let descending = rawIndices.sorted(by: >)
        do {
            for idx in descending {
                try library.removeFromPlaylist(id: playlistId, at: idx)
            }
            reloadEntries()
            if !descending.isEmpty {
                NoticeCenter.shared.show(.removedFromPlaylist)
            }
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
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
        let next = !isKeepDownloaded
        if next {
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
            navigation.handlePlaylistDeleted(playlistId)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}
