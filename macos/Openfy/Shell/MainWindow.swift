import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Takes the offered space without measuring its content. The window asks for its minimum size after every change,
/// and answering used to measure the whole page; the minimum is already fixed by `MainWindow`.
struct FillingLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: ShellMetrics.windowMinWidth - ShellMetrics.sidebarMinWidth,
                                                           height: ShellMetrics.windowMinHeight))
    }

    // Without an answer the default asks every child.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// Same non-measuring fill behavior as `FillingLayout` with an explicit fallback size for hosts
/// such as `ExpandedPlayerOverlay` and `SettingsWindow`.
struct SizedFillingLayout: Layout {
    let fallback: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: fallback)
    }

    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// Holds reported tinted detail surfaces so only chrome slots (sidebar, toolbar, background,
/// floating capsule, side panel) subscribe to surface changes without mutating `openfyColors`
/// at `MainWindow` root or invalidating `PageContent`.
@MainActor
@Observable
final class ShellDetailSurfaceStore {
    /// What Amigos puts over the section.
    enum Cover: Equatable { case none, plain, tinted(MacDetailSurface) }

    private(set) var reported: [SidebarItem: MacDetailSurface] = [:]
    var cover = Cover.none

    func report(id: UUID, surface: MacDetailSurface?, section: SidebarItem) {
        if let surface {
            if reported[section] != surface {
                reported[section] = surface
            }
        } else if reported.contains(where: { $0.value.id == id }) {
            // The section may already have changed when the page goes away.
            reported = reported.filter { $0.value.id != id }
        }
    }

    func activeSurface(navigation: MacNavigation, baseColors: OpenfyColors) -> MacDetailSurface? {
        switch cover {
        case .tinted(let surface): return surface
        case .plain: return nil
        case .none: break
        }
        if let surface = reported[navigation.section] {
            return surface
        }
        if navigation.section == .favorites, navigation.path.isEmpty {
            let active = FavoritesThemeColors.resolve(from: baseColors)
            return MacDetailSurface(
                id: ShellActions.favoritesSurfaceId,
                kind: .favorites,
                colors: active,
                sidebarBleedColor: active.isDark ? active.raised : nil
            )
        }
        return nil
    }

    /// The surface behind the page, without the one of Favorites.
    func background(navigation: MacNavigation) -> MacDetailSurface? {
        switch cover {
        case .tinted(let surface): surface
        case .plain: nil
        case .none: reported[navigation.section]
        }
    }

    func isToolbarOverlay(navigation: MacNavigation) -> Bool {
        switch cover {
        case .tinted(let surface): return surface.toolbarOverlay
        case .plain: return false
        case .none: break
        }
        guard !reported.isEmpty else { return false }
        return reported[navigation.section]?.toolbarOverlay == true
    }
}

/// The actions the window puts in the environment, created once. A closure written in `body` is a new value on every
/// update, and a changed environment makes every view of the window check what it read from it.
@MainActor
final class ShellActions {
    static let favoritesSurfaceId = UUID()
    private var navigation: MacNavigation?
    private var importer: Binding<Bool>?
    private var surfaceStore: ShellDetailSurfaceStore?
    private var dropdown: ShellSearchDropdownState?
    private var dismissWarning: Binding<Bool>?

    /// Takes the objects and not a closure of the window: the window holds these actions, and they would hold it back.
    func connect(
        navigation: MacNavigation,
        importer: Binding<Bool>,
        surfaceStore: ShellDetailSurfaceStore,
        dropdown: ShellSearchDropdownState,
        dismissWarning: Binding<Bool>? = nil
    ) {
        self.navigation = navigation
        self.importer = importer
        self.surfaceStore = surfaceStore
        self.dropdown = dropdown
        self.dismissWarning = dismissWarning
    }

    private(set) lazy var openImporter: () -> Void = { [weak self] in
        MainActor.assumeIsolated { self?.importer?.wrappedValue = true }
    }

    private(set) lazy var dismissLibraryWarning: () -> Void = { [weak self] in
        MainActor.assumeIsolated { self?.dismissWarning?.wrappedValue = true }
    }

    private(set) lazy var reportSurface: (UUID, MacDetailSurface?) -> Void = { [weak self] id, surface in
        MainActor.assumeIsolated { self?.report(id, surface) }
    }

    private(set) lazy var goBack: () -> Bool = { [weak self] in
        MainActor.assumeIsolated {
            guard let navigation = self?.navigation else { return false }
            if navigation.expanded { navigation.expanded = false; return true }
            guard navigation.canGoBack else { return false }
            navigation.back()
            return true
        }
    }

