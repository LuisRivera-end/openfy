import SwiftUI

/// macOS Search results page sharing the toolbar's single `SearchModel` instance.
/// Does NOT create a duplicate search field: the persistent toolbar field drives `search.query`.
struct SearchPage: View {
    private struct SongRowsKey: Equatable {
        let songs: [YouTubeSong]
        let songRevision: UInt64
        let downloadRevision: UInt64
        let favoriteIds: Set<String>
        let kind: SearchModel.Kind
        let browsingVideos: Bool
        let visible: Bool
    }

    let navigation: MacNavigation

    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var browsingVideos = false
    @State private var songRows: [SongTableRowItem] = []
    @State private var isPlayingTopResult = false
    @State private var topResultPlayError: String?
    @State private var topResultTask: Task<Void, Never>?
    @State private var playlistTarget: SongActionTarget?
    @State private var actionErrorMessage: String?

    private var songRowsKey: SongRowsKey {
        SongRowsKey(
            songs: search.songs,
            songRevision: library.songRevision,
            downloadRevision: library.downloadRevision,
            favoriteIds: library.favoriteIds,
            kind: search.kind,
            browsingVideos: browsingVideos,
            visible: isPageVisible
        )
    }

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: isNarrow ? 148 : 164, maximum: 210), spacing: 16, alignment: .top)]
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { actionErrorMessage != nil }, set: { if !$0 { actionErrorMessage = nil } })
    }

    var body: some View {
        VStack(spacing: 0) {
            categoryBar
            OpenfyDivider()
            resultsScrollView
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: search.topResult) { _, _ in
            topResultPlayError = nil
        }
        .onDisappear {
            topResultTask?.cancel()
            topResultTask = nil
        }
        .task(id: songRowsKey) {
            guard isPageVisible, !browsingVideos, search.kind == .songs else { return }
            await rebuildSongRows()
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environment(\.openfyColors, colors)
        }
        .alert("No se pudo completar", isPresented: errorBinding) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(verbatim: actionErrorMessage ?? "")
        }
    }

    // MARK: - Category Selector + Inline Recent Chips

    private var categoryBar: some View {
        HStack(spacing: 8) {
            ForEach(SearchModel.Kind.allCases) { kind in
                categoryPill(
                    title: LocalizedStringKey(kind.title),
                    selected: !browsingVideos && search.kind == kind
                ) {
                    browsingVideos = false
                    if search.kind != kind {
                        search.kind = kind
                    }
                }
            }

            categoryPill(
                title: "Vídeos",
                selected: browsingVideos
            ) {
                browsingVideos = true
            }
            .accessibilityIdentifier("openfy.search.videos")

            Spacer(minLength: 8)

            if !search.trimmedQuery.isEmpty {
                Button("Cancelar") {
                    search.query = ""
                    browsingVideos = false
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .frame(minHeight: ShellMetrics.minClickTarget)
            }

            if !isNarrow && !search.recentSearches.items.isEmpty && !search.trimmedQuery.isEmpty {
                inlineRecentsStrip
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.search.categories")
    }

    private func categoryPill(title: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button(action: action) {
            Text(title)
                .appFont(.footnote.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? (colors.style == .clay ? colors.accentText : colors.onAccent) : colors.text)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background {
                    if selected {
                        if colors.style == .clay {
                            Color.clear.openfySurface(.well, cornerRadius: radius)
                        } else {
                            shape.fill(colors.accent)
                        }
                    } else {
                        Color.clear.openfySurface(.control, cornerRadius: radius)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var inlineRecentsStrip: some View {
        HStack(spacing: 6) {
            Text("Recientes:")
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)

            ForEach(Array(search.recentSearches.items.prefix(2)), id: \.self) { term in
                HStack(spacing: 4) {
                    Button {
                        search.applyTerm(term)
                    } label: {
                        Text(verbatim: term)
                            .appFont(.caption.weight(.medium))
                            .foregroundStyle(colors.text)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    Button {
                        search.recentSearches.remove(term)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(colors.secondaryForeground)
                            .frame(width: 16, height: 16)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        Text(verbatim: String(
                            format: AppearancePreferences.localized("Eliminar %@ de búsquedas recientes", locale: locale),
                            term
                        ))
                    )
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .openfySurface(.control, cornerRadius: 999)
            }

            Button("Borrar") {
                search.recentSearches.clear()
            }
            .buttonStyle(.plain)
            .appFont(.caption.weight(.semibold))
            .foregroundStyle(colors.accentText)
        }
    }

    // MARK: - Main Results ScrollView

    private var resultsScrollView: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                let trimmed = search.trimmedQuery
                if trimmed.isEmpty {
                    emptyQueryContent
                } else if trimmed.count < SearchModel.minimumQueryLength && search.submittedQuery.isEmpty {
                    shortQueryContent
                } else if browsingVideos {
                    MacMusicVideoResults(mode: .searchGrid(query: trimmed)) {
                        search.recordCurrentSearchIfNeeded()
                    }
                    .id(trimmed)
                } else {
                    if !search.visibleSuggestions.isEmpty && search.songs.isEmpty && search.artists.isEmpty && search.albums.isEmpty {
                        suggestionsList
                    }

                    switch search.kind {
                    case .all:
                        allResultsContent(query: trimmed)
                    case .songs:
                        songsCategoryContent
                    case .artists:
                        artistsCategoryContent
                    case .albums:
                        albumsCategoryContent
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Empty & Short Query States

    private var emptyQueryContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Escribe el nombre de una canción, artista o álbum.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .frame(maxWidth: ShellMetrics.readableMaxWidth, alignment: .leading)

            if !search.recentSearches.items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Búsquedas recientes")
                            .openfyFont(.titleMedium)
                            .foregroundStyle(colors.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Borrar") {
                            search.recentSearches.clear()
                        }
                        .buttonStyle(.plain)
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(search.recentSearches.items.enumerated()), id: \.element) { index, term in
                            HStack(spacing: 10) {
                                Button {
                                    search.applyTerm(term)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .font(.system(size: 13))
                                            .foregroundStyle(colors.secondaryForeground)
                                            .frame(width: 20)
                                            .accessibilityHidden(true)
                                        Text(verbatim: term)
                                            .openfyFont(.bodyMedium)
                                            .foregroundStyle(colors.text)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .frame(minHeight: 38)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    Text(verbatim: String(
                                        format: AppearancePreferences.localized("Buscar %@", locale: locale),
                                        term
                                    ))
                                )

                                Button {
                                    search.recentSearches.remove(term)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(colors.secondaryForeground)
                                        .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    Text(verbatim: String(
                                        format: AppearancePreferences.localized("Eliminar %@ de búsquedas recientes", locale: locale),
                                        term
                                    ))
                                )
                            }
                            .padding(.horizontal, 12)

                            if index < search.recentSearches.items.count - 1 {
                                OpenfyDivider(leadingInset: 42)
                            }
                        }
                    }
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .frame(maxWidth: ShellMetrics.readableMaxWidth)
                }
            }
        }
    }

    private var shortQueryContent: some View {
        Text("Escribe al menos dos caracteres.")
            .openfyFont(.bodyMedium)
            .foregroundStyle(colors.secondaryForeground)
    }

    private var suggestionsList: some View {
        let items = Array(search.visibleSuggestions.prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Sugerencias")
                .openfyFont(.titleSmall)
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element) { index, suggestion in
                    HStack(spacing: 8) {
                        Button {
                            search.applyTerm(suggestion)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 12))
                                    .foregroundStyle(colors.secondaryForeground)
                                Text(verbatim: suggestion)
                                    .openfyFont(.bodyMedium)
                                    .foregroundStyle(colors.text)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            search.editTerm(suggestion)
                            navigation.focusSearch()
                        } label: {
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(colors.secondaryForeground)
                                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            Text(verbatim: String(
                                format: AppearancePreferences.localized("Editar «%@»", locale: locale),
                                suggestion
                            ))
                        )
                    }
                    .padding(.horizontal, 12)

                    if index < items.count - 1 {
                        OpenfyDivider(leadingInset: 36)
                    }
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .frame(maxWidth: ShellMetrics.readableMaxWidth)
        }
    }

    // MARK: - "Todo" Overview (2-column Top Result + Songs from 1000 pt)

    @ViewBuilder
    private func allResultsContent(query: String) -> some View {
        if search.allSectionsFailed, let message = search.allSectionsErrorMessage {
            searchErrorView(message: message, isOffline: search.allSectionsOffline)
        } else {
            let ready = search.isRefreshingPreview || (!search.isAnySectionLoading && !search.submittedQuery.isEmpty)

            if !isNarrow {
                HStack(alignment: .top, spacing: 24) {
                    topResultBlock
                        .frame(width: 340, alignment: .leading)

                    if ready || !search.songs.isEmpty {
                        songsPreviewBlock
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    topResultBlock
                    if ready || !search.songs.isEmpty {
                        songsPreviewBlock
                    }
                }
            }

            if ready {
                MacMusicVideoResults(mode: .searchPreview(query: query, onSeeAll: { browsingVideos = true })) {
                    search.recordCurrentSearchIfNeeded()
                }
                .id("preview:\(query)")
            }

            if ready || !search.artists.isEmpty {
                artistsPreviewBlock
            }

            if ready || !search.albums.isEmpty {
                albumsPreviewBlock
            }
        }
    }

    @ViewBuilder
    private var topResultBlock: some View {
        if search.topResult != nil || (search.isAnySectionLoading && !search.isRefreshingPreview)
            || search.allSectionsEmpty || search.submittedQuery.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Resultado más relevante")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                if let top = search.topResult {
                    MacTopResultCard(
                        top: top,
                        isPlaying: isPlayingTopResult,
                        errorMessage: topResultPlayError,
                        onOpen: { openTopResult(top) },
                        onPlay: { playTopResult(top, shuffle: false) },
                        onShuffle: { playTopResult(top, shuffle: true) }
                    )
                } else if search.isAnySectionLoading || search.submittedQuery.isEmpty {
                    TopResultSkeleton()
                } else if search.allSectionsEmpty {
                    Text("No hay coincidencias disponibles. Prueba con otra búsqueda.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                }
            }
        }
    }

    private var songsPreviewBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Canciones")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !search.songs.isEmpty {
                    Button("Ver todas") { search.openCategory(.songs) }
                        .buttonStyle(.plain)
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                }
            }

            switch search.previewState(search.songsState) {
            case .idle, .loading:
                SongRowsSkeleton(count: 4, label: "Buscando canciones…")
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.songs) }
            case .loaded:
                if search.songs.isEmpty {
                    Text("No hay canciones que coincidan. Prueba con otro título o artista.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                } else {
                    let preview = Array(search.songs.prefix(4))
                    VStack(spacing: 0) {
                        ForEach(Array(preview.enumerated()), id: \.element.videoId) { index, song in
                            MacCompactSongRow(
                                song: song,
                                isCurrent: playback.isCurrent(songId: SongRecord.youtubeId(song.videoId)),
                                onPlay: { playSearchSong(at: index) },
                                onAddToPlaylist: { playlistTarget = .youtube(song) },
                                onError: { actionErrorMessage = $0 }
                            )
                            if index < preview.count - 1 {
                                OpenfyDivider(leadingInset: 58)
                            }
                        }
                    }
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                }
            }
        }
    }

    private var artistsPreviewBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch search.previewState(search.artistsState) {
            case .idle, .loading:
                Text("Artistas")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                CardRailSkeleton(width: 132, isCircular: true, label: "Buscando artistas…")
            case let .failed(message, _):
                Text("Artistas")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                sectionErrorRow(message: message) { search.retrySection(.artists) }
            case .loaded:
                if search.artists.isEmpty {
                    Text("Artistas")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                    Text("No hay artistas que coincidan. Prueba con otro título o artista.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                } else {
                    MacHorizontalRail(
                        title: AppearancePreferences.localized("Artistas", locale: locale),
                        items: Array(search.artists.prefix(8)),
                        spacing: 14,
                        stepCount: 3
                    ) {
                        Button("Ver todos") { search.openCategory(.artists) }
                            .buttonStyle(.plain)
                            .openfyFont(.labelLarge)
                            .foregroundStyle(colors.accentText)
                    } card: { artist in
                        artistCard(artist, width: 136, showRole: true)
                    }
                }
            }
        }
    }

    private var albumsPreviewBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch search.previewState(search.albumsState) {
            case .idle, .loading:
                Text("Álbumes")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                CardRailSkeleton(width: 156, label: "Buscando álbumes…")
            case let .failed(message, _):
                Text("Álbumes")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                sectionErrorRow(message: message) { search.retrySection(.albums) }
            case .loaded:
                if search.albums.isEmpty {
                    Text("Álbumes")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                    Text("No hay álbumes que coincidan. Prueba con otro título o artista.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                } else {
                    MacHorizontalRail(
                        title: AppearancePreferences.localized("Álbumes", locale: locale),
                        items: Array(search.albums.prefix(8)),
                        spacing: 14,
                        stepCount: 3
                    ) {
                        Button("Ver todos") { search.openCategory(.albums) }
                            .buttonStyle(.plain)
                            .openfyFont(.labelLarge)
                            .foregroundStyle(colors.accentText)
                    } card: { album in
                        albumCard(album, width: 156)
                    }
                }
            }
        }
    }

    // MARK: - Single Category Views

    @ViewBuilder
    private var songsCategoryContent: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.songs.isEmpty {
            SongRowsSkeleton(count: 8, label: "Buscando canciones…")
        } else if let error = search.songsState.errorMessage, search.songs.isEmpty {
            searchErrorView(message: error, isOffline: search.songsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsView
        } else {
            SongTable(
                rows: songRows,
                mode: .standard,
                onPlay: { row, _ in
                    if let idx = search.songs.firstIndex(where: { SongRecord.youtubeId($0.videoId) == row.songId }) {
                        playSearchSong(at: idx)
                    }
                },
                onToggleFavorite: { items in
                    toggleFavorites(for: items)
                },
                onError: { actionErrorMessage = $0 }
            )

            paginationFooter(endMessage: "No hay más canciones para esta búsqueda.")
        }
    }

    @ViewBuilder
    private var artistsCategoryContent: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.artists.isEmpty {
            CardGridSkeleton(columns: gridColumns, spacing: 16, isCircular: true, label: "Buscando artistas…")
        } else if let error = search.artistsState.errorMessage, search.artists.isEmpty {
            searchErrorView(message: error, isOffline: search.artistsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsView
        } else {
            LazyVGrid(columns: gridColumns, spacing: 20) {
                ForEach(Array(search.artists.enumerated()), id: \.element.id) { index, artist in
                    artistCard(artist, width: nil, showRole: false)
                        .onAppear {
                            if index == search.artists.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            paginationFooter(endMessage: "No hay más artistas para esta búsqueda.")
        }
    }

    @ViewBuilder
    private var albumsCategoryContent: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.albums.isEmpty {
            CardGridSkeleton(columns: gridColumns, spacing: 16, label: "Buscando álbumes…")
        } else if let error = search.albumsState.errorMessage, search.albums.isEmpty {
            searchErrorView(message: error, isOffline: search.albumsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsView
        } else {
            LazyVGrid(columns: gridColumns, spacing: 20) {
                ForEach(Array(search.albums.enumerated()), id: \.element.id) { index, album in
                    albumCard(album, width: nil)
                        .onAppear {
                            if index == search.albums.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            paginationFooter(endMessage: "No hay más álbumes para esta búsqueda.")
        }
    }

    // MARK: - Cards, Errors & Pagination

    private func artistCard(_ artist: YouTubeArtist, width: CGFloat?, showRole: Bool) -> some View {
        OpenfyCard(
            artwork: .remote(artist.artwork),
            title: artist.name,
            subtitle: showRole ? AppearancePreferences.localized("Artista", locale: locale) : nil,
            isCircular: true,
            width: width
        ) {
            search.recordCurrentSearchIfNeeded()
            navigation.open(.detail(.artist(id: artist.id, name: artist.name)))
        }
        .accessibilityHint(Text("Abre el perfil del artista"))
    }

    private func albumCard(_ album: YouTubeAlbum, width: CGFloat?) -> some View {
        OpenfyCard(
            artwork: .remote(album.artwork),
            title: album.title,
            subtitle: SearchCatalogLogic.albumSubtitle(album),
            isCircular: false,
            width: width
        ) {
            search.recordCurrentSearchIfNeeded()
            navigation.open(.detail(.album(id: album.id, title: album.title)))
        }
        .accessibilityHint(Text("Abre el álbum"))
    }

    private func sectionErrorRow(message: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: message)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.danger)
            Spacer()
            MacActionPill("Reintentar", action: retry)
                .disabled(search.isAnySectionLoading)
        }
    }

    private func searchErrorView(message: String, isOffline: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: isOffline ? "wifi.slash" : "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundStyle(isOffline ? colors.secondaryForeground : colors.danger)
                .accessibilityHidden(true)

            if isOffline {
                Text("Sin conexión")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
            }

            Text(verbatim: message)
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                if isOffline {
                    MacActionPill("Ir a Descargas", systemImage: "arrow.down.to.line", style: .primary) {
                        navigation.select(.downloads)
                    }
                }
                MacActionPill(
                    "Reintentar",
                    systemImage: "arrow.clockwise",
                    style: isOffline ? .secondary : .primary
                ) {
                    search.retry()
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }

    private var noResultsView: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin resultados")
                .openfyFont(.titleLarge)
                .foregroundStyle(colors.text)

            Text("Prueba con otro título o nombre.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func paginationFooter(endMessage: LocalizedStringKey) -> some View {
        if search.isLoadingMore {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(colors.accent)
                Text("Cargando más resultados")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if let error = search.paginationError {
            VStack(spacing: 8) {
                Text(verbatim: error)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.danger)
                MacActionPill("Reintentar", systemImage: "arrow.clockwise", style: .primary) {
                    search.retry()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if search.canLoadMore {
            HStack {
                Spacer()
                MacActionPill("Cargar más", systemImage: "plus.circle") {
                    search.loadMore()
                }
                Spacer()
            }
            .padding(.vertical, 8)
        } else if search.hasReachedEnd {
            Text(endMessage)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }

    // MARK: - Playback & Top Result Actions

    private func rebuildSongRows() async {
        let songs = search.songs
        let songsById = library.songsById
        let downloadsMap = library.downloads
        let favoriteIds = library.favoriteIds

        let built = await Task.detached(priority: .userInitiated) {
            songs.enumerated().map { index, song in
                SongTableRowItem(
                    song: song,
                    number: index + 1,
                    library: songsById,
                    downloads: downloadsMap,
                    favoriteIds: favoriteIds
                )
            }
        }.value

        guard !Task.isCancelled else { return }
        songRows = built
    }

    private func playSearchSong(at index: Int) {
        guard search.songs.indices.contains(index) else { return }
        let song = search.songs[index]
        search.recordCurrentSearchIfNeeded()
        recents.record(RecentContext(
            kind: .song,
            id: SongRecord.youtubeId(song.videoId),
            title: song.title,
            subtitle: song.artists.joined(separator: ", "),
            artwork: song.artwork
        ))
        playback.play(search.songs.map(Track.init(song:)), startAt: index)
    }

    private func openTopResult(_ top: TopSearchResult) {
        switch top {
        case let .artist(artist):
            search.recordCurrentSearchIfNeeded()
            navigation.open(.detail(.artist(id: artist.id, name: artist.name)))
        case let .album(album):
            search.recordCurrentSearchIfNeeded()
            navigation.open(.detail(.album(id: album.id, title: album.title)))
        case let .song(song):
            if let idx = search.songs.firstIndex(where: { $0.videoId == song.videoId }) {
                playSearchSong(at: idx)
            } else {
                search.recordCurrentSearchIfNeeded()
                playback.play([Track(song: song)], startAt: 0)
            }
        }
    }

    private func playTopResult(_ top: TopSearchResult, shuffle: Bool) {
        search.recordCurrentSearchIfNeeded()
        topResultPlayError = nil
        isPlayingTopResult = true
        topResultTask?.cancel()
        topResultTask = Task { @MainActor in
            defer { isPlayingTopResult = false }
            do {
                let songs = try await search.loadTracksForTopResult(top)
                guard !Task.isCancelled, search.topResult == top else { return }
                guard !songs.isEmpty else {
                    topResultPlayError = AppearancePreferences.localized(
                        "No hay canciones disponibles para reproducir.",
                        locale: locale
                    )
                    return
                }
                let tracks = songs.map(Track.init(song:))
                let context: String?
                let origin: RecentContext
                switch top {
                case let .song(song):
                    context = nil
                    origin = RecentContext(
                        kind: .song,
                        id: SongRecord.youtubeId(song.videoId),
                        title: song.title,
                        subtitle: song.artists.joined(separator: ", "),
                        artwork: song.artwork
                    )
                case let .artist(artist):
                    context = artist.name
                    origin = RecentContext(
                        kind: .artist,
                        id: artist.id,
                        title: artist.name,
                        subtitle: "Artista",
                        artwork: artist.artwork
                    )
                case let .album(album):
                    context = album.title
                    origin = RecentContext(
                        kind: .album,
                        id: album.id,
                        title: album.title,
                        subtitle: album.artistLine,
                        artwork: album.artwork
                    )
                }
                recents.record(origin)
                if shuffle {
                    playback.playShuffled(tracks, context: context, origin: origin)
                } else {
                    playback.play(tracks, startAt: 0, context: context, origin: origin)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, search.topResult == top else { return }
                topResultPlayError = catalogMessage(error)
            }
        }
    }

    private func toggleFavorites(for items: [SongTableRowItem]) {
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
            actionErrorMessage = libraryErrorMessage(error)
        }
    }
}

// MARK: - Search Subviews (Top Result Card & Compact Preview Song Row)

private struct MacTopResultCard: View {
    let top: TopSearchResult
    let isPlaying: Bool
    let errorMessage: String?
    let onOpen: () -> Void
    let onPlay: () -> Void
    let onShuffle: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var tintHex: String?

    private var active: OpenfyColors {
        colors.style == .minimal ? colors : colors.resolvedTintedDark(tintHex: tintHex ?? OpenfyArtworkTintCache.cachedHex(for: top.artwork))
    }

    private var localizedSubtitle: String {
        switch top {
        case .artist:
            return AppearancePreferences.localized("Artista", locale: locale)
        case let .song(song):
            let kind = AppearancePreferences.localized("Canción", locale: locale)
            let artists = song.artists.joined(separator: ", ")
            return artists.isEmpty ? kind : "\(kind) · \(artists)"
        case let .album(album):
            let kind = AppearancePreferences.localized("Álbum", locale: locale)
            let artists = album.artistLine
            return artists.isEmpty ? kind : "\(kind) · \(artists)"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)

        VStack(alignment: .leading, spacing: 14) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    OpenfyArtwork(
                        kind: .remote(top.artwork),
                        resolutionSize: 96,
                        cornerRadius: top.isCircularArtwork ? 0 : active.radii.art,
                        isCircular: top.isCircularArtwork
                    )
                    .frame(width: 96, height: 96)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: top.title)
                            .openfyFont(.titleLarge)
                            .foregroundStyle(active.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(verbatim: localizedSubtitle)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(active.secondaryForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                MacActionPill("Reproducir", systemImage: "play.fill", style: .primary, action: onPlay)
                    .disabled(isPlaying)
                MacActionPill("Aleatorio", systemImage: "shuffle", style: .secondary, action: onShuffle)
                    .disabled(isPlaying)
                if isPlaying {
                    ProgressView()
                        .controlSize(.small)
                        .tint(active.accent)
                }
            }
            .environment(\.openfyColors, active)

            if let errorMessage {
                HStack(spacing: 8) {
                    Text(verbatim: errorMessage)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(active.danger)
                    Spacer()
                    Button("Reintentar", action: onPlay)
                        .buttonStyle(.plain)
                        .openfyFont(.labelMedium)
                        .foregroundStyle(active.accentText)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if colors.style == .minimal {
                Color.clear.openfySurface(.surface, cornerRadius: colors.radii.card)
            } else {
                LinearGradient(
                    colors: [active.raised, active.bg],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(shape)
                .overlay(shape.strokeBorder(colors.line, lineWidth: 1))
            }
        }
        .task(id: top.artwork ?? "none") {
            tintHex = nil
            guard colors.style != .minimal else { return }
            if let cached = OpenfyArtworkTintCache.cachedHex(for: top.artwork) {
                tintHex = cached
                return
            }
            let resolved = await OpenfyArtworkTintCache.resolveHex(for: top.artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                tintHex = resolved
            } else {
                withAnimation(.easeInOut(duration: 0.22)) {
                    tintHex = resolved
                }
            }
        }
    }
}

private struct MacCompactSongRow: View {
    let song: YouTubeSong
    let isCurrent: Bool
    let onPlay: () -> Void
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @State private var isHovered = false

    private var songId: String { SongRecord.youtubeId(song.videoId) }
    private var isFavorite: Bool { library.favoriteIds.contains(songId) }
    private var isDownloaded: Bool {
        library.songsById[songId]?.offlineReady == true || library.downloadRow(songId)?.downloadState == .ready
    }

    private var subtitle: String {
        let artists = song.artists.joined(separator: ", ")
        if let album = song.album, !album.isEmpty {
            return artists.isEmpty ? album : "\(artists) · \(album)"
        }
        return artists
    }

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(
                source: song.artwork,
                resolution: .sized(38),
                cornerRadius: colors.style == .minimal ? 4 : 7
            )
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: song.title)
                        .appFont(Theme.Typography(size: 13, relativeTo: .body, emphasis: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                        .lineLimit(1)
                    if isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(colors.accent)
                            .accessibilityLabel(Text("Descargada"))
                    }
                }
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = song.duration, duration.isFinite, duration > 0 {
                Text(verbatim: Theme.TimeFormat.mmss(duration))
                    .appFont(.caption.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
            }

            Button {
                do { try library.toggleFavorite(song) }
                catch { onError(libraryErrorMessage(error)) }
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isFavorite ? colors.accent : colors.secondaryForeground)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? Text("Quitar de favoritas") : Text("Añadir a favoritas"))

            SongMoreButton(
                target: .youtube(song),
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isHovered ? colors.overlay.opacity(0.06) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onPlay() }
        .onHover { isHovered = $0 }
        .contextMenu {
            SongActionsMenuContent(
                target: .youtube(song),
                onAddToPlaylist: onAddToPlaylist,
                onError: onError
            )
        }
    }
}
