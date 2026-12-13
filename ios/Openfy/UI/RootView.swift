import SwiftUI

/// Root tab shell hosting Search, Library, Downloads, and Settings, each with detail navigation and a persistent mini player.
struct RootView: View {
    enum Tab: Hashable {
        case home
        case search
        case library
        case downloads
        case settings
    }

    let makeDetail: @MainActor (DetailModel.Target) -> DetailModel
    let libraryWarning: String?

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var selectedTab: Tab = .home
    @State private var isPlayerPresented = false
    @State private var isLibraryWarningPresented = false

    init(
        makeDetail: @escaping @MainActor (DetailModel.Target) -> DetailModel,
        libraryWarning: String? = nil
    ) {
        self.makeDetail = makeDetail
        self.libraryWarning = libraryWarning
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            tabStack {
                HomeView(onOpenSearch: { selectedTab = .search })
            }
            .tabItem {
                Label("Inicio", systemImage: "house")
            }
            .tag(Tab.home)

            tabStack {
                SearchView()
            }
            .tabItem {
                Label("Buscar", systemImage: "magnifyingglass")
            }
            .tag(Tab.search)

            tabStack {
                LibraryView()
            }
            .tabItem {
                Label("Biblioteca", systemImage: "books.vertical")
            }
            .tag(Tab.library)

            tabStack {
                DownloadsView()
            }
            .tabItem {
                Label("Descargas", systemImage: "arrow.down.circle")
            }
            .tag(Tab.downloads)

            tabStack {
                SettingsView(onOpenSearch: { selectedTab = .search })
            }
            .tabItem {
                Label("Ajustes", systemImage: "gearshape")
            }
            .tag(Tab.settings)
        }
        .sheet(isPresented: $isPlayerPresented) {
            PlayerView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(colors.bg)
                .preferredColorScheme(themeStore.preferredColorScheme)
                .tint(colors.accentText)
        }
        .onChange(of: playback.current == nil) { _, isEmpty in
            if isEmpty {
                isPlayerPresented = false
            }
        }
        .onAppear {
            if libraryWarning != nil {
                isLibraryWarningPresented = true
            }
        }
        .alert("Biblioteca temporal", isPresented: $isLibraryWarningPresented) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(libraryWarning ?? "")
        }
        .tint(colors.accentText)
    }

    @ViewBuilder
    private func tabStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: DetailModel.Target.self) { target in
                    DetailView(model: makeDetail(target))
                }
        }
        .toolbarBackground(
            colors.tabBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .tabBar
        )
        .toolbarBackground(.visible, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if playback.current != nil {
                MiniPlayerView {
                    isPlayerPresented = true
                }
            }
        }
    }
}