    private(set) lazy var goForward: () -> Bool = { [weak self] in
        MainActor.assumeIsolated {
            guard let navigation = self?.navigation, !navigation.expanded, navigation.canGoForward else { return false }
            navigation.forward()
            return true
        }
    }

    private(set) lazy var handleEscape: () -> Bool = { [weak self] in
        MainActor.assumeIsolated {
            if let dropdown = self?.dropdown, dropdown.isOpen {
                dropdown.close()
                return true
            }
            return self?.navigation?.handleEscape() ?? false
        }
    }

    private func report(_ id: UUID, _ surface: MacDetailSurface?) {
        guard let navigation else { return }
        surfaceStore?.report(id: id, surface: surface, section: navigation.section)
    }
}

/// Root window shell of Openfy for macOS: sidebar, integrated toolbar with global search,
/// per-section navigation content (`PageContent`), right-side panel slot (`SidePanel`),
/// `ContinueBanner` + `FloatingPlayer` capsule, `NoticeCenter` overlays, audio file drop import,
/// mouse side-button and two-finger swipe navigation, and frame-wide Album/Artist tinting.
///
/// The root scene (`OpenfyMacApp`) applies `.scopedWindowPhase()`, so animated subtrees opt in via `.windowScenePhase()`.
struct MainWindow<SideContent: View>: View {
    private let macOverride: MacServices?
    @ViewBuilder private let sidePanelContent: (PlayerPanel) -> SideContent

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isNarrow = false
    @State private var searchDropdown = ShellSearchDropdownState()
    @State private var surfaceStore = ShellDetailSurfaceStore()
    @State private var actions = ShellActions()
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var isFileDropTargeted = false
    @State private var dropSummaryMessage: String?
    @State private var dropErrorMessage: String?
    @State private var isLibraryWarningPresented = false
    @State private var isLibraryWarningBannerDismissed = false
    @State private var pendingReleaseNotes: PendingReleaseNotes?
    @State private var hasCheckedStartupNotices = false

    init(
        mac: MacServices? = nil,
        @ViewBuilder sidePanelContent: @escaping (PlayerPanel) -> SideContent
    ) {
        self.macOverride = mac
        self.sidePanelContent = sidePanelContent
    }

    private var mac: MacServices {
        macOverride ?? MacServices.shared
    }

    private var hasContinueBanner: Bool {
        mac.link.target == nil && mac.link.suggestion != nil
    }

    private var bottomClearance: CGFloat {
        ShellMetrics.contentBottomInset(isNarrow: isNarrow, hasBanner: hasContinueBanner)
    }

    private var dropSummaryBinding: Binding<Bool> {
        Binding(get: { dropSummaryMessage != nil }, set: { if !$0 { dropSummaryMessage = nil } })
    }

    private var dropErrorBinding: Binding<Bool> {
        Binding(get: { dropErrorMessage != nil }, set: { if !$0 { dropErrorMessage = nil } })
    }

