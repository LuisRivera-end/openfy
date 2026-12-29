import AppKit
import SwiftUI

/// Independent macOS Settings window (`⌘,`) with grouped sidebar navigation across all `SettingsPage`
/// sections, zero truncated labels, native theme appearance (`NSApp.appearance`), and `.windowPhase()`.
struct SettingsWindow: View {
    @Binding private var page: SettingsPage?
    private let macOverride: MacServices?

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @State private var isCompact = false
    /// Stages frame, sidebar halves (7 + 6 rows), and detail content across frames so opening does not block.
    @State private var stage = 0

    init(page: Binding<SettingsPage?>) {
        self._page = page
        self.macOverride = nil
    }

    init(page: Binding<SettingsPage?>, mac: MacServices) {
        self._page = page
        self.macOverride = mac
    }

    private var mac: MacServices {
        macOverride ?? MacServices.shared
    }

    private var activePage: SettingsPage {
        page ?? .appearance
    }

    private var sidebarWidth: CGFloat {
        isCompact ? 196 : 228
    }

    var body: some View {
        let services = mac.services
        let currentPage = activePage
        SizedFillingLayout(fallback: CGSize(width: 780, height: 560)) {
            HStack(spacing: 0) {
                Group {
                    if stage > 0 {
                        SettingsSidebarColumn(
                            activePage: currentPage,
                            isCompact: isCompact,
                            showAllGroups: stage >= 2,
                            colors: colors,
                            locale: locale,
                            reduceTransparency: reduceTransparency,
                            reduceMotion: reduceMotion,
                            hairline: 1.0 / max(displayScale, 1.0),
                            onSelect: { page = $0 }
                        )
                    } else {
                        Color.clear
                    }
                }
                .frame(width: sidebarWidth)
                .frame(maxHeight: .infinity)

                SettingsDetailColumn(
                    activePage: currentPage,
                    showContent: stage >= 3,
                    mac: mac,
                    colors: colors,
                    onSelectPage: { page = $0 }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(OpenfyScreenBackground())
        .frame(minWidth: 780, minHeight: 560)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < 880
        } action: { compact in
            if isCompact != compact {
                isCompact = compact
            }
        }
        .background {
            SettingsWindowChrome()
        }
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
        .environmentObject(services.themeStore)
        .defaultAppStorage(services.preferencesDefaults)
        .windowPhase()
        .task {
            while stage < 3 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                stage += 1
            }
        }
        .onAppear {
            if page == nil {
                page = .appearance
            }
            applyAppearanceIfNeeded(services.themeStore.mode)
        }
        .onChange(of: services.themeStore.mode) { _, newMode in
            applyAppearanceIfNeeded(newMode)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsIdentifiers.window)
    }

    private func applyAppearanceIfNeeded(_ mode: ThemeMode) {
        mode.applyToActiveWindows()
    }
}

// MARK: - Isolated Settings Sidebar & Detail Columns

private struct SettingsSidebarColumn: View {
    let activePage: SettingsPage
    let isCompact: Bool
    let showAllGroups: Bool
    let colors: OpenfyColors
    let locale: Locale
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let hairline: CGFloat
    let onSelect: (SettingsPage) -> Void

    var body: some View {
        let visibleGroups = showAllGroups
            ? SettingsSidebarGroup.all
            : Array(SettingsSidebarGroup.all.prefix(2))
        let content = VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: ShellMetrics.sidebarTrafficLightLeading)
                Text("Ajustes")
                    .appFont(Theme.Typography(size: 13.5, relativeTo: .headline, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(visibleGroups) { group in
                        sidebarGroupView(group)
                    }
                }
                .padding(.horizontal, isCompact ? 8 : 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)

            if showAllGroups {
                sidebarVersionFooter
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsIdentifiers.sidebar)

        // Keep one view identity across styles so switching to/from Clay does not rebuild the sidebar.
        let isClay = colors.style == .clay
        content
            .clipShape(SettingsSidebarClip(radius: isClay ? ShellMetrics.clayShellRadius : nil))
            .background {
                if isClay {
                    Color.clear.openfySurface(.surface, cornerRadius: ShellMetrics.clayShellRadius)
                } else {
                    sidebarBackground
                }
            }
            .overlay(alignment: .trailing) {
                if !isClay {
                    Rectangle()
                        .fill(colors.line)
                        .frame(width: hairline)
                        .accessibilityHidden(true)
                }
            }
            .padding(isClay ? ShellMetrics.clayOuterPadding : 0)
    }

