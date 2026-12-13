import SwiftUI
import UIKit

/// Top-level tab destinations shared by the root shell.
enum OpenfyTab: Hashable {
    case home
    case search
    case library
    case downloads
    case settings
}

/// Root tab shell hosting Home, Library, Downloads, Settings, and Search,
/// adopting native Liquid Glass on iOS 26+ for Classic and Glass themes.
struct RootView: View {
    let makeDetail: @MainActor (DetailModel.Target) -> DetailModel
    let libraryWarning: String?

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTab: OpenfyTab = .home
    @State private var isPlayerPresented = false
    @State private var isLibraryWarningPresented = false
    @State private var isKeyboardVisible = false
    @Namespace private var playerTransitionNamespace

    init(
        makeDetail: @escaping @MainActor (DetailModel.Target) -> DetailModel,
        libraryWarning: String? = nil
    ) {
        self.makeDetail = makeDetail
        self.libraryWarning = libraryWarning
    }

    var body: some View {
        rootTabContainer
            .sheet(isPresented: $isPlayerPresented) {
                playerSheetContent
            }
            .onChange(of: playback.current == nil) { _, isEmpty in
                if isEmpty {
                    isPlayerPresented = false
                }
            }
            .onAppear {
                applyTabBarContrast()
                if libraryWarning != nil {
                    isLibraryWarningPresented = true
                }
            }
            .onChange(of: colors) { _, _ in
                applyTabBarContrast()
            }
            .onChange(of: reduceTransparency) { _, _ in
                applyTabBarContrast()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .alert("Biblioteca temporal", isPresented: $isLibraryWarningPresented) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(libraryWarning ?? "")
            }
            .tint(colors.accentText)
    }

    @ViewBuilder
    private var rootTabContainer: some View {
        if #available(iOS 26.0, *), colors.usesSystemGlass {
            liquidGlassTabView
        } else {
            legacyTabView
        }
    }

    // MARK: - iOS 26+ Liquid Glass Shell (Classic & Glass)

    @available(iOS 26.0, *)
    private var liquidGlassTabView: some View {
        TabView(selection: $selectedTab) {
            SwiftUI.Tab("Inicio", systemImage: "house", value: OpenfyTab.home) {
                navigationRoot {
                    HomeView(
                        onOpenSearch: { selectedTab = .search },
                        onOpenSettings: { selectedTab = .settings }
                    )
                }
            }

            SwiftUI.Tab("Biblioteca", systemImage: "books.vertical", value: OpenfyTab.library) {
                navigationRoot {
                    LibraryView()
                }
            }

            SwiftUI.Tab("Descargas", systemImage: "arrow.down.circle", value: OpenfyTab.downloads) {
                navigationRoot {
                    DownloadsView(onOpenSearch: { selectedTab = .search })
                }
            }

            SwiftUI.Tab("Ajustes", systemImage: "gearshape", value: OpenfyTab.settings) {
                navigationRoot {
                    SettingsView(onOpenSearch: { selectedTab = .search })
                }
            }

            SwiftUI.Tab("Buscar", systemImage: "magnifyingglass", value: OpenfyTab.search, role: .search) {
                navigationRoot {
                    SearchView()
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView(isSystemAccessory: true) {
                isPlayerPresented = true
            }
            .modifier(PlayerZoomSourceModifier(namespace: playerTransitionNamespace, reduceMotion: reduceMotion))
        }
    }

    // MARK: - iOS 17-25 & Clay/Minimal Shell

    private var legacyTabView: some View {
        TabView(selection: $selectedTab) {
            legacyTabStack {
                HomeView(
                    onOpenSearch: { selectedTab = .search },
                    onOpenSettings: { selectedTab = .settings }
                )
            }
            .tabItem {
                Label("Inicio", systemImage: "house")
            }
            .tag(OpenfyTab.home)

            legacyTabStack {
                SearchView()
            }
            .tabItem {
                Label("Buscar", systemImage: "magnifyingglass")
            }
            .tag(OpenfyTab.search)

            legacyTabStack {
                LibraryView()
            }
            .tabItem {
                Label("Biblioteca", systemImage: "books.vertical")
            }
            .tag(OpenfyTab.library)

            legacyTabStack {
                DownloadsView(onOpenSearch: { selectedTab = .search })
            }
            .tabItem {
                Label("Descargas", systemImage: "arrow.down.circle")
            }
            .tag(OpenfyTab.downloads)

            legacyTabStack {
                SettingsView(onOpenSearch: { selectedTab = .search })
            }
            .tabItem {
                Label("Ajustes", systemImage: "gearshape")
            }
            .tag(OpenfyTab.settings)
        }
    }

    @ViewBuilder
    private func navigationRoot<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationDestination(for: DetailModel.Target.self) { target in
                    DetailView(model: makeDetail(target))
                }
        }
    }

    @ViewBuilder
    private func legacyTabStack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        navigationRoot(content: content)
            .toolbarBackground(
                colors.tabBarBackgroundStyle(reduceTransparency: reduceTransparency),
                for: .tabBar
            )
            .toolbarBackground(.visible, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if playback.current != nil && !isKeyboardVisible {
                    MiniPlayerView(isSystemAccessory: false) {
                        isPlayerPresented = true
                    }
                    .modifier(PlayerZoomSourceModifier(namespace: playerTransitionNamespace, reduceMotion: reduceMotion))
                }
            }
    }

    // MARK: - Player Sheet

    @ViewBuilder
    private var playerSheetContent: some View {
        let base = PlayerView(makeDetail: makeDetail)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(colors.bg)
            .preferredColorScheme(themeStore.preferredColorScheme)
            .tint(colors.accentText)

        if #available(iOS 18.0, *), !reduceMotion {
            base.navigationTransition(.zoom(sourceID: "openfy-mini-player", in: playerTransitionNamespace))
        } else {
            base
        }
    }

    // MARK: - Tab Bar Contrast

    private func applyTabBarContrast() {
        if #available(iOS 26.0, *), colors.usesSystemGlass, !reduceTransparency {
            UITabBar.appearance().unselectedItemTintColor = nil
        } else {
            UITabBar.appearance().unselectedItemTintColor = UIColor(colors.tabInactiveForeground)
        }
    }
}

private struct PlayerZoomSourceModifier: ViewModifier {
    let namespace: Namespace.ID
    let reduceMotion: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduceMotion {
            content.matchedTransitionSource(id: "openfy-mini-player", in: namespace)
        } else {
            content
        }
    }
}
