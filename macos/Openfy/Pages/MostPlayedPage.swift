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
    }

    private struct FilterKey: Equatable {
        let rankingRevision: Int
        let filterState: CollectionFilterState
        let downloadRevision: UInt64
        let visibleLimit: Int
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
    /// The header, the filters and the ranking are built in separate frames: together they block for half a second.
    @State private var stage = 0
    @State private var ranking: RecapRanking = .empty
    @State private var rankingRevision = 0
    @State private var hasRanking = false
    @State private var lastRankingKey: ReloadKey?
    @State private var lastFilterKey: FilterKey?
    @State private var annualRecap: RecapAnnual?
    @State private var lastAnnualRevision: Int?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var filterOptions = SongFilterOptions()
    @State private var filteredSongs: [MostPlayedSong] = []
    @State private var hasFilteredData = false
    @State private var visibleSongRows: [SongTableRowItem] = []
    @State private var filteredArtists: [MostPlayedArtist] = []
    @State private var artistRanks: [String: Int] = [:]
    @State private var filteredAlbums: [MostPlayedAlbum] = []
    @State private var albumRanks: [String: Int] = [:]
    @State private var showDownloadConfirmation = false
    @State private var pendingDownloadCount = 0
    @State private var errorMessage: String?

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide
    }

    private var activeReloadKey: ReloadKey? {
        guard isPageVisible, !navigation.expanded else { return nil }
        return ReloadKey(
            period: selectedPeriod,
            byMinutes: sortMetric == .minutes,
            revision: library.listeningRevision
        )
    }

    private var activeFilterKey: FilterKey? {
        guard isPageVisible, !navigation.expanded, hasRanking else { return nil }
        return FilterKey(
            rankingRevision: rankingRevision,
            filterState: filterState,
            downloadRevision: library.downloadRevision,
            visibleLimit: visibleLimit
        )
    }

    private var displayedAnnualRecap: RecapAnnual? {
        if let annualRecap { return annualRecap }
        guard isPageVisible, !navigation.expanded else { return nil }
        return MacRecapCache.cachedAnnual(for: library)
    }

    @State private var downloadable = DownloadableSongs<MostPlayedSong>()

    private var downloadableSongs: [SongRecord] {
        downloadable(ranking.songs, downloads: library.downloads) { $0.song }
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
        let effectiveAnnual = displayedAnnualRecap
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                headerRow
                if isNarrow { facetPicker }
                totalsAndRecapRow(annual: effectiveAnnual)
                if isNarrow, let annual = effectiveAnnual { recapInlineCard(annual: annual, wide: true) }
                if stage > 0 { filtersPanel }

                if stage < 2 {
                    EmptyView()
                } else if hasRanking && !hasAnyHistoryInPeriod {
                    emptyPeriodView
                } else if !hasRanking || !hasFilteredData {
                    SongRowsSkeleton(count: 6, label: "Cargando canciones…")
                } else {
                    facetContent
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .remembersFilters($filterState, stats: $filterStats, key: "most-played")
        .task {
            while stage < 2 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                stage += 1
            }
        }
        .task(id: activeReloadKey) {
            guard let request = activeReloadKey else { return }
            await reloadRanking(for: request)
        }
        .task(id: activeFilterKey) {
            guard let request = activeFilterKey else { return }
            await rebuildFilteredData(for: request)
        }
        .task(id: (isPageVisible && !navigation.expanded) ? library.listeningRevision : -1) {
            guard isPageVisible, !navigation.expanded else { return }
            let revision = library.listeningRevision
            guard lastAnnualRevision != revision || annualRecap == nil else { return }
            do {
                let result = try await MacRecapCache.annual(library: library)
                guard !Task.isCancelled else { return }
                annualRecap = result
                lastAnnualRevision = revision
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = AppearancePreferences.localized(
                    "No se pudo consultar el historial para tu Recap.",
                    locale: locale
                )
            }
        }
        .onChange(of: selectedPeriod) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: selectedFacet) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: sortMetric) { _, _ in visibleLimit = Self.pageSize }
        .confirmationDialog(
            String(
                format: AppearancePreferences.localized("¿Descargar %@?", locale: locale),
                MacPageFormat.songCount(pendingDownloadCount, locale: locale)
            ),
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
            Text(verbatim: errorMessage ?? "")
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

                if !isNarrow { facetPicker }
            }
        }
    }

    private var facetPicker: some View {
        HStack(spacing: 4) {
            ForEach(RankingFacet.allCases) { facet in
                let selected = selectedFacet == facet
                let radius: CGFloat = colors.style == .minimal ? 8 : 999
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                Button {
                    selectedFacet = facet
                } label: {
                    Text(LocalizedStringKey(facet.title))
                        .lineLimit(1)
                        .fixedSize()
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

    private func periodMenuTitle(_ period: ListeningPeriod) -> LocalizedStringKey {
        switch period {
        case .sevenDays: return "Últimos 7 días"
        case .thirtyDays: return "Últimos 30 días"
        case .thisYear: return "Este año"
        case .all: return "Todo el historial"
        }
    }

    // MARK: - Totals & Recap Banner

    private func totalsAndRecapRow(annual: RecapAnnual?) -> some View {
        let minutesText = hasRanking ? RecapStoryFormat.integer(ranking.totals.minutes) : "–"
        let playsText = hasRanking ? RecapStoryFormat.integer(ranking.totals.plays) : "–"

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
            .accessibilityLabel(
                Text(verbatim: String(
                    format: AppearancePreferences.localized("%@ minutos escuchados", locale: locale),
                    minutesText
                ))
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: playsText)
                    .appFont(Theme.Typography(size: 28, relativeTo: .title, emphasis: .bold, digits: true))
                    .foregroundStyle(colors.text)
                Text("reproducciones")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text(verbatim: String(
                    format: AppearancePreferences.localized("%@ reproducciones", locale: locale),
                    playsText
                ))
            )

            Text("Una reproducción cuenta al escuchar el 90 % de la canción.")
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .frame(maxWidth: 230, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if !isNarrow, let annual {
                recapInlineCard(annual: annual, wide: false)
            }
        }
    }

    @ViewBuilder
    private func recapInlineCard(annual: RecapAnnual, wide: Bool) -> some View {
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
                    Text(verbatim: String(
                        format: AppearancePreferences.localized("Tu resumen %@", locale: locale),
                        subject
                    ))
                    .appFont(.footnote.weight(.bold))
                    .foregroundStyle(colors.text)
                    Text(verbatim: String(
                        format: AppearancePreferences.localized("%@ min escuchados", locale: locale),
                        RecapStoryFormat.minutes(summary.totals.listenedMs)
                    ))
                    .appFont(.caption.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                }
                .lineLimit(1)
                .fixedSize()

                if wide { Spacer(minLength: 8) }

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
                    Text(verbatim: "Recap \(annual.year)")
                        .appFont(.caption.weight(.bold))
                        .foregroundStyle(colors.text)
                }
                Text(verbatim: progressMessage)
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
            let key = annual.remainingMinutes == 1
                ? "Escucha 1 minuto más para tu Recap %lld."
                : "Escucha %lld minutos más para tu Recap %lld."
            if annual.remainingMinutes == 1 {
                return String(format: AppearancePreferences.localized(key, locale: locale), annual.year)
            }
            return String(format: AppearancePreferences.localized(key, locale: locale), annual.remainingMinutes, annual.year)
        }
        if annual.remainingDays > 0 {
            let key = annual.remainingDays == 1
                ? "Escucha en 1 día más para tu Recap %lld."
                : "Escucha en %lld días más para tu Recap %lld."
            if annual.remainingDays == 1 {
                return String(format: AppearancePreferences.localized(key, locale: locale), annual.year)
            }
            return String(format: AppearancePreferences.localized(key, locale: locale), annual.remainingDays, annual.year)
        }
        if annual.remainingTracks > 0 {
            let key = annual.remainingTracks == 1
                ? "Escucha 1 canción distinta más para tu Recap %lld."
                : "Escucha %lld canciones distintas más para tu Recap %lld."
            if annual.remainingTracks == 1 {
                return String(format: AppearancePreferences.localized(key, locale: locale), annual.year)
            }
            return String(format: AppearancePreferences.localized(key, locale: locale), annual.remainingTracks, annual.year)
        }
        return String(
            format: AppearancePreferences.localized("Tu Recap %lld estará listo a partir del 1 de diciembre.", locale: locale),
            annual.year
        )
    }

    // MARK: - Full Desktop Filter Row (Row 11)

    private var filtersPanel: some View {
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
                    .autocorrectionDisabled(true)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)
                    if !filterState.query.isEmpty {
                        Button { filterState.query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(colors.secondaryForeground)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Borrar búsqueda"))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .frame(maxWidth: 320)
                .openfySurface(colors.style == .clay ? .well : .control, cornerRadius: colors.style == .minimal ? 8 : 999)

                if selectedFacet == .songs {
                    MacTogglePill(
                        title: "Solo favoritas",
                        systemImage: "heart.fill",
                        isActive: $filterState.onlyFavorites
                    )

                    MacActionPill("Limpiar filtros") {
                        filterState.reset()
                    }
                    .disabled(!filterState.isFilteringOrSearching)
                }

                Spacer(minLength: 8)

                if !isNarrow { sortAndOptions }
            }

            if isNarrow {
                HStack(spacing: 10) {
                    sortAndOptions
                    Spacer(minLength: 0)
                }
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
                            if value == SongFilterOptions.noGenre {
                                Text(LocalizedStringKey(SongFilterOptions.noGenre)).tag(value)
                            } else {
                                Text(verbatim: value).tag(value)
                            }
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

    @ViewBuilder
    private var sortAndOptions: some View {
        let canPlay = !filteredSongs.isEmpty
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
                        .lineLimit(1)
                        .fixedSize()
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
            MacOnDemandMenu {
                Button("Reproducir", systemImage: "play.fill") { playAll(shuffled: false) }
                    .disabled(!canPlay)
                Button("Aleatorio", systemImage: "shuffle") { playAll(shuffled: true) }
                    .disabled(!canPlay)
                if filteredSongs.contains(where: { $0.song.track != nil }) {
                    Divider()
                    Button("Reproducir a continuación", systemImage: "text.insert") {
                        let tracks = filteredSongs.compactMap(\.song.track)
                        if !tracks.isEmpty { playback.userPlayNext(tracks) }
                    }
                    Button("Añadir a la cola", systemImage: "text.append") {
                        let tracks = filteredSongs.compactMap(\.song.track)
                        if !tracks.isEmpty { playback.userAddToQueue(tracks) }
                    }
                }
                if !downloadableSongs.isEmpty {
                    Divider()
                    Button("Descargar", systemImage: "arrow.down.to.line") {
                        requestDownloadAll()
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(colors.text)
                .frame(width: 30, height: 30)
                .openfySurface(.control, cornerRadius: 15)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .accessibilityLabel("Opciones de la colección")
    }

    // MARK: - Active Facet Content

    @ViewBuilder
    private var facetContent: some View {
        switch selectedFacet {
        case .songs:
            if filteredSongs.isEmpty {
                DetailEmptyMatchesState { filterState.reset() }
            } else {
                songsRankingView
            }
        case .artists:
            if filteredArtists.isEmpty {
                DetailEmptyMatchesState { filterState.query = "" }
            } else {
                artistsRankingView
            }
        case .albums:
            if filteredAlbums.isEmpty {
                DetailEmptyMatchesState { filterState.query = "" }
            } else {
                albumsRankingView
            }
        }
    }

    private var songsRankingView: some View {
        VStack(alignment: .leading, spacing: 14) {
            SongTable(
                rows: visibleSongRows,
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

            if filteredSongs.count > visibleSongRows.count {
                loadMoreButton(remaining: filteredSongs.count - visibleSongRows.count)
            }
        }
    }

    private var artistsRankingView: some View {
        let page = Array(filteredArtists.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.artists.map { sortMetric == .minutes ? $0.listenedMs : Int64($0.plays) }.max() ?? 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: isNarrow ? 1 : 2)
        let playsUnit = AppearancePreferences.localized("rep.", locale: locale)

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, artist in
                    let rank = artistRanks[artist.id] ?? (index + 1)
                    let value = sortMetric == .minutes ? artist.listenedMs : Int64(artist.plays)
                    let fraction = max(0.04, min(1.0, Double(value) / Double(maxValue)))
                    let mins = Int(max(Int64(0), artist.listenedMs) / 60_000)
                    let metricText = sortMetric == .minutes
                        ? "\(RecapStoryFormat.integer(mins)) min"
                        : "\(RecapStoryFormat.integer(artist.plays)) \(playsUnit)"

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
                            subtitle: sortMetric == .minutes
                                ? "\(RecapStoryFormat.integer(artist.plays)) \(playsUnit)"
                                : "\(RecapStoryFormat.integer(mins)) min",
                            metric: metricText,
                            fraction: fraction
                        )
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                }
            }

            if filteredArtists.count > page.count {
                loadMoreButton(remaining: filteredArtists.count - page.count)
            }
        }
    }

    private var albumsRankingView: some View {
        let page = Array(filteredAlbums.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.albums.map { sortMetric == .minutes ? $0.listenedMs : Int64($0.plays) }.max() ?? 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: isNarrow ? 1 : 2)
        let playsUnit = AppearancePreferences.localized("rep.", locale: locale)

        return VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, album in
                    let rank = albumRanks[album.id] ?? (index + 1)
                    let value = sortMetric == .minutes ? album.listenedMs : Int64(album.plays)
                    let fraction = max(0.04, min(1.0, Double(value) / Double(maxValue)))
                    let mins = Int(max(Int64(0), album.listenedMs) / 60_000)
                    let metricText = sortMetric == .minutes
                        ? "\(RecapStoryFormat.integer(mins)) min"
                        : "\(RecapStoryFormat.integer(album.plays)) \(playsUnit)"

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

            if filteredAlbums.count > page.count {
                loadMoreButton(remaining: filteredAlbums.count - page.count)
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
                    Text(verbatim: title)
                        .appFont(.footnote.weight(.semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(verbatim: subtitle)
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
            .accessibilityHint(
                Text(verbatim: String(
                    format: AppearancePreferences.localized("Muestra hasta 50 elementos más de los %lld restantes", locale: locale),
                    remaining
                ))
            )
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

    private func reloadRanking(for request: ReloadKey) async {
        guard request != lastRankingKey else { return }
        let period = request.period
        let byMinutes = request.byMinutes
        let language = locale
        let result = await RecapRepository.ranking(library: library, period: period, byMinutes: byMinutes)
        guard !Task.isCancelled else { return }

        let computedOptions = await Task.detached(priority: .userInitiated) {
            SongFilterOptions(songs: result.songs.map { SongFilterOptions.Song(record: $0.song) }, locale: language)
        }.value
        guard !Task.isCancelled else { return }

        lastRankingKey = request
        ranking = result
        rankingRevision &+= 1
        hasRanking = true
        filterOptions = computedOptions
    }

    private func rebuildFilteredData(for request: FilterKey) async {
        guard request != lastFilterKey else { return }
        let currentRanking = ranking
        let currentFilter = request.filterState
        let downloadsMap = library.downloads
        let limit = request.visibleLimit
        let stats = await library.fetchListeningStatsBySong()
        guard !Task.isCancelled else { return }

        let computed = await Task.detached(priority: .userInitiated) {
            () -> ([MostPlayedSong], [SongTableRowItem], [MostPlayedArtist], [String: Int], [MostPlayedAlbum], [String: Int]) in
            var songRankById: [String: Int] = [:]
            songRankById.reserveCapacity(currentRanking.songs.count)
            for (index, item) in currentRanking.songs.enumerated() {
                songRankById[item.id] = index + 1
            }

            let songs = CollectionFilterEngine.apply(
                items: currentRanking.songs,
                state: currentFilter,
                title: { $0.song.title },
                artists: { $0.song.artists.isEmpty ? [$0.song.artist] : $0.song.artists },
                album: { $0.song.album },
                isDownloaded: { item in
                    item.song.isLocal
                        || item.song.offlineReady
                        || downloadsMap[item.song.id]?.downloadState == .ready
                },
                addedAt: { $0.song.addedAt },
                stableId: \.id,
                record: { $0.song },
                duration: { Double($0.song.duration) },
                stats: stats
            )

            let rows = songs.prefix(limit).enumerated().map { index, item in
                let rank = songRankById[item.id] ?? (index + 1)
                return SongTableRowItem(
                    record: item.song,
                    number: rank,
                    downloads: downloadsMap,
                    stats: SongListeningStats(plays: item.plays, listenedMs: item.listenedMs),
                    genre: LibraryQuery.genres(for: item.song).first
                )
            }

            let trimmedQuery = currentFilter.query.trimmingCharacters(in: .whitespacesAndNewlines)
            var aRanks: [String: Int] = [:]
            aRanks.reserveCapacity(currentRanking.artists.count)
            for (index, artist) in currentRanking.artists.enumerated() {
                aRanks[artist.id] = index + 1
            }
            let artists = trimmedQuery.isEmpty
                ? currentRanking.artists
                : currentRanking.artists.filter { $0.name.containsFolded(trimmedQuery) }

            var alRanks: [String: Int] = [:]
            alRanks.reserveCapacity(currentRanking.albums.count)
            for (index, album) in currentRanking.albums.enumerated() {
                alRanks[album.id] = index + 1
            }
            let albums = trimmedQuery.isEmpty
                ? currentRanking.albums
                : currentRanking.albums.filter { $0.title.containsFolded(trimmedQuery) || $0.artist.containsFolded(trimmedQuery) }

            return (songs, rows, artists, aRanks, albums, alRanks)
        }.value

        guard !Task.isCancelled else { return }
        lastFilterKey = request
        filterStats = stats
        hasFilteredData = true
        filteredSongs = computed.0
        visibleSongRows = computed.1
        filteredArtists = computed.2
        artistRanks = computed.3
        filteredAlbums = computed.4
        albumRanks = computed.5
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
            pendingDownloadCount = pending.count
            showDownloadConfirmation = true
        } else {
            downloads.enqueue(songIds: pending.map(\.id))
        }
    }
}
