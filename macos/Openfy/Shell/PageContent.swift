import SwiftUI

/// Single routing switch for every `SidebarItem` and `MacRoute`.
/// In C1 part 1, each case renders a `PageHeader` with the real title and an empty neutral slot
/// so C1 part 2 can drop each concrete page straight into its case.
struct PageContent: View {
    let navigation: MacNavigation

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.locale) private var locale

    var body: some View {
        Group {
            if let route = navigation.path.last {
                routeView(for: route)
            } else {
                sectionView(for: navigation.section)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.openfyOpenSongDetail, { target in
            navigation.open(.detail(target))
        })
    }

    @ViewBuilder
    private func sectionView(for item: SidebarItem) -> some View {
        switch item {
        case .home:
            ShellPageSlot(title: AppearancePreferences.localized("Inicio", locale: locale))
        case .search:
            ShellPageSlot(title: AppearancePreferences.localized("Buscar", locale: locale))
        case .library:
            ShellPageSlot(title: AppearancePreferences.localized("Tu biblioteca", locale: locale))
        case .downloads:
            ShellPageSlot(title: AppearancePreferences.localized("Descargas", locale: locale))
        case .favorites:
            ShellPageSlot(title: AppearancePreferences.localized("Tus favoritas", locale: locale))
        case .mostPlayed:
            ShellPageSlot(title: AppearancePreferences.localized("Más reproducidas", locale: locale))
        case let .playlist(id):
            ShellPageSlot(title: playlistTitle(id: id))
        }
    }

    @ViewBuilder
    private func routeView(for route: MacRoute) -> some View {
        switch route {
        case let .detail(target):
            switch target {
            case let .album(_, title):
                ShellPageSlot(title: title)
            case let .artist(_, name):
                ShellPageSlot(title: name)
            }
        case let .playlist(id):
            ShellPageSlot(title: playlistTitle(id: id))
        case let .localAlbum(_, title):
            ShellPageSlot(title: title)
        case let .localArtist(name):
            ShellPageSlot(title: name)
        case .mostPlayed:
            ShellPageSlot(title: AppearancePreferences.localized("Más reproducidas", locale: locale))
        case .history:
            ShellPageSlot(title: AppearancePreferences.localized("Historial", locale: locale))
        }
    }

    private func playlistTitle(id: String) -> String {
        library.playlists.first(where: { $0.id == id })?.name
            ?? AppearancePreferences.localized("Playlist", locale: locale)
    }
}

/// Neutral empty page host used until concrete page implementations replace each case in `PageContent`.
private struct ShellPageSlot: View {
    let title: String

    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.openfyShellBottomInset) private var bottomInset

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                PageHeader(title: title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide)
            .padding(.top, isNarrow ? ShellMetrics.pageTopPaddingCompact : ShellMetrics.pageTopPaddingWide)
            .padding(.bottom, bottomInset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