    var body: some View {
        let services = mac.services
        let _ = actions.connect(
            navigation: mac.navigation,
            importer: $isImporterPresented,
            surfaceStore: surfaceStore,
            dropdown: searchDropdown,
            dismissWarning: $isLibraryWarningBannerDismissed
        )
        shellRoot
            .environment(\.openfyWindowWidth, isNarrow ? ShellMetrics.windowMinWidth : ShellMetrics.windowDefaultWidth)
            .environment(\.openfyShellBottomInset, bottomClearance)
            .environment(\.macOpenImportFiles, actions.openImporter)
            .environment(\.reportMacDetailSurface, actions.reportSurface)
            .confirmsDownloadRemoval()
            .importsAudioFiles(isPresented: $isImporterPresented, isImporting: $isImporting)
            .frame(minWidth: ShellMetrics.windowMinWidth, minHeight: ShellMetrics.windowMinHeight)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width < ShellMetrics.narrowBreakpoint
            } action: { narrow in
                if isNarrow != narrow {
                    isNarrow = narrow
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                handleDroppedAudioFiles(urls)
            } isTargeted: { targeted in
                isFileDropTargeted = targeted
            }
            .overlay {
                if isFileDropTargeted {
                    MainWindowAudioDropOverlay(
                        navigation: mac.navigation,
                        surfaceStore: surfaceStore
                    )
                }
            }
            .background {
                ShellInputMonitor(
                    onBack: actions.goBack,
                    onForward: actions.goForward,
                    onEscape: actions.handleEscape
                )
            }
            .background { PlaybackFailureAnnouncer() }
            .background { SocialWindowDriver(model: mac.social) }
            .onAppear {
                checkStartupNoticesIfNeeded()
            }
            .sheet(item: $pendingReleaseNotes, onDismiss: {
                ReleaseNotes.markSeen(ReleaseNotes.currentVersion, defaults: services.preferencesDefaults)
            }) { pending in
                MainWindowReleaseNotesSheet(pending: pending)
            }
            .alert("Biblioteca temporal", isPresented: $isLibraryWarningPresented) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(services.libraryWarning ?? "")
            }
            .alert("Importación completada", isPresented: dropSummaryBinding) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(dropSummaryMessage ?? "")
            }
            .alert("No se pudo completar", isPresented: dropErrorBinding) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(dropErrorMessage ?? "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(MacShellIdentifiers.window)
            // Last, so the backgrounds, sheets and import modifiers above receive them too.
            .environmentObject(services.playback)
            .environmentObject(services.mixSettings)
            .environmentObject(services.search)
            .environmentObject(services.musicVideo)
            .environmentObject(services.library)
            .environmentObject(services.downloads)
            .environmentObject(services.lyrics)
            .environmentObject(services.recents)
            .environmentObject(services.home)
            .environmentObject(services.sync)
            .environmentObject(services.spotifyImporter)
    }

    // MARK: - Split Shell Layout

    private var shellRoot: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            MainWindowSidebarSlot(
                navigation: mac.navigation,
                social: mac.social,
                link: mac.link,
                windows: mac.windows,
                surfaceStore: surfaceStore,
                isNarrow: isNarrow
            )
            .navigationSplitViewColumnWidth(
                min: isNarrow ? ShellMetrics.sidebarCompactWidth : ShellMetrics.sidebarMinWidth,
                ideal: ShellMetrics.sidebarWidth(isNarrow: isNarrow),
                max: ShellMetrics.sidebarMaxWidth
            )
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detailPane
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle("")
        .background {
            MainWindowFrameBackdrop(
                navigation: mac.navigation,
                surfaceStore: surfaceStore
            )
        }
        .overlay { SocialSheetLayer(model: mac.social, reduceMotion: reduceMotion) }
        .modifier(ExpandedBackgroundAccessibility(navigation: mac.navigation))
        .overlay {
            ExpandedPlayerOverlay(
                navigation: mac.navigation,
                reduceMotion: reduceMotion
            )
        }
    }

    // MARK: - Main Detail Pane (Toolbar + Content + Side Panel + Floating Player + Notices)

    private var detailPane: some View {
        ZStack(alignment: .topLeading) {
            MainWindowBackgroundSlot(
                navigation: mac.navigation,
                surfaceStore: surfaceStore
            )

            ZStack(alignment: .top) {
                MainWindowToolbarSlot(
                    navigation: mac.navigation,
                    social: mac.social,
                    search: mac.services.search,
                    dropdown: searchDropdown,
                    windows: mac.windows,
                    surfaceStore: surfaceStore,
                    isNarrow: isNarrow,
                    isImporting: isImporting,
                    onImportFiles: actions.openImporter
                )
                .zIndex(12)

                contentAndSidePanelArea
                    .modifier(MainWindowContentTopInset(
                        navigation: mac.navigation,
                        surfaceStore: surfaceStore
                    ))
            }

            MainWindowSearchDropdownOverlay(
                search: mac.services.search,
                dropdown: searchDropdown,
                navigation: mac.navigation,
                surfaceStore: surfaceStore,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion
            )
        }
        .overlay(alignment: .bottom) {
            MainWindowFloatingOverlay(
                intent: mac.intent,
                link: mac.link,
                navigation: mac.navigation,
                windows: mac.windows,
                surfaceStore: surfaceStore,
                isNarrow: isNarrow
            )
        }
        .overlay {
            MainWindowNoticeOverlay(
                navigation: mac.navigation,
                surfaceStore: surfaceStore,
                inset: bottomClearance + Theme.Spacing.xs
            )
        }
    }

    // MARK: - Content Area + Row 15 Side Panel

    private var contentAndSidePanelArea: some View {
        FillingLayout {
            MainWindowContentArea(
                navigation: mac.navigation,
                social: mac.social,
                surfaceStore: surfaceStore,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                libraryWarning: isLibraryWarningBannerDismissed ? nil : mac.services.libraryWarning,
                locale: locale,
                onDismissLibraryWarning: actions.dismissLibraryWarning,
                sidePanelContent: sidePanelContent
            )
        }
    }

    // MARK: - Audio Drop Import Handling

    private func handleDroppedAudioFiles(_ urls: [URL]) -> Bool {
        let validURLs = urls.filter { url in
            guard url.isFileURL else { return false }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard !isDirectory else { return false }
            return MacAudioImport.extensions.contains(url.pathExtension.lowercased())
        }
        guard !validURLs.isEmpty, !isImporting else { return false }

        // Runs to the end even if the window closes.
        isImporting = true
        let library = mac.services.library
        Task { @MainActor in
            defer { isImporting = false }
            let summary = await MacAudioImport.importFiles(validURLs, library: library)
            if !summary.failed.isEmpty {
                dropErrorMessage = MacAudioImport.message(summary)
            } else if summary.imported > 0 {
                NoticeCenter.shared.show(.imported(summary.imported))
            } else {
                dropSummaryMessage = MacAudioImport.message(summary)
            }
        }
        return true
    }

    // MARK: - Escape & Startup Notices

    private func checkStartupNoticesIfNeeded() {
        guard !hasCheckedStartupNotices else { return }
        hasCheckedStartupNotices = true
        let services = mac.services
        if services.libraryWarning != nil {
            isLibraryWarningPresented = true
        } else if !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil {
            pendingReleaseNotes = ReleaseNotes.resolvePending(
                hasPreviousInstall: !services.library.songs.isEmpty
                    || services.preferencesDefaults.object(forKey: RecentSearchesStore.storageKey) != nil,
                defaults: services.preferencesDefaults
            )
        }
    }
}

