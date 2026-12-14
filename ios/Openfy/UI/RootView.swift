import SwiftUI
import UIKit

/// Top-level tab destinations shared by the root shell.
enum OpenfyTab: Hashable, Sendable {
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
                if ScreenshotFixtures.mixScene != nil { isPlayerPresented = true }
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
        if #available(iOS 26.0, *) {
            unifiedTabView
        } else {
            legacyTabView
        }
    }

    // MARK: - iOS 26+ Unified Shell (Liquid Glass for Classic/Glass, Solid Bar for Clay/Minimal)

    @available(iOS 26.0, *)
    private var unifiedTabView: some View {
        let systemTabBarVisibility: Visibility = colors.usesSystemGlass ? .visible : .hidden

        return TabView(selection: $selectedTab) {
            SwiftUI.Tab("Inicio", systemImage: "house", value: OpenfyTab.home) {
                navigationRoot {
                    HomeView(
                        onOpenSearch: { selectedTab = .search },
                        onOpenSettings: { selectedTab = .settings }
                    )
                }
                .toolbar(systemTabBarVisibility, for: .tabBar)
            }

            SwiftUI.Tab("Biblioteca", systemImage: "books.vertical", value: OpenfyTab.library) {
                navigationRoot {
                    LibraryView()
                }
                .toolbar(systemTabBarVisibility, for: .tabBar)
            }

            SwiftUI.Tab("Descargas", systemImage: "arrow.down.circle", value: OpenfyTab.downloads) {
                navigationRoot {
                    DownloadsView(onOpenSearch: { selectedTab = .search })
                }
                .toolbar(systemTabBarVisibility, for: .tabBar)
            }

            SwiftUI.Tab("Ajustes", systemImage: "gearshape", value: OpenfyTab.settings) {
                navigationRoot {
                    SettingsView(onOpenSearch: { selectedTab = .search })
                }
                .toolbar(systemTabBarVisibility, for: .tabBar)
            }

            SwiftUI.Tab("Buscar", systemImage: "magnifyingglass", value: OpenfyTab.search, role: .search) {
                navigationRoot {
                    SearchView()
                }
                .toolbar(systemTabBarVisibility, for: .tabBar)
            }
        }
        .tabBarMinimizeBehavior(colors.usesSystemGlass ? .onScrollDown : .never)
        .modifier(
            SystemTabBarAccessoryModifier(
                isEnabled: colors.usesSystemGlass && playback.current != nil
            ) {
                MiniPlayerView(isSystemAccessory: true) {
                    isPlayerPresented = true
                }
                .modifier(PlayerZoomSourceModifier(namespace: playerTransitionNamespace, reduceMotion: reduceMotion))
            }
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !colors.usesSystemGlass && !isKeyboardVisible {
                VStack(spacing: 0) {
                    if playback.current != nil {
                        MiniPlayerView(isSystemAccessory: false) {
                            isPlayerPresented = true
                        }
                        .modifier(PlayerZoomSourceModifier(namespace: playerTransitionNamespace, reduceMotion: reduceMotion))
                    }
                    SolidTabBar(selectedTab: $selectedTab)
                }
            }
        }
    }

    // MARK: - iOS 17-25 Shell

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

    @MainActor
    private func applyTabBarContrast() {
        let tintColor: UIColor?
        if #available(iOS 26.0, *), colors.usesSystemGlass, !reduceTransparency {
            tintColor = nil
        } else {
            tintColor = UIColor(colors.tabInactiveForeground)
        }

        UITabBar.appearance().unselectedItemTintColor = tintColor
        updateLiveTabBars(unselectedTint: tintColor)
    }

    @MainActor
    private func updateLiveTabBars(unselectedTint: UIColor?) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                applyUnselectedTint(unselectedTint, in: window)
            }
        }
    }

    @MainActor
    private func applyUnselectedTint(_ tint: UIColor?, in view: UIView) {
        if let tabBar = view as? UITabBar {
            tabBar.unselectedItemTintColor = tint
            tabBar.setNeedsLayout()
        }
        for subview in view.subviews {
            applyUnselectedTint(tint, in: subview)
        }
    }
}

@available(iOS 26.0, *)
private struct SystemTabBarAccessoryModifier<Accessory: View>: ViewModifier {
    let isEnabled: Bool
    @ViewBuilder let accessory: () -> Accessory

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isEnabled) {
                accessory()
            }
        } else {
            content.tabViewBottomAccessory {
                if isEnabled {
                    accessory()
                }
            }
        }
    }
}

/// Solid edge-to-edge tab bar rendered on iOS 26+ for Clay and Minimal themes
/// so the system TabView does not force a floating Liquid Glass capsule.
private struct SolidTabBar: View {
    @Binding var selectedTab: OpenfyTab

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private struct TabItem: Identifiable, Sendable {
        let tab: OpenfyTab
        let title: String
        let icon: String
        let selectedIcon: String

        var id: OpenfyTab { tab }
    }

    private static let items: [TabItem] = [
        TabItem(tab: .home, title: "Inicio", icon: "house", selectedIcon: "house.fill"),
        TabItem(tab: .search, title: "Buscar", icon: "magnifyingglass", selectedIcon: "magnifyingglass"),
        TabItem(tab: .library, title: "Biblioteca", icon: "books.vertical", selectedIcon: "books.vertical.fill"),
        TabItem(tab: .downloads, title: "Descargas", icon: "arrow.down.circle", selectedIcon: "arrow.down.circle.fill"),
        TabItem(tab: .settings, title: "Ajustes", icon: "gearshape", selectedIcon: "gearshape.fill")
    ]

    private var barFill: Color {
        switch colors.style {
        case .clay:
            return colors.isDark ? colors.raised : colors.surface
        case .minimal, .classic, .glass:
            return colors.surface
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topEdge

            HStack(spacing: 0) {
                ForEach(Self.items) { item in
                    tabButton(for: item)
                }
            }
            .padding(.horizontal, Theme.Spacing.xxs)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
        .background {
            barFill
                .ignoresSafeArea(edges: .bottom)
        }
        .shadow(
            color: colors.style == .clay ? (colors.clay?.dropContact ?? .clear) : .clear,
            radius: colors.style == .clay ? 4 : 0,
            x: 0,
            y: colors.style == .clay ? -2 : 0
        )
        .shadow(
            color: colors.style == .clay ? (colors.clay?.dropAmbient ?? .clear) : .clear,
            radius: colors.style == .clay ? 12 : 0,
            x: 0,
            y: colors.style == .clay ? -4 : 0
        )
    }

    @ViewBuilder
    private var topEdge: some View {
        if colors.style == .clay, let clay = colors.clay {
            VStack(spacing: 0) {
                OpenfyDivider()
                Rectangle()
                    .fill(clay.highlight)
                    .frame(height: 1.0 / max(displayScale, 1.0))
                    .accessibilityHidden(true)
            }
        } else {
            OpenfyDivider()
        }
    }

    private func tabButton(for item: TabItem) -> some View {
        let isSelected = selectedTab == item.tab
        let foreground = isSelected ? colors.accentText : colors.tabInactiveForeground

        return Button {
            selectedTab = item.tab
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    if isSelected && colors.style == .clay {
                        Capsule()
                            .fill(colors.accent.opacity(colors.isDark ? 0.22 : 0.14))
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        (colors.clay?.boundary ?? colors.line).opacity(0.35),
                                        lineWidth: 1
                                    )
                            )
                            .frame(width: 52, height: 28)
                    }

                    Image(systemName: isSelected ? item.selectedIcon : item.icon)
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .imageScale(.medium)
                }
                .frame(height: 28)

                Text(item.title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
