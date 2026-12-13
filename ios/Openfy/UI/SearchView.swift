import SwiftUI

/// Primary catalog search screen for songs, artists, and albums.
struct SearchView: View {
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currentKindIsEmpty: Bool {
        switch search.kind {
        case .songs: return search.songs.isEmpty
        case .artists: return search.artists.isEmpty
        case .albums: return search.albums.isEmpty
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Tipo de resultado", selection: $search.kind) {
                ForEach(SearchModel.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .background(colors.bg)

            OpenfyDivider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Buscar")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .searchable(
            text: $search.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Canciones, artistas o álbumes"
        )
        .onSubmit(of: .search) {
            search.submit()
        }
    }

    @ViewBuilder
    private var content: some View {
        if search.submittedQuery.isEmpty && !search.isLoading && search.errorMessage == nil {
            initialEmptyState
        } else if search.isLoading && currentKindIsEmpty {
            loadingState
        } else if let error = search.errorMessage, currentKindIsEmpty {
            errorState(message: error)
        } else if search.isEmptyResult {
            noResultsState
        } else {
            resultsList
        }
    }

    private var initialEmptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Busca tu música")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Busca canciones, artistas o álbumes")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
    }

    private var loadingState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            ProgressView()
                .tint(colors.accent)
            Text("Buscando…")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
        }
        .padding(Theme.Spacing.xl)
    }

    private func errorState(message: String) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(message)
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Button("Reintentar") {
                search.retry()
            }
            .buttonStyle(AccentPillButtonStyle())
        }
        .padding(Theme.Spacing.xl)
    }

    private var noResultsState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "music.note.list")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("No hay resultados para «\(search.submittedQuery)»")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro título, artista o álbum.")
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.Spacing.xl)
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                switch search.kind {
                case .songs:
                    songResults
                case .artists:
                    artistResults
                case .albums:
                    albumResults
                }

                paginationFooter
            }
            .padding(.bottom, Theme.Spacing.md)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var songResults: some View {
        ForEach(Array(search.songs.enumerated()), id: \.element.videoId) { index, song in
            SongRowView(
                song: song,
                isCurrent: playback.current?.songId == SongRecord.youtubeId(song.videoId),
                isPlaying: playback.status == .playing || playback.status == .loading
            ) {
                recents.record(RecentContext(kind: .song, id: SongRecord.youtubeId(song.videoId), title: song.title, subtitle: song.artists.joined(separator: ", "), artwork: song.artwork))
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

    private var artistResults: some View {
        ForEach(Array(search.artists.enumerated()), id: \.element.id) { index, artist in
            NavigationLink(value: DetailModel.Target.artist(id: artist.id, name: artist.name)) {
                HStack(spacing: Theme.Spacing.sm) {
                    ArtworkView(
                        source: artist.artwork,
                        resolution: .sized(Theme.Size.rowArtwork),
                        isCircular: true
                    )
                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                    Text(artist.name)
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: Theme.Spacing.xs)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(artist.name)
            .accessibilityHint("Abre el perfil del artista")
            .onAppear {
                if index == search.artists.count - 1 && search.canLoadMore {
                    search.loadMore()
                }
            }

            rowDivider
        }
    }

    private var albumResults: some View {
        ForEach(Array(search.albums.enumerated()), id: \.element.id) { index, album in
            let metadata = albumMetadata(album)

            NavigationLink(value: DetailModel.Target.album(id: album.id, title: album.title)) {
                HStack(spacing: Theme.Spacing.sm) {
                    ArtworkView(
                        source: album.artwork,
                        resolution: .sized(Theme.Size.rowArtwork),
                        cornerRadius: colors.radii.art
                    )
                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text(album.title)
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.text)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if !metadata.isEmpty {
                            Text(metadata)
                                .font(Theme.Typography.rowSubtitle)
                                .foregroundStyle(colors.textMuted)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }

                    Spacer(minLength: Theme.Spacing.xs)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.textMuted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(metadata.isEmpty ? album.title : "\(album.title), \(metadata)")
            .accessibilityHint("Abre el álbum")
            .onAppear {
                if index == search.albums.count - 1 && search.canLoadMore {
                    search.loadMore()
                }
            }

            rowDivider
        }
    }

    @ViewBuilder
    private var paginationFooter: some View {
        if search.isLoading {
            HStack(spacing: Theme.Spacing.xs) {
                ProgressView()
                    .tint(colors.accent)
                Text("Cargando más…")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
            }
            .padding(Theme.Spacing.md)
        } else if let error = search.errorMessage {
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
            .padding(Theme.Spacing.md)
        }
    }

    private var rowDivider: some View {
        OpenfyDivider(leadingInset: Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
    }

    private func albumMetadata(_ album: YouTubeAlbum) -> String {
        [album.artistLine, album.year.map(String.init)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}
