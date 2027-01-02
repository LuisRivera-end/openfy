import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// Single source of truth for macOS shell geometry, breakpoints, motion timings,
/// and accessibility identifiers, matching `output/macos-1.0/mockups/medidas.md`.
enum ShellMetrics {
    // MARK: - Window dimensions

    static let windowDefaultWidth: CGFloat = 1180
    static let windowDefaultHeight: CGFloat = 760
    static let windowMinWidth: CGFloat = 860
    static let windowMinHeight: CGFloat = 600
    static let narrowBreakpoint: CGFloat = 1000
    static let readableMaxWidth: CGFloat = 720
    static let minClickTarget: CGFloat = 28

    // MARK: - Sidebar

    static let sidebarMinWidth: CGFloat = 220
    static let sidebarIdealWidth: CGFloat = 244
    static let sidebarMaxWidth: CGFloat = 300
    static let sidebarCompactWidth: CGFloat = 212
    static let sidebarTrafficLightLeading: CGFloat = 70
    static let clayOuterPadding: CGFloat = 10
    static let clayShellRadius: CGFloat = 26
    static let logoSizeWide: CGFloat = 24
    static let logoSizeCompact: CGFloat = 22
    static let navRowHeightWide: CGFloat = 31
    static let navRowHeightCompact: CGFloat = 28
    static let collectionThumbWide: CGFloat = 36
    static let collectionThumbCompact: CGFloat = 31
    static let activeIndicatorWidth: CGFloat = 3
    static let peerDotSize: CGFloat = 7

    // MARK: - Integrated toolbar & global search

    static let toolbarHeight: CGFloat = 52
    static let toolbarPaddingWide: CGFloat = 22
    static let toolbarPaddingCompact: CGFloat = 14
    static let toolbarIconSize: CGFloat = 30
    static let searchFieldWidthWide: CGFloat = 288
    static let searchFieldWidthCompact: CGFloat = 246
    static let searchFieldHeight: CGFloat = 34
    static let searchDropdownWidthWide: CGFloat = 348
    static let searchDropdownWidthCompact: CGFloat = 310
    static let searchDropdownTopOffset: CGFloat = 4
    static let importButtonHeight: CGFloat = 29

    // MARK: - Floating player capsule & continue banner

    static let floatingMaxWidth: CGFloat = 836
    static let floatingHeightWide: CGFloat = 68
    static let floatingHeightCompact: CGFloat = 62
    static let floatingBottomGapWide: CGFloat = 18
    static let floatingBottomGapCompact: CGFloat = 14
    static let floatingHorizontalMargin: CGFloat = 18
    static let floatingEmptyWidth: CGFloat = 116
    static let floatingEmptyHeight: CGFloat = 60
    static let floatingCoverWide: CGFloat = 40
    static let floatingCoverCompact: CGFloat = 36
    static let floatingPlaySizeWide: CGFloat = 36
    static let floatingPlaySizeCompact: CGFloat = 34
    static let floatingButtonSizeWide: CGFloat = 32
    static let floatingButtonSizeCompact: CGFloat = 28
    static let floatingProgressHeight: CGFloat = 3
    static let floatingProgressActiveHeight: CGFloat = 5
    static let continueBannerGap: CGFloat = 8
    static let clayFloatingRadius: CGFloat = 28
    static let minimalFloatingRadius: CGFloat = 16

    // MARK: - Right side panel (Queue & Lyrics)

    static let sidePanelWidthWide: CGFloat = 332
    static let sidePanelWidthCompact: CGFloat = 292
    static let sidePanelInsetWide: CGFloat = 12
    static let sidePanelInsetCompact: CGFloat = 10
    static let sidePanelRadius: CGFloat = 20
    static let sidePanelBottomClearanceWide: CGFloat = 98
    static let sidePanelBottomClearanceCompact: CGFloat = 84

    // MARK: - Page layout & bottom clearance

    static let pageHorizontalPaddingWide: CGFloat = 24
    static let pageHorizontalPaddingCompact: CGFloat = 16
    static let pageTopPaddingWide: CGFloat = 16
    static let pageTopPaddingCompact: CGFloat = 12
    static let contentBottomInsetWide: CGFloat = 102
    static let contentBottomInsetCompact: CGFloat = 90

    // MARK: - Motion cadences (seconds)

