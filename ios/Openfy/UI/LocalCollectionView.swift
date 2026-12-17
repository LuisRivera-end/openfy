import SwiftUI

/// Local detail view for a grouped album or artist from the user's library.
struct LocalCollectionView: View {
    let kind: LocalCollectionGroup.Kind
    let title: String

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var songs: [SongRecord] {
        library.songs.filter { song in
            switch kind {
            case .album:
                let albumName = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (albumName.isEmpty ? "Sin álbum" : albumName) == title
            case .artist:
                return LibraryQuery.artistKey(LibraryQuery.primaryArtist(song)) == LibraryQuery.artistKey(title)
            }
        }
    }

    private var artwork: String? {
        songs.compactMap(\.artwork).first(where: { !$0.isEmpty })
    }

    private var subtitle: String {
        let label = kind == .album ? "Álbum" : "Artista"
        return "\(label) · \(songCountText(songs.count))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    ArtworkView(
                        source: artwork,
                        resolution: .large,
                        cornerRadius: kind == .artist ? 0 : colors.radii.card,
                        isCircular: kind == .artist
                    )
                    .frame(width: 176, height: 176)
                    .padding(.top, Theme.Spacing.sm)

                    VStack(spacing: Theme.Spacing.xxs) {
                        Text(title)
                            .font(Theme.Typography.screenTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text(subtitle)
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, Theme.Spacing.md)

                    LibraryBatchDownloadButton(songs: songs)
                    LibraryPlaybackActions(
                        songs: songs,
                        context: title,
                        playHint: "Reproduce todas las canciones"
                    )
                    .padding(.horizontal, Theme.Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, Theme.Spacing.md)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if songs.isEmpty {
                Section {
                    Text("No hay canciones en esta colección.")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(Theme.Spacing.xl)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(songs) { song in
                        LibrarySongRow(record: song, songs: songs, context: title)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(colors.line)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }
}
