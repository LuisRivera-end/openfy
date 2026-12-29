import SwiftUI

/// macOS remote Album detail page with frame-wide artwork tinting via `macDetailSurface`,
/// desktop horizontal header, motion artwork overlay, credited artist links, expandable description,
/// "Guardar en tu biblioteca" + "Mantener descargado", inline filter bar, and album-mode `SongTable`.
struct MacAlbumPage: View {
    private struct ReloadKey: Equatable {
        let songs: [YouTubeSong]
        let songRevision: UInt64
        let downloadRevision: UInt64
        let favoriteIds: Set<String>
        let listeningRevision: Int
        let filterState: CollectionFilterState
        let tableSort: SongTableSort
    }

    @ObservedObject var model: DetailModel
    let navigation: MacNavigation

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var keptAlbums = AlbumKeepDownloadedStore.shared
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var dominantTintHex: String?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var tableSort = SongTableSort.original
    @State private var rows: [SongTableRowItem] = []
    /// Songs the current rows were built from; until it matches, an empty table means "still loading".
    @State private var rowsSource: [YouTubeSong]?
    @State private var lastCompletedKey: ReloadKey?
    @State private var isFilterPopoverPresented = false
    @State private var showDescriptionSheet = false
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
    @State private var enableKeepDownloadedOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var albumId: String {
        if case let .album(id, _) = model.target { return id }
        return ""
    }

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var activeColors: OpenfyColors {
        colors.resolvedAlbumTintedDark(dominantHex: dominantTintHex)
    }

    private var isKeepDownloaded: Bool {
        keptAlbums.isKeptDownloaded(albumId: albumId)
    }

    private var isSaved: Bool {
        library.savedAlbum(id: albumId) != nil
    }

    private var filterableSongs: [SongFilterOptions.Song] {
        model.songs.map { song in
            SongFilterOptions.Song(song: song, record: library.songsById[SongRecord.youtubeId(song.videoId)])
        }
    }

    private var activeReloadKey: ReloadKey? {
        guard isPageVisible, !navigation.expanded else { return nil }
        return ReloadKey(
            songs: model.songs,
            songRevision: library.songRevision,
            downloadRevision: library.downloadRevision,
            favoriteIds: library.favoriteIds,
            listeningRevision: library.listeningRevision,
            filterState: filterState,
            tableSort: tableSort
        )
    }