    static let selectionDuration: Double = 0.14
    static let popoverDuration: Double = 0.18
    static let sidePanelDuration: Double = 0.22
    static let capsuleDuration: Double = 0.24
    static let toolbarWashDuration: Double = 0.20
    static let reducedFadeDuration: Double = 0.12

    // MARK: - Dynamic helpers

    static func sidebarWidth(isNarrow: Bool) -> CGFloat {
        isNarrow ? sidebarCompactWidth : sidebarIdealWidth
    }

    static func floatingHeight(isNarrow: Bool) -> CGFloat {
        isNarrow ? floatingHeightCompact : floatingHeightWide
    }

    static func floatingBottomGap(isNarrow: Bool) -> CGFloat {
        isNarrow ? floatingBottomGapCompact : floatingBottomGapWide
    }

    static func contentBottomInset(isNarrow: Bool, hasBanner: Bool = false) -> CGFloat {
        let base = isNarrow ? contentBottomInsetCompact : contentBottomInsetWide
        return hasBanner ? base + 46 : base
    }

    static func sidePanelWidth(isNarrow: Bool) -> CGFloat {
        isNarrow ? sidePanelWidthCompact : sidePanelWidthWide
    }

    static func sidePanelInset(isNarrow: Bool) -> CGFloat {
        isNarrow ? sidePanelInsetCompact : sidePanelInsetWide
    }

    static func sidePanelBottomClearance(isNarrow: Bool) -> CGFloat {
        isNarrow ? sidePanelBottomClearanceCompact : sidePanelBottomClearanceWide
    }

    static func collectionThumbCornerRadius(for style: ThemeStyle) -> CGFloat {
        switch style {
        case .clay: return 11
        case .minimal: return 4
        case .classic, .glass: return 8
        }
    }
}

// MARK: - Accessibility Identifiers

enum MacShellIdentifiers {
    static let window = "openfy.mac.window"
    static let sidebar = "openfy.mac.sidebar"
    static let brandMark = "openfy.mac.sidebar.brand"
    static let navHome = "openfy.mac.sidebar.home"
    static let navLibrary = "openfy.mac.sidebar.library"
    static let navHistory = "openfy.mac.sidebar.history"
    static let navRecap = "openfy.mac.sidebar.recap"
    static let navMostPlayed = "openfy.mac.sidebar.mostPlayed"
    static let navFavorites = "openfy.mac.sidebar.favorites"
    static let navDownloads = "openfy.mac.sidebar.downloads"
    static let createPlaylist = "openfy.mac.sidebar.createPlaylist"
    static let peerStatus = "openfy.mac.sidebar.peerStatus"
    static func playlistRow(_ id: String) -> String { "openfy.mac.sidebar.playlist.\(id)" }

    static let toolbar = "openfy.mac.toolbar"
    static let socialButton = "openfy.mac.toolbar.social"
    static let backButton = "openfy.mac.toolbar.back"
    static let forwardButton = "openfy.mac.toolbar.forward"
    static let searchField = "openfy.mac.toolbar.search"
    static let searchClear = "openfy.mac.toolbar.search.clear"
    static let searchDropdown = "openfy.mac.toolbar.search.dropdown"
    static let importButton = "openfy.mac.toolbar.import"
    static let settingsButton = "openfy.mac.toolbar.settings"

    static let floatingPlayer = "openfy.mac.player.floating"
    static let floatingEmpty = "openfy.mac.player.empty"
    static let floatingShuffle = "openfy.mac.player.shuffle"
    static let floatingPrevious = "openfy.mac.player.previous"
    static let floatingPlayPause = "openfy.mac.player.playPause"
    static let floatingNext = "openfy.mac.player.next"
    static let floatingRepeat = "openfy.mac.player.repeat"
    static let floatingFavorite = "openfy.mac.player.favorite"
    static let floatingProgress = "openfy.mac.player.progress"
    static let floatingLyrics = "openfy.mac.player.lyrics"
    static let floatingQueue = "openfy.mac.player.queue"
    static let floatingVolume = "openfy.mac.player.volume"
    static let floatingExpand = "openfy.mac.player.expand"
    static let floatingMore = "openfy.mac.player.more"

    static let continueBanner = "openfy.mac.continueBanner"
    static let continueAction = "openfy.mac.continueBanner.action"
    static let continueDismiss = "openfy.mac.continueBanner.dismiss"

    static let sidePanel = "openfy.mac.sidePanel"
    static let sidePanelClose = "openfy.mac.sidePanel.close"
    static let pageHeaderTitle = "openfy.mac.pageHeader.title"
}

