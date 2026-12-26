import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let supportedAudioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac"]

/// Root window shell of Openfy for macOS: sidebar, integrated toolbar with global search,
/// per-section navigation content (`PageContent`), right-side panel slot (`SidePanel`),
/// `ContinueBanner` + `FloatingPlayer` capsule, `NoticeCenter` overlays, audio file drop import,
/// mouse side-button and two-finger swipe navigation, and frame-wide Album/Artist tinting.
///
/// The root scene (`OpenfyMacApp`) already applies `.windowPhase()`, so visibility is read via `scenePhase`.
struct MainWindow<SideContent: View>: View {
    private let macOverride: MacServices?
    @ViewBuilder private let sidePanelContent: (PlayerPanel) -> SideContent

    @Environment(\.openfyColors) private var baseColors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var windowSize = CGSize(
        width: ShellMetrics.windowDefaultWidth,
        height: ShellMetrics.windowDefaultHeight
    )
    @State private var searchDropdown = ShellSearchDropdownState()
    @State private var detailSurfaces: [SidebarItem: MacDetailSurface] = [:]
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

    private var isNarrow: Bool {
        windowSize.width < ShellMetrics.narrowBreakpoint
    }

    private var activeDetailSurface: MacDetailSurface? {
        detailSurfaces[mac.navigation.section]
    }

    private var activeColors: OpenfyColors {
        activeDetailSurface?.colors ?? baseColors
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
        shellRoot
            .environment(\.openfyColors, activeColors)
            .environment(\.openfyWindowWidth, windowSize.width)
            .environment(\.openfyShellBottomInset, bottomClearance)
            .environment(\.macOpenImportFiles, { isImporterPresented = true })
            .environment(\.reportMacDetailSurface, { id, surface in
                let section = mac.navigation.section
                if let surface {
                    detailSurfaces[section] = surface
                } else {
                    // The section may already have changed when the page goes away.
                    detailSurfaces = detailSurfaces.filter { $0.value.id != id }
                }
            })
            .confirmsDownloadRemoval()
            .importsAudioFiles(isPresented: $isImporterPresented, isImporting: $isImporting)
            .frame(minWidth: ShellMetrics.windowMinWidth, minHeight: ShellMetrics.windowMinHeight)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                windowSize = newSize
            }
            .dropDestination(for: URL.self) { urls, _ in
                handleDroppedAudioFiles(urls)
            } isTargeted: { targeted in
                isFileDropTargeted = targeted
            }
            .overlay {
                if isFileDropTargeted {
                    audioDropOverlay
                }
            }
            .background {
                ShellInputMonitor(
                    onBack: {
                        guard mac.navigation.canGoBack else { return false }
                        mac.navigation.back()
                        return true
                    },
                    onForward: {
                        guard mac.navigation.canGoForward else { return false }
                        mac.navigation.forward()
                        return true
                    },
                    onFocusSearch: {
                        mac.navigation.focusSearch()
                        return true
                    },
                    onEscape: {
                        handleEscape()
                    }
                )
            }
            .background { PlaybackFailureAnnouncer() }
            .onAppear {
                checkStartupNoticesIfNeeded()
            }
            .sheet(item: $pendingReleaseNotes, onDismiss: {
                ReleaseNotes.markSeen(ReleaseNotes.currentVersion, defaults: services.preferencesDefaults)
            }) { pending in
                ReleaseNotesSheet(pending: pending)
                    .environment(\.openfyColors, baseColors)
                    .frame(minWidth: 520, minHeight: 480)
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
            Sidebar(
                navigation: mac.navigation,
                link: mac.link,
                windows: mac.windows,
                detailSurface: activeDetailSurface,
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
        .background(windowBackground)
        .accessibilityHidden(mac.navigation.expanded)
        .overlay {
            if mac.navigation.expanded {
                ExpandedPlayer()
                    .environment(\.openfyColors, baseColors)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: ShellMetrics.reducedFadeDuration)
                       : .easeOut(duration: ShellMetrics.sidePanelDuration), value: mac.navigation.expanded)
    }

    @ViewBuilder
    private var windowBackground: some View {
        if let surface = activeDetailSurface {
            LinearGradient(
                colors: [surface.colors.bg, surface.bottomColor],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        } else {
            OpenfyScreenBackground()
        }
    }

    // MARK: - Main Detail Pane (Toolbar + Content + Side Panel + Floating Player + Notices)

    private var detailPane: some View {
        let isToolbarOverlay = activeDetailSurface?.toolbarOverlay == true

        return ZStack(alignment: .topLeading) {
            windowBackground

            if isToolbarOverlay {
                ZStack(alignment: .top) {
                    contentAndSidePanelArea
                    toolbarView
                }
            } else {
                VStack(spacing: 0) {
                    toolbarView
                    contentAndSidePanelArea
                }
            }

            if searchDropdown.isOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        searchDropdown.close()
                    }
                    .zIndex(39)

                SearchSuggestionsDropdown(
                    search: mac.services.search,
                    dropdown: searchDropdown,
                    navigation: mac.navigation,
                    isNarrow: isNarrow
                )
                .padding(.top, ShellMetrics.toolbarHeight - 4 + ShellMetrics.searchDropdownTopOffset)
                .padding(.leading, searchDropdownLeadingOffset)
                .zIndex(42)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.97, anchor: .topLeading).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            // Behind the expanded player it would keep redrawing the clock for nobody.
            if !mac.navigation.expanded { floatingBottomStack }
        }
        .noticeOverlay(
            edge: .bottom,
            inset: bottomClearance + Theme.Spacing.xs,
            failures: !mac.navigation.expanded
        )
        .animation(reduceMotion ? nil : .easeOut(duration: ShellMetrics.popoverDuration), value: searchDropdown.isOpen)
    }

