import SwiftUI

/// Primary catalog search screen: native `.searchable`, live suggestions, recent history,
/// "Todo" overview ("Resultado más relevante" + previews), and paginated category tabs.
struct SearchView: View {
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isPlayingTopResult = false
    @State private var topResultPlayError: String?

    private var gridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [
            GridItem(.flexible(), spacing: Theme.Spacing.sm),
            GridItem(.flexible(), spacing: Theme.Spacing.sm),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            categoryPicker

            if !colors.usesSystemGlass {
                OpenfyDivider()
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Buscar")
        .navigationBarTitleDisplayMode(.large)
        .modifier(SearchNavigationBarChrome(colors: colors, reduceTransparency: reduceTransparency))
        .searchable(
            text: $search.query,
            prompt: "¿Qué quieres escuchar?"
        )
        .onSubmit(of: .search) {
            search.submit()
        }
        .onChange(of: search.topResult) { _, _ in
            topResultPlayError = nil
        }
    }

    // MARK: - Category Picker

    private var categoryPicker: some View {
        Picker("Tipo de resultado", selection: $search.kind) {
            ForEach(SearchModel.Kind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .background(colors.usesSystemGlass ? Color.clear : colors.bg)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var content: some View {
        let trimmed = search.trimmedQuery
        if trimmed.isEmpty {
            emptyQueryView
        } else if trimmed.count < SearchModel.minimumQueryLength && search.submittedQuery.isEmpty {
            shortQueryState
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    if !search.visibleSuggestions.isEmpty {
                        suggestionsSection
                    }

                    switch search.kind {
                    case .all:
                        allResultsContent
                    case .songs:
                        singleCategorySongs
                    case .artists:
                        singleCategoryArtists
                    case .albums:
                        singleCategoryAlbums
                    }
                }
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, 136)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - Empty Query & Recent Searches

    @ViewBuilder
    private var emptyQueryView: some View {
        if search.recentSearches.items.isEmpty {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(colors.textMuted)
                    .accessibilityHidden(true)

                Text("Escribe el nombre de una canción, artista o álbum.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .multilineTextAlignment(.center)
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack {
                        Text("Búsquedas recientes")
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(colors.text)
                            .accessibilityAddTraits(.isHeader)

                        Spacer()

                        Button("Borrar") {
                            search.recentSearches.clear()
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(colors.accentText)
                        .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                        .accessibilityLabel("Borrar búsquedas recientes")
                    }
                    .padding(.horizontal, Theme.Spacing.md)

                    LazyVStack(spacing: 0) {
                        ForEach(search.recentSearches.items, id: \.self) { term in
                            recentSearchRow(term)
                            OpenfyDivider(leadingInset: Theme.Spacing.md + 32)
                        }
                    }
                }
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, 136)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func recentSearchRow(_ term: String) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button {
                search.applyTerm(term)
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.subheadline)
                        .foregroundStyle(colors.textMuted)
                        .frame(width: 20)
                        .accessibilityHidden(true)

                    Text(term)
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: Theme.Spacing.xs)
                }
                .padding(.leading, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Buscar \(term)")

            Button {
                search.recentSearches.remove(term)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.textMuted)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, Theme.Spacing.xs)
            .accessibilityLabel("Eliminar \(term) de búsquedas recientes")
        }
    }

    private var shortQueryState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Escribe al menos dos caracteres.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Live Suggestions

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text("Sugerencias")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .padding(.horizontal, Theme.Spacing.md)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(search.visibleSuggestions.prefix(4).enumerated()), id: \.element) { index, suggestion in
                    Button {
                        search.applyTerm(suggestion)
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline)
                                .foregroundStyle(colors.textMuted)
                                .frame(width: 20)
                                .accessibilityHidden(true)

                            Text(suggestion)
                                .font(Theme.Typography.rowTitle)
                                .foregroundStyle(colors.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: Theme.Spacing.xs)
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Buscar \(suggestion)")

                    if index < min(search.visibleSuggestions.count, 4) - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 32)
                    }
                }
            }
        }
    }

    // MARK: - "Todo" Overview

    @ViewBuilder
    private var allResultsContent: some View {
        if search.allSectionsFailed, let message = search.allSectionsErrorMessage {
            categoryErrorState(message: message, isOffline: search.allSectionsOffline)
        } else {
            topResultSection
            let ready = search.isRefreshingPreview || (!search.isAnySectionLoading && !search.submittedQuery.isEmpty)
            if ready || !search.songs.isEmpty { songsPreviewSection }
            if ready || !search.artists.isEmpty { artistsPreviewSection }
            if ready || !search.albums.isEmpty { albumsPreviewSection }
        }
    }

    @ViewBuilder
    private var topResultSection: some View {
        if search.topResult != nil || (search.isAnySectionLoading && !search.isRefreshingPreview)
            || search.allSectionsEmpty || search.submittedQuery.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Resultado más relevante")
                    .font(Theme.Typography.sectionTitle)
                    .foregroundStyle(colors.text)
                    .padding(.horizontal, Theme.Spacing.md)
                    .accessibilityAddTraits(.isHeader)

                if let top = search.topResult {
                    topResultCard(top)
                        .padding(.horizontal, Theme.Spacing.md)
                } else if search.isAnySectionLoading || search.submittedQuery.isEmpty {
                    topResultPlaceholder
                        .padding(.horizontal, Theme.Spacing.md)
                } else if search.allSectionsEmpty {
                    Text("No hay coincidencias disponibles. Prueba con otra búsqueda.")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .padding(.horizontal, Theme.Spacing.md)
                }
            }
        }
    }

    private var topResultPlaceholder: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ProgressView()
                .tint(colors.accent)
            Text("Buscando coincidencias…")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
            Spacer()
        }
        .padding(Theme.Spacing.md)
        .frame(minHeight: 84)
        .openfySurface(.surface, cornerRadius: 14)
    }

    @ViewBuilder
    private func topResultCard(_ top: TopSearchResult) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                topResultNavigationArea(top)

                Button {
                    playTopResult(top)
                } label: {
                    ZStack {
                        if isPlayingTopResult {
                            ProgressView()
                                .tint(colors.onAccent)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(colors.onAccent)
                        }
                    }
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .background(Circle().fill(colors.accent))
                    .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isPlayingTopResult)
                .accessibilityLabel("Reproducir \(top.title)")
            }

            if let playError = topResultPlayError {
                OpenfyDivider()
                HStack(spacing: Theme.Spacing.sm) {
                    Text(playError)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("Reintentar") {
                        playTopResult(top)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.accentText)
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .disabled(isPlayingTopResult)
                }
            }
        }
        .padding(Theme.Spacing.sm)
        .openfySurface(.surface, cornerRadius: 14)
    }

    @ViewBuilder
    private func topResultNavigationArea(_ top: TopSearchResult) -> some View {
        switch top {
        case let .artist(artist):
            NavigationLink(value: DetailModel.Target.artist(id: artist.id, name: artist.name)) {
                topResultCardBody(top)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                search.recordCurrentSearchIfNeeded()
            })
            .accessibilityLabel("\(artist.name), Artista")
            .accessibilityHint("Abre el perfil del artista")

        case let .album(album):
            NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
                topResultCardBody(top)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded {
                search.recordCurrentSearchIfNeeded()
            })
            .accessibilityLabel("\(album.title), \(top.subtitle)")
            .accessibilityHint("Abre el álbum")

        case let .song(song):
            Button {
                search.recordCurrentSearchIfNeeded()
                recents.record(RecentContext(
                    kind: .song,
                    id: SongRecord.youtubeId(song.videoId),
                    title: song.title,
                    subtitle: song.artists.joined(separator: ", "),
                    artwork: song.artwork
                ))
                let index = search.songs.firstIndex(where: { $0.videoId == song.videoId }) ?? 0
                let list = search.songs.isEmpty ? [song] : search.songs
                playback.play(list.map(Track.init(song:)), startAt: index)
            } label: {
                topResultCardBody(top)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.title), \(top.subtitle)")
            .accessibilityHint("Reproduce la canción")
        }
    }

    private func topResultCardBody(_ top: TopSearchResult) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            ArtworkView(
                source: top.artwork,
                resolution: .sized(60),
                cornerRadius: top.isCircularArtwork ? 0 : 12,
                isCircular: top.isCircularArtwork
            )
            .frame(width: 60, height: 60)

            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(top.title)
                    .font(.headline)
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .multilineTextAlignment(.leading)

                Text(top.subtitle)
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: Theme.Spacing.xs)
        }
        .contentShape(Rectangle())
    }

    private func playTopResult(_ top: TopSearchResult) {
        search.recordCurrentSearchIfNeeded()
        topResultPlayError = nil
        isPlayingTopResult = true
        Task {
            defer { isPlayingTopResult = false }
            do {
                let tracks = try await search.loadTracksForTopResult(top)
                guard search.topResult == top else { return }
                guard !tracks.isEmpty else {
                    topResultPlayError = "No hay canciones disponibles para reproducir."
                    return
                }
                let context: String?
                switch top {
                case let .song(song):
                    context = nil
                    recents.record(RecentContext(
                        kind: .song,
                        id: SongRecord.youtubeId(song.videoId),
                        title: song.title,
                        subtitle: song.artists.joined(separator: ", "),
                        artwork: song.artwork
                    ))
                case let .artist(artist):
                    context = artist.name
                    recents.record(RecentContext(
                        kind: .artist,
                        id: artist.id,
                        title: artist.name,
                        subtitle: "Artista",
                        artwork: artist.artwork
                    ))
                case let .album(album):
                    context = album.title
                    recents.record(RecentContext(
                        kind: .album,
                        id: album.id,
                        title: album.title,
                        subtitle: album.artistLine,
                        artwork: album.artwork
                    ))
                }
                playback.play(tracks.map(Track.init(song:)), startAt: 0, context: context)
            } catch is CancellationError {
                return
            } catch {
                guard search.topResult == top else { return }
                topResultPlayError = catalogMessage(error)
            }
        }
    }

    // MARK: - Preview Sections ("Todo")

    private var songsPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            sectionHeader(
                title: "Canciones",
                actionTitle: search.songs.isEmpty ? nil : "Ver todas",
                action: { search.openCategory(.songs) }
            )

            switch search.previewState(search.songsState) {
            case .idle, .loading:
                sectionLoadingRow("Actualizando…")
                    .frame(minHeight: Theme.Size.minTouchTarget)
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.songs) }
            case .loaded:
                if search.songs.isEmpty {
                    sectionEmptyRow("No hay canciones que coincidan. Prueba con otro título o artista.")
                } else {
                    let preview = Array(search.songs.prefix(4))
                    VStack(spacing: 0) {
                        ForEach(Array(preview.enumerated()), id: \.element.videoId) { index, song in
                            SongRowView(
                                song: song,
                                isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                                isPlaying: playback.status == .playing || playback.status == .loading
                            ) {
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
                            if index < preview.count - 1 {
                                rowDivider
                            }
                        }
                    }
                }
            }
        }
    }

    private var artistsPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            sectionHeader(
                title: "Artistas",
                actionTitle: search.artists.isEmpty ? nil : "Ver todos",
                action: { search.openCategory(.artists) }
            )

            switch search.previewState(search.artistsState) {
            case .idle, .loading:
                sectionLoadingRow("Actualizando…")
                    .frame(minHeight: Theme.Size.minTouchTarget)
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.artists) }
            case .loaded:
                if search.artists.isEmpty {
                    sectionEmptyRow("No hay artistas que coincidan. Prueba con otro título o artista.")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                            ForEach(Array(search.artists.prefix(6))) { artist in
                                artistCard(artist, width: 112)
                            }
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    private var albumsPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            sectionHeader(
                title: "Álbumes",
                actionTitle: search.albums.isEmpty ? nil : "Ver todos",
                action: { search.openCategory(.albums) }
            )

            switch search.previewState(search.albumsState) {
            case .idle, .loading:
                sectionLoadingRow("Actualizando…")
                    .frame(minHeight: Theme.Size.minTouchTarget)
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.albums) }
            case .loaded:
                if search.albums.isEmpty {
                    sectionEmptyRow("No hay álbumes que coincidan. Prueba con otro título o artista.")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                            ForEach(Array(search.albums.prefix(6))) { album in
                                albumCard(album, width: 140)
                            }
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    // MARK: - Single Category Views

    @ViewBuilder
    private var singleCategorySongs: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.songs.isEmpty {
            sectionLoadingRow("Buscando canciones…")
        } else if let error = search.songsState.errorMessage, search.songs.isEmpty {
            categoryErrorState(message: error, isOffline: search.songsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(search.songs.enumerated()), id: \.element.videoId) { index, song in
                    SongRowView(
                        song: song,
                        isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                        isPlaying: playback.status == .playing || playback.status == .loading
                    ) {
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
                    .onAppear {
                        if index == search.songs.count - 1 && search.canLoadMore {
                            search.loadMore()
                        }
                    }

                    rowDivider
                }

                paginationFooter(endMessage: "No hay más canciones para esta búsqueda.")
            }
        }
    }

    @ViewBuilder
    private var singleCategoryArtists: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.artists.isEmpty {
            sectionLoadingRow("Buscando artistas…")
        } else if let error = search.artistsState.errorMessage, search.artists.isEmpty {
            categoryErrorState(message: error, isOffline: search.artistsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            LazyVGrid(columns: gridColumns, spacing: Theme.Spacing.md) {
                ForEach(Array(search.artists.enumerated()), id: \.element.id) { index, artist in
                    artistCard(artist, width: nil)
                        .onAppear {
                            if index == search.artists.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            .padding(.horizontal, Theme.Spacing.md)

            paginationFooter(endMessage: "No hay más artistas para esta búsqueda.")
        }
    }

    @ViewBuilder
    private var singleCategoryAlbums: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.albums.isEmpty {
            sectionLoadingRow("Buscando álbumes…")
        } else if let error = search.albumsState.errorMessage, search.albums.isEmpty {
            categoryErrorState(message: error, isOffline: search.albumsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            LazyVGrid(columns: gridColumns, spacing: Theme.Spacing.md) {
                ForEach(Array(search.albums.enumerated()), id: \.element.id) { index, album in
                    albumCard(album, width: nil)
                        .onAppear {
                            if index == search.albums.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            .padding(.horizontal, Theme.Spacing.md)

            paginationFooter(endMessage: "No hay más álbumes para esta búsqueda.")
        }
    }

    // MARK: - Cards

    private func artistCard(_ artist: YouTubeArtist, width: CGFloat?) -> some View {
        NavigationLink(value: DetailModel.Target.artist(id: artist.id, name: artist.name)) {
            VStack(spacing: Theme.Spacing.xs) {
                ArtworkView(
                    source: artist.artwork,
                    resolution: .sized(width ?? 140),
                    isCircular: true
                )
                .frame(maxWidth: width ?? .infinity)

                Text(artist.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .multilineTextAlignment(.center)

                Text("Artista")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .lineLimit(1)
            }
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded {
            search.recordCurrentSearchIfNeeded()
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Artista: \(artist.name)")
        .accessibilityHint("Abre el perfil del artista")
    }

    private func albumCard(_ album: YouTubeAlbum, width: CGFloat?) -> some View {
        let metadata = SearchCatalogLogic.albumSubtitle(album)
        return NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ArtworkView(
                    source: album.artwork,
                    resolution: .sized(width ?? 160),
                    cornerRadius: 12
                )
                .frame(maxWidth: width ?? .infinity)

                VStack(alignment: .leading, spacing: 2) {
                    Text(album.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                        .multilineTextAlignment(.leading)

                    Text(metadata)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded {
            search.recordCurrentSearchIfNeeded()
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Álbum: \(album.title), \(metadata)")
        .accessibilityHint("Abre el álbum")
    }

    // MARK: - Section & Footer Helpers

    private func sectionHeader(title: String, actionTitle: String?, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if let actionTitle {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.accentText)
                    .frame(minHeight: Theme.Size.minTouchTarget)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
    }

    private func sectionLoadingRow(_ text: String) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            ProgressView()
                .tint(colors.accent)
            Text(text)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
    }

    private func sectionEmptyRow(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.rowSubtitle)
            .foregroundStyle(colors.textMuted)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
    }

    private func sectionErrorRow(message: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(message)
                .font(Theme.Typography.caption)
                .foregroundStyle(colors.danger)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Reintentar", action: retry)
                .disabled(search.isAnySectionLoading)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(colors.accentText)
                .frame(minHeight: Theme.Size.minTouchTarget)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func categoryErrorState(message: String, isOffline: Bool = false) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: isOffline ? "wifi.slash" : "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(isOffline ? colors.textMuted : colors.danger)
                .accessibilityHidden(true)

            if isOffline {
                Text("Sin conexión")
                    .font(Theme.Typography.sectionTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)
            }

            Text(message)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(isOffline ? colors.textMuted : colors.text)
                .multilineTextAlignment(.center)

            Button("Reintentar") {
                search.retry()
            }
            .buttonStyle(AccentPillButtonStyle())
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }

    private var noResultsState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "music.note.list")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Sin resultados")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título o nombre.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func paginationFooter(endMessage: String) -> some View {
        if search.isLoadingMore {
            HStack(spacing: Theme.Spacing.xs) {
                ProgressView()
                    .tint(colors.accent)
                Text("Cargando más resultados")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.md)
        } else if let error = search.paginationError {
            VStack(spacing: Theme.Spacing.sm) {
                Text(error)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.danger)
                    .multilineTextAlignment(.center)

                Button("Reintentar") {
                    search.retry()
                }
                .buttonStyle(AccentPillButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.md)
        } else if search.hasReachedEnd {
            Text(endMessage)
                .font(Theme.Typography.caption)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.md)
        }
    }

    private var rowDivider: some View {
        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
    }
}

/// Applies the appropriate navigation bar chrome: lets iOS 26 Liquid Glass handle Classic/Glass
/// while preserving solid bars for Clay, Minimal, and iOS 17–25.
private struct SearchNavigationBarChrome: ViewModifier {
    let colors: OpenfyColors
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), colors.usesSystemGlass {
            content
        } else {
            content.toolbarBackground(
                colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
                for: .navigationBar
            )
        }
    }
}
