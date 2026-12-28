import SwiftUI

/// Single routing host for every `SidebarItem` and `MacRoute`.
/// Keeps the active section's root and all pushed `MacPageEntry` views mounted in a `ZStack`
/// so going Back preserves scroll position, table selection, and loaded models without recreating views.
/// Non-visible stack entries receive `macPageVisible = false` and `scenePhase = .inactive` to stop
/// animations, video overlays, and polling, and are released immediately when popped from the stack.
struct PageContent: View {
    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    @Environment(\.scenePhase) private var scenePhase
    /// The last section that finished opening. It stays mounted, hidden, for the turn that builds the next one:
    /// taking one page down and building another together blocks the main thread for longer than either.
    @State private var settled: SidebarItem?

    /// The page that leaves, if any, and the one on screen.
    static func layers(settled: SidebarItem?, section: SidebarItem) -> [SidebarItem] {
        guard let settled, settled != section else { return [section] }
        return [settled, section]
    }

    var body: some View {
        let section = navigation.section
        let entries = navigation.stackEntries
        let rootVisible = entries.isEmpty

        ZStack(alignment: .topLeading) {
            ForEach(Self.layers(settled: settled, section: section), id: \.self) { item in
                sectionView(for: item)
                    .modifier(StackLayerVisibility(isVisible: rootVisible && item == section,
                                                   isLeaving: item != section, parentScenePhase: scenePhase))
            }

            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let isTop = index == entries.count - 1
                routeView(for: entry.route)
                    .id(entry.id)
                    .modifier(StackLayerVisibility(isVisible: isTop, parentScenePhase: scenePhase))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.openfyOpenSongDetail, navigation.openDetail)
        .task(id: section) {
            // Past the frames in which the new page fills its rows.
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            settled = section
        }
    }

    @ViewBuilder
    private func sectionView(for item: SidebarItem) -> some View {
        switch item {
        case .home:
            HomePage(navigation: navigation)
        case .search:
            SearchPage(navigation: navigation)
        case .library:
            LibraryPage(navigation: navigation)
        case .downloads:
            DownloadsPage(navigation: navigation)
        case .favorites:
            FavoritesPage()
        case .mostPlayed:
            MostPlayedPage(navigation: navigation)
        case let .playlist(id):
            PlaylistPage(playlistId: id, navigation: navigation)
        }
    }

    @ViewBuilder
    private func routeView(for route: MacRoute) -> some View {
        switch route {
        case let .detail(target):
            DetailPage(
                model: DetailModel(
                    target: target,
                    catalog: musicVideo.streamCatalog,
                    storedAlbum: { [library] albumId in
                        library.savedAlbum(id: albumId)?.detail
                    }
                ),
                navigation: navigation
            )
        case let .artistAllSongs(id, name):
            ArtistAllSongsPage(
                artistId: id,
                artistName: name,
                catalog: musicVideo.streamCatalog,
                navigation: navigation
            )
        case let .artistDiscography(id, name):
            ArtistDiscographyPage(
                artistId: id,
                artistName: name,
                catalog: musicVideo.streamCatalog,
                navigation: navigation
            )
        case let .playlist(id):
            PlaylistPage(playlistId: id, navigation: navigation)
        case let .localAlbum(artist, title):
            LocalCollectionPage(
                kind: .album,
                title: title,
                albumArtist: artist.isEmpty ? nil : artist
            )
        case let .localArtist(name):
            LocalCollectionPage(kind: .artist, title: name)
        case .mostPlayed:
            MostPlayedPage(navigation: navigation)
        case .history:
            HistoryPage(navigation: navigation)
        }
    }
}

/// Keeps inactive stack layers mounted for instant Back restoration while silencing
/// animations, motion artwork video, polling tasks, hit testing, and VoiceOver focus.
private struct StackLayerVisibility: ViewModifier {
    let isVisible: Bool
    /// About to be taken down: telling the page that it is hidden would redraw it while the next one is built.
    var isLeaving = false
    let parentScenePhase: ScenePhase

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
            .environment(\.macPageVisible, isVisible || isLeaving)
            .environment(\.scenePhase, isVisible || isLeaving ? parentScenePhase : .inactive)
            .zIndex(isVisible ? 1 : 0)
    }
}