// MARK: - Song Drag Payload (shared between SongTable and Sidebar playlists)

/// Transferable payload for dragging one or more library songs onto a sidebar playlist.
struct MacDraggedSongs: Codable, Equatable, Hashable, Sendable, Transferable {
    let songIds: [String]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

// MARK: - Frame-wide Detail Surface Tinting (Album & Artist pages)

/// Palette and chrome overrides reported by tinted detail pages (Album, Artist, Favorites)
/// so the entire macOS window frame—sidebar, logo, toolbar, side panel, and floating player—adopts the tint.
struct MacDetailSurface: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case album
        case artist
        case favorites
        case profile
    }

    let id: UUID
    let kind: Kind
    let colors: OpenfyColors
    let bottomColor: Color
    let sidebarBleedColor: Color?
    let toolbarOverlay: Bool
    let toolbarWashOpacity: Double

    init(
        id: UUID,
        kind: Kind,
        colors: OpenfyColors,
        bottomColor: Color? = nil,
        sidebarBleedColor: Color? = nil,
        toolbarOverlay: Bool = false,
        toolbarWashOpacity: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.colors = colors
        self.bottomColor = bottomColor ?? colors.bg
        self.sidebarBleedColor = sidebarBleedColor
        self.toolbarOverlay = toolbarOverlay
        self.toolbarWashOpacity = toolbarWashOpacity
    }
}

private struct ReportMacDetailSurfaceKey: EnvironmentKey {
    static let defaultValue: (UUID, MacDetailSurface?) -> Void = { _, _ in }
}

private struct OpenfyShellBottomInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = ShellMetrics.contentBottomInsetWide
}

private struct OpenfyWindowWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = ShellMetrics.windowDefaultWidth
}

private struct MacOpenImportFilesKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var reportMacDetailSurface: (UUID, MacDetailSurface?) -> Void {
        get { self[ReportMacDetailSurfaceKey.self] }
        set { self[ReportMacDetailSurfaceKey.self] = newValue }
    }

    /// Reserved bottom inset so scrollable content is never obscured by the floating player capsule.
    var openfyShellBottomInset: CGFloat {
        get { self[OpenfyShellBottomInsetKey.self] }
        set { self[OpenfyShellBottomInsetKey.self] = newValue }
    }

    /// Current width of the main macOS window in points.
    var openfyWindowWidth: CGFloat {
        get { self[OpenfyWindowWidthKey.self] }
        set { self[OpenfyWindowWidthKey.self] = newValue }
    }

    /// Presents the shell's shared audio file importer.
    var macOpenImportFiles: () -> Void {
        get { self[MacOpenImportFilesKey.self] }
        set { self[MacOpenImportFilesKey.self] = newValue }
    }
}

private struct MacDetailSurfaceModifier: ViewModifier {
    @Environment(\.reportMacDetailSurface) private var report
    @State private var id = UUID()

    let kind: MacDetailSurface.Kind
    let colors: OpenfyColors
    let bottomColor: Color?
    let sidebarBleedColor: Color?
    let toolbarOverlay: Bool
    let toolbarWashOpacity: Double

    func body(content: Content) -> some View {
        let surface = MacDetailSurface(
            id: id,
            kind: kind,
            colors: colors,
            bottomColor: bottomColor,
            sidebarBleedColor: sidebarBleedColor,
            toolbarOverlay: toolbarOverlay,
            toolbarWashOpacity: toolbarWashOpacity
        )
        content
            .onAppear { report(id, surface) }
            .onChange(of: surface) { _, updated in report(id, updated) }
            .onDisappear { report(id, nil) }
    }
}

extension View {
    /// Reports a tinted detail palette up to `MainWindow` so the entire window frame reflects it.
    func macDetailSurface(
        kind: MacDetailSurface.Kind,
        colors: OpenfyColors,
        bottomColor: Color? = nil,
        sidebarBleedColor: Color? = nil,
        toolbarOverlay: Bool = false,
        toolbarWashOpacity: Double = 0
    ) -> some View {
        modifier(MacDetailSurfaceModifier(
            kind: kind,
            colors: colors,
            bottomColor: bottomColor,
            sidebarBleedColor: sidebarBleedColor,
            toolbarOverlay: toolbarOverlay,
            toolbarWashOpacity: toolbarWashOpacity
        ))
    }
}
