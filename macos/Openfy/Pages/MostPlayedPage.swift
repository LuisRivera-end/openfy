import SwiftUI

/// macOS Most Played page ("Tus más reproducidas") backed by `RecapRepository`,
/// with period selector, minutes/plays totals + 90% note, Recap entry/progress,
/// full desktop filters (artist, album, genre, source, favorites-only, clear),
/// sort by plays/minutes, `SongTable`, Artists/Albums podium & grids, and "Cargar 50 más".
struct MostPlayedPage: View {
    enum RankingFacet: String, CaseIterable, Identifiable, Sendable {
        case songs, artists, albums
        var id: String { rawValue }
        var title: String {
            switch self {
            case .songs: return "Canciones"
            case .artists: return "Artistas"
            case .albums: return "Álbumes"
            }
        }
    }

    enum RankingSort: String, CaseIterable, Identifiable, Sendable {
        case plays, minutes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .plays: return "Por reproducciones"
            case .minutes: return "Por minutos"
            }
        }
    }

    private struct ReloadKey: Equatable {
        let period: ListeningPeriod
        let byMinutes: Bool
        let revision: Int
        let visible: Bool
    }

    static let pageSize = 50

    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var selectedPeriod: ListeningPeriod = .thirtyDays
    @State private var selectedFacet: RankingFacet = .songs
    @State private var sortMetric: RankingSort = .plays
    @State private var visibleLimit = MostPlayedPage.pageSize
    @State private var ranking: RecapRanking = .empty
    @State private var annualRecap: RecapAnnual?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var filterOptions = SongFilterOptions()
    @State private var showDownloadConfirmation = false
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var filteredSongs: [MostPlayedSong] {
        CollectionFilterEngine.apply(
            items: ranking.songs,
            state: filterState,
            title: { $0.song.title },
            artists: { $0.song.artists.isEmpty ? [$0.song.artist] : $0.song.artists },
            album: { $0.song.album },
            isDownloaded: { item in
                item.song.isLocal
                    || item.song.offlineReady
                    || library.downloads[item.song.id]?.downloadState == .ready
            },
            addedAt: { $0.song.addedAt },
            stableId: \.id,
            record: { $0.song },
            duration: { Double($0.song.duration) },
            stats: filterStats
        )
    }

    private var filteredArtists: [MostPlayedArtist] {
        let query = filterState.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ranking.artists }
        return ranking.artists.filter { $0.name.containsFolded(query) }
    }

    private var filteredAlbums: [MostPlayedAlbum] {
        let query = filterState.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ranking.albums }
        return ranking.albums.filter { $0.title.containsFolded(query) || $0.artist.containsFolded(query) }
    }

    private var downloadableSongs: [SongRecord] {
        CollectionRules.downloadableSongs(ranking.songs.map(\.song), downloads: library.downloads)
    }

    private var hasAnyHistoryInPeriod: Bool {
        !ranking.songs.isEmpty || !ranking.artists.isEmpty || !ranking.albums.isEmpty
    }

    private var tableSort: SongTableSort {
        SongTableSort(column: sortMetric == .minutes ? .minutes : .plays, descending: true)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var body: some View {
        let visibleSongs = filteredSongs
        let visibleArtists = filteredArtists
        let visibleAlbums = filteredAlbums

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                totalsAndRecapRow
                filtersPanel(filteredCount: visibleSongs.count)

                if !hasAnyHistoryInPeriod {
                    emptyPeriodView
                } else {
                    facetContent(
                        songs: visibleSongs,
                        artists: visibleArtists,
                        albums: visibleAlbums
                    )
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .remembersFilters($filterState, stats: $filterStats, key: "most-played")
        .task(id: ReloadKey(
            period: selectedPeriod,
            byMinutes: sortMetric == .minutes,
            revision: library.listeningRevision,
            visible: isPageVisible
        )) {
            guard isPageVisible else { return }
            await reloadRanking()
        }
        .task(id: isPageVisible ? library.listeningRevision : -1) {
            guard isPageVisible else { return }
            do {
                let result = try await RecapRepository.annual(library: library)
                guard !Task.isCancelled else { return }
                annualRecap = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = "No se pudo consultar el historial para tu Recap."
            }
        }
        .onChange(of: selectedPeriod) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: selectedFacet) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: sortMetric) { _, _ in visibleLimit = Self.pageSize }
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

    // MARK: - Header, Period & Facets

    private var headerRow: some View {
        PageHeader(
            eyebrow: AppearancePreferences.localized("Tu historial de escucha", locale: locale),
            title: AppearancePreferences.localized("Tus más reproducidas", locale: locale)
        ) {
            HStack(spacing: 10) {
                Picker("Período", selection: $selectedPeriod) {
                    ForEach(ListeningPeriod.allCases) { period in
                        Text(periodMenuTitle(period)).tag(period)
                    }
                }
                .labelsHidden()
                .frame(width: 158)
                .accessibilityLabel("Período")

                HStack(spacing: 4) {
                    ForEach(RankingFacet.allCases) { facet in
                        let selected = selectedFacet == facet
                        let radius: CGFloat = colors.style == .minimal ? 8 : 999
                        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                        Button {
                            selectedFacet = facet
                        } label: {
                            Text(LocalizedStringKey(facet.title))
                                .appFont(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? (colors.style == .clay ? colors.accentText : colors.onAccent) : colors.text)
                                .padding(.horizontal, 12)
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
                }
            }
        }
    }

    private func periodMenuTitle(_ period: ListeningPeriod) -> String {
        switch period {
        case .sevenDays: return "Últimos 7 días"
        case .thirtyDays: return "Últimos 30 días"
        case .thisYear: return "Este año"
        case .all: return "Todo el historial"
        }
    }

    // MARK: - Totals & Recap Banner

    private var totalsAndRecapRow: some View {
        let minutesText = RecapStoryFormat.integer(ranking.totals.minutes)
        let playsText = RecapStoryFormat.integer(ranking.totals.plays)

        return HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: minutesText)
                    .appFont(Theme.Typography(size: 28, relativeTo: .title, emphasis: .bold, digits: true))
                    .foregroundStyle(colors.text)
                Text("minutos escuchados")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(minutesText) minutos escuchados")

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: playsText)
                    .appFont(Theme.Typography(size: 28, relativeTo: .title, emphasis: .bold, digits: true))
                    .foregroundStyle(colors.text)
                Text("reproducciones")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(playsText) reproducciones")

            Text("Una reproducción cuenta al escuchar el 90 % de la canción.")
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .frame(maxWidth: 230, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if let annual = annualRecap {
                recapInlineCard(annual: annual)
            }
        }
    }

    @ViewBuilder
    private func recapInlineCard(annual: RecapAnnual) -> some View {
        if let summary = annual.summary {
            let subject = RecapStoryFormat.readySubject(for: summary.periodId)
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(colors.accentText)
                    .frame(width: 34, height: 34)
                    .background(colors.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Tu resumen \(subject)")
                        .appFont(.footnote.weight(.bold))
                        .foregroundStyle(colors.text)
                    Text("\(RecapStoryFormat.minutes(summary.totals.listenedMs)) min escuchados")
                        .appFont(.caption.monospacedDigit())
                        .foregroundStyle(colors.secondaryForeground)
                }

                MacActionPill("Ver", style: .primary) {
                    MacServices.shared.windows?.openRecap(summary.periodId)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .accessibilityIdentifier("openfy.recap.open")
        } else {
            let progressMessage = recapProgressMessage(annual: annual)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.accentText)
                        .accessibilityHidden(true)
                    Text("Recap \(annual.year)")
                        .appFont(.caption.weight(.bold))
                        .foregroundStyle(colors.text)
                }
                Text(progressMessage)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(2)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
        }
    }

    private func recapProgressMessage(annual: RecapAnnual) -> String {
        if annual.remainingMinutes > 0 {
            let unit = annual.remainingMinutes == 1 ? "minuto" : "minutos"
            return "Escucha \(annual.remainingMinutes) \(unit) más para tu Recap \(annual.year)."
        }
        if annual.remainingDays > 0 {
            let unit = annual.remainingDays == 1 ? "día" : "días"
            return "Escucha en \(annual.remainingDays) \(unit) más para tu Recap \(annual.year)."
        }
        if annual.remainingTracks > 0 {
            let unit = annual.remainingTracks == 1 ? "canción distinta" : "canciones distintas"
            return "Escucha \(annual.remainingTracks) \(unit) más para tu Recap \(annual.year)."
        }
        return "Tu Recap \(annual.year) estará listo a partir del 1 de diciembre."
    }

    // MARK: - Full Desktop Filter Row (Row 11)

    private func filtersPanel(filteredCount: Int) -> some View {
        let canPlay = !filteredSongs.isEmpty
        let dropdownColumns = Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: isNarrow ? 2 : 4
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Inline collection search
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5))
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                    TextField(
                        "",
                        text: $filterState.query,
                        prompt: Text("Buscar en esta colección").foregroundStyle(colors.secondaryForeground)
                    )
                    .textFieldStyle(.plain)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)
                    if !filterState.query.isEmpty {
                        Button { filterState.query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(colors.secondaryForeground)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Borrar búsqueda")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .frame(maxWidth: 320)
                .openfySurface(colors.style == .clay ? .well : .control, cornerRadius: colors.style == .minimal ? 8 : 999)

                if selectedFacet == .songs {
                    MacTogglePill(
                        title: AppearancePreferences.localized("Solo favoritas", locale: locale),
                        systemImage: "heart.fill",
                        isActive: $filterState.onlyFavorites
                    )

                    MacActionPill("Limpiar filtros") {
                        filterState.reset()
                    }
                    .disabled(!filterState.isFilteringOrSearching)
                }

                Spacer(minLength: 8)

                // Sort by plays / minutes
                HStack(spacing: 4) {
                    ForEach(RankingSort.allCases) { option in
                        let selected = sortMetric == option
                        let radius: CGFloat = colors.style == .minimal ? 8 : 999
                        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                        Button {
                            sortMetric = option
                        } label: {
                            Text(LocalizedStringKey(option.title))
                                .appFont(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? (colors.style == .clay ? colors.accentText : colors.onAccent) : colors.text)
                                .padding(.horizontal, 11)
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
                }

                // Play / Shuffle / Options menu
                Menu {
                    let tracks = filteredSongs.compactMap(\.song.track)
                    Button("Reproducir", systemImage: "play.fill") { playAll(shuffled: false) }
                        .disabled(!canPlay)
                    Button("Aleatorio", systemImage: "shuffle") { playAll(shuffled: true) }
                        .disabled(!canPlay)
                    if !tracks.isEmpty {
                        Divider()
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
                        .foregroundStyle(colors.text)
                        .frame(width: 30, height: 30)
                        .openfySurface(.control, cornerRadius: 15)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 30, height: 30)
                .accessibilityLabel("Opciones de la colección")
            }

            if selectedFacet == .songs {
                LazyVGrid(columns: dropdownColumns, spacing: 10) {
                    Picker("Artista", selection: $filterState.artist) {
                        Text("Todos los artistas").tag("")
                        ForEach(filterOptions.artists, id: \.self) { value in
                            Text(verbatim: value).tag(value)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Filtrar por artista")

                    Picker("Álbum", selection: $filterState.album) {
                        Text("Todos los álbumes").tag("")
                        ForEach(filterOptions.albums, id: \.self) { value in
                            Text(verbatim: value).tag(value)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Filtrar por álbum")

                    Picker("Género", selection: $filterState.genre) {
                        Text("Todos los géneros").tag("")
                        ForEach(filterOptions.genres, id: \.self) { value in
                            Text(verbatim: value).tag(value)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Filtrar por género")

                    Picker("Fuente", selection: $filterState.source) {
                        Text("Todas las fuentes").tag(LibrarySourceFilter.all)
                        Text("Local").tag(LibrarySourceFilter.local)
                        Text("YouTube").tag(LibrarySourceFilter.youtube)
                    }
                    .labelsHidden()
                    .accessibilityLabel("Filtrar por fuente")
                }
            }
        }
    }

    // MARK: - Active Facet Content

    @ViewBuilder
    private func facetContent(
        songs: [MostPlayedSong],
        artists: [MostPlayedArtist],
        albums: [MostPlayedAlbum]
    ) -> some View {
        switch selectedFacet {
        case .songs:
            if songs.isEmpty {
                DetailEmptyMatchesState { filterState.reset() }
            } else {
                songsRankingView(allSongs: songs)
            }
        case .artists:
            if artists.isEmpty {
                DetailEmptyMatchesState { filterState.query = "" }
            } else {
                artistsRankingView(allArtists: artists)
            }
        case .albums:
            if albums.isEmpty {
                DetailEmptyMatchesState { filterState.query = "" }
            } else {
                albumsRankingView(allAlbums: albums)
            }
        }
    }

    private func songsRankingView(allSongs: [MostPlayedSong]) -> some View {
        let page = Array(allSongs.prefix(visibleLimit))
        let rows = page.enumerated().map { index, item in
            let rank = (ranking.songs.firstIndex(where: { $0.id == item.id }) ?? index) + 1
            return SongTableRowItem(
                record: item.song,
                number: rank,
                downloads: library.downloads,
                stats: SongListeningStats(plays: item.plays, listenedMs: item.listenedMs),
                genre: LibraryQuery.genres(for: item.song).first
            )
        }

        return VStack(alignment: .leading, spacing: 14) {
            SongTable(
                rows: rows,
                mode: .standard,
                sort: tableSort,
                onSortChange: { column in
                    if column == .minutes { sortMetric = .minutes }
                    else if column == .plays { sortMetric = .plays }
                },
                onPlay: { row, ordered in playRows(startingAt: row, ordered: ordered) },
                onToggleFavorite: { items in toggleFavorites(items) },
                onError: { errorMessage = $0 }
            )

            if allSongs.count > page.count {
                loadMoreButton(remaining: allSongs.count - page.count)
            }
        }
    }

    private func artistsRankingView(allArtists: [MostPlayedArtist]) -> some View {
        let page = Array(allArtists.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.artists.map { sortMetric == .minutes ? $0.listenedMs : Int64($0.plays) }.max() ?? 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: isNarrow ? 1 : 2)

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, artist in
                    let rank = (ranking.artists.firstIndex(where: { $0.id == artist.id }) ?? index) + 1
                    let value = sortMetric == .minutes ? artist.listenedMs : Int64(artist.plays)
                    let fraction = max(0.04, min(1.0, Double(value) / Double(maxValue)))
                    let mins = Int(max(Int64(0), artist.listenedMs) / 60_000)
                    let metricText = sortMetric == .minutes
                        ? "\(RecapStoryFormat.integer(mins)) min"
                        : "\(RecapStoryFormat.integer(artist.plays)) rep."

                    Button {
                        if let artistId = artist.artistId, !artistId.isEmpty {
                            navigation.open(.detail(.artist(id: artistId, name: artist.name)))
                        } else {
                            navigation.open(.localArtist(artist.name))
                        }
                    } label: {
                        rankedEntityCard(
                            rank: rank,
                            artwork: artist.artwork,
                            isCircular: true,
                            title: artist.name,
                            subtitle: sortMetric == .minutes ? "\(artist.plays) rep." : "\(mins) min",
                            metric: metricText,
                            fraction: fraction
                        )
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                }
            }

            if allArtists.count > page.count {
                loadMoreButton(remaining: allArtists.count - page.count)
            }
        }
    }

    private func albumsRankingView(allAlbums: [MostPlayedAlbum]) -> some View {
        let page = Array(allAlbums.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.albums.map { sortMetric == .minutes ? $0.listenedMs : Int64($0.plays) }.max() ?? 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: isNarrow ? 1 : 2)

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, album in
                    let rank = (ranking.albums.firstIndex(where: { $0.id == album.id }) ?? index) + 1
                    let value = sortMetric == .minutes ? album.listenedMs : Int64(album.plays)
                    let fraction = max(0.04, min(1.0, Double(value) / Double(maxValue)))
                    let mins = Int(max(Int64(0), album.listenedMs) / 60_000)
                    let metricText = sortMetric == .minutes
                        ? "\(RecapStoryFormat.integer(mins)) min"
                        : "\(RecapStoryFormat.integer(album.plays)) rep."

                    Button {
                        if let albumId = album.albumId, !albumId.isEmpty {
                            navigation.open(.detail(.album(id: albumId, title: album.title)))
                        } else {
                            navigation.open(.localAlbum(artist: album.artist, title: album.title))
                        }
                    } label: {
                        rankedEntityCard(
                            rank: rank,
                            artwork: album.artwork,
                            isCircular: false,
                            title: album.title,
                            subtitle: album.artist,
                            metric: metricText,
                            fraction: fraction
                        )
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                }
            }

            if allAlbums.count > page.count {
                loadMoreButton(remaining: allAlbums.count - page.count)
            }
        }
    }

    private func rankedEntityCard(
        rank: Int,
        artwork: String?,
        isCircular: Bool,
        title: String,
        subtitle: String,
        metric: String,
        fraction: Double
    ) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(verbatim: "\(rank)")
                    .appFont(.headline.monospacedDigit())
                    .foregroundStyle(rank <= 3 ? colors.accentText : colors.secondaryForeground)
                    .frame(width: 28, alignment: .center)

                ArtworkView(
                    source: artwork,
                    resolution: .sized(44),
                    cornerRadius: isCircular ? 0 : colors.radii.art,
                    isCircular: isCircular
                )
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .appFont(.footnote.weight(.semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .appFont(.caption)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(verbatim: metric)
                    .appFont(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.line)
                    Capsule()
                        .fill(colors.accent)
                        .frame(width: max(6, proxy.size.width * fraction))
                }
            }
            .frame(height: 3)
            .padding(.leading, 40)
            .accessibilityHidden(true)
        }
        .padding(12)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private func loadMoreButton(remaining: Int) -> some View {
        HStack {
            Spacer()
            MacActionPill("Cargar 50 más", systemImage: "plus.circle") {
                visibleLimit += Self.pageSize
            }
            .accessibilityIdentifier("openfy.mostPlayed.loadMore")
            .accessibilityHint("Muestra hasta 50 elementos más de los \(remaining) restantes")
            Spacer()
        }
    }

    private var emptyPeriodView: some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar")
                .font(.system(size: 32))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin escuchas en este período")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)

            if selectedPeriod != .all {
                MacActionPill("Ver todo", style: .primary) {
                    selectedPeriod = .all
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(36)
    }

    // MARK: - Data & Actions

    private func reloadRanking() async {
        let period = selectedPeriod
        let byMinutes = sortMetric == .minutes
        let language = locale
        let result = await RecapRepository.ranking(library: library, period: period, byMinutes: byMinutes)
        guard !Task.isCancelled else { return }

        let songsForOptions = result.songs.map { SongFilterOptions.Song(record: $0.song) }
        let computedOptions = await Task.detached(priority: .userInitiated) {
            SongFilterOptions(songs: songsForOptions, locale: language)
        }.value
        guard !Task.isCancelled else { return }

        ranking = result
        filterOptions = computedOptions
    }

    private func playAll(shuffled: Bool) {
        let tracks = filteredSongs.compactMap(\.song.track)
        guard !tracks.isEmpty else { return }
        if shuffled {
            playback.playShuffled(tracks, context: "Más reproducidas")
        } else {
            playback.play(tracks, startAt: 0, context: "Más reproducidas")
        }
    }

    private func playRows(startingAt row: SongTableRowItem, ordered: [SongTableRowItem]) {
        let tracks = ordered.compactMap(\.track)
        guard let index = tracks.firstIndex(where: { $0.songId == row.songId }) else { return }
        playback.play(tracks, startAt: index, context: "Más reproducidas")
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
