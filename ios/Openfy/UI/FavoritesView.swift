import SwiftUI

/// Dedicated live view for the user's favorite songs.
struct FavoritesView: View {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        List {
            Section {
                VStack(spacing: Theme.Spacing.md) {
                    ZStack {
                        Image(systemName: "heart.fill")
                            .font(.largeTitle)
                            .foregroundStyle(colors.accent)
                    }
                    .frame(width: 140, height: 140)
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .padding(.top, Theme.Spacing.sm)
                    .accessibilityHidden(true)

                    VStack(spacing: Theme.Spacing.xxs) {
                        Text("Tus favoritas")
                            .font(Theme.Typography.screenTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Playlist · \(songCountText(library.favorites.count))")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                    }

                    LibraryBatchDownloadButton(songs: library.favorites, favorites: true)
                    LibraryPlaybackActions(
                        songs: library.favorites,
                        context: "Tus favoritas",
                        playHint: "Reproduce tus canciones favoritas",
                        onBeforePlay: { recents.record(.favorites) }
                    )
                    .padding(.horizontal, Theme.Spacing.md)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, Theme.Spacing.md)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if library.favorites.isEmpty {
                Section {
                    VStack(spacing: Theme.Spacing.sm) {
                        Text("Aquí van las que más te gustan.")
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Toca el corazón de cualquier canción para guardarla aquí.")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.Spacing.xl)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(library.favorites) { song in
                        LibrarySongRow(
                            record: song,
                            songs: library.favorites,
                            context: "Tus favoritas",
                            onBeforePlay: { recents.record(.favorites) }
                        )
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
        .navigationTitle("Tus favoritas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
    }
}

/// Shared batch confirmation for favorites, library collections and listening history.
struct LibraryBatchDownloadButton: View {
    let songs: [SongRecord]
    var favorites = false

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @State private var confirm = false
    @State private var maintain = false

    private var pending: [String] {
        CollectionRules.downloadableSongs(songs, downloads: library.downloads).map(\.id)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Button {
                request(keep: false)
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3.weight(.semibold))
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                    .modifier(SecondaryActionCircleBackground())
            }
            .buttonStyle(.plain)
            .foregroundStyle(colors.accentText)
            .opacity(pending.isEmpty ? 0.5 : 1)
            .disabled(pending.isEmpty)
            .accessibilityLabel("Descargar")
            .accessibilityHint("Descarga las canciones que faltan en esta colección")

            if favorites {
                Toggle("Mantener descargadas", isOn: Binding(
                    get: { library.keepFavoritesDownloaded },
                    set: { enabled in
                        if enabled { request(keep: true) }
                        else { library.setKeepFavoritesDownloaded(false) }
                    }
                ))
                .tint(colors.accent)
                .frame(minHeight: Theme.Size.minTouchTarget)
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
        .alert("¿Descargar \(pending.count) canciones?", isPresented: $confirm) {
            Button("Cancelar", role: .cancel) {}
            Button("Descargar") { perform(keep: maintain) }
        }
    }

    private func request(keep: Bool) {
        if pending.count > 10 {
            maintain = keep
            confirm = true
        } else {
            perform(keep: keep)
        }
    }

    private func perform(keep: Bool) {
        if keep { library.setKeepFavoritesDownloaded(true) }
        else { downloads.enqueue(songIds: pending) }
    }
}
