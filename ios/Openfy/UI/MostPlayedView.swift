import SwiftUI

/// Listening history ranking screen ("Más reproducidas") backed by local SQLite `listening` rows.
struct MostPlayedView: View {
    private struct ReloadKey: Equatable {
        let period: ListeningPeriod
        let revision: Int
    }

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedPeriod: ListeningPeriod = .thirtyDays
    @State private var totals: ListeningTotals = .zero
    @State private var rankedSongs: [MostPlayedSong] = []
    @State private var topArtists: [MostPlayedArtist] = []
    @State private var playlistSheetTarget: SongActionTarget?
    @State private var errorMessage: String?

    private var maxPlays: Int {
        max(1, rankedSongs.map(\.plays).max() ?? 1)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                periodPicker

                summaryCard

                if rankedSongs.isEmpty {
                    emptyStateView
                } else {
                    rankingActions
                    songsRankingSection

                    if !topArtists.isEmpty {
                        topArtistsSection
                    }
                }
            }
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Más reproducidas")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .task(id: ReloadKey(period: selectedPeriod, revision: library.listeningRevision)) {
            await reloadData()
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

    private var rankingActions: some View {
        let tracks = rankedSongs.compactMap(\.song.track)
        return HStack(spacing: Theme.Spacing.md) {
            Button {
                playback.playShuffled(tracks, context: "Más reproducidas")
            } label: {
                Label("Aleatorio", systemImage: "shuffle")
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            }
            .disabled(tracks.isEmpty)
            .accessibilityLabel("Aleatorio")
            LibraryBatchDownloadButton(songs: rankedSongs.map(\.song))
            Spacer(minLength: 0)
            Button {
                playback.play(tracks, startAt: 0, context: "Más reproducidas")
            } label: {
                Label("Reproducir", systemImage: "play.fill")
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(tracks.isEmpty)
            .accessibilityLabel("Reproducir")
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(colors.accentText)
        .padding(.horizontal, Theme.Spacing.md)
    }

    @ViewBuilder
    private var periodPicker: some View {
        if colors.usesSystemGlass {
            Picker("Período", selection: $selectedPeriod) {
                ForEach(ListeningPeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, Theme.Spacing.md)
        } else if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(ListeningPeriod.allCases) { period in
                        let isSelected = selectedPeriod == period
                        Button {
                            selectedPeriod = period
                        } label: {
                            periodChipLabel(title: period.title, isSelected: isSelected, compact: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        } else {
            HStack(spacing: Theme.Spacing.xxs) {
                ForEach(ListeningPeriod.allCases) { period in
                    let isSelected = selectedPeriod == period
                    Button {
                        selectedPeriod = period
                    } label: {
                        periodChipLabel(title: period.title, isSelected: isSelected, compact: true)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    @ViewBuilder
    private func periodChipLabel(title: String, isSelected: Bool, compact: Bool) -> some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let chipRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let textColor: Color = {
            if !isSelected { return colors.text }
            if isClay { return colors.accentText }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        let label = Text(title)
            .font(Theme.Typography.rowSubtitle.weight(isSelected ? .semibold : .medium))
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
            label.background(Capsule().fill(colors.accent))
        } else {
            label.openfySurface(.control, cornerRadius: chipRadius)
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 0) {
            VStack(spacing: Theme.Spacing.xxs) {
                Text("\(totals.minutes)")
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(colors.text)
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)

                Text("minutos escuchados")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(totals.minutes) minutos escuchados")

            Rectangle()
                .fill(colors.line)
                .frame(width: 1, height: 36)
                .accessibilityHidden(true)

            VStack(spacing: Theme.Spacing.xxs) {
                Text("\(totals.plays)")
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(colors.text)
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)

                Text("reproducciones")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(totals.plays) reproducciones")
        }
        .padding(.vertical, Theme.Spacing.md)
        .padding(.horizontal, Theme.Spacing.sm)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var emptyStateView: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "chart.bar")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Sin escuchas en este período")
                .font(Theme.Typography.sectionTitle)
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

    private var songsRankingSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Canciones más escuchadas")
                    .font(Theme.Typography.sectionTitle)
                    .foregroundStyle(colors.text)

                Spacer(minLength: Theme.Spacing.xs)

                Text("Reprod.")
                    .font(Theme.Typography.caption.weight(.semibold))
                    .foregroundStyle(colors.textMuted)
            }
            .padding(.horizontal, Theme.Spacing.md)

            VStack(spacing: 0) {
                ForEach(Array(rankedSongs.enumerated()), id: \.element.id) { index, item in
                    rankedSongRow(item: item, rank: index + 1)

                    if index < rankedSongs.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 28 + Theme.Spacing.sm + Theme.Size.rowArtwork + Theme.Spacing.sm)
                    }
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    private func rankedSongRow(item: MostPlayedSong, rank: Int) -> some View {
        let isCurrent = playback.current?.songId == item.song.id
        let fraction = max(0.04, min(1.0, Double(item.plays) / Double(maxPlays)))
        let target = SongActionTarget.record(item.song)

        return Button {
            playRanked(startingAt: item)
        } label: {
            VStack(spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("\(rank)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(isCurrent ? colors.accentText : colors.textMuted)
                        .frame(width: 28, alignment: .center)

                    ArtworkView(
                        source: item.song.artwork,
                        resolution: .sized(Theme.Size.rowArtwork),
                        cornerRadius: colors.radii.art
                    )
                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(item.song.title)
                            .font(isCurrent ? Theme.Typography.rowTitle.weight(.semibold) : Theme.Typography.rowTitle)
                            .foregroundStyle(isCurrent ? colors.accentText : colors.text)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if !target.artistLine.isEmpty {
                            Text(target.artistLine)
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(colors.textMuted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .layoutPriority(1)

                    Spacer(minLength: Theme.Spacing.xs)

                    Text("\(item.plays)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isCurrent ? colors.accentText : colors.textMuted)
                        .fixedSize()
                }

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
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(rank). \(item.song.title), \(target.artistLine), \(item.plays) reproducciones")
        .accessibilityHint("Reproduce desde esta canción")
        .contextMenu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: { playlistSheetTarget = target },
                onError: { errorMessage = $0 }
            )
        }
    }

    private var topArtistsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Artistas más escuchados")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .padding(.horizontal, Theme.Spacing.md)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    ForEach(Array(topArtists.enumerated()), id: \.element.id) { index, artist in
                        artistCardLink(artist: artist, rank: index + 1)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
    }

    @ViewBuilder
    private func artistCardLink(artist: MostPlayedArtist, rank: Int) -> some View {
        if let artistId = artist.artistId, !artistId.isEmpty {
            NavigationLink(value: DetailModel.Target.artist(id: artistId, name: artist.name)) {
                artistCard(artist: artist, rank: rank)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                LocalCollectionView(kind: .artist, title: artist.name)
            } label: {
                artistCard(artist: artist, rank: rank)
            }
            .buttonStyle(.plain)
        }
    }

    private func artistCard(artist: MostPlayedArtist, rank: Int) -> some View {
        VStack(spacing: Theme.Spacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                ArtworkView(
                    source: artist.artwork,
                    resolution: .sized(88),
                    cornerRadius: 0,
                    isCircular: true
                )
                .frame(width: 88, height: 88)

                Text("\(rank)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(colors.onAccent)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(colors.accent))
                    .overlay(
                        Circle()
                            .strokeBorder(colors.bg, lineWidth: 2)
                    )
                    .accessibilityHidden(true)
            }

            Text(artist.name)
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .frame(width: 104)

            Text("\(artist.plays) reproducciones")
                .font(Theme.Typography.caption.monospacedDigit())
                .foregroundStyle(colors.textMuted)
                .lineLimit(1)
                .frame(width: 104)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Puesto \(rank). \(artist.name), \(artist.plays) reproducciones")
        .accessibilityHint("Abre las canciones del artista")
    }

    private func reloadData() async {
        let cutoff = selectedPeriod.cutoffDay()
        let snapshot = await library.mostPlayedSnapshot(since: cutoff, songLimit: 50, artistLimit: 10)
        guard !Task.isCancelled else { return }
        totals = snapshot.totals
        rankedSongs = snapshot.songs
        topArtists = snapshot.artists
    }

    private func playRanked(startingAt item: MostPlayedSong) {
        let tracks = rankedSongs.compactMap(\.song.track)
        guard let index = tracks.firstIndex(where: { $0.songId == item.song.id }) else { return }
        playback.play(tracks, startAt: index, context: "Más reproducidas")
    }
}