    private var searchDropdownLeadingOffset: CGFloat {
        let toolbarPad = isNarrow ? ShellMetrics.toolbarPaddingCompact : ShellMetrics.toolbarPaddingWide
        // Back (30) + gap (4) + Forward (30) + toolbar spacing (12 or 8)
        let arrowsWidth = ShellMetrics.toolbarIconSize * 2 + 4 + (isNarrow ? 8 : 12)
        return toolbarPad + arrowsWidth
    }

    private var toolbarView: some View {
        Toolbar(
            navigation: mac.navigation,
            search: mac.services.search,
            dropdown: searchDropdown,
            windows: mac.windows,
            detailSurface: activeDetailSurface,
            isNarrow: isNarrow,
            isImporting: isImporting,
            onImportFiles: { isImporterPresented = true }
        )
        .zIndex(12)
    }

    // MARK: - Content Area + Row 15 Side Panel

    private var contentAndSidePanelArea: some View {
        let panelInset = ShellMetrics.sidePanelInset(isNarrow: isNarrow)
        let panelBottom = ShellMetrics.sidePanelBottomClearance(isNarrow: isNarrow)
        let panelTransition: AnyTransition = reduceMotion
            ? .opacity
            : .move(edge: .trailing).combined(with: .opacity)

        return ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    topBanners
                    PageContent(navigation: mac.navigation)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Row 15: When wide enough (>= 1000 pt), content narrows to accommodate the side panel.
                if !isNarrow, let activePanel = mac.navigation.panel {
                    SidePanel(
                        panel: activePanel,
                        isOverlay: false,
                        onClose: { mac.navigation.closePanel() }
                    ) {
                        sidePanelContent(activePanel)
                    }
                    .padding(.top, activeColors.style == .minimal ? 0 : panelInset)
                    .padding(.trailing, activeColors.style == .minimal ? 0 : panelInset)
                    .padding(.bottom, activeColors.style == .minimal ? 0 : panelBottom)
                    .transition(panelTransition)
                }
            }

