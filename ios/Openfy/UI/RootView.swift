import SwiftUI

/// Root tab shell hosting Search, Library, Downloads, and Settings, each with detail navigation and a persistent mini player.
struct RootView: View {
    enum Tab: Hashable {
        // Phase 4 will add `.home` ("Inicio") as the first tab here.
        case search
        case library
        case downloads
        case settings
    }

    let makeDetail: @MainActor (DetailModel.Target) -> DetailModel
    let libraryWarning: String?

    @EnvironmentObject private var playback: PlaybackController
    @State private var selectedTab: Tab = .search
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
            // Phase 4 will add "Inicio" as the first tab before Buscar.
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
                SettingsView()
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
                .presentationBackground(Theme.Colors.background)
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
        .preferredColorScheme(.dark)
        .tint(Theme.Colors.accent)
    }

    @ViewBuilder
    private func tabStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: DetailModel.Target.self) { target in
                    DetailView(model: makeDetail(target))
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if playback.current != nil {
                MiniPlayerView {
                    isPlayerPresented = true
                }
            }
        }
    }
}
