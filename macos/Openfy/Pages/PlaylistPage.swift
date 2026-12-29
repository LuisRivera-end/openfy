import SwiftUI

/// macOS Playlist page with 2x2 mosaic header, rename/delete/keep-downloaded controls,
/// inline filter bar, and `SongTable` supporting drag-to-reorder, keyboard reorder (⌥↑/⌥↓),
/// and Supr/Backspace removal.
struct PlaylistPage: View {
    private struct ReloadKey: Equatable {
        let playlistId: String
        let entriesRevision: Int
        let downloadRevision: UInt64
        let listeningRevision: Int
        let filterState: CollectionFilterState
        let tableSort: SongTableSort
    }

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
    @State private var entriesRevision = 0
    @State private var entryIdsCount = 0
    @State private var songIdSet: Set<String> = []
    @State private var mosaicArtworks: [String] = []
    @State private var totalDurationSeconds: Double = 0
    @State private var rows: [SongTableRowItem] = []
    /// Revision of `entries` the current rows were built from. Raw indices in `rows` are only valid while equal.
    @State private var rowsSourceRevision: Int?
    @State private var lastCompletedKey: ReloadKey?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var isFilterPopoverPresented = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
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
        playlist?.name ?? AppearancePreferences.localized("Playlist", locale: locale)
    }

    private var songs: [SongRecord] {
        entries.map(\.song)
    }

    private var isKeepDownloaded: Bool {
        playlist?.keepDownloaded ?? false
    }

    @State private var downloadable = DownloadableSongs<PlaylistEntry>()

    private var downloadableSongs: [SongRecord] {
        downloadable(entries, downloads: library.downloads) { $0.song }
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

    private var canReorder: Bool {
        !filterState.isFilteringOrSearching && tableSort == .original && entries.count > 1
    }

    private var activeReloadKey: ReloadKey? {
        guard isPageVisible, !navigation.expanded else { return nil }
        return ReloadKey(
            playlistId: playlistId,
            entriesRevision: entriesRevision,
            downloadRevision: library.downloadRevision,
            listeningRevision: library.listeningRevision,
            filterState: filterState,
            tableSort: tableSort
        )
    }

    private var headerMeta: String {
        var parts = [MacPageFormat.songCount(entries.count, locale: locale)]
        let duration = DetailModel.formatCollectionDuration(totalDurationSeconds)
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
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                playlistHeader(songIds: songIdSet)

                if !entries.isEmpty {
                    MacCollectionFilterBar(
                        searchText: $filterState.query,
                        onlyDownloaded: $filterState.onlyDownloaded,
                        activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                        countText: filterState.isFilteringOrSearching
                            ? MacPageFormat.filteredCount(
                                rows.count,
                                of: MacPageFormat.songCount(entries.count, locale: locale),
                                locale: locale
                            )
                            : MacPageFormat.songCount(
                                rows.isEmpty && rowsSourceRevision != entriesRevision ? entries.count : rows.count,
                                locale: locale
                            ),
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
                } else if rows.isEmpty && rowsSourceRevision != entriesRevision {
                    SongRowsSkeleton(count: 6, label: "Cargando canciones…")
                } else if rows.isEmpty {
                    DetailEmptyMatchesState { filterState.reset() }
                } else {
                    SongTable(
                        rows: rows,
                        mode: .standard,
                        sort: tableSort,
                        onSortChange: { column in tableSort.toggle(column) },
                        playlist: SongTablePlaylistBehavior(
                            playlistId: playlistId,
                            totalCount: entryIdsCount > 0 ? entryIdsCount : entries.count,
                            canReorder: canReorder,
                            onReorderIndices: { fromRawIndices, toRaw in
                                reorderEntries(from: fromRawIndices, onto: toRaw)
                            },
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
        .task(id: activeReloadKey) {
            guard let request = activeReloadKey else { return }
            await reloadRows(for: request)
        }
        .onChange(of: playlist) { _, _ in
            reloadEntries()
            syncKeepDownloadedIfActive()
        }
        .onChange(of: library.songRevision) { _, _ in
            guard isPageVisible else { return }
            reloadEntries()
        }
        .onChange(of: isPageVisible) { _, visible in
            if visible { reloadEntries() }
        }
        .alert("Cambiar nombre", isPresented: $showRenameAlert) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") { renamePlaylist() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe el nuevo nombre de la lista.")
        }
        .confirmationDialog(
            String(format: AppearancePreferences.localized("¿Eliminar «%@»?", locale: locale), playlistName),
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) { deletePlaylist() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Tus canciones seguirán en tu biblioteca.")
        }
        .confirmationDialog(
            String(
                format: AppearancePreferences.localized("¿Descargar %@?", locale: locale),
                MacPageFormat.songCount(pendingDownloadCount, locale: locale)
            ),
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
            if isKeepDownloaded {
                Text("Las canciones ya descargadas seguirán disponibles sin conexión en esta Mac.")
            } else {
                Text("Descargará automáticamente las canciones nuevas que añadas a esta playlist en esta Mac.")
            }
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    // MARK: - Header

    private func playlistHeader(songIds: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 116 : 144
        let canPlay = !rows.isEmpty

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

                Text(verbatim: playlistName)
                    .appFont(Theme.Typography(size: isNarrow ? 26 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                Text(verbatim: headerMeta)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)

                HStack(spacing: 8) {
                    MacPlayingScope(songIds: songIds) { isPlaying in
                        MacActionPill(
                            isPlaying ? LocalizedStringKey("Pausar") : LocalizedStringKey("Reproducir"),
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
                        isKeepDownloaded ? LocalizedStringKey("Mantener descargada") : LocalizedStringKey("Descargar en esta Mac"),
                        systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.to.line"
                    ) {
                        handleDownloadButtonTap()
                    }
                    .disabled(entries.isEmpty)

                    MacActionPill("Renombrar", systemImage: "pencil") {
                        renameText = playlistName
                        showRenameAlert = true
                    }

                    Menu {
                        MacOnDemandMenu {
                            Button("Cambiar nombre", systemImage: "pencil") {
                                renameText = playlistName
                                showRenameAlert = true
                            }
                            Button {
                                toggleKeepDownloaded()
                            } label: {
                                Label(
                                    isKeepDownloaded
                                        ? LocalizedStringKey("Dejar de mantener descargada")
                                        : LocalizedStringKey("Mantener descargada"),
                                    systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle"
                                )
                            }

                            if rows.contains(where: { $0.track != nil }) {
                                Divider()
                                Button("Reproducir a continuación", systemImage: "text.insert") {
                                    let visibleTracks = rows.compactMap(\.track)
                                    guard !visibleTracks.isEmpty else { return }
                                    recordRecentContext()
                                    playback.userPlayNext(visibleTracks)
                                }
                                Button("Añadir a la cola", systemImage: "text.append") {
                                    let visibleTracks = rows.compactMap(\.track)
                                    guard !visibleTracks.isEmpty else { return }
                                    recordRecentContext()
                                    playback.userAddToQueue(visibleTracks)
                                }
                            }

                            Divider()
                            Button("Eliminar", systemImage: "trash", role: .destructive) {
                                showDeleteConfirmation = true
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(colors.text)
                            .frame(width: 34, height: 34)
                            .openfySurface(.control, cornerRadius: 17)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .frame(width: 34, height: 34)
                    .accessibilityLabel(Text("Opciones de la colección"))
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
        guard let current = playlist else {
            if !entries.isEmpty {
                entries = []
                entriesRevision &+= 1
            }
            if entryIdsCount != 0 { entryIdsCount = 0 }
            if !songIdSet.isEmpty { songIdSet = [] }
            if !mosaicArtworks.isEmpty { mosaicArtworks = [] }
            if totalDurationSeconds != 0 { totalDurationSeconds = 0 }
            return
        }
        let ids = MacPlaylistCache.entryIds(for: current)
        let byId = library.songsById
        var updated: [PlaylistEntry] = []
        updated.reserveCapacity(ids.count)
        for (index, songId) in ids.enumerated() {
            if let song = byId[songId] {
                updated.append(PlaylistEntry(index: index, song: song))
            }
        }
        if entryIdsCount != ids.count {
            entryIdsCount = ids.count
        }
        guard updated != entries else { return }
        entries = updated
        entriesRevision &+= 1
        var nextIds = Set<String>()
        nextIds.reserveCapacity(updated.count)
        var seenArt = Set<String>()
        var nextMosaic: [String] = []
        var durationTotal: Double = 0
        for entry in updated {
            let song = entry.song
            nextIds.insert(song.id)
            durationTotal += Double(max(0, song.duration)) / 1000.0
            if nextMosaic.count < 4, let art = song.artwork, !art.isEmpty, seenArt.insert(art).inserted {
                nextMosaic.append(art)
            }
        }
        songIdSet = nextIds
        mosaicArtworks = nextMosaic
        totalDurationSeconds = durationTotal
    }

    private func reloadRows(for request: ReloadKey) async {
        guard request != lastCompletedKey else { return }
        let sourceEntries = entries
        let sourceRevision = request.entriesRevision
        let downloadsMap = library.downloads
        let currentFilter = filterState
        let currentSort = tableSort
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let built = await Task.detached(priority: .userInitiated) { () -> [SongTableRowItem] in
            let filtered = CollectionFilterEngine.apply(
                items: sourceEntries,
                state: currentFilter,
                title: { $0.song.title },
                artists: { $0.song.artists.isEmpty ? [$0.song.artist] : $0.song.artists },
                album: { $0.song.album },
                isDownloaded: { entry in
                    entry.song.isLocal
                        || entry.song.offlineReady
                        || downloadsMap[entry.song.id]?.downloadState == .ready
                },
                addedAt: { $0.song.addedAt },
                stableId: \.id,
                record: { $0.song },
                duration: { Double($0.song.duration) },
                stats: stats
            )
            let mapped = filtered.enumerated().map { idx, entry in
                SongTableRowItem(
                    record: entry.song,
                    number: idx + 1,
                    downloads: downloadsMap,
                    stats: stats[entry.song.id],
                    genre: LibraryQuery.genres(for: entry.song).first,
                    rowId: entry.id,
                    playlistRawIndex: entry.index
                )
            }
            return SongTableSort.sort(mapped, by: currentSort)
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedKey = request
        filterStats = stats
        rows = built
        rowsSourceRevision = sourceRevision
    }

    private func playAll(shuffled: Bool) {
        let tracks = rows.compactMap(\.track)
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

    private func reorderEntries(from sourceRawIndices: [Int], onto targetRaw: Int) -> Bool {
        // Rows are rebuilt off the main thread: ignore a repeated key or drop that still carries old indices.
        guard rowsSourceRevision == entriesRevision else { return false }
        let total = playlist.map { MacPlaylistCache.entryIds(for: $0).count } ?? entries.count
        let steps = PlaylistReorderLogic.moveSteps(from: sourceRawIndices, onto: targetRaw, count: total)
        guard !steps.isEmpty else { return false }
        defer { reloadEntries() }
        do {
            for step in steps {
                try library.movePlaylistEntry(id: playlistId, from: step.from, to: step.to)
            }
            return true
        } catch {
            errorMessage = libraryErrorMessage(error)
            return false
        }
    }

    private func removeEntries(at rawIndices: [Int]) -> Set<Int> {
        guard rowsSourceRevision == entriesRevision else { return [] }
        let descending = rawIndices.sorted(by: >)
        var removed = Set<Int>()
        var firstError: Error?
        defer { reloadEntries() }
        for idx in descending {
            do {
                try library.removeFromPlaylist(id: playlistId, at: idx)
                removed.insert(idx)
            } catch {
                firstError = error
                break
            }
        }
        if let firstError {
            errorMessage = libraryErrorMessage(firstError)
        } else if !removed.isEmpty {
            NoticeCenter.shared.show(.removedFromPlaylist)
        }
        return removed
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
                pendingDownloadCount = pending.count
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
            let pendingCount = downloadableSongs.count
            if pendingCount > 10 {
                pendingDownloadCount = pendingCount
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
            errorMessage = AppearancePreferences.localized("Escribe un nombre para la lista.", locale: locale)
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