extension MainWindow where SideContent == EmptyView {
    init(mac: MacServices? = nil) {
        self.init(mac: mac) { _ in EmptyView() }
    }
}

// MARK: - Isolated Chrome, Surface, Expanded Player, Floating Capsule & Notice Slots

/// Solid outer frame backdrop behind `NavigationSplitView` (visible in Clay's sidebar outer padding)
/// without duplicating `OpenfyScreenBackground`'s full-window `RadialGradient`.
private struct MainWindowFrameBackdrop: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let active = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        active.bg
            .ignoresSafeArea()
    }
}

private struct MainWindowBackgroundSlot: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore

    var body: some View {
        if let surface = surfaceStore.background(navigation: navigation) {
            LinearGradient(
                colors: [surface.colors.bg, surface.bottomColor],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        } else if surfaceStore.cover == .none, navigation.section == .favorites, navigation.path.isEmpty {
            MainWindowFavoritesBackground()
        } else {
            OpenfyScreenBackground()
        }
    }
}

private struct MainWindowFavoritesBackground: View {
    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let active = FavoritesThemeColors.resolve(from: baseColors)
        active.bg
            .ignoresSafeArea()
    }
}

private struct MainWindowAudioDropOverlay: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        let shape = RoundedRectangle(cornerRadius: activeColors.radii.shell, style: .continuous)
        ZStack {
            activeColors.scrim.opacity(0.32)
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(activeColors.accent)
                    .accessibilityHidden(true)
                Text("Suelta aquí para importar a tu biblioteca")
                    .appFont(.headline)
                    .foregroundStyle(activeColors.text)
                Text("MP3, M4A, AAC y FLAC")
                    .appFont(.footnote)
                    .foregroundStyle(activeColors.secondaryForeground)
            }
            .padding(Theme.Spacing.lg)
            .openfyShellChrome(shape, interactive: false)
            .overlay {
                shape.strokeBorder(activeColors.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .environment(\.openfyColors, activeColors)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

private struct MainWindowReleaseNotesSheet: View {
    let pending: PendingReleaseNotes

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        ReleaseNotesSheet(pending: pending)
            .environment(\.openfyColors, baseColors)
            .frame(minWidth: 520, minHeight: 480)
    }
}

private struct MainWindowSidebarSlot: View {
    let navigation: MacNavigation
    let social: SocialModel
    let link: LinkModel
    let windows: (any MacWindows)?
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let surface = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)
        Sidebar(
            navigation: navigation,
            social: social,
            link: link,
            windows: windows,
            detailSurface: surface,
            isNarrow: isNarrow
        )
        .environment(\.openfyColors, surface?.colors ?? baseColors)
    }
}

private struct MainWindowToolbarSlot: View {
    let navigation: MacNavigation
    let social: SocialModel
    let search: SearchModel
    let dropdown: ShellSearchDropdownState
    let windows: (any MacWindows)?
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool
    let isImporting: Bool
    let onImportFiles: () -> Void

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let surface = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)
        Toolbar(
            navigation: navigation,
            social: social,
            search: search,
            dropdown: dropdown,
            windows: windows,
            detailSurface: surface,
            isNarrow: isNarrow,
            isImporting: isImporting,
            onImportFiles: onImportFiles
        )
        .environment(\.openfyColors, surface?.colors ?? baseColors)
    }
}