    private var downloadableAlbumSongs: [YouTubeSong] {
        model.songs.filter { song in
            let id = SongRecord.youtubeId(song.videoId)
            let isReady = library.songsById[id]?.offlineReady == true
                || library.downloads[id]?.downloadState == .ready
            return !isReady
        }
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: model.songs.map { SongRecord.youtubeId($0.videoId) },
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: isKeepDownloaded
        )
    }

    private var motionArtistName: String {
        (model.albumArtists.first?.name ?? model.songs.first?.artists.first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAlbumDownloadedForMotion: Bool {
        isKeepDownloaded || downloadState == .downloaded
    }

    private var shareURL: URL? {
        let trimmed = albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/browse/\(encoded)")
    }

    private var trackSummary: String {
        var parts: [String] = []
        if !model.songs.isEmpty {
            parts.append(MacPageFormat.songCount(model.songs.count, locale: locale))
        }
        let duration = model.formattedTotalDuration
        if !duration.isEmpty { parts.append(duration) }
        return parts.joined(separator: " · ")
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let active = activeColors
        let songIds = Set(model.songs.map { SongRecord.youtubeId($0.videoId) })

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                albumHeader(colors: active, songIds: songIds)

                if model.isLoading && !model.hasLoaded {
                    DetailLoadingSkeleton(kind: .album)
                } else if let error = model.errorMessage, !model.hasLoaded {
                    DetailErrorState(message: error) {
                        Task { await model.load() }
                    }
                } else {
                    if !model.songs.isEmpty {
                        MacCollectionFilterBar(
                            searchText: $filterState.query,
                            onlyDownloaded: $filterState.onlyDownloaded,
                            activeFilterCount: MacFilterBadgeCount.count(for: filterState),
                            countText: filterState.isFilteringOrSearching
                                ? MacPageFormat.filteredCount(rows.count, of: trackSummary, locale: locale)
                                : trackSummary,
                            isFilterPopoverPresented: $isFilterPopoverPresented
                        ) {
                            CollectionFilterPopover(state: $filterState, songs: filterableSongs)
                        }
                    }

                    tracksContent(colors: active)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.openfyColors, active)
        .macVisibleDetailSurface(
            isVisible: isPageVisible,
            kind: .album,
            colors: active,
            sidebarBleedColor: active.raised
        )
        .remembersFilters($filterState, stats: $filterStats, key: "album:\(albumId)")
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
            }
            syncKeepDownloadedIfNeeded()
        }
        .task(id: activeReloadKey) {
            guard let request = activeReloadKey else { return }
            await reloadRows(for: request)
        }
        .onChange(of: model.songs) { _, _ in
            syncKeepDownloadedIfNeeded()
        }
        .task(id: model.artwork ?? "none") {
            if let cached = AlbumTint.cachedDominantHex(for: model.artwork) {
                dominantTintHex = cached
                return
            }
            let extracted = await AlbumTint.extractDominantHex(fromArtwork: model.artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                dominantTintHex = extracted
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    dominantTintHex = extracted
                }
            }
        }
        .sheet(isPresented: $showDescriptionSheet) {
            if let description = model.descriptionText {
                DetailDescriptionSheet(
                    heading: AppearancePreferences.localized("Acerca de este álbum", locale: locale),
                    subjectTitle: model.title,
                    artwork: model.artwork,
                    isCircularArtwork: false,
                    text: description,
                    attribution: AppearancePreferences.localized("Texto de YouTube Music", locale: locale)
                )
                .environment(\.openfyColors, active)
            }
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
                    applyKeepDownloaded(true)
                } else {
                    enqueueAlbumDownloads()
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepDownloadedOnConfirm = false
            }
        }
        .confirmationDialog(
            "Descarga del álbum",
            isPresented: $showKeepDownloadedDialog,
            titleVisibility: .visible
        ) {
            if isKeepDownloaded {
                Button("Dejar de mantener descargado") {
                    applyKeepDownloaded(false)
                }
            } else {
                Button("Mantener descargado") {
                    requestToggleKeepDownloaded()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if isKeepDownloaded {
                Text("Las canciones ya descargadas seguirán disponibles en esta Mac.")
            } else {
                Text("Mantendrá este álbum disponible sin conexión en esta Mac aunque cambien sus pistas.")
            }
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
    }

    // MARK: - Horizontal Desktop Album Header

    private func albumHeader(colors active: OpenfyColors, songIds: Set<String>) -> some View {
        let coverSize: CGFloat = isNarrow ? 148 : 196
        let coverRadius: CGFloat = active.style == .minimal ? 8 : 16
        let isPlaceholder = !model.hasLoaded && model.errorMessage == nil
        let albumTitle = model.title.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(alignment: .bottom, spacing: 22) {
            Group {
                if isPlaceholder && model.artwork == nil {
                    RoundedRectangle(cornerRadius: coverRadius, style: .continuous)
                        .fill(active.raised)
                        .frame(width: coverSize, height: coverSize)
                } else {
                    ArtworkView(
                        source: model.artwork,
                        resolution: .large,
                        cornerRadius: coverRadius,
                        isCircular: false
                    )
                    .overlay {
                        if !motionArtistName.isEmpty && !albumTitle.isEmpty {
                            MotionArtworkOverlay(
                                artist: motionArtistName,
                                album: albumTitle,
                                isPlaying: true,
                                isDownloaded: isAlbumDownloadedForMotion
                            )
                            .windowScenePhase()
                            .clipShape(RoundedRectangle(cornerRadius: coverRadius, style: .continuous))
                        }
                    }
                    .frame(width: coverSize, height: coverSize)
                }
            }
            .shadow(
                color: active.style == .minimal ? .clear : active.scrim.opacity(0.32),
                radius: active.style == .minimal ? 0 : 14,
                x: 0,
                y: active.style == .minimal ? 0 : 8
            )

            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: model.title)
                    .appFont(Theme.Typography(size: isNarrow ? 24 : 32, relativeTo: .largeTitle, emphasis: .bold))
                    .foregroundStyle(active.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                artistsAndYearRow(colors: active, isPlaceholder: isPlaceholder)

                if let description = model.descriptionText {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(verbatim: description)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(active.secondaryForeground)
                            .lineLimit(2)
                            .frame(maxWidth: ShellMetrics.readableMaxWidth, alignment: .leading)

                        Button("Más") {
                            showDescriptionSheet = true
                        }
                        .buttonStyle(.plain)
                        .appFont(.caption.weight(.semibold))
                        .foregroundStyle(active.accentText)
                        .accessibilityLabel(
                            Text(verbatim: String(
                                format: AppearancePreferences.localized("Más información sobre %@", locale: locale),
                                model.title
                            ))
                        )
                    }
                }

                albumActionsRow(colors: active, songIds: songIds, isPlaceholder: isPlaceholder)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func artistsAndYearRow(colors active: OpenfyColors, isPlaceholder: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(model.albumArtists.enumerated()), id: \.offset) { index, artist in
                if index > 0 {
                    Text(verbatim: "·")
                        .foregroundStyle(active.secondaryForeground)
                }
                if let artistId = artist.id, !artistId.isEmpty {
                    Button {
                        navigation.open(.detail(.artist(id: artistId, name: artist.name)))
                    } label: {
                        HStack(spacing: 2) {
                            Text(verbatim: artist.name)
                                .appFont(.footnote.weight(.semibold))
                                .foregroundStyle(active.text)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(active.secondaryForeground)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        Text(verbatim: String(
                            format: AppearancePreferences.localized("Artista: %@", locale: locale),
                            artist.name
                        ))
                    )
                    .accessibilityHint(Text("Abre el perfil del artista"))
                } else {
                    Text(verbatim: artist.name)
                        .appFont(.footnote.weight(.semibold))
                        .foregroundStyle(active.secondaryForeground)
                }
            }

            if let year = model.albumYear {
                if !model.albumArtists.isEmpty {
                    Text(verbatim: "·")
                        .foregroundStyle(active.secondaryForeground)
                }
                Text(verbatim: String(year))
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(active.secondaryForeground)
            } else if isPlaceholder {
                Text(verbatim: "2026")
                    .appFont(.footnote)
                    .foregroundStyle(active.secondaryForeground)
                    .redacted(reason: .placeholder)
            }
        }
    }

    private func albumActionsRow(colors active: OpenfyColors, songIds: Set<String>, isPlaceholder: Bool) -> some View {
        let canPlay = !rows.isEmpty && !isPlaceholder
        let downloadTitle: LocalizedStringKey = {
            switch downloadState {
            case .keptDownloaded: return "Mantener descargado"
            case .downloaded: return "Descargado"
            case .downloading, .queued: return "Descargando…"
            case .idle: return "Descargar en esta Mac"
            }
        }()

        return HStack(spacing: 8) {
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
                downloadTitle,
                systemImage: isKeepDownloaded || downloadState == .downloaded ? "checkmark.circle.fill" : "arrow.down.to.line"
            ) {
                handleDownloadButtonTap()
            }
            .disabled(model.songs.isEmpty || isPlaceholder)

            MacActionPill(
                isSaved ? LocalizedStringKey("Guardado") : LocalizedStringKey("Guardar en tu biblioteca"),
                systemImage: isSaved ? "bookmark.fill" : "bookmark"
            ) {
                toggleSaved()
            }
            .disabled(model.songs.isEmpty || isPlaceholder)

            Menu {
                MacOnDemandMenu {
                    if !model.songs.isEmpty {
                        if rows.contains(where: { $0.track != nil }) {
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
                            Divider()
                        }
                        Button {
                            requestToggleKeepDownloaded()
                        } label: {
                            Label(
                                isKeepDownloaded
                                    ? LocalizedStringKey("Dejar de mantener descargado")
                                    : LocalizedStringKey("Mantener descargado"),
                                systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle"
                            )
                        }
                        Button {
                            toggleSaved()
                        } label: {
                            Label(
                                isSaved
                                    ? LocalizedStringKey("Quitar de tu biblioteca")
                                    : LocalizedStringKey("Guardar en tu biblioteca"),
                                systemImage: isSaved ? "bookmark.fill" : "bookmark"
                            )
                        }
                    }
                    if let url = shareURL {
                        Divider()
                        Button("Compartir", systemImage: "square.and.arrow.up") {
                            PlatformActions.share([url])
                        }
                    }
                    if model.descriptionText != nil {
                        Button("Acerca de este álbum", systemImage: "info.circle") {
                            showDescriptionSheet = true
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active.text)
                    .frame(width: 34, height: 34)
                    .openfySurface(.control, cornerRadius: 17)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(width: 34, height: 34)
            .disabled(isPlaceholder)
            .accessibilityLabel(Text("Opciones del álbum"))
        }
    }

    @ViewBuilder
    private func tracksContent(colors active: OpenfyColors) -> some View {
        if model.songs.isEmpty {
            Text("Aún no hay canciones")
                .openfyFont(.bodyMedium)
                .foregroundStyle(active.secondaryForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
        } else if rows.isEmpty && rowsSource != model.songs {
            SongTablePlaceholder(count: model.songs.count, mode: .album)
        } else if rows.isEmpty {
            DetailEmptyMatchesState { filterState.reset() }
        } else {
            SongTable(
                rows: rows,
                mode: .album,
                sort: tableSort,
                onSortChange: { column in tableSort.toggle(column) },
                onPlay: { row, ordered in playRows(startingAt: row, ordered: ordered) },
                onToggleFavorite: { items in toggleFavorites(items) },
                onError: { errorMessage = $0 }
            )
        }
    }

    // MARK: - Actions

    private func reloadRows(for request: ReloadKey) async {
        guard request != lastCompletedKey else { return }
        let sourceSongs = model.songs
        let songsById = library.songsById
        let downloadsMap = library.downloads
        let favoriteIds = library.favoriteIds
        let currentFilter = filterState
        let currentSort = tableSort
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let built = await Task.detached(priority: .userInitiated) { () -> [SongTableRowItem] in
            var originalNumbers: [String: Int] = [:]
            originalNumbers.reserveCapacity(sourceSongs.count)
            for (idx, song) in sourceSongs.enumerated() {
                originalNumbers[song.videoId] = DetailModel.trackNumber(for: song, at: idx)
            }
            let filtered = CollectionFilterEngine.apply(
                songs: sourceSongs,
                state: currentFilter,
                downloads: downloadsMap,
                songsById: songsById,
                stats: stats
            )
            let mapped = filtered.enumerated().map { idx, song -> SongTableRowItem in
                let songId = SongRecord.youtubeId(song.videoId)
                let number = originalNumbers[song.videoId] ?? (idx + 1)
                let stored = songsById[songId]
                return SongTableRowItem(
                    song: song,
                    number: number,
                    library: songsById,
                    downloads: downloadsMap,
                    favoriteIds: favoriteIds,
                    stats: stats[songId],
                    genre: stored.flatMap { LibraryQuery.genres(for: $0).first }
                )
            }
            return SongTableSort.sort(mapped, by: currentSort)
        }.value

        guard !Task.isCancelled else { return }
        lastCompletedKey = request
        filterStats = stats
        rows = built
        rowsSource = sourceSongs
    }

    private var recentContext: RecentContext? {
        guard case let .album(id, _) = model.target else { return nil }
        return RecentContext(
            kind: .album,
            id: id,
            title: model.title,
            subtitle: model.subtitle,
            artwork: model.artwork
        )
    }

    private func recordRecentContext() {
        if let recentContext { recents.record(recentContext) }
    }

    private func toggleSaved() {
        do {
            try library.toggleSavedAlbum(YouTubeAlbumDetail(
                id: albumId,
                title: model.title,
                artists: model.albumArtists,
                artwork: model.artwork,
                year: model.albumYear,
                songs: model.songs,
                description: nil
            ))
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func playAll(shuffled: Bool) {
        let tracks = rows.compactMap(\.track)
        guard !tracks.isEmpty else { return }
        recordRecentContext()
        if shuffled {
            playback.playShuffled(tracks, context: model.title, origin: recentContext)
        } else {
            playback.play(tracks, startAt: 0, context: model.title, origin: recentContext)
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let idx = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        recordRecentContext()
        playback.play(tracks, startAt: idx, context: model.title, origin: recentContext)
    }

    private func toggleFavorites(_ items: [SongTableRowItem]) {
        let allFavorites = !items.isEmpty && items.allSatisfy { library.favoriteIds.contains($0.songId) }
        do {
            for item in items {
                let isFav = library.favoriteIds.contains(item.songId)
                if allFavorites == isFav {
                    switch item.actionTarget {
                    case let .youtube(song): try library.toggleFavorite(song)
                    case let .record(record): try library.toggleFavorite(id: record.id)
                    }
                }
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
            let pending = downloadableAlbumSongs
            guard !pending.isEmpty else {
                showKeepDownloadedDialog = true
                return
            }
            if pending.count > 10 {
                pendingDownloadCount = pending.count
                enableKeepDownloadedOnConfirm = false
                showDownloadConfirmation = true
            } else {
                enqueueAlbumDownloads()
            }
        }
    }

    private func enqueueAlbumDownloads() {
        for song in downloadableAlbumSongs {
            downloads.enqueue(song)
        }
    }

    private func requestToggleKeepDownloaded() {
        let next = !isKeepDownloaded
        if next {
            let pendingCount = downloadableAlbumSongs.count
            if pendingCount > 10 {
                pendingDownloadCount = pendingCount
                enableKeepDownloadedOnConfirm = true
                showDownloadConfirmation = true
                return
            }
        }
        applyKeepDownloaded(next)
    }

    private func applyKeepDownloaded(_ enabled: Bool) {
        _ = keptAlbums.setKeepDownloaded(
            albumId: albumId,
            title: model.title,
            artwork: model.artwork,
            songs: model.songs,
            enabled: enabled,
            library: library,
            downloads: downloads
        )
    }

    private func syncKeepDownloadedIfNeeded() {
        guard model.hasLoaded, !model.songs.isEmpty else { return }
        _ = keptAlbums.syncIfKept(
            albumId: albumId,
            title: model.title,
            artwork: model.artwork,
            songs: model.songs,
            library: library,
            downloads: downloads
        )
    }
}
