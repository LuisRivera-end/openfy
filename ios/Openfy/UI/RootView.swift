import SwiftUI
import UIKit

/// Shell-owned navigation destinations pushed onto the active tab's navigation stack.
enum OpenfyShellRoute: Hashable, Sendable {
    case settings
}

/// Root Openfy shell hosting Home, Search, Library, and Downloads with a unified floating
/// `OpenfyTabBar`, docked `MiniPlayerView`, and shell-managed headers across iOS 17-26.
struct RootView: View {
    let makeDetail: @MainActor (DetailModel.Target) -> DetailModel
    let libraryWarning: String?

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTab: OpenfyTab = .home
    @State private var homePath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var downloadsPath = NavigationPath()
    @State private var dockState = OpenfyDockState()
    @State private var headerCompactByTab: [OpenfyTab: Bool] = [:]
    @State private var scrollResetTokens: [OpenfyTab: Int] = [:]
    @State private var isPlayerPresented = false
    @State private var isLibraryWarningPresented = false
    @State private var isKeyboardVisible = false
    @State private var hasAppliedLaunchRoute = false
    @Namespace private var playerTransitionNamespace

    init(
        makeDetail: @escaping @MainActor (DetailModel.Target) -> DetailModel,
        libraryWarning: String? = nil
    ) {
        self.makeDetail = makeDetail
        self.libraryWarning = libraryWarning
    }

    var body: some View {
        if ScreenshotFixtures.active && ProcessInfo.processInfo.arguments.contains("-openfyComponentGallery") {
            NavigationStack { ComponentsGallery() }
        } else {
            shell
        }
    }

    private var tabContent: some View {
        ZStack {
            tabLayer(for: .home) {
                tabStack(for: .home, path: $homePath, usesShellHeader: true) {
                    HomeView(
                        onOpenSearch: { selectTab(.search) },
                        onOpenSettings: { openSettings(in: .home) }
                    )
                }
            }

            tabLayer(for: .search) {
                tabStack(for: .search, path: $searchPath, usesShellHeader: false) {
                    SearchView()
                }
            }

            tabLayer(for: .library) {
                tabStack(for: .library, path: $libraryPath, usesShellHeader: false) {
                    LibraryView()
                }
            }

            tabLayer(for: .downloads) {
                tabStack(for: .downloads, path: $downloadsPath, usesShellHeader: true) {
                    DownloadsView(onOpenSearch: { selectTab(.search) })
                }
            }
        }
    }