            // Row 15: Only at narrow widths (< 1000 pt, e.g. 860 pt) does the side panel overlay content.
            if isNarrow, let activePanel = mac.navigation.panel {
                SidePanel(
                    panel: activePanel,
                    isOverlay: true,
                    onClose: { mac.navigation.closePanel() }
                ) {
                    sidePanelContent(activePanel)
                }
                .padding(.top, activeColors.style == .minimal ? 0 : panelInset)
                .padding(.trailing, activeColors.style == .minimal ? 0 : panelInset)
                .padding(.bottom, activeColors.style == .minimal ? 0 : panelBottom)
                .zIndex(26)
                .transition(panelTransition)
            }
        }
        .animation(
            reduceMotion
                ? .easeOut(duration: ShellMetrics.reducedFadeDuration)
                : .easeOut(duration: ShellMetrics.sidePanelDuration),
            value: mac.navigation.panel
        )
    }

    @ViewBuilder
    private var topBanners: some View {
        VStack(spacing: Theme.Spacing.xs) {
            if let warning = mac.services.libraryWarning, !isLibraryWarningBannerDismissed {
                ShellWarningBanner(
                    title: AppearancePreferences.localized("Biblioteca temporal", locale: locale),
                    message: warning,
                    onDismiss: { isLibraryWarningBannerDismissed = true }
                )
            }

            if let failure = NoticeCenter.shared.failure {
                ShellFailureBanner(
                    failure: failure,
                    onDismiss: { NoticeCenter.shared.dismissFailure() }
                )
            }
        }
        .padding(.horizontal, isNarrow ? ShellMetrics.pageHorizontalPaddingCompact : ShellMetrics.pageHorizontalPaddingWide)
        .padding(.top, (mac.services.libraryWarning != nil && !isLibraryWarningBannerDismissed) || NoticeCenter.shared.failure != nil ? Theme.Spacing.sm : 0)
    }

    // MARK: - Bottom Floating Stack (ContinueBanner + FloatingPlayer)

    private var floatingBottomStack: some View {
        VStack(spacing: ShellMetrics.continueBannerGap) {
            ContinueBanner(link: mac.link)
            FloatingPlayer(
                intent: mac.intent,
                link: mac.link,
                navigation: mac.navigation,
                windows: mac.windows,
                isNarrow: isNarrow
            )
        }
        .padding(.horizontal, ShellMetrics.floatingHorizontalMargin)
        .padding(.bottom, ShellMetrics.floatingBottomGap(isNarrow: isNarrow))
        .zIndex(30)
    }

    // MARK: - Audio Drop Overlay & Import Handling

    private var audioDropOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: activeColors.radii.shell, style: .continuous)
        return ZStack {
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
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func handleDroppedAudioFiles(_ urls: [URL]) -> Bool {
        let validURLs = urls.filter { url in
            guard url.isFileURL else { return false }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard !isDirectory else { return false }
            return supportedAudioExtensions.contains(url.pathExtension.lowercased())
        }
        guard !validURLs.isEmpty, !isImporting else { return false }

        // Runs to the end even if the window closes.
        isImporting = true
        let library = mac.services.library
        Task { @MainActor in
            defer { isImporting = false }
            let summary = await library.importFiles(validURLs)
            if !summary.failed.isEmpty {
                dropErrorMessage = Self.importSummaryMessage(summary, locale: locale)
            } else if summary.imported > 0 {
                NoticeCenter.shared.show(.imported(summary.imported))
            } else {
                dropSummaryMessage = Self.importSummaryMessage(summary, locale: locale)
            }
        }
        return true
    }

    private static func importSummaryMessage(_ summary: ImportSummary, locale: Locale) -> String {
        var parts: [String] = []
        if summary.imported == 1 {
            parts.append(AppearancePreferences.localized("Se importó 1 canción.", locale: locale))
        } else if summary.imported > 1 {
            parts.append(String(
                format: AppearancePreferences.localized("Se importaron %lld canciones.", locale: locale),
                summary.imported
            ))
        } else {
            parts.append(AppearancePreferences.localized("No se importaron canciones nuevas.", locale: locale))
        }

        if summary.duplicates == 1 {
            parts.append(AppearancePreferences.localized("1 duplicada omitida.", locale: locale))
        } else if summary.duplicates > 1 {
            parts.append(String(
                format: AppearancePreferences.localized("%lld duplicadas omitidas.", locale: locale),
                summary.duplicates
            ))
        }

        if summary.failed.count == 1 {
            parts.append(AppearancePreferences.localized("1 archivo falló al importar.", locale: locale))
        } else if summary.failed.count > 1 {
            parts.append(String(
                format: AppearancePreferences.localized("%lld archivos fallaron al importar.", locale: locale),
                summary.failed.count
            ))
        }
        return parts.joined(separator: " ")
    }

    // MARK: - Escape & Startup Notices

    private func handleEscape() -> Bool {
        if searchDropdown.isOpen {
            searchDropdown.close()
            return true
        }
        return mac.navigation.handleEscape()
    }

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
    let onFocusSearch: () -> Bool
    let onEscape: () -> Bool

    func makeNSView(context: Context) -> Probe {
        Probe()
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.onBack = onBack
        view.onForward = onForward
        view.onFocusSearch = onFocusSearch
        view.onEscape = onEscape
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.stop()
    }

    @MainActor
    final class Probe: NSView {
        var onBack: () -> Bool = { false }
        var onForward: () -> Bool = { false }
        var onFocusSearch: () -> Bool = { false }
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

            // Escape with no modifiers closes dropdown -> side panel -> expanded player.
            if event.keyCode == 53, modifiers.isEmpty {
                return onEscape() ? nil : event
            }

            // Command-only fallback shortcuts (ShortcutRouter runs first when C3 implements it).
            if modifiers == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
                switch chars {
                case "k", "f":
                    return onFocusSearch() ? nil : event
                case "[":
                    return onBack() ? nil : event
                case "]":
                    return onForward() ? nil : event
                default:
                    break
                }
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
            onFocusSearch = { false }
            onEscape = { false }
        }
    }
}
