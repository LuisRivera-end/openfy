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

    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.locale) private var locale
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var social = SocialSession()

    @State private var selectedTab: OpenfyTab = .home
    @State private var homePath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var downloadsPath = NavigationPath()
    @State private var dockState = OpenfyDockState()
    @State private var isPlayerPresented = false
    @State private var isLibraryWarningPresented = false
    @State private var releaseNotes: PendingReleaseNotes?
    @State private var isKeyboardVisible = false
    @State private var dockHeight: CGFloat = 0
    @State private var hasAppliedLaunchRoute = false
    @State private var detailSurfaces: [OpenfyTab: DetailSurface] = [:]

    init(
        makeDetail: @escaping @MainActor (DetailModel.Target) -> DetailModel,
        libraryWarning: String? = nil
    ) {
        self.makeDetail = makeDetail
        self.libraryWarning = libraryWarning
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("root")
        if ScreenshotFixtures.active && ProcessInfo.processInfo.arguments.contains("-openfyComponentGallery") {
            NavigationStack { ComponentsGallery() }
                .preferredColorScheme(themeStore.preferredColorScheme)
        } else {
            shell
                .preferredColorScheme(detailSurfaces[selectedTab]?.darkChrome == true ? .dark : themeStore.preferredColorScheme)
        }
    }

    private var tabContent: some View {
        ZStack {
            tabLayer(for: .home) {
                tabStack(for: .home, path: $homePath) {
                    HomeView(
                        onOpenSearch: { selectTab(.search) },
                        onOpenSettings: { push(OpenfyShellRoute.settings, in: .home) },
                        socialSummary: social.summary,
                        onOpenFriends: { social.open() }
                    )
                }
            }

            tabLayer(for: .search) {
                tabStack(for: .search, path: $searchPath) {
                    SearchView()
                }
            }

            tabLayer(for: .library) {
                tabStack(for: .library, path: $libraryPath) {
                    LibraryView(isActive: selectedTab == .library && libraryPath.isEmpty && !isPlayerPresented)
                }
            }

            tabLayer(for: .downloads) {
                tabStack(for: .downloads, path: $downloadsPath) {
                    DownloadsView(
                        onOpenSearch: { selectTab(.search) },
                        isActive: selectedTab == .downloads && downloadsPath.isEmpty && !isPlayerPresented
                    )
                }
            }
        }
    }

    private var shell: some View {
        tabContent
            .environment(\.openfyDockHeight, OpenfyShellMetrics.bottomInsetHeight(
                dockHeight: dockHeight, isKeyboardVisible: isKeyboardVisible
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                bottomDock
                    .environment(\.openfyColors, dockColors)
                    .environment(\.colorScheme, dockColors.isDark ? .dark : .light)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        dockHeight = height
                    }
                    .background {
                        if !dockColors.style.hasFloatingDock {
                            dockBackground.ignoresSafeArea(.container, edges: .bottom)
                        }
                    }
            }
            .noticeOverlay(inset: dockHeight + Theme.Spacing.xs, failures: !isPlayerPresented)
            .pairingConfirmationOverlay(isActive: !isPlayerPresented, handlesFirstCopy: true)
        .background { dockColors.bg.ignoresSafeArea(.container, edges: .vertical) }
        .confirmsDownloadRemoval()
        .environment(\.openSocialPlaylist, { social.open(source: $0) })
        .onOpenURL { url in
            if SocialWire.socialLink(url.absoluteString) { social.open(source: url.absoluteString) }
        }
        .onChange(of: scenePhase) { _, phase in social.update(colors, active: phase == .active) }
        .onChange(of: colors) { _, palette in social.update(palette, active: scenePhase == .active) }
        .overlay(alignment: .trailing) {
            if social.presented {
                SocialPanel(session: social)
                    .environment(\.openfyColors, colors)
                    .frame(maxWidth: social.drawer ? CGFloat(SocialWire.drawerWidth) : .infinity, maxHeight: .infinity)
                    .shadow(color: .black.opacity(social.drawer ? 0.14 : 0), radius: 16, x: -4)
            }
        }
        .fullScreenCover(isPresented: $isPlayerPresented) {
            PlayerView(onOpenDetail: { target in
                // Reveal the active tab's destination and its existing playback controls together.
                guard isPlayerPresented else { return }
                push(target, in: selectedTab)
                isPlayerPresented = false
            })
                .interactiveDismissDisabled()
                .preferredColorScheme(.dark)
                .tint(colors.accentText)
        }
        .onChange(of: musicVideo.presentationID) { _, _ in isPlayerPresented = true }
        .onChange(of: selectedTab) { _, _ in
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        // Always alive below the player and Big Picture, so each failure is announced once.
        .background {
            PlaybackFailureAnnouncer()
            LinkFailureObserver()
            PlayerAutoDismissObserver(isPlayerPresented: $isPlayerPresented)
        }
        .onAppear {
            social.bind(library, playback, colors, active: scenePhase == .active)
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
            } else if !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil {
                releaseNotes = ReleaseNotes.resolvePending(
                    hasPreviousInstall: !library.songs.isEmpty
                        || UserDefaults.standard.object(forKey: RecentSearchesStore.storageKey) != nil,
                    defaults: .standard
                )
            }
        }
        .sheet(item: $releaseNotes, onDismiss: {
            ReleaseNotes.markSeen(ReleaseNotes.currentVersion, defaults: .standard)
        }) { pending in
            ReleaseNotesSheet(pending: pending)
                .environment(\.openfyColors, colors)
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
            .environment(\.dockNavigation, DockNavigation(state: dockState, tab: tab, isSelected: isSelected))
            .environment(\.reportDetailSurface, { id, surface in
                if let surface {
                    detailSurfaces[tab] = surface
                } else if detailSurfaces[tab]?.id == id {
                    detailSurfaces[tab] = nil
                }
            })
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
    }

    @ViewBuilder
    private func tabStack<Content: View>(
        for tab: OpenfyTab,
        path: Binding<NavigationPath>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            rootScreen(
                for: tab,
                isRootVisible: selectedTab == tab && path.wrappedValue.isEmpty,
                content: content
            )
            .navigationDestination(for: DetailModel.Target.self) { target in
                DetailView(model: resolveDetail(target))
                    .observeDockDestination()
            }
            .navigationDestination(for: OpenfyShellRoute.self) { route in
                switch route {
                case .settings:
                    SettingsView(onOpenSearch: {
                        popAll(in: tab)
                        selectTab(.search)
                    })
                    .aboveOpenfyDock()
                    .toolbar(.hidden, for: .navigationBar)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        OpenfyPageHeader(
                            tab: tab,
                            title: "Ajustes",
                            backAction: { popTop(in: tab) }
                        )
                    }
                    .backSwipe { popTop(in: tab) }
                }
            }
        }
        .environment(\.openfyOpenSongDetail, { target in path.wrappedValue.append(target) })
    }

    @ViewBuilder
    private func rootScreen<Content: View>(
        for tab: OpenfyTab,
        isRootVisible: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let page = dockState.root(for: tab)
        let observer = OpenfyScrollObserver(isActive: isRootVisible, page: page)

        // Each root uses the same header and hides the system navigation bar.
        content()
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                OpenfyPageHeader(
                    tab: tab,
                    title: AppearancePreferences.localized(tab == .library ? "Tu biblioteca" : tab.title, locale: locale),
                    page: page,
                    onOpenSettings: { push(OpenfyShellRoute.settings, in: tab) }
                ) {
                    if tab == .home {
                        Button { social.open() } label: {
                            Image(systemName: "person.2")
                                .font(.title3)
                                .foregroundStyle(colors.text)
                                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Amigos")
                        .accessibilityIdentifier("social.open")
                    }
                }
            }
            .aboveRootDock()
            .background(observer)
    }

    // MARK: - Bottom Dock (Mini Player + Floating Tab Bar)

    private var isSelectedTabAtRoot: Bool {
        switch selectedTab {
        case .home: homePath.isEmpty
        case .search: searchPath.isEmpty
        case .library: libraryPath.isEmpty
        case .downloads: downloadsPath.isEmpty
        }
    }

    @ViewBuilder
    private var bottomDock: some View {
        if !isKeyboardVisible {
            OpenfyBottomDock(
                state: dockState,
                selectedTab: $selectedTab,
                atRoot: isSelectedTabAtRoot,
                hasPlayer: playback.hasCurrent,
                onExpand: { dockState.expand(for: selectedTab, atRoot: isSelectedTabAtRoot) },
                onReselect: resetTab,
                onOpenPlayer: { isPlayerPresented = true }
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
        dockState.resetRoot(for: tab)
    }

    private func push(_ destination: some Hashable, in tab: OpenfyTab) {
        switch tab {
        case .home:
            homePath.append(destination)
        case .search:
            searchPath.append(destination)
        case .library:
            libraryPath.append(destination)
        case .downloads:
            downloadsPath.append(destination)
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

    private var dockColors: OpenfyColors { detailSurfaces[selectedTab]?.colors ?? colors }
    private var dockBackground: Color { detailSurfaces[selectedTab]?.bottom ?? colors.bg }
}

// Read the observable compact state here so reversing a scroll does not invalidate
// RootView and all four navigation stacks.
private struct OpenfyBottomDock: View {
    let state: OpenfyDockState
    @Binding var selectedTab: OpenfyTab
    let atRoot: Bool
    let hasPlayer: Bool
    let onExpand: () -> Void
    let onReselect: (OpenfyTab) -> Void
    let onOpenPlayer: () -> Void
    @State private var expandedWidth: CGFloat = 0

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let compact = colors.style.hasFloatingDock && state.isCompact(for: selectedTab, atRoot: atRoot)
        let showsPlayer = hasPlayer || link?.target != nil

        VStack(spacing: 0) {
            PhoneContinueBanner()

            OpenfyGlassGroup(spacing: OpenfyShellMetrics.miniPlayerGap) {
                OpenfyDockLayout(progress: compact ? 1 : 0) {
                    OpenfyTabBar(
                        selectedTab: $selectedTab,
                        isCompact: compact,
                        expandedWidth: expandedWidth,
                        onExpand: onExpand,
                        onReselect: onReselect
                    )
                    if showsPlayer {
                        MiniPlayerView(isCompact: compact, onTap: onOpenPlayer)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                // The layout keeps its full width even while the capsule shrinks.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { expandedWidth = $0 }
                .padding(.horizontal, OpenfyShellMetrics.tabBarHorizontalPadding)
            }
            .padding(.top, OpenfyShellMetrics.dockTopPadding)
            .padding(.bottom, OpenfyShellMetrics.tabBarBottomPadding)
            // A persistent, non-bouncy spring carries velocity through reversals.
            // Only the timing changes. OpenfyDockLayout still owns the two-axis path.
            .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: compact)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsPlayer)
        }
    }
}

/// Closes the expanded player when neither local playback nor a remote target is active,
/// without making `RootView.body` observe `LinkModel`.
private struct PlayerAutoDismissObserver: View {
    @Binding var isPlayerPresented: Bool
    @EnvironmentObject private var playback: PlaybackController
    @Environment(LinkModel.self) private var link: LinkModel?

    var body: some View {
        let active = playback.hasCurrent || link?.target != nil
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: active) { _, hasAny in
                if !hasAny {
                    isPlayerPresented = false
                }
            }
    }
}

// NavigationStack destinations report their current palette to their own tab.
// The identity prevents an outgoing page from clearing the incoming page's tint.
private struct DetailSurface: Equatable {
    let id: UUID
    let darkChrome: Bool
    let colors: OpenfyColors
    let bottom: Color
}

private enum DetailSurfaceKey: EnvironmentKey {
    static let defaultValue: (UUID, DetailSurface?) -> Void = { _, _ in }
}

private extension EnvironmentValues {
    var reportDetailSurface: (UUID, DetailSurface?) -> Void {
        get { self[DetailSurfaceKey.self] }
        set { self[DetailSurfaceKey.self] = newValue }
    }
}

private struct DetailSurfaceModifier: ViewModifier {
    @Environment(\.reportDetailSurface) private var report
    @State private var id = UUID()
    let darkChrome: Bool
    let colors: OpenfyColors
    let bottom: Color

    func body(content: Content) -> some View {
        let surface = DetailSurface(id: id, darkChrome: darkChrome, colors: colors, bottom: bottom)
        content
            .onAppear { report(id, surface) }
            .onChange(of: surface) { _, value in report(id, value) }
            .onDisappear { report(id, nil) }
    }
}

extension View {
    func detailSurface(_ colors: OpenfyColors, bottom: Color? = nil, darkChrome: Bool = true) -> some View {
        modifier(DetailSurfaceModifier(darkChrome: darkChrome, colors: colors, bottom: bottom ?? colors.bg))
    }
}