    private var shell: some View {
        VStack(spacing: 0) {
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            bottomDock
                .fixedSize(horizontal: false, vertical: true)
        }
        .background { colors.bg.ignoresSafeArea(.container, edges: .vertical) }
        .sheet(isPresented: $isPlayerPresented) {
            playerSheetContent
        }
        .onChange(of: musicVideo.presentationID) { _, _ in isPlayerPresented = true }
        .onChange(of: selectedTab) { _, _ in
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        .onChange(of: playback.current == nil) { _, isEmpty in
            if isEmpty {
                isPlayerPresented = false
            }
        }
        .onAppear {
            if ScreenshotFixtures.mixScene != nil {
                isPlayerPresented = true
            }
            if !hasAppliedLaunchRoute, let detailTarget = ScreenshotFixtures.detailTarget {
                hasAppliedLaunchRoute = true
                selectedTab = .home
                var path = NavigationPath()
                path.append(detailTarget)
                homePath = path
            }
            if libraryWarning != nil {
                isLibraryWarningPresented = true
            }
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

    // MARK: - Tab Layers & Navigation Stacks

    @ViewBuilder
    private func tabLayer<Content: View>(
        for tab: OpenfyTab,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isSelected = selectedTab == tab
        content()
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
    }

    @ViewBuilder
    private func tabStack<Content: View>(
        for tab: OpenfyTab,
        path: Binding<NavigationPath>,
        usesShellHeader: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            rootScreen(
                for: tab,
                usesShellHeader: usesShellHeader,
                isRootVisible: selectedTab == tab && path.wrappedValue.isEmpty,
                content: content
            )
            .navigationDestination(for: DetailModel.Target.self) { target in
                DetailView(model: resolveDetail(target))
            }
            .navigationDestination(for: OpenfyShellRoute.self) { route in
                switch route {
                case .settings:
                    SettingsView(onOpenSearch: {
                        popAll(in: tab)
                        selectTab(.search)
                    })
                    .toolbar(.hidden, for: .navigationBar)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        OpenfyPageHeader(
                            tab: tab,
                            title: "Ajustes",
                            isCompact: false,
                            backAction: { popTop(in: tab) }
                        )
                    }
                }
            }
        }
        .environment(\.openfyOpenSongDetail, { target in path.wrappedValue.append(target) })
    }

    @ViewBuilder
    private func rootScreen<Content: View>(
        for tab: OpenfyTab,
        usesShellHeader: Bool,
        isRootVisible: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let observer = OpenfyScrollObserver(
            isActive: isRootVisible,
            resetToken: scrollResetTokens[tab, default: 0]
        ) { tabCompact, headerCompact in
            if dockState.isCompact(for: tab, atRoot: true) != tabCompact {
                dockState.setCompact(tabCompact, for: tab)
            }
            if headerCompactByTab[tab, default: false] != headerCompact {
                headerCompactByTab[tab] = headerCompact
            }
        }

        if usesShellHeader {
            // Hide the system navigation bar on screens owned by shell headers to avoid duplicate titles.
            content()
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    OpenfyPageHeader(
                        tab: tab,
                        title: tab.title,
                        isCompact: headerCompactByTab[tab, default: false],
                        onOpenSettings: { openSettings(in: tab) }
                    )
                }
                .background(observer)
        } else {
            // Preserve native `.searchable` and toolbar items on Search/Library while adding the
            // shell's stable Settings gear entry without duplicating the screen title.
            content()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        OpenfySettingsToolbarButton(tab: tab) {
                            openSettings(in: tab)
                        }
                    }
                }
                .background(observer)
        }
    }

    // MARK: - Bottom Dock (Mini Player + Floating Tab Bar)

    private var isTabBarCompact: Bool {
        let atRoot: Bool
        switch selectedTab {
        case .home: atRoot = homePath.isEmpty
        case .search: atRoot = searchPath.isEmpty
        case .library: atRoot = libraryPath.isEmpty
        case .downloads: atRoot = downloadsPath.isEmpty
        }
        return dockState.isCompact(for: selectedTab, atRoot: atRoot)
    }

    @ViewBuilder
    private var bottomDock: some View {
        if !isKeyboardVisible {
            OpenfyGlassGroup(spacing: OpenfyShellMetrics.miniPlayerGap) {
                VStack(spacing: OpenfyShellMetrics.miniPlayerGap) {
                    if playback.current != nil {
                        MiniPlayerView {
                            isPlayerPresented = true
                        }
                        .modifier(
                            PlayerZoomSourceModifier(
                                namespace: playerTransitionNamespace,
                                reduceMotion: reduceMotion
                            )
                        )
                        .padding(.horizontal, OpenfyShellMetrics.tabBarHorizontalPadding)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }

                    OpenfyTabBar(
                        selectedTab: $selectedTab,
                        isCompact: isTabBarCompact,
                        onReselect: { tab in
                            resetTab(tab)
                        }
                    )
                    .padding(.horizontal, OpenfyShellMetrics.tabBarHorizontalPadding)
                }
            }
            .padding(.top, OpenfyShellMetrics.dockTopPadding)
            .padding(.bottom, OpenfyShellMetrics.tabBarBottomPadding)
            .animation(
                reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86),
                value: isTabBarCompact
            )
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.22),
                value: playback.current != nil
            )
        }
    }

    // MARK: - Navigation Helpers

    private func selectTab(_ tab: OpenfyTab) {
        if reduceMotion {
            selectedTab = tab
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                selectedTab = tab
            }
        }
    }

    private func resetTab(_ tab: OpenfyTab) {
        popAll(in: tab)
        dockState.setCompact(false, for: tab)
        headerCompactByTab[tab] = false
        scrollResetTokens[tab, default: 0] += 1
    }

    private func openSettings(in tab: OpenfyTab) {
        switch tab {
        case .home:
            homePath.append(OpenfyShellRoute.settings)
        case .search:
            searchPath.append(OpenfyShellRoute.settings)
        case .library:
            libraryPath.append(OpenfyShellRoute.settings)
        case .downloads:
            downloadsPath.append(OpenfyShellRoute.settings)
        }
    }

    private func popTop(in tab: OpenfyTab) {
        switch tab {
        case .home:
            if !homePath.isEmpty { homePath.removeLast() }
        case .search:
            if !searchPath.isEmpty { searchPath.removeLast() }
        case .library:
            if !libraryPath.isEmpty { libraryPath.removeLast() }
        case .downloads:
            if !downloadsPath.isEmpty { downloadsPath.removeLast() }
        }
    }

    private func popAll(in tab: OpenfyTab) {
        switch tab {
        case .home:
            homePath = NavigationPath()
        case .search:
            searchPath = NavigationPath()
        case .library:
            libraryPath = NavigationPath()
        case .downloads:
            downloadsPath = NavigationPath()
        }
    }

    @MainActor
    private func resolveDetail(_ target: DetailModel.Target) -> DetailModel {
        if ScreenshotFixtures.active,
           let fixtureModel = ScreenshotFixtures.makeFixtureDetail(for: target) {
            return fixtureModel
        }
        return makeDetail(target)
    }

    // MARK: - Player Sheet

    @ViewBuilder
    private var playerSheetContent: some View {
        let base = PlayerView(makeDetail: resolveDetail)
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
