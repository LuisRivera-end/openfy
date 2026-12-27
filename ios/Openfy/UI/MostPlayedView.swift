import SwiftUI

/// Listening history ranking screen ("Más reproducidas") backed by `RecapRepository`,
/// with period filters (7 días, 30 días, Este año, Todo), minutes/plays totals,
/// facets (Canciones, Artistas, Álbumes), sort by plays or minutes, "Cargar 50 más"
/// pagination, and entry/progress for the annual Recap story.
struct MostPlayedView: View {
    private enum RankingFacet: String, CaseIterable, Identifiable {
        case songs
        case artists
        case albums

        var id: String { rawValue }

        var title: String {
            switch self {
            case .songs: return "Canciones"
            case .artists: return "Artistas"
            case .albums: return "Álbumes"
            }
        }
    }

    private enum RankingSort: String, CaseIterable, Identifiable {
        case plays
        case minutes

        var id: String { rawValue }

        var title: String {
            switch self {
            case .plays: return "Reproducciones"
            case .minutes: return "Minutos"
            }
        }

        var columnHeader: String {
            switch self {
            case .plays: return "Reprod."
            case .minutes: return "Minutos"
            }
        }
    }

    private struct ReloadKey: Equatable {
        let period: ListeningPeriod
        let byMinutes: Bool
        let revision: Int
    }

    private static let pageSize = 50

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedPeriod: ListeningPeriod = .thirtyDays
    @State private var selectedFacet: RankingFacet = .songs
    @State private var sortMetric: RankingSort = .plays
    @State private var visibleLimit: Int = MostPlayedView.pageSize
    @State private var loadedPeriod: ListeningPeriod?
    @State private var ranking: RecapRanking = .empty
    @State private var annualRecap: RecapAnnual?
    @State private var presentedRecap: RecapSummary?
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var showFilterSheet = false
    @State private var showOptionsSheet = false
    @State private var showDownloadConfirmation = false
    @State private var playlistSheetTarget: SongActionTarget?
    @State private var errorMessage: String?

    private var filteredRankedSongs: [MostPlayedSong] {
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
        return ranking.albums.filter {
            $0.title.containsFolded(query)
                || $0.artist.containsFolded(query)
        }
    }

    private var headerArtwork: OpenfyArtworkKind {
        var unique: [String] = []
        var seen = Set<String>()
        for item in ranking.songs {
            if let art = item.song.artwork, !art.isEmpty, seen.insert(art).inserted {
                unique.append(art)
                if unique.count == 4 { break }
            }
        }
        if unique.count < 4 {
            for album in ranking.albums {
                if let art = album.artwork, !art.isEmpty, seen.insert(art).inserted {
                    unique.append(art)
                    if unique.count == 4 { break }
                }
            }
        }
        return unique.isEmpty ? .symbol("chart.bar.fill") : .mosaic(unique)
    }