private struct MainWindowContentTopInset: ViewModifier {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore

    func body(content: Content) -> some View {
        content.padding(.top, surfaceStore.isToolbarOverlay(navigation: navigation) ? 0 : ShellMetrics.toolbarHeight)
    }
}

private struct MainWindowSearchDropdownOverlay: View {
    let search: SearchModel
    let dropdown: ShellSearchDropdownState
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool
    let reduceMotion: Bool

    private var leadingOffset: CGFloat {
        let toolbarPad = isNarrow ? ShellMetrics.toolbarPaddingCompact : ShellMetrics.toolbarPaddingWide
        // Back (30) + gap (4) + Forward (30) + toolbar spacing (12 or 8)
        let arrowsWidth = ShellMetrics.toolbarIconSize * 2 + 4 + (isNarrow ? 8 : 12)
        return toolbarPad + arrowsWidth
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if dropdown.isOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dropdown.close()
                    }
                    .zIndex(39)

                MainWindowSearchDropdownCard(
                    search: search,
                    dropdown: dropdown,
                    navigation: navigation,
                    surfaceStore: surfaceStore,
                    isNarrow: isNarrow
                )
                .padding(.top, ShellMetrics.toolbarHeight - 4 + ShellMetrics.searchDropdownTopOffset)
                .padding(.leading, leadingOffset)
                .zIndex(42)
                // It leaves at once: Return shows the results in the same place.
                .transition(.asymmetric(
                    insertion: reduceMotion ? .opacity : .scale(scale: 0.97, anchor: .topLeading).combined(with: .opacity),
                    removal: .identity
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(dropdown.isOpen)
        .animation(reduceMotion ? nil : .easeOut(duration: ShellMetrics.popoverDuration), value: dropdown.isOpen)
    }
}

private struct MainWindowSearchDropdownCard: View {
    let search: SearchModel
    let dropdown: ShellSearchDropdownState
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        SearchSuggestionsDropdown(
            search: search,
            dropdown: dropdown,
            navigation: navigation,
            isNarrow: isNarrow
        )
        .environment(\.openfyColors, activeColors)
    }
}

private struct MainWindowContentArea<SideContent: View>: View {
    let navigation: MacNavigation
    let social: SocialModel
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool
    let reduceMotion: Bool
    let libraryWarning: String?
    let locale: Locale
    let onDismissLibraryWarning: () -> Void
    @ViewBuilder let sidePanelContent: (PlayerPanel) -> SideContent

    var body: some View {
        let panelInset = ShellMetrics.sidePanelInset(isNarrow: isNarrow)
        let panelBottom = ShellMetrics.sidePanelBottomClearance(isNarrow: isNarrow)
        let panelTransition: AnyTransition = reduceMotion
            ? .opacity
            : .move(edge: .trailing).combined(with: .opacity)

        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    MainWindowTopBanners(
                        navigation: navigation,
                        surfaceStore: surfaceStore,
                        isNarrow: isNarrow,
                        libraryWarning: libraryWarning,
                        locale: locale,
                        onDismissLibraryWarning: onDismissLibraryWarning
                    )
                    ZStack {
                        PageContent(navigation: navigation)
                            .modifier(SocialCovered(model: social))
                        SocialPageLayer(model: social, surfaceStore: surfaceStore)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Row 15: When wide enough (>= 1000 pt), content narrows to accommodate the side panel.
                if !isNarrow, let activePanel = navigation.panel {
                    MainWindowSidePanelSlot(
                        panel: activePanel,
                        isOverlay: false,
                        panelInset: panelInset,
                        panelBottom: panelBottom,
                        navigation: navigation,
                        surfaceStore: surfaceStore,
                        sidePanelContent: sidePanelContent
                    )
                    .transition(panelTransition)
                }
            }

            // Row 15: Only at narrow widths (< 1000 pt, e.g. 860 pt) does the side panel overlay content.
            if isNarrow, let activePanel = navigation.panel {
                MainWindowSidePanelSlot(
                    panel: activePanel,
                    isOverlay: true,
                    panelInset: panelInset,
                    panelBottom: panelBottom,
                    navigation: navigation,
                    surfaceStore: surfaceStore,
                    sidePanelContent: sidePanelContent
                )
                .zIndex(26)
                .transition(panelTransition)
            }

            SocialPanelLayer(
                model: social,
                surfaceStore: surfaceStore,
                navigation: navigation,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion
            )
            .zIndex(28)
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: ShellMetrics.reducedFadeDuration)
                : .easeOut(duration: ShellMetrics.sidePanelDuration),
            value: navigation.panel
        )
    }
}

