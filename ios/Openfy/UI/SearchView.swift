import SwiftUI
import UIKit

/// Primary catalog search screen with a native search field, themed filter pills, recent history,
/// live suggestions, a large tinted "Resultado más
/// relevante" hero card, "Todo" overview shelves, and paginated category grids.
struct SearchView: View {
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyOpenSongDetail) private var openDetail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .body) private var searchHeight: CGFloat = 56
    @State private var browsingVideos = false
    @State private var searchFocusRequest = 0
    @State private var recognizing = false
    @StateObject private var recognition = RecognitionModel()
    @State private var isPlayingTopResult = false
    @State private var topResultPlayError: String?

    private func translated(_ key: String) -> String {
        AppearancePreferences.localized(key, locale: locale)
    }

    private var horizontalPadding: CGFloat {
        Theme.Spacing.md
    }

    private var gridSpacing: CGFloat {
        (colors.style == .glass || colors.style == .clay) ? Theme.Spacing.sm : Theme.Spacing.md
    }

    private var gridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), alignment: .top)]
        }
        return [
            GridItem(.flexible(), spacing: gridSpacing, alignment: .top),
            GridItem(.flexible(), spacing: gridSpacing, alignment: .top),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                OpenfySearchField(text: $search.query, placeholder: translated("¿Qué quieres escuchar?"), identifier: "openfy.search.field", focusRequest: searchFocusRequest, onSubmit: { search.submit() })
                    .frame(height: searchHeight)
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    recognizing = true
                } label: {
                    Image(systemName: "mic.fill").font(.title3)
                        .frame(width: 44, height: 44).contentShape(Circle())
                }
                .foregroundStyle(colors.accentText)
                .accessibilityLabel("Reconocer canción")
                .accessibilityIdentifier("openfy.search.recognize")
            }
            .padding(.horizontal, Theme.Spacing.md)
            .sheet(isPresented: $recognizing, onDismiss: { recognition.close() }) {
                RecognitionSheet(model: recognition)
                    .presentationDetents([.fraction(0.68), .large])
                    .presentationDragIndicator(.visible)
            }
            categoryChipsBar

            if !colors.usesSystemGlass {
                OpenfyDivider()
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
        .onChange(of: search.topResult) { _, _ in
            topResultPlayError = nil
        }
    }

    // MARK: - Category Chips Bar

    private var categoryChipsBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(SearchModel.Kind.allCases) { kind in
                        OpenfyPill(
                            translated(kind.title),
                            variant: .filter(isSelected: !browsingVideos && search.kind == kind)
                        ) {
                            browsingVideos = false
                            if search.kind != kind {
                                if reduceMotion {
                                    search.kind = kind
                                } else {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        search.kind = kind
                                    }
                                }
                            }
                        }
                    }
                    OpenfyPill(translated("Vídeos"), variant: .filter(isSelected: browsingVideos)) {
                        browsingVideos = true
                        if reduceMotion {
                            proxy.scrollTo("openfy.search.videos", anchor: .trailing)
                        } else {
                            withAnimation(.easeOut(duration: 0.16)) {
                                proxy.scrollTo("openfy.search.videos", anchor: .trailing)
                            }
                        }
                    }
                    .accessibilityIdentifier("openfy.search.videos")
                    .id("openfy.search.videos")
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, colors.style == .clay ? Theme.Spacing.xs : 6)
            }
            .accessibilityIdentifier("openfy.search.categories")
            .background(colors.usesSystemGlass ? Color.clear : colors.bg)
            .onChange(of: search.trimmedQuery) { _, _ in
                if browsingVideos {
                    proxy.scrollTo("openfy.search.videos", anchor: .trailing)
                }
            }
        }
    }

    // MARK: - Main Content

    @ViewBuilder
    private var content: some View {
        let trimmed = search.trimmedQuery
        if trimmed.isEmpty {
            emptyQueryView
        } else if trimmed.count < SearchModel.minimumQueryLength && search.submittedQuery.isEmpty {
            shortQueryState
        } else if browsingVideos {
            ScrollView {
                MusicVideoResults(source: .search(trimmed)) {
                    search.recordCurrentSearchIfNeeded()
                }
                .id(trimmed)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, Theme.Spacing.md)
            }
            .scrollDismissesKeyboard(.interactively)
        } else {
            SongList {
                if !search.visibleSuggestions.isEmpty {
                    suggestionsSection
                        .padding(.bottom, OpenfyLayout.sectionGap)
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
            .contentMargins(.top, Theme.Spacing.sm, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - Empty Query & Recent Searches

    @ViewBuilder
    private var emptyQueryView: some View {
        if search.recentSearches.items.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Escribe el nombre de una canción, artista o álbum.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, Theme.Spacing.md)
            }
            .scrollDismissesKeyboard(.interactively)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    OpenfySectionHeader(
                        translated("Búsquedas recientes"),
                        action: .custom(title: translated("search.clearRecent")) {
                            search.recentSearches.clear()
                        }
                    )
                    .padding(.horizontal, horizontalPadding)

                    LazyVStack(spacing: 0) {
                        ForEach(Array(search.recentSearches.items.enumerated()), id: \.element) { index, term in
                            recentSearchRow(term)
                            if index < search.recentSearches.items.count - 1 {
                                OpenfyDivider(leadingInset: horizontalPadding + 32)
                            }
                        }
                    }
                }
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.xl)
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
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 20)
                        .accessibilityHidden(true)

                    Text(term)
                        .openfyFont(.bodyLarge)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: Theme.Spacing.xs)
                }
                .padding(.leading, horizontalPadding)
                .padding(.vertical, Theme.Spacing.xs)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Buscar \(term)")

            Button {
                search.recentSearches.remove(term)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: OpenfyLayout.minTouchTarget, height: OpenfyLayout.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, Theme.Spacing.xs)
            .accessibilityLabel("Eliminar \(term) de búsquedas recientes")
        }
    }

    private var shortQueryState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Escribe al menos dos caracteres.")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.secondaryForeground)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, Theme.Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Live Suggestions

    private var suggestionsSection: some View {
        let items = Array(search.visibleSuggestions.prefix(4))
        let usesFramedContainer = colors.style == .glass || colors.style == .clay

        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            OpenfySectionHeader(translated("Sugerencias"))
                .padding(.horizontal, horizontalPadding)

            let list = VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element) { index, suggestion in
                    suggestionRow(suggestion, inset: usesFramedContainer ? Theme.Spacing.sm : horizontalPadding)

                    if index < items.count - 1 {
                        OpenfyDivider(leadingInset: (usesFramedContainer ? Theme.Spacing.sm : horizontalPadding) + 32)
                    }
                }
            }

            if usesFramedContainer {
                list
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .padding(.horizontal, horizontalPadding)
            } else {
                list
            }
        }
    }

    private func suggestionRow(_ suggestion: String, inset: CGFloat) -> some View {
        HStack(spacing: 0) {
            Button {
                search.applyTerm(suggestion)
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 20)
                        .accessibilityHidden(true)

                    Text(suggestion)
                        .openfyFont(.bodyLarge)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: Theme.Spacing.xs)
                }
                .padding(.leading, inset)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Buscar \(suggestion)")

            Button {
                search.editTerm(suggestion)
                searchFocusRequest += 1
            } label: {
                Image(systemName: "arrow.up.left")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: OpenfyLayout.minTouchTarget, height: OpenfyLayout.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Editar «\(suggestion)»")
        }
    }

    // MARK: - "Todo" Overview

    @ViewBuilder
    private var allResultsContent: some View {
        if search.allSectionsFailed, let message = search.allSectionsErrorMessage {
            categoryErrorState(message: message, isOffline: search.allSectionsOffline)
        } else {
            topResultSection
                .padding(.bottom, OpenfyLayout.sectionGap)
            let ready = search.isRefreshingPreview || (!search.isAnySectionLoading && !search.submittedQuery.isEmpty)
            if ready || !search.songs.isEmpty { songsPreviewSection }
            if ready || !search.artists.isEmpty { artistsPreviewSection.padding(.top, OpenfyLayout.sectionGap) }
            if ready || !search.albums.isEmpty { albumsPreviewSection.padding(.top, OpenfyLayout.sectionGap) }
        }
    }

    @ViewBuilder
    private var topResultSection: some View {
        if search.topResult != nil || (search.isAnySectionLoading && !search.isRefreshingPreview)
            || search.allSectionsEmpty || search.submittedQuery.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                OpenfySectionHeader(translated("Resultado más relevante"))
                    .padding(.horizontal, horizontalPadding)

                if let top = search.topResult {
                    let card = SearchTopResultCard(
                        top: top,
                        isPlayingTopResult: isPlayingTopResult,
                        playError: topResultPlayError,
                        onOpen: {
                            openTopResult(top)
                        },
                        onPlay: {
                            playTopResult(top)
                        }
                    )
                    .padding(.horizontal, horizontalPadding)
                    if case let .song(song) = top {
                        card.modifier(TrackSwipeActions(track: Track(song: song)))
                    } else {
                        card
                    }
                } else if search.isAnySectionLoading || search.submittedQuery.isEmpty {
                    TopResultSkeleton()
                        .padding(.horizontal, horizontalPadding)
                } else if search.allSectionsEmpty {
                    Text("No hay coincidencias disponibles. Prueba con otra búsqueda.")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .padding(.horizontal, horizontalPadding)
                }
            }
        }
    }

    private func openTopResult(_ top: TopSearchResult) {
        switch top {
        case let .artist(artist):
            search.recordCurrentSearchIfNeeded()
            openDetail(.artist(id: artist.id, name: artist.name))
        case let .album(album):
            search.recordCurrentSearchIfNeeded()
            openDetail(.album(id: album.id, title: album.title))
        case let .song(song):
            playSongTopResult(song)
        }
    }

    private func playSongTopResult(_ song: YouTubeSong) {
        search.recordCurrentSearchIfNeeded()
        recents.record(RecentContext(
            kind: .song,
            id: SongRecord.youtubeId(song.videoId),
            title: song.title,
            subtitle: song.artists.joined(separator: ", "),
            artwork: song.artwork
        ))
        let index = search.songs.firstIndex(where: { $0.videoId == song.videoId })
        let list = index == nil ? [song] : search.songs
        playback.play(list.map(Track.init(song:)), startAt: index ?? 0)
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
                playback.play(tracks.map(Track.init(song:)), startAt: 0, context: context, origin: origin)
            } catch is CancellationError {
                return
            } catch {
                guard search.topResult == top else { return }
                topResultPlayError = catalogMessage(error)
            }
        }
    }

    // MARK: - Preview Sections ("Todo")

    @ViewBuilder
    private var songsPreviewSection: some View {
        Group {
            OpenfySectionHeader(
                translated("Canciones"),
                action: search.songs.isEmpty ? nil : .seeAll(title: translated("Ver todas")) {
                    search.openCategory(.songs)
                }
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, Theme.Spacing.xs)

            switch search.previewState(search.songsState) {
            case .idle, .loading:
                SongRowsSkeleton(label: "Buscando canciones…")
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.songs) }
            case .loaded:
                if search.songs.isEmpty {
                    sectionEmptyRow("No hay canciones que coincidan. Prueba con otro título o artista.")
                } else {
                    let preview = Array(search.songs.prefix(4))
                    ForEach(Array(preview.enumerated()), id: \.element.videoId) { index, song in
                        VStack(spacing: 0) {
                            SongRowView(
                                song: song,
                                isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                                isPlaying: playback.isPlaying(songId: SongRecord.youtubeId(song.videoId))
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
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            OpenfySectionHeader(
                translated("Artistas"),
                action: search.artists.isEmpty ? nil : .seeAll(title: translated("Ver todos")) {
                    search.openCategory(.artists)
                }
            )
            .padding(.horizontal, horizontalPadding)

            switch search.previewState(search.artistsState) {
            case .idle, .loading:
                CardRailSkeleton(width: 128, isCircular: true, label: "Buscando artistas…")
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.artists) }
            case .loaded:
                if search.artists.isEmpty {
                    sectionEmptyRow("No hay artistas que coincidan. Prueba con otro título o artista.")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                            ForEach(Array(search.artists.prefix(6))) { artist in
                                artistCard(artist, width: 128, showRoleSubtitle: true)
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, colors.style == .clay ? Theme.Spacing.xs : 2)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
    }

    private var albumsPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            OpenfySectionHeader(
                translated("Álbumes"),
                action: search.albums.isEmpty ? nil : .seeAll(title: translated("Ver todos")) {
                    search.openCategory(.albums)
                }
            )
            .padding(.horizontal, horizontalPadding)

            switch search.previewState(search.albumsState) {
            case .idle, .loading:
                CardRailSkeleton(width: 152, label: "Buscando álbumes…")
            case let .failed(message, _):
                sectionErrorRow(message: message) { search.retrySection(.albums) }
            case .loaded:
                if search.albums.isEmpty {
                    sectionEmptyRow("No hay álbumes que coincidan. Prueba con otro título o artista.")
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: Theme.Spacing.sm) {
                            ForEach(Array(search.albums.prefix(6))) { album in
                                albumCard(album, width: 152)
                            }
                        }
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, colors.style == .clay ? Theme.Spacing.xs : 2)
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
            SongRowsSkeleton(count: 8, label: "Buscando canciones…")
        } else if let error = search.songsState.errorMessage, search.songs.isEmpty {
            categoryErrorState(message: error, isOffline: search.songsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            ForEach(Array(search.songs.enumerated()), id: \.element.videoId) { index, song in
                VStack(spacing: 0) {
                    SongRowView(
                        song: song,
                        isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                        isPlaying: playback.isPlaying(songId: SongRecord.youtubeId(song.videoId))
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
            }

            paginationFooter(endMessage: "No hay más canciones para esta búsqueda.")
        }
    }

    @ViewBuilder
    private var singleCategoryArtists: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.artists.isEmpty {
            CardGridSkeleton(columns: gridColumns, spacing: gridSpacing, isCircular: true, label: "Buscando artistas…")
                .padding(.horizontal, horizontalPadding)
        } else if let error = search.artistsState.errorMessage, search.artists.isEmpty {
            categoryErrorState(message: error, isOffline: search.artistsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            LazyVGrid(columns: gridColumns, spacing: gridSpacing) {
                ForEach(Array(search.artists.enumerated()), id: \.element.id) { index, artist in
                    artistCard(artist, width: nil, showRoleSubtitle: false)
                        .onAppear {
                            if index == search.artists.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            .padding(.horizontal, horizontalPadding)

            paginationFooter(endMessage: "No hay más artistas para esta búsqueda.")
        }
    }

    @ViewBuilder
    private var singleCategoryAlbums: some View {
        if (search.isAnySectionLoading || search.submittedQuery.isEmpty) && search.albums.isEmpty {
            CardGridSkeleton(columns: gridColumns, spacing: gridSpacing, label: "Buscando álbumes…")
                .padding(.horizontal, horizontalPadding)
        } else if let error = search.albumsState.errorMessage, search.albums.isEmpty {
            categoryErrorState(message: error, isOffline: search.albumsState.isOfflineError)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            LazyVGrid(columns: gridColumns, spacing: gridSpacing) {
                ForEach(Array(search.albums.enumerated()), id: \.element.id) { index, album in
                    albumCard(album, width: nil)
                        .onAppear {
                            if index == search.albums.count - 1 && search.canLoadMore {
                                search.loadMore()
                            }
                        }
                }
            }
            .padding(.horizontal, horizontalPadding)

            paginationFooter(endMessage: "No hay más álbumes para esta búsqueda.")
        }
    }

    // MARK: - Cards

    private func artistCard(_ artist: YouTubeArtist, width: CGFloat?, showRoleSubtitle: Bool) -> some View {
        Button {
            search.recordCurrentSearchIfNeeded()
            openDetail(.artist(id: artist.id, name: artist.name))
        } label: {
            OpenfyCard(
                artwork: .remote(artist.artwork),
                title: artist.name,
                subtitle: showRoleSubtitle ? "Artista" : nil,
                isCircular: true,
                width: width
            )
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Artista: \(artist.name)")
        .accessibilityHint("Abre el perfil del artista")
    }

    private func albumCard(_ album: YouTubeAlbum, width: CGFloat?) -> some View {
        let metadata = SearchCatalogLogic.albumSubtitle(album)
        return Button {
            search.recordCurrentSearchIfNeeded()
            openDetail(.album(id: album.id, title: album.title))
        } label: {
            OpenfyCard(
                artwork: .remote(album.artwork),
                title: album.title,
                subtitle: metadata,
                isCircular: false,
                width: width
            )
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Álbum: \(album.title), \(metadata)")
        .accessibilityHint("Abre el álbum")
    }

    // MARK: - Section & Footer Helpers

    private func sectionEmptyRow(_ text: String) -> some View {
        Text(text)
            .openfyFont(.bodyMedium)
            .foregroundStyle(colors.secondaryForeground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, Theme.Spacing.xs)
    }

    private func sectionErrorRow(message: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(message)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.danger)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Reintentar", action: retry)
                .disabled(search.isAnySectionLoading)
                .openfyFont(.labelLarge)
                .foregroundStyle(colors.accentText)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func categoryErrorState(message: String, isOffline: Bool = false) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: isOffline ? "wifi.slash" : "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(isOffline ? colors.secondaryForeground : colors.danger)
                .accessibilityHidden(true)

            if isOffline {
                Text("Sin conexión")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)
            }

            Text(message)
                .openfyFont(.bodyMedium)
                .foregroundStyle(isOffline ? colors.secondaryForeground : colors.text)
                .multilineTextAlignment(.center)

            OpenfyPill("Reintentar", systemImage: "arrow.clockwise", variant: .primary) {
                search.retry()
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }

    private var noResultsState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "music.note.list")
                .font(.largeTitle)
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin resultados")
                .openfyFont(.titleLarge)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título o nombre.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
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
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.md)
        } else if let error = search.paginationError {
            VStack(spacing: Theme.Spacing.sm) {
                Text(error)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.danger)
                    .multilineTextAlignment(.center)

                OpenfyPill("Reintentar", systemImage: "arrow.clockwise", variant: .primary) {
                    search.retry()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Theme.Spacing.md)
        } else if search.hasReachedEnd {
            Text(endMessage)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.md)
        }
    }

    private var rowDivider: some View {
        OpenfyDivider(leadingInset: horizontalPadding + Theme.Size.rowArtwork + Theme.Spacing.sm)
    }
}

/// Large featured card for "Resultado más relevante" matching Android's `FeaturedCard`:
/// always-dark artwork-tinted hero card with 120 pt artwork and 56 pt Play circle in Classic, Glass,
/// and Clay; flat editorial row with hairline divider and 48 pt accent Play button in Minimal.
private struct SearchTopResultCard: View {
    let top: TopSearchResult
    let isPlayingTopResult: Bool
    let playError: String?
    let onOpen: () -> Void
    let onPlay: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var extractedTintHex: String?

    private var resolvedTintHex: String? {
        extractedTintHex ?? OpenfyArtworkTintCache.cachedHex(for: top.artwork)
    }

    private var tintedColors: OpenfyColors {
        colors.resolvedTintedDark(tintHex: resolvedTintHex)
    }

    private var cardRadius: CGFloat {
        colors.style == .clay ? colors.radii.card : colors.radii.player
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
    }

    var body: some View {
        Group {
            if colors.style == .minimal {
                minimalFeaturedRow
            } else {
                tintedFeaturedCard
            }
        }
        .task(id: "\(colors.style.rawValue):\(top.artwork ?? "")") {
            extractedTintHex = nil
            guard colors.style != .minimal else { return }
            if let cached = OpenfyArtworkTintCache.cachedHex(for: top.artwork) {
                extractedTintHex = cached
                return
            }
            let hex = await OpenfyArtworkTintCache.resolveHex(for: top.artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                extractedTintHex = hex
            } else {
                withAnimation(.easeInOut(duration: 0.24)) {
                    extractedTintHex = hex
                }
            }
        }
    }

    // MARK: - Minimal Variant

    private var minimalFeaturedRow: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .center, spacing: Theme.Spacing.md) {
                navigationWrapper {
                    HStack(alignment: .center, spacing: Theme.Spacing.md) {
                        OpenfyArtwork(
                            kind: .remote(top.artwork),
                            resolutionSize: 88,
                            cornerRadius: top.isCircularArtwork ? 0 : colors.radii.card,
                            isCircular: top.isCircularArtwork
                        )
                        .frame(width: 88, height: 88)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(top.title)
                                .openfyFont(.titleMedium)
                                .foregroundStyle(colors.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)

                            Text(top.subtitle)
                                .openfyFont(.bodyMedium)
                                .foregroundStyle(colors.secondaryForeground)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }

                minimalPlayButton
            }
            .padding(.vertical, Theme.Spacing.sm)

            if let playError {
                errorRow(message: playError, dangerColor: colors.danger, actionColor: colors.accentText)
                    .padding(.bottom, Theme.Spacing.xs)
            }

            OpenfyDivider()
        }
    }

    private var minimalPlayButton: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Button(action: onPlay) {
            ZStack {
                if isPlayingTopResult {
                    ProgressView()
                        .tint(colors.onAccent)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(colors.onAccent)
                        .offset(x: 1)
                }
            }
            .frame(width: 48, height: 48)
            .background(shape.fill(colors.accent))
            .clipShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(isPlayingTopResult)
        .accessibilityLabel("Reproducir \(top.title)")
    }

    // MARK: - Tinted Hero Card (Classic, Glass, Clay)

    private var tintedFeaturedCard: some View {
        let active = tintedColors
        let isClay = colors.style == .clay
        let isGlass = colors.style == .glass
        let artworkCornerRadius: CGFloat = top.isCircularArtwork
            ? 0
            : (isClay ? colors.radii.art : colors.radii.card)

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            ZStack(alignment: .bottomTrailing) {
                navigationWrapper {
                    VStack(alignment: .leading, spacing: OpenfyLayout.itemGap) {
                        OpenfyArtwork(
                            kind: .remote(top.artwork),
                            resolutionSize: 120,
                            cornerRadius: artworkCornerRadius,
                            isCircular: top.isCircularArtwork
                        )
                        .frame(width: 120, height: 120)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(top.title)
                                .openfyFont(.headlineMedium)
                                .foregroundStyle(active.text)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)

                            Text(top.subtitle)
                                .openfyFont(.bodyMedium)
                                .foregroundStyle(active.textMuted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 0 : 68)
                    }
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .padding(.top, OpenfyLayout.gutter)
                    .padding(.bottom, (dynamicTypeSize.isAccessibilitySize || playError != nil) ? 0 : OpenfyLayout.gutter)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }

                if !dynamicTypeSize.isAccessibilitySize {
                    tintedPlayButton(active: active, isClay: isClay)
                        .padding(.trailing, OpenfyLayout.gutter)
                        .padding(.bottom, playError != nil ? 0 : OpenfyLayout.gutter)
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                HStack {
                    Spacer()
                    tintedPlayButton(active: active, isClay: isClay)
                }
                .padding(.horizontal, OpenfyLayout.gutter)
                .padding(.bottom, playError == nil ? OpenfyLayout.gutter : 0)
            }

            if let playError {
                OpenfyDivider()
                    .environment(\.openfyColors, active)
                    .padding(.horizontal, OpenfyLayout.gutter)
                errorRow(message: playError, dangerColor: active.danger, actionColor: active.text)
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .padding(.bottom, OpenfyLayout.gutter)
            }
        }
        .background(
            LinearGradient(
                colors: [active.raised, active.bg],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(cardShape)
        .overlay {
            if isClay, let clay = active.clay {
                cardShape.strokeBorder(
                    LinearGradient(
                        colors: [clay.highlight, .clear, clay.shade],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
            } else if isGlass {
                cardShape.strokeBorder(colors.cardBorder, lineWidth: 1)
            }
        }
        .shadow(
            color: isClay
                ? (active.clay?.dropContact ?? .clear)
                : (isGlass && !colors.isDark ? colors.glassShadow.opacity(0.16) : .clear),
            radius: isClay ? 3 : 6,
            x: 0,
            y: isClay ? 2 : 3
        )
        .shadow(
            color: isClay ? (active.clay?.dropAmbient ?? .clear) : .clear,
            radius: isClay ? 10 : 0,
            x: 0,
            y: isClay ? 5 : 0
        )
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func tintedPlayButton(active: OpenfyColors, isClay: Bool) -> some View {
        if isPlayingTopResult {
            let circleFill = isClay ? active.accent : active.text
            let spinnerTint = isClay ? active.onAccent : active.bg
            ZStack {
                Circle().fill(circleFill)
                ProgressView()
                    .tint(spinnerTint)
            }
            .frame(width: 56, height: 56)
            .accessibilityLabel("Cargando \(top.title)")
        } else if isClay {
            // Page-level primary Play on tinted Clay card: accent-filled molded circle without gloss.
            PlayCircleButton(
                isPlaying: false,
                size: 56,
                useClayPebble: false,
                accessibilityLabel: "Reproducir \(top.title)",
                action: onPlay
            )
            .environment(\.openfyColors, active)
        } else {
            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(active.bg)
                    .offset(x: 1.5)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(active.text))
                    .clipShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Reproducir \(top.title)")
        }
    }

    private func errorRow(message: String, dangerColor: Color, actionColor: Color) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(message)
                .openfyFont(.bodySmall)
                .foregroundStyle(dangerColor)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Reintentar", action: onPlay)
                .buttonStyle(.plain)
                .openfyFont(.labelLarge)
                .foregroundStyle(actionColor)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
                .contentShape(Rectangle())
                .disabled(isPlayingTopResult)
        }
    }

    private var accessibilityLabelText: String {
        switch top {
        case let .artist(artist):
            return "\(artist.name), Artista"
        case let .album(album):
            return "\(album.title), \(top.subtitle)"
        case let .song(song):
            return "\(song.title), \(top.subtitle)"
        }
    }

    private var accessibilityHintText: String {
        switch top {
        case .artist:
            return "Abre el perfil del artista"
        case .album:
            return "Abre el álbum"
        case .song:
            return "Reproduce la canción"
        }
    }

    private func navigationWrapper<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        // Use a Button instead of a NavigationLink inside SongList (List) so UIKit cell
        // selection and simultaneous tap gestures never swallow or delay taps on the card.
        Button(action: onOpen) {
            label()
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint(accessibilityHintText)
    }
}

/// Native search control embedded below the shared shell header.
struct OpenfySearchField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let identifier: String
    /// Each new value moves the keyboard focus to the field.
    var focusRequest = 0
    var onSubmit: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISearchBar {
        let bar = UISearchBar()
        bar.searchBarStyle = .minimal
        bar.placeholder = placeholder
        bar.delegate = context.coordinator
        bar.searchTextField.accessibilityLabel = placeholder
        bar.searchTextField.accessibilityIdentifier = identifier
        bar.searchTextField.adjustsFontForContentSizeCategory = true
        bar.autocapitalizationType = .none
        return bar
    }

    func updateUIView(_ bar: UISearchBar, context: Context) {
        context.coordinator.parent = self
        bar.searchTextField.accessibilityLabel = placeholder
        let base = AppearancePreferences.uiFont(context.environment.openfyFontChoice, size: 17, weight: .regular)
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: base, compatibleWith: bar.traitCollection)
        if bar.searchTextField.font != font || bar.searchTextField.attributedPlaceholder?.string != placeholder {
            bar.searchTextField.font = font
            bar.searchTextField.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [
                .font: font, .foregroundColor: UIColor.placeholderText
            ])
        }
        if bar.text != text { bar.text = text }
        if context.coordinator.handledFocusRequest != focusRequest {
            context.coordinator.handledFocusRequest = focusRequest
            // Changing the responder during a SwiftUI update would publish from inside it.
            DispatchQueue.main.async { bar.becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UISearchBarDelegate {
        var parent: OpenfySearchField
        var handledFocusRequest: Int
        init(_ parent: OpenfySearchField) {
            self.parent = parent
            handledFocusRequest = parent.focusRequest
        }
        func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) { parent.text = searchText }
        func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
            searchBar.searchTextField.accessibilityIdentifier = parent.identifier + ".editing"
            searchBar.setShowsCancelButton(true, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
            parent.text = ""
            searchBar.text = ""
            searchBar.resignFirstResponder()
            searchBar.setShowsCancelButton(false, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
            parent.onSubmit()
            searchBar.resignFirstResponder()
            searchBar.setShowsCancelButton(false, animated: !UIAccessibility.isReduceMotionEnabled)
        }
        func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
            searchBar.searchTextField.accessibilityIdentifier = parent.identifier
            searchBar.setShowsCancelButton(false, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}