    private var downloadableSongs: [SongRecord] {
        CollectionRules.downloadableSongs(ranking.songs.map(\.song), downloads: library.downloads)
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: ranking.songs.map(\.song.id),
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: false
        )
    }

    private var isRankingPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return ranking.songs.contains(where: { $0.song.id == currentId })
    }

    private var headerMeta: String {
        switch selectedFacet {
        case .songs:
            return "\(selectedPeriod.title) · \(songCountText(ranking.songs.count))"
        case .artists:
            let count = ranking.artists.count
            return "\(selectedPeriod.title) · \(count) \(count == 1 ? "artista" : "artistas")"
        case .albums:
            let count = ranking.albums.count
            return "\(selectedPeriod.title) · \(count) \(count == 1 ? "álbum" : "álbumes")"
        }
    }

    private var activeFilteredCount: Int? {
        switch selectedFacet {
        case .songs:
            return filterState.isFilteringOrSearching ? filteredRankedSongs.count : nil
        case .artists:
            return filterState.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : filteredArtists.count
        case .albums:
            return filterState.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : filteredAlbums.count
        }
    }

    private var hasAnyHistoryInPeriod: Bool {
        !ranking.songs.isEmpty || !ranking.artists.isEmpty || !ranking.albums.isEmpty
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("mostPlayed")
        let visibleSongs = filteredRankedSongs
        let visibleArtists = filteredArtists
        let visibleAlbums = filteredAlbums

        SongList {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                compactHeader

                periodPicker

                recapBannerSection

                summaryCard
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("openfy.ranking.loaded.\(loadedPeriod?.rawValue ?? "pending")")

                rankingActions(canPlay: !visibleSongs.isEmpty)

                facetAndSortControls
            }
            .padding(.bottom, Theme.Spacing.sm)

            if !hasAnyHistoryInPeriod {
                emptyStateView
            } else {
                activeFacetContent(
                    songs: visibleSongs,
                    artists: visibleArtists,
                    albums: visibleAlbums
                )
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(OpenfyScreenBackground())
        .aboveOpenfyDock()
        .navigationTitle("Más reproducidas")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(DetailNavigationBarChrome(
            colors: colors,
            isTransparentHero: false,
            isAlwaysDark: false,
            reduceTransparency: reduceTransparency
        ))
        .task(id: ReloadKey(
            period: selectedPeriod,
            byMinutes: sortMetric == .minutes,
            revision: library.listeningRevision
        )) {
            await reloadRanking()
        }
        .task(id: library.listeningRevision) {
            do {
                let result = try await RecapRepository.annual(library: library)
                guard !Task.isCancelled else { return }
                annualRecap = result
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = "No se pudo consultar el historial para tu Recap."
            }
        }
        .onChange(of: selectedPeriod) { _, _ in
            visibleLimit = Self.pageSize
        }
        .onChange(of: selectedFacet) { _, _ in
            visibleLimit = Self.pageSize
        }
        .onChange(of: sortMetric) { _, _ in
            visibleLimit = Self.pageSize
        }
        .fullScreenCover(item: $presentedRecap) { summary in
            RecapStoryView(summary: summary)
        }
        .remembersFilters($filterState, stats: $filterStats, key: "most-played")
        .sheet(isPresented: $showFilterSheet) {
            CollectionFilterSheet(
                state: $filterState,
                songs: ranking.songs.map { SongFilterOptions.Song(record: $0.song) }
            )
                .environment(\.openfyColors, colors)
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: "Más reproducidas",
                subtitle: headerMeta,
                artwork: headerArtwork,
                isCircularArtwork: false
            ),
            items: rankingMenuItems
        )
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
        .sheet(item: $playlistSheetTarget) { target in
            AddToPlaylistSheet(target: target)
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

    // MARK: - Header

    /// Title and a small mosaic side by side, so the ranking starts on the first screen.
    private var compactHeader: some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Más reproducidas")
                    .openfyFont(.headlineMedium)
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(headerMeta)
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            OpenfyArtwork(kind: headerArtwork, resolutionSize: 64, cornerRadius: colors.radii.art)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .padding(.top, Theme.Spacing.xs)
    }

    private func rankingActions(canPlay: Bool) -> some View {
        VStack(spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                IconCircleButton(
                    systemImage: "shuffle", accessibilityLabel: "Aleatorio", style: .subtle, size: 42
                ) {
                    playShuffled()
                }
                .disabled(!canPlay)

                CollectionDownloadButton(state: downloadState) { requestDownloadAll() }

                if canPlay {
                    IconCircleButton(
                        systemImage: "ellipsis", accessibilityLabel: "Opciones de la colección",
                        style: .subtle, size: 42
                    ) {
                        showOptionsSheet = true
                    }
                }

                Spacer(minLength: Theme.Spacing.sm)

                PlayingScope({ isRankingPlaying }) { isPlaying in
                    PlayCircleButton(isPlaying: isPlaying, size: 48) {
                        if isPlaying { playback.pause() } else { playVisible(startingAt: 0) }
                    }
                }
                .disabled(!canPlay)
            }

            CollectionSearchField(
                text: $filterState.query,
                hasActiveFilters: selectedFacet == .songs && filterState.hasActiveFilters,
                filteredCount: activeFilteredCount,
                onFilter: selectedFacet == .songs ? { showFilterSheet = true } : nil
            )
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    // MARK: - Options Menu

    private var rankingMenuItems: [OpenfySheetMenuItem] {
        let tracks = filteredRankedSongs.compactMap(\.song.track)
        var items: [OpenfySheetMenuItem] = []

        if !tracks.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "mostPlayed.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                playback.userPlayNext(tracks)
            })

            items.append(OpenfySheetMenuItem(
                id: "mostPlayed.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                playback.userAddToQueue(tracks)
            })
        }

        if let summary = annualRecap?.summary {
            items.append(OpenfySheetMenuItem(
                id: "mostPlayed.recap",
                title: "Tu resumen \(RecapStoryFormat.readySubject(for: summary.periodId))",
                systemImage: "sparkles"
            ) {
                presentedRecap = summary
            })
        }

        if !downloadableSongs.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "mostPlayed.download",
                title: "Descargar",
                subtitle: songCountText(downloadableSongs.count),
                systemImage: "arrow.down.to.line"
            ) {
                requestDownloadAll()
            })
        }

        return items
    }

    // MARK: - Period Picker

    @ViewBuilder
    private var periodPicker: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(ListeningPeriod.allCases) { period in
                        periodButton(for: period, compact: false)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        } else {
            HStack(spacing: Theme.Spacing.xxs) {
                ForEach(ListeningPeriod.allCases) { period in
                    periodButton(for: period, compact: true)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    private func periodButton(for period: ListeningPeriod, compact: Bool) -> some View {
        let isSelected = selectedPeriod == period
        return Button {
            selectedPeriod = period
        } label: {
            selectableChipLabel(title: period.title, isSelected: isSelected, compact: compact)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier("openfy.ranking.period.\(period.rawValue)")
    }

    @ViewBuilder
    private func selectableChipLabel(title: String, isSelected: Bool, compact: Bool) -> some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let chipRadius = colors.radii.control

        let textColor: Color = {
            if !isSelected { return colors.text }
            if isClay { return colors.accentText }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        let label = Text(title)
            .appFont(.rowSubtitle.weight(isSelected ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: !compact, vertical: false)
            .foregroundStyle(textColor)
            .padding(.horizontal, compact ? Theme.Spacing.xs : Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(maxWidth: compact ? .infinity : nil, minHeight: Theme.Size.minTouchTarget)

        if isSelected && isClay {
            label.openfySurface(.well, cornerRadius: chipRadius)
        } else if isSelected && isMinimal {
            label
                .background(RoundedRectangle(cornerRadius: chipRadius, style: .continuous).fill(colors.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                        .strokeBorder(colors.text, lineWidth: 1.5)
                )
        } else if isSelected {
            label.background(RoundedRectangle(cornerRadius: chipRadius, style: .continuous).fill(colors.accent))
        } else {
            label.openfySurface(.control, cornerRadius: chipRadius)
        }
    }

    // MARK: - Recap Entry & Progress

    @ViewBuilder
    private var recapBannerSection: some View {
        if let annual = annualRecap {
            if let summary = annual.summary {
                recapAvailableButton(summary: summary)
                    .padding(.horizontal, Theme.Spacing.md)
            } else {
                recapProgressBanner(annual: annual)
                    .padding(.horizontal, Theme.Spacing.md)
            }
        }
    }

    @ViewBuilder
    private func recapAvailableButton(summary: RecapSummary) -> some View {
        let subject = RecapStoryFormat.readySubject(for: summary.periodId)
        let title = "Tu resumen \(subject)"
        let subtitle = "\(RecapStoryFormat.minutes(summary.totals.listenedMs)) min escuchados"
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)

        Button {
            presentedRecap = summary
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "sparkles")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(colors.accentText)
                    .frame(width: 36, height: 36)
                    .background(
                        Circle().fill(colors.accentSoft.opacity(colors.style == .clay ? 0.22 : 0.18))
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    Text(subtitle)
                        .openfyFont(.bodySmall, monospacedDigits: true)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("Ver")
                    .openfyFont(.labelMedium)
                    .foregroundStyle(colors.style == .minimal ? colors.text : colors.onAccent)
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                            .fill(colors.style == .minimal ? colors.surface : colors.accent)
                    )
                    .overlay {
                        if colors.style == .minimal {
                            RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                                .strokeBorder(colors.text, lineWidth: 1)
                        }
                    }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: Theme.Size.minTouchTarget + 12)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .overlay {
                if colors.style != .clay {
                    shape.strokeBorder(
                        colors.style == .minimal ? colors.text.opacity(0.35) : colors.accent.opacity(0.55),
                        lineWidth: 1
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityHint("Abre la historia de tu resumen anual")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("openfy.recap.open")
    }

    private func recapProgressBanner(annual: RecapAnnual) -> some View {
        let primaryMessage = recapPrimaryProgressMessage(for: annual)
        let secondaryDetail = recapSecondaryProgressMessage(for: annual)
        let fraction = recapProgressFraction(for: annual)

        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)

                Text("Recap \(annual.year)")
                    .openfyFont(.labelLarge)
                    .foregroundStyle(colors.text)
            }

            Text(primaryMessage)
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)

            if let secondaryDetail {
                Text(secondaryDetail)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colors.line)
                        .frame(height: 4)

                    Capsule()
                        .fill(colors.accent)
                        .frame(width: max(6, proxy.size.width * fraction), height: 4)
                }
            }
            .frame(height: 4)
            .padding(.top, 2)
            .accessibilityHidden(true)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
        .accessibilityIdentifier("openfy.mostPlayed.recapProgress")
        .accessibilityElement(children: .combine)
    }

    private func recapPrimaryProgressMessage(for annual: RecapAnnual) -> String {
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

    private func recapSecondaryProgressMessage(for annual: RecapAnnual) -> String? {
        var extra: [String] = []
        if annual.remainingMinutes > 0 {
            if annual.remainingDays > 0 {
                extra.append("\(annual.remainingDays) \(annual.remainingDays == 1 ? "día activo" : "días activos")")
            }
            if annual.remainingTracks > 0 {
                extra.append("\(annual.remainingTracks) \(annual.remainingTracks == 1 ? "canción distinta" : "canciones distintas")")
            }
        } else if annual.remainingDays > 0, annual.remainingTracks > 0 {
            extra.append("\(annual.remainingTracks) \(annual.remainingTracks == 1 ? "canción distinta" : "canciones distintas")")
        }
        guard !extra.isEmpty else { return nil }
        return "También te faltan \(extra.joined(separator: " y "))."
    }

    private func recapProgressFraction(for annual: RecapAnnual) -> CGFloat {
        let minRatio = Double(max(0, 30 - annual.remainingMinutes)) / 30.0
        let dayRatio = Double(max(0, 3 - annual.remainingDays)) / 3.0
        let trackRatio = Double(max(0, 5 - annual.remainingTracks)) / 5.0
        let avg = (minRatio + dayRatio + trackRatio) / 3.0
        return CGFloat(min(1.0, max(0.04, avg)))
    }

    // MARK: - Totals Summary

    @ViewBuilder
    private var summaryCard: some View {
        let minutesText = RecapStoryFormat.integer(ranking.totals.minutes)
        let playsText = RecapStoryFormat.integer(ranking.totals.plays)

        if colors.style == .minimal {
            VStack(spacing: 0) {
                OpenfyDivider()
                HStack(spacing: 0) {
                    statColumn(value: minutesText, label: "minutos escuchados")
                    Rectangle()
                        .fill(colors.line)
                        .frame(width: 1, height: 36)
                        .accessibilityHidden(true)
                    statColumn(value: playsText, label: "reproducciones")
                }
                .padding(.vertical, Theme.Spacing.sm)
                OpenfyDivider()
            }
            .padding(.horizontal, Theme.Spacing.md)
        } else {
            HStack(spacing: 0) {
                statColumn(value: minutesText, label: "minutos escuchados")

                Rectangle()
                    .fill(colors.line)
                    .frame(width: 1, height: 36)
                    .accessibilityHidden(true)

                statColumn(value: playsText, label: "reproducciones")
            }
            .padding(.vertical, Theme.Spacing.sm)
            .padding(.horizontal, Theme.Spacing.sm)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: Theme.Spacing.xxs) {
            Text(value)
                .appFont(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(colors.text)
                .minimumScaleFactor(0.8)
                .lineLimit(1)

            Text(label)
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) \(label)")
    }

    // MARK: - Facets & Sort Controls

    private var facetAndSortControls: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(RankingFacet.allCases) { facet in
                        let isSelected = selectedFacet == facet
                        Button {
                            selectedFacet = facet
                        } label: {
                            selectableChipLabel(title: facet.title, isSelected: isSelected, compact: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                        .accessibilityIdentifier("openfy.mostPlayed.facet.\(facet.rawValue)")
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }

            HStack(spacing: Theme.Spacing.xs) {
                Text("Ordenar por")
                    .openfyFont(.labelMedium)
                    .foregroundStyle(colors.secondaryForeground)

                Spacer(minLength: Theme.Spacing.xs)

                HStack(spacing: Theme.Spacing.xxs) {
                    ForEach(RankingSort.allCases) { option in
                        let isSelected = sortMetric == option
                        Button {
                            sortMetric = option
                        } label: {
                            Text(option.title)
                                .openfyFont(.labelMedium)
                                .foregroundStyle(sortChipForeground(isSelected: isSelected))
                                .padding(.horizontal, Theme.Spacing.sm)
                                .frame(minHeight: Theme.Size.minTouchTarget)
                                .background(sortChipBackground(isSelected: isSelected))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                        .accessibilityIdentifier("openfy.mostPlayed.sort.\(option.rawValue)")
                    }
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    private func sortChipForeground(isSelected: Bool) -> Color {
        if !isSelected { return colors.secondaryForeground }
        if colors.style == .clay { return colors.accentText }
        if colors.style == .minimal { return colors.text }
        return colors.onAccent
    }

    @ViewBuilder
    private func sortChipBackground(isSelected: Bool) -> some View {
        let radius = colors.radii.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if isSelected && colors.style == .clay {
            Color.clear.openfySurface(.well, cornerRadius: radius)
        } else if isSelected && colors.style == .minimal {
            shape.fill(colors.surface)
                .overlay(shape.strokeBorder(colors.text, lineWidth: 1.5))
        } else if isSelected {
            shape.fill(colors.accent)
        } else {
            Color.clear.openfySurface(.control, cornerRadius: radius)
        }
    }

    // MARK: - Active Facet Content

    @ViewBuilder
    private func activeFacetContent(
        songs: [MostPlayedSong],
        artists: [MostPlayedArtist],
        albums: [MostPlayedAlbum]
    ) -> some View {
        switch selectedFacet {
        case .songs:
            if songs.isEmpty {
                DetailEmptyMatchesState {
                    filterState.reset()
                }
            } else {
                songsRankingSection(allSongs: songs)
            }

        case .artists:
            if artists.isEmpty {
                DetailEmptyMatchesState {
                    filterState.query = ""
                }
            } else {
                artistsRankingSection(allArtists: artists)
            }

        case .albums:
            if albums.isEmpty {
                DetailEmptyMatchesState {
                    filterState.query = ""
                }
            } else {
                albumsRankingSection(allAlbums: albums)
            }
        }
    }

    // MARK: - Songs Facet

    private func songsRankingSection(allSongs: [MostPlayedSong]) -> some View {
        let page = Array(allSongs.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.songs.map(songMetricValue).max() ?? 1)

        return Group {
            HStack(alignment: .firstTextBaseline) {
                Text("Canciones más escuchadas")
                    .appFont(.sectionTitle)
                    .foregroundStyle(colors.text)

                Spacer(minLength: Theme.Spacing.xs)

                Text(sortMetric.columnHeader)
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
            }
            .padding(.horizontal, Theme.Spacing.md)

            ForEach(Array(page.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 0) {
                    let rank = (ranking.songs.firstIndex(where: { $0.id == item.id }) ?? index) + 1
                    rankedSongRow(item: item, rank: rank, maxValue: maxValue)

                    if index < page.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 28 + Theme.Spacing.sm + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
                .background(colors.surface)
                .clipShape(UnevenRoundedRectangle(
                    topLeadingRadius: index == 0 ? colors.radii.card : 0,
                    bottomLeadingRadius: index == page.count - 1 ? colors.radii.card : 0,
                    bottomTrailingRadius: index == page.count - 1 ? colors.radii.card : 0,
                    topTrailingRadius: index == 0 ? colors.radii.card : 0
                ))
                .padding(.horizontal, Theme.Spacing.md)
            }

            if allSongs.count > page.count {
                loadMoreButton(remaining: allSongs.count - page.count)
            }
        }
    }

    private func songMetricValue(_ item: MostPlayedSong) -> Int64 {
        sortMetric == .minutes ? max(Int64(0), item.listenedMs) : Int64(max(0, item.plays))
    }

    private func rankedSongRow(item: MostPlayedSong, rank: Int, maxValue: Int64) -> some View {
        let isCurrent = playback.isCurrent(songId: item.song.id)
        let value = songMetricValue(item)
        let fraction = max(0.04, min(1.0, Double(value) / Double(max(Int64(1), maxValue))))
        let target = SongActionTarget.record(item.song)
        let isFavorite = library.favoriteIds.contains(item.song.id)
        let primaryMetricText = sortMetric == .minutes
            ? "\(RecapStoryFormat.integer(item.minutes)) min"
            : RecapStoryFormat.integer(item.plays)
        let spokenMetric = sortMetric == .minutes
            ? RecapStoryFormat.minutesText(item.minutes)
            : RecapStoryFormat.playsFullText(item.plays)

        return Button {
            playRanked(startingAt: item)
        } label: {
            VStack(spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("\(rank)")
                        .appFont(.headline.monospacedDigit())
                        .foregroundStyle(isCurrent ? colors.accentText : colors.secondaryForeground)
                        .frame(width: 28, alignment: .center)

                    ArtworkView(
                        source: item.song.artwork,
                        resolution: .sized(Theme.Size.rowArtwork),
                        cornerRadius: colors.radii.art
                    )
                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(item.song.title)
                            .appFont(.rowTitle.weight(isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if !target.artistLine.isEmpty {
                            Text(target.artistLine)
                                .appFont(.rowSubtitle)
                                .foregroundStyle(colors.secondaryForeground)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .layoutPriority(1)

                    Spacer(minLength: Theme.Spacing.xs)

                    Text(primaryMetricText)
                        .appFont(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isCurrent ? colors.accentText : colors.secondaryForeground)
                        .fixedSize()
                }

                metricProgressBar(fraction: fraction)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(rank). \(item.song.title), \(target.artistLine), \(spokenMetric)")
        .accessibilityHint("Reproduce desde esta canción")
        .accessibilityAction(named: "A la cola") {
            if let track = item.song.track {
                playback.userAddToQueue([track])
            }
        }
        .accessibilityAction(named: isFavorite ? "Quitar de favoritas" : "Añadir a favoritas") {
            do {
                try library.toggleFavorite(id: item.song.id)
            } catch {
                errorMessage = libraryErrorMessage(error)
            }
        }
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: { playlistSheetTarget = target },
                onError: { errorMessage = $0 }
            )
        }
        .modifier(SongSwipeActions(
            canEnqueue: item.song.track != nil, isFavorite: isFavorite,
            onEnqueue: { if let track = item.song.track { playback.userAddToQueue([track]) } },
            onToggleFavorite: {
                do { try library.toggleFavorite(id: item.song.id) }
                catch { errorMessage = libraryErrorMessage(error) }
            }
        ))
    }

    // MARK: - Artists Facet

    private func artistsRankingSection(allArtists: [MostPlayedArtist]) -> some View {
        let page = Array(allArtists.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.artists.map(artistMetricValue).max() ?? 1)

        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Artistas más escuchados")
                    .appFont(.sectionTitle)
                    .foregroundStyle(colors.text)

                Spacer(minLength: Theme.Spacing.xs)

                Text(sortMetric.columnHeader)
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
            }
            .padding(.horizontal, Theme.Spacing.md)

            VStack(spacing: 0) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, artist in
                    let rank = (ranking.artists.firstIndex(where: { $0.id == artist.id }) ?? index) + 1
                    artistRankingLink(artist: artist, rank: rank, maxValue: maxValue)

                    if index < page.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 28 + Theme.Spacing.sm + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .padding(.horizontal, Theme.Spacing.md)

            if allArtists.count > page.count {
                loadMoreButton(remaining: allArtists.count - page.count)
            }
        }
    }

    private func artistMetricValue(_ artist: MostPlayedArtist) -> Int64 {
        sortMetric == .minutes ? max(Int64(0), artist.listenedMs) : Int64(max(0, artist.plays))
    }

    @ViewBuilder
    private func artistRankingLink(artist: MostPlayedArtist, rank: Int, maxValue: Int64) -> some View {
        let row = rankedArtistRow(artist: artist, rank: rank, maxValue: maxValue)
        if let artistId = artist.artistId, !artistId.isEmpty {
            NavigationLink(value: DetailModel.Target.artist(id: artistId, name: artist.name)) {
                row
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                LocalCollectionView(kind: .artist, title: artist.name)
            } label: {
                row
            }
            .buttonStyle(.plain)
        }
    }

    private func rankedArtistRow(artist: MostPlayedArtist, rank: Int, maxValue: Int64) -> some View {
        let value = artistMetricValue(artist)
        let fraction = max(0.04, min(1.0, Double(value) / Double(max(Int64(1), maxValue))))
        let mins = minutesFloor(artist.listenedMs)
        let primaryText = sortMetric == .minutes
            ? "\(RecapStoryFormat.integer(mins)) min"
            : RecapStoryFormat.integer(artist.plays)
        let secondaryText = sortMetric == .minutes
            ? "\(RecapStoryFormat.integer(artist.plays)) rep."
            : "\(RecapStoryFormat.integer(mins)) min"

        return VStack(spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                Text("\(rank)")
                    .appFont(.headline.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: 28, alignment: .center)

                ArtworkView(
                    source: artist.artwork,
                    resolution: .sized(Theme.Size.rowArtwork),
                    cornerRadius: 0,
                    isCircular: true
                )
                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(artist.name)
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Text(secondaryText)
                        .appFont(.rowSubtitle.monospacedDigit())
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
                .layoutPriority(1)

                Spacer(minLength: Theme.Spacing.xs)

                Text(primaryText)
                    .appFont(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize()
            }

            metricProgressBar(fraction: fraction)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Puesto \(rank). \(artist.name), \(RecapStoryFormat.playsFullText(artist.plays)), \(RecapStoryFormat.minutesText(mins))")
        .accessibilityHint("Abre las canciones del artista")
    }

    // MARK: - Albums Facet

    private func albumsRankingSection(allAlbums: [MostPlayedAlbum]) -> some View {
        let page = Array(allAlbums.prefix(visibleLimit))
        let maxValue = max(Int64(1), ranking.albums.map(albumMetricValue).max() ?? 1)

        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Álbumes más escuchados")
                    .appFont(.sectionTitle)
                    .foregroundStyle(colors.text)

                Spacer(minLength: Theme.Spacing.xs)

                Text(sortMetric.columnHeader)
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
            }
            .padding(.horizontal, Theme.Spacing.md)

            VStack(spacing: 0) {
                ForEach(Array(page.enumerated()), id: \.element.id) { index, album in
                    let rank = (ranking.albums.firstIndex(where: { $0.id == album.id }) ?? index) + 1
                    albumRankingLink(album: album, rank: rank, maxValue: maxValue)

                    if index < page.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 28 + Theme.Spacing.sm + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .padding(.horizontal, Theme.Spacing.md)

            if allAlbums.count > page.count {
                loadMoreButton(remaining: allAlbums.count - page.count)
            }
        }
    }

    private func albumMetricValue(_ album: MostPlayedAlbum) -> Int64 {
        sortMetric == .minutes ? max(Int64(0), album.listenedMs) : Int64(max(0, album.plays))
    }

    @ViewBuilder
    private func albumRankingLink(album: MostPlayedAlbum, rank: Int, maxValue: Int64) -> some View {
        let row = rankedAlbumRow(album: album, rank: rank, maxValue: maxValue)
        if let albumId = album.albumId, !albumId.isEmpty {
            NavigationLink(value: DetailModel.Target.album(id: albumId, title: album.title)) {
                row
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                LocalCollectionView(kind: .album, title: album.title, albumArtist: album.artist)
            } label: {
                row
            }
            .buttonStyle(.plain)
        }
    }

    private func rankedAlbumRow(album: MostPlayedAlbum, rank: Int, maxValue: Int64) -> some View {
        let value = albumMetricValue(album)
        let fraction = max(0.04, min(1.0, Double(value) / Double(max(Int64(1), maxValue))))
        let mins = minutesFloor(album.listenedMs)
        let primaryText = sortMetric == .minutes
            ? "\(RecapStoryFormat.integer(mins)) min"
            : RecapStoryFormat.integer(album.plays)

        return VStack(spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                Text("\(rank)")
                    .appFont(.headline.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: 28, alignment: .center)

                ArtworkView(
                    source: album.artwork,
                    resolution: .sized(Theme.Size.rowArtwork),
                    cornerRadius: colors.radii.art
                )
                .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    Text(album.title)
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    if !album.artist.isEmpty {
                        Text(album.artist)
                            .appFont(.rowSubtitle)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: Theme.Spacing.xs)

                Text(primaryText)
                    .appFont(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize()
            }

            metricProgressBar(fraction: fraction)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Puesto \(rank). \(album.title), \(album.artist), \(RecapStoryFormat.playsFullText(album.plays)), \(RecapStoryFormat.minutesText(mins))")
        .accessibilityHint("Abre el álbum")
    }

    // MARK: - Shared Row Helpers & Pagination

    private func metricProgressBar(fraction: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(colors.line)
                    .frame(height: 3)

                Capsule()
                    .fill(colors.accent)
                    .frame(width: proxy.size.width * CGFloat(fraction), height: 3)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
            }
        }
        .frame(height: 3)
        .padding(.leading, 28 + Theme.Spacing.sm + Theme.Size.rowArtwork + Theme.Spacing.sm)
        .accessibilityHidden(true)
    }

    private func loadMoreButton(remaining: Int) -> some View {
        HStack {
            Spacer()
            OpenfyPill("Cargar 50 más", systemImage: "plus.circle", variant: .secondary) {
                visibleLimit += Self.pageSize
            }
            .accessibilityIdentifier("openfy.mostPlayed.loadMore")
            .accessibilityHint("Muestra hasta 50 elementos más de los \(remaining) restantes")
            Spacer()
        }
        .padding(.top, Theme.Spacing.xs)
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var emptyStateView: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "chart.bar")
                .font(.largeTitle)
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin escuchas en este período")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            if selectedPeriod != .all {
                Button("Ver todo") {
                    selectedPeriod = .all
                }
                .buttonStyle(AccentPillButtonStyle())
                .padding(.top, Theme.Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.xl)
    }

    private func minutesFloor(_ ms: Int64) -> Int {
        Int(max(Int64(0), ms) / 60_000)
    }

    // MARK: - Data & Playback Actions

    private func reloadRanking() async {
        let period = selectedPeriod
        let result = await RecapRepository.ranking(
            library: library,
            period: period,
            byMinutes: sortMetric == .minutes
        )
        guard !Task.isCancelled else { return }
        ranking = result
        loadedPeriod = period
    }

    private func playVisible(startingAt index: Int) {
        let visible = filteredRankedSongs
        guard visible.indices.contains(index) else { return }
        let tracks = visible.compactMap(\.song.track)
        let selected = visible[index]
        guard let trackIndex = tracks.firstIndex(where: { $0.songId == selected.song.id }) else { return }
        playback.play(tracks, startAt: trackIndex, context: "Más reproducidas")
    }

    private func playShuffled() {
        let tracks = filteredRankedSongs.compactMap(\.song.track)
        guard !tracks.isEmpty else { return }
        playback.playShuffled(tracks, context: "Más reproducidas")
    }

    private func playRanked(startingAt item: MostPlayedSong) {
        let tracks = filteredRankedSongs.compactMap(\.song.track)
        guard let index = tracks.firstIndex(where: { $0.songId == item.song.id }) else { return }
        playback.play(tracks, startAt: index, context: "Más reproducidas")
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