private struct MainWindowSidePanelSlot<SideContent: View>: View {
    let panel: PlayerPanel
    let isOverlay: Bool
    let panelInset: CGFloat
    let panelBottom: CGFloat
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    @ViewBuilder let sidePanelContent: (PlayerPanel) -> SideContent

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        SidePanel(
            panel: panel,
            isOverlay: isOverlay,
            onClose: { navigation.closePanel() }
        ) {
            sidePanelContent(panel)
        }
        .environment(\.openfyColors, activeColors)
        .windowScenePhase()
        .padding(.top, activeColors.style == .minimal ? 0 : panelInset)
        .padding(.trailing, activeColors.style == .minimal ? 0 : panelInset)
        .padding(.bottom, activeColors.style == .minimal ? 0 : panelBottom)
    }
}

private struct MainWindowTopBanners: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool
    let libraryWarning: String?
    let locale: Locale
    let onDismissLibraryWarning: () -> Void

    var body: some View {
        let failure = NoticeCenter.shared.failure
        if libraryWarning != nil || failure != nil {
            MainWindowTopBannersContent(
                navigation: navigation,
                surfaceStore: surfaceStore,
                isNarrow: isNarrow,
                libraryWarning: libraryWarning,
                failure: failure,
                locale: locale,
                onDismissLibraryWarning: onDismissLibraryWarning
            )
        }
    }
}

private struct MainWindowTopBannersContent: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool
    let libraryWarning: String?
    let failure: NoticeCenter.Failure?
    let locale: Locale
    let onDismissLibraryWarning: () -> Void

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        VStack(spacing: Theme.Spacing.xs) {
            if let warning = libraryWarning {
                ShellWarningBanner(
                    title: AppearancePreferences.localized("Biblioteca temporal", locale: locale),
                    message: warning,
                    onDismiss: onDismissLibraryWarning
                )
            }

            if let failure {
                ShellFailureBanner(
                    failure: failure,
                    onDismiss: { NoticeCenter.shared.dismissFailure() }
                )
            }
        }
        .environment(\.openfyColors, activeColors)
        .padding(.horizontal, isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide)
        .padding(.top, Theme.Spacing.sm)
    }
}

/// Keeps `NavigationSplitView` accessibility hidden while `ExpandedPlayer` covers it without
/// subscribing `MainWindow.body` to `navigation.expanded`.
private struct ExpandedBackgroundAccessibility: ViewModifier {
    let navigation: MacNavigation

    func body(content: Content) -> some View {
        content.accessibilityHidden(navigation.expanded)
    }
}

/// Slides its content in from the bottom and takes it down a fixed time after closing. SwiftUI keeps a view that leaves
/// with a transition until the animation ends, and an animation that stalls would leave the player over the window.
struct SlidingCover<Content: View>: View {
    let isPresented: Bool
    let reduceMotion: Bool
    let duration: Double
    let removal: Duration
    private let content: Content

    @State private var mounted: Bool
    @State private var leaving = false
    @State private var removing: Task<Void, Never>?

    init(isPresented: Bool, reduceMotion: Bool, duration: Double, removal: Duration? = nil,
         @ViewBuilder content: () -> Content) {
        self.isPresented = isPresented
        self.reduceMotion = reduceMotion
        self.duration = duration
        self.removal = removal ?? .seconds(duration) + .milliseconds(50)
        self.content = content()
        _mounted = State(initialValue: isPresented)
    }

    var body: some View {
        ZStack {
            if mounted {
                content
                    .modifier(SlideDown(progress: leaving && !reduceMotion ? 1 : 0))
                    .opacity(leaving ? 0 : 1)
                    .transition(.asymmetric(
                        insertion: reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity),
                        removal: .identity
                    ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(isPresented)
        .onChange(of: isPresented) { _, presented in
            removing?.cancel()
            removing = nil
            withAnimation(.easeOut(duration: duration)) {
                leaving = !presented
                if presented { mounted = true }
            }
            guard !presented else { return }
            removing = Task { @MainActor in
                do { try await Task.sleep(for: removal) } catch { return }
                guard !Task.isCancelled else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    mounted = false
                    leaving = false
                }
            }
        }
    }
}

/// Moves a view down by its own height.
private struct SlideDown: GeometryEffect {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: size.height * progress))
    }
}