    @ViewBuilder
    private var sidebarBackground: some View {
        if colors.style == .minimal || reduceTransparency {
            colors.surface
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                colors.surface.opacity(colors.isDark ? 0.72 : 0.78)
            }
        }
    }

    private func sidebarGroupView(_ group: SettingsSidebarGroup) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(group.titleKey))
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)

            ForEach(group.pages, id: \.self) { item in
                SettingsSidebarRow(
                    page: item,
                    isActive: activePage == item,
                    isCompact: isCompact,
                    colors: colors,
                    reduceMotion: reduceMotion,
                    hairline: hairline
                ) {
                    onSelect(item)
                }
            }
        }
    }

    private var sidebarVersionFooter: some View {
        let version = ReleaseNotes.displayVersion(ReleaseNotes.currentVersion, locale: locale)
        return VStack(spacing: 0) {
            OpenfyDivider()
            HStack(spacing: 6) {
                OpenfyBrandMark(size: 16, isTinted: false)
                Spacer(minLength: 4)
                Text(verbatim: version)
                    .appFont(.caption2)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Openfy \(version)"))
    }
}

private struct SettingsSidebarClip: Shape {
    let radius: CGFloat?

    func path(in rect: CGRect) -> Path {
        guard let radius else { return Path(rect.insetBy(dx: -4_000, dy: -4_000)) }
        return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
    }
}

private struct SettingsDetailColumn: View {
    let activePage: SettingsPage
    let showContent: Bool
    let mac: MacServices
    let colors: OpenfyColors
    let onSelectPage: (SettingsPage) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                Text(LocalizedStringKey(activePage.settingsTitleKey))
                    .appFont(Theme.Typography(size: 16, relativeTo: .title3, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Spacing.sm)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(height: 46)
            .overlay(alignment: .bottom) {
                OpenfyDivider()
            }

            Group {
                if showContent { detailContent } else { StagedLoadingIndicator(tint: colors.accentText) }
            }
            .frame(maxWidth: activePage.usesFullWidth ? .infinity : 780, maxHeight: .infinity, alignment: .topLeading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsIdentifiers.content)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch activePage {
        case .appearance:
            PersonalizationView()
        case .playback:
            SettingsPlaybackPage(onOpenScenes: { onSelectPage(.scenes) })
        case .equalizer:
            EqualizerView()
        case .scenes:
            ScenesSettingsPage()
        case .lyrics:
            LyricsSettingsPage(onOpenScenes: { onSelectPage(.scenes) })
        case .mac:
            MacSettingsPage(windows: mac.windows)
        case .shortcuts:
            ShortcutsPage()
        case .library:
            LibrarySettingsPage(onOpenSearch: {
                mac.navigation.focusSearch()
                mac.windows?.showMain()
            })
        case .devices:
            DevicesPage(link: mac.link)
        case .downloads:
            DownloadsSettingsPage()
        case .updates:
            // Provided by block C3 (`macos/Openfy/Settings/UpdatesPage.swift`).
            UpdatesPage()
        case .contact:
            SettingsContactPage()
        case .about:
            AboutPage()
        }
    }
}

// MARK: - Sidebar Grouping & Labels (Row 1: zero truncation)

struct SettingsSidebarGroup: Identifiable, Sendable {
    let id: String
    let titleKey: String
    let pages: [SettingsPage]

    /// Same functional order as iOS Settings, plus Mac & Shortcuts. Covers every `SettingsPage` case once.
    static let all: [SettingsSidebarGroup] = [
        SettingsSidebarGroup(
            id: "personalization",
            titleKey: "Personalización",
            pages: [.appearance, .playback, .equalizer, .scenes, .lyrics]
        ),
        SettingsSidebarGroup(
            id: "mac",
            titleKey: "Mac",
            pages: [.mac, .shortcuts]
        ),
        SettingsSidebarGroup(
            id: "library",
            titleKey: "Biblioteca",
            pages: [.library, .devices, .downloads]
        ),
        SettingsSidebarGroup(
            id: "support",
            titleKey: "Soporte",
            pages: [.updates, .contact, .about]
        ),
    ]
}

extension SettingsPage {
    /// Short, unambiguous sidebar label that never truncates at 196 pt or 228 pt.
    var sidebarTitleKey: String {
        switch self {
        case .appearance: return "Tema y colores"
        case .playback: return "Reproducción"
        case .equalizer: return "Ecualizador"
        case .scenes: return "Escenas"
        case .lyrics: return "Letras"
        case .mac: return "Mac y escritorio"
        case .shortcuts: return "Atajos"
        case .library: return "Tu música"
        case .devices: return "Tus equipos"
        case .downloads: return "Almacenamiento"
        case .updates: return "Actualizaciones"
        case .contact: return "Contacto"
        case .about: return "Acerca de"
        }
    }

    var settingsTitleKey: String {
        switch self {
        case .appearance: return "Tema y colores"
        case .playback: return "Reproducción y transiciones"
        case .equalizer: return "Ecualizador"
        case .scenes: return "Escenas"
        case .lyrics: return "Letras"
        case .mac: return "Mac y escritorio"
        case .shortcuts: return "Atajos de teclado"
        case .library: return "Tu música y Spotify"
        case .devices: return "Tus equipos"
        case .downloads: return "Almacenamiento"
        case .updates: return "Actualizaciones de GitHub"
        case .contact: return "contact.title"
        case .about: return "Acerca de"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: return "paintpalette"
        case .playback: return "play.rectangle"
        case .equalizer: return "slider.vertical.3"
        case .scenes: return "sparkles.rectangle.stack"
        case .lyrics: return "quote.bubble"
        case .mac: return "laptopcomputer"
        case .shortcuts: return "keyboard"
        case .library: return "music.note.list"
        case .devices: return "laptopcomputer.and.iphone"
        case .downloads: return "internaldrive"
        case .updates: return "arrow.down.circle"
        case .contact: return "envelope"
        case .about: return "info.circle"
        }
    }

    var usesFullWidth: Bool {
        self == .scenes
    }
}

private struct SettingsSidebarRow: View {
    let page: SettingsPage
    let isActive: Bool
    let isCompact: Bool
    let colors: OpenfyColors
    let reduceMotion: Bool
    let hairline: CGFloat
    let action: () -> Void

    @State private var isHovered = false

    private var rowHeight: CGFloat {
        isCompact ? ShellMetrics.navRowHeightCompact : ShellMetrics.navRowHeightWide
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: page.systemImage)
                    .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? colors.accent : colors.secondaryForeground)
                    .frame(width: 18, alignment: .center)
                    .accessibilityHidden(true)

                Text(LocalizedStringKey(page.sidebarTitleKey))
                    .appFont(Theme.Typography(
                        size: isCompact ? 12.5 : 13,
                        relativeTo: .body,
                        emphasis: isActive ? .semibold : .medium
                    ))
                    .foregroundStyle(isActive ? (colors.style == .clay ? colors.accentText : colors.text) : colors.secondaryForeground)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, isCompact ? 8 : 10)
            .frame(maxWidth: .infinity, minHeight: max(rowHeight, ShellMetrics.minClickTarget), alignment: .leading)
            .background { rowBackground }
            .overlay(alignment: .leading) {
                if isActive && colors.style != .clay {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(colors.accent)
                        .frame(width: ShellMetrics.activeIndicatorWidth, height: max(12, rowHeight - 14))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: ShellMetrics.selectionDuration)) {
                    isHovered = hovering
                }
            }
        }
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(SettingsIdentifiers.sidebarItem(page))
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isActive {
            switch colors.style {
            case .clay:
                Color.clear
                    .openfySurface(.well, cornerRadius: colors.radii.control)
            case .minimal:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(colors.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(colors.line, lineWidth: hairline)
                    )
            case .classic, .glass:
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(colors.raised)
            }
        } else if isHovered {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(colors.overlay.opacity(0.06))
        }
    }
}

// MARK: - Window Chrome & Shortcut Forwarding

/// Configures the integrated Settings titlebar and forwards window-local key events to `ShortcutRouter`.
/// Explicitly removes its observer and event monitor on window close and view dismantle.
private struct SettingsWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }

    @MainActor
    final class Probe: NSView {
        private var eventMonitor: Any?
        private var closeObserver: NSObjectProtocol?
        private var becomeKeyObserver: NSObjectProtocol?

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
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            if window.styleMask.contains(.titled), !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            installMonitors(for: window)
        }

        private func installMonitors(for window: NSWindow) {
            removeMonitors()
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.removeEventMonitor() }
            }
            becomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.ensureEventMonitor() }
            }
            ensureEventMonitor()
        }

        private func ensureEventMonitor() {
            guard eventMonitor == nil, window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let currentWindow = self.window, event.window === currentWindow else {
                        return event
                    }
                    return ShortcutRouter.shared.handle(event) ? nil : event
                }
            }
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
        }
    }
}