/// Hosts `ExpandedPlayer` and its open/close animation independently so toggling `expanded`
/// never animates or re-evaluates `NavigationSplitView`. `SizedFillingLayout` keeps track and
/// lyrics changes inside `ExpandedPlayer` from asking `MainWindow` to re-measure its minimum size.
private struct ExpandedPlayerOverlay: View {
    let navigation: MacNavigation
    let reduceMotion: Bool

    var body: some View {
        SlidingCover(
            isPresented: navigation.expanded,
            reduceMotion: reduceMotion,
            duration: reduceMotion ? ShellMetrics.reducedFadeDuration : ShellMetrics.sidePanelDuration
        ) {
            SizedFillingLayout(fallback: CGSize(
                width: ShellMetrics.windowMinWidth,
                height: ShellMetrics.windowMinHeight
            )) {
                ExpandedPlayer()
                    .windowScenePhase()
            }
        }
    }
}

/// Keeps `FloatingPlayer` and its glass chrome mounted while covered by `ExpandedPlayer`,
/// silencing live state/position observation until visible again. Window occlusion is observed
/// inside `FloatingPlayerProgressBar` only during remote playback so showing or hiding the
/// window never invalidates `.openfyShellChrome` Liquid Glass.
private struct MainWindowFloatingOverlay: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let navigation: MacNavigation
    let windows: (any MacWindows)?
    let surfaceStore: ShellDetailSurfaceStore
    let isNarrow: Bool

    @Environment(\.openfyColors) private var baseColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let covered = navigation.expanded
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        VStack(spacing: ShellMetrics.continueBannerGap) {
            ContinueBanner(link: link)
            FloatingPlayer(
                intent: intent,
                link: link,
                navigation: navigation,
                windows: windows,
                isNarrow: isNarrow,
                isCovered: covered
            )
        }
        .environment(\.openfyColors, activeColors)
        .padding(.horizontal, ShellMetrics.floatingHorizontalMargin)
        .padding(.bottom, ShellMetrics.floatingBottomGap(isNarrow: isNarrow))
        .zIndex(30)
        .opacity(covered ? 0 : 1)
        .animation(.easeOut(duration: reduceMotion ? ShellMetrics.reducedFadeDuration : ShellMetrics.sidePanelDuration),
                   value: covered)
        .allowsHitTesting(!covered)
        .accessibilityHidden(covered)
    }
}

/// Isolates `.noticeOverlay`'s `failures` flag from `MainWindow.body`.
private struct MainWindowNoticeOverlay: View {
    let navigation: MacNavigation
    let surfaceStore: ShellDetailSurfaceStore
    let inset: CGFloat

    @Environment(\.openfyColors) private var baseColors

    var body: some View {
        let activeColors = surfaceStore.activeSurface(navigation: navigation, baseColors: baseColors)?.colors ?? baseColors
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .noticeOverlay(
                edge: .bottom,
                inset: inset,
                failures: !navigation.expanded
            )
            .environment(\.openfyColors, activeColors)
    }
}

// MARK: - Top Notice & Warning Banners

private struct ShellWarningBanner: View {
    let title: String
    let message: String
    let onDismiss: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(colors.text)
                Text(message)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Cerrar", action: onDismiss)
                .buttonStyle(.plain)
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .frame(minHeight: ShellMetrics.minClickTarget)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .background(shape.fill(colors.danger.opacity(0.14)))
        .overlay(shape.strokeBorder(colors.danger.opacity(0.35), lineWidth: 1))
    }
}

private struct ShellFailureBanner: View {
    let failure: NoticeCenter.Failure
    let onDismiss: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(failure.message)
                .appFont(.footnote.weight(.medium))
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let retry = failure.retry {
                Button("Reintentar") {
                    onDismiss()
                    retry()
                }
                .buttonStyle(.plain)
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.accentText)
                .frame(minHeight: ShellMetrics.minClickTarget)
            }

            Button("Cerrar", action: onDismiss)
                .buttonStyle(.plain)
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .frame(minHeight: ShellMetrics.minClickTarget)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .openfyShellChrome(shape, interactive: true)
    }
}

// MARK: - Window Chrome & Input Monitor (Mouse Side Buttons, Two-Finger Swipe, Escape & Shortcuts)

/// AppKit bridge that configures the integrated macOS titlebar and attaches a local event monitor
/// for `ShortcutRouter`, mouse side buttons (buttons 3 & 4), two-finger horizontal swipe navigation,
/// and shell Escape handling. All monitors and observers are explicitly removed on window close or dismantle.
private struct ShellInputMonitor: NSViewRepresentable {
    let onBack: () -> Bool
    let onForward: () -> Bool
    let onEscape: () -> Bool

    func makeNSView(context: Context) -> Probe {
        Probe()
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.onBack = onBack
        view.onForward = onForward
        view.onEscape = onEscape
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.stop()
    }

    @MainActor
    final class Probe: NSView {
        var onBack: () -> Bool = { false }
        var onForward: () -> Bool = { false }
        var onEscape: () -> Bool = { false }

        private var eventMonitor: Any?
        private var closeObserver: NSObjectProtocol?
        private var becomeKeyObserver: NSObjectProtocol?
        private var swipeAccumulatedX: CGFloat = 0
        private var swipeAccumulatedY: CGFloat = 0
        private var swipeHandled = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                stop()
            } else {
                removeMonitors()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            configureWindowChrome(window)
            installMonitors(for: window)
        }

        private func configureWindowChrome(_ window: NSWindow) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            if window.styleMask.contains(.titled), !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
        }

        private func installMonitors(for window: NSWindow) {
            removeMonitors()

            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.removeEventMonitor()
                }
            }

            becomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.ensureEventMonitor()
                }
            }

            ensureEventMonitor()
        }

        private func ensureEventMonitor() {
            guard eventMonitor == nil, window != nil else { return }
            let mask: NSEvent.EventTypeMask = [.keyDown, .otherMouseUp, .scrollWheel, .swipe]
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let currentWindow = self.window, event.window === currentWindow else {
                        return event
                    }
                    return self.handleEvent(event)
                }
            }
        }

        private func handleEvent(_ event: NSEvent) -> NSEvent? {
            switch event.type {
            case .keyDown:
                if ShortcutRouter.shared.handle(event) { return nil }
                return handleKeyDown(event)

            case .otherMouseUp:
                if ShortcutRouter.shared.handle(event) { return nil }
                if event.buttonNumber == 3, onBack() { return nil }
                if event.buttonNumber == 4, onForward() { return nil }
                return event

            case .swipe:
                if event.deltaX > 0, onBack() { return nil }
                if event.deltaX < 0, onForward() { return nil }
                return event

            case .scrollWheel:
                handleTwoFingerSwipe(event)
                return event

            default:
                return event
            }
        }

        private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // A form of Amigos closes its own dialogs first and says so itself.
            if SocialWebView.owns(event.window?.firstResponder) { return event }

            // Escape with no modifiers closes dropdown -> side panel -> expanded player.
            if event.keyCode == 53, modifiers.isEmpty {
                return onEscape() ? nil : event
            }

            return event
        }

        private func handleTwoFingerSwipe(_ event: NSEvent) {
            guard event.hasPreciseScrollingDeltas else { return }

            switch event.phase {
            case .began:
                swipeAccumulatedX = 0
                swipeAccumulatedY = 0
                swipeHandled = false

            case .changed:
                guard !swipeHandled else { return }
                guard !isPointerInHorizontalScrollView(event) else {
                    swipeHandled = true
                    return
                }
                swipeAccumulatedX += event.scrollingDeltaX
                swipeAccumulatedY += event.scrollingDeltaY

                let absX = abs(swipeAccumulatedX)
                let absY = abs(swipeAccumulatedY)
                guard absX > 60, absX > absY * 2.2 else { return }

                // Natural scrolling: swiping fingers right produces positive deltaX -> go back.
                let goBack = event.isDirectionInvertedFromDevice
                    ? swipeAccumulatedX > 0
                    : swipeAccumulatedX < 0
                swipeHandled = true
                _ = goBack ? onBack() : onForward()

            case .ended, .cancelled:
                swipeAccumulatedX = 0
                swipeAccumulatedY = 0
                swipeHandled = false

            default:
                break
            }
        }

        private func isPointerInHorizontalScrollView(_ event: NSEvent) -> Bool {
            guard let contentView = window?.contentView else { return false }
            var current = contentView.hitTest(event.locationInWindow)
            while let view = current {
                if let scrollView = view as? NSScrollView,
                   let documentView = scrollView.documentView,
                   documentView.bounds.width > scrollView.contentView.bounds.width + 1 {
                    return true
                }
                current = view.superview
            }
            return false
        }

        private func removeEventMonitor() {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
        }

        private func removeMonitors() {
            removeEventMonitor()
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
                self.closeObserver = nil
            }
            if let becomeKeyObserver {
                NotificationCenter.default.removeObserver(becomeKeyObserver)
                self.becomeKeyObserver = nil
            }
        }

        func stop() {
            removeMonitors()
            onBack = { false }
            onForward = { false }
            onEscape = { false }
        }
    }
}
