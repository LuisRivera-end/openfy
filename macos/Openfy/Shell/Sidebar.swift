import SwiftUI

/// Persistent macOS sidebar: official Openfy brand mark, primary navigation,
/// "Tu colección" with live artwork mosaics and counts, playlist creation and drag-drop,
/// empty playlist guidance, and Openfy Link peer status footer.
struct Sidebar: View {
    let navigation: MacNavigation
    let social: SocialModel
    let link: LinkModel
    let windows: (any MacWindows)?
    let detailSurface: MacDetailSurface?
    let isNarrow: Bool

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @State private var downloadCountCache = SidebarReadyDownloadCache()
    @State private var recapPeriodId: String?
    @State private var lastRecapRevision: Int?
    @State private var showCreatePlaylist = false
    @State private var newPlaylistName = ""
    @State private var renamingPlaylist: PlaylistRecord?
    @State private var renameText = ""
    @State private var deletingPlaylist: PlaylistRecord?
    @State private var playlistError: String?

    private var strings: SidebarLocalizedStrings {
        SidebarLocalizedStrings.forLocale(locale)
    }

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var readyDownloadCount: Int {
        downloadCountCache.count(in: library)
    }

    private var downloadsSubtitle: String {
        let count = readyDownloadCount
        if count > 0 {
            return String(format: strings.downloadsOnThisMacFormat, count)
        }
        return strings.onThisMac
    }

    private var primaryPeer: LinkPeer? {
        link.target
            ?? link.peers.first(where: { $0.status == .online })
            ?? link.peers.first
    }

    private var playlistErrorBinding: Binding<Bool> {
        Binding(
            get: { playlistError != nil },
            set: { if !$0 { playlistError = nil } }
        )
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renamingPlaylist != nil },
            set: { if !$0 { renamingPlaylist = nil } }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deletingPlaylist != nil },
            set: { if !$0 { deletingPlaylist = nil } }
        )
    }

    var body: some View {
        sidebarSurface
            .accessibilityIdentifier(MacShellIdentifiers.sidebar)
            .background {
                SidebarRecapDriver(navigation: navigation, library: library) { revision in
                    await refreshRecapAvailability(revision: revision)
                }
            }
            .alert("Crear playlist", isPresented: $showCreatePlaylist) {
                TextField("Nombre", text: $newPlaylistName)
                Button("Crear") { submitNewPlaylist() }
                Button("Cancelar", role: .cancel) { newPlaylistName = "" }
            } message: {
                Text("Escribe un nombre para tu nueva playlist.")
            }
            .alert("Cambiar nombre", isPresented: renameBinding) {
                TextField("Nombre", text: $renameText)
                Button("Guardar") { submitRenamePlaylist() }
                Button("Cancelar", role: .cancel) { renamingPlaylist = nil }
            } message: {
                Text("Escribe el nuevo nombre de la playlist.")
            }
            .alert(
                deletingPlaylist.map {
                    String(format: AppearancePreferences.localized("¿Eliminar «%@»?", locale: locale), $0.name)
                } ?? "",
                isPresented: deleteBinding
            ) {
                Button("Eliminar", role: .destructive) { confirmDeletePlaylist() }
                Button("Cancelar", role: .cancel) { deletingPlaylist = nil }
            } message: {
                Text("Las canciones seguirán en tu biblioteca.")
            }
            .alert("No se pudo completar", isPresented: playlistErrorBinding) {
                Button("Aceptar", role: .cancel) { playlistError = nil }
            } message: {
                Text(playlistError ?? "")
            }
    }

    private var sidebarSurface: some View {
        VStack(spacing: 0) {
            brandHeader
            // Prevents `NSHostingView.minSize()` from measuring every sidebar row on theme updates.
            SizedFillingLayout(fallback: CGSize(width: ShellMetrics.sidebarCompactWidth, height: 120)) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 10) {
                        primaryNavigationGroup
                        OpenfyDivider()
                            .padding(.horizontal, 6)
                        collectionGroup
                    }
                    .padding(.horizontal, isNarrow ? 8 : 10)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.automatic)
            }

            SidebarSocialIdentity(model: social)
                .padding(.horizontal, isNarrow ? 8 : 10)
                .padding(.bottom, primaryPeer == nil ? (isNarrow ? 8 : 10) : 6)

            if let peer = primaryPeer {
                SidebarPeerFooter(
                    peer: peer,
                    isControlled: link.target?.id == peer.id,
                    remote: link.target?.id == peer.id ? link.remote : nil,
                    onOpenDevices: { windows?.openSettings(.devices) }
                )
                .padding(.horizontal, isNarrow ? 8 : 10)
                .padding(.bottom, isNarrow ? 8 : 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(SidebarSurfaceChrome(detailSurface: detailSurface))
    }

    // MARK: - Brand Header

    private var brandHeader: some View {
        HStack(spacing: 0) {
            Spacer(minLength: ShellMetrics.sidebarTrafficLightLeading)
            Button {
                navigation.select(.home)
            } label: {
                OpenfyBrandMark(
                    size: isNarrow ? ShellMetrics.logoSizeCompact : ShellMetrics.logoSizeWide,
                    isTinted: detailSurface != nil
                )
            }
            .buttonStyle(.plain)
            .help(strings.home)
            .accessibilityLabel(Text("Openfy"))
            .accessibilityHint(Text("Ir a Inicio"))
            .accessibilityIdentifier(MacShellIdentifiers.brandMark)
        }
        .padding(.horizontal, isNarrow ? 12 : 16)
        .frame(height: ShellMetrics.toolbarHeight)
    }

    // MARK: - Navigation Group

    private var primaryNavigationGroup: some View {
        let labels = strings
        let line = hairline
        return VStack(alignment: .leading, spacing: 2) {
            SidebarNavRow(
                title: labels.home,
                systemImage: "house",
                selectedImage: "house.fill",
                isActive: navigation.section == .home && !navigation.isShowingHistory,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navHome
            ) {
                navigation.select(.home)
            }

            SidebarNavRow(
                title: labels.library,
                systemImage: "books.vertical",
                selectedImage: "books.vertical.fill",
                isActive: navigation.section == .library && !navigation.isShowingHistory,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navLibrary
            ) {
                navigation.select(.library)
            }

            SidebarNavRow(
                title: labels.history,
                systemImage: "clock",
                selectedImage: "clock.fill",
                isActive: navigation.isShowingHistory,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navHistory
            ) {
                navigation.openHistory()
            }

            if let periodId = recapPeriodId {
                SidebarNavRow(
                    title: labels.recap,
                    systemImage: "sparkles",
                    selectedImage: "sparkles",
                    isActive: false,
                    isNarrow: isNarrow,
                    reduceMotion: reduceMotion,
                    hairline: line,
                    identifier: MacShellIdentifiers.navRecap
                ) {
                    windows?.openRecap(periodId)
                }
            }
        }
    }

    // MARK: - "Tu colección" Group

    private var collectionGroup: some View {
        let labels = strings
        let line = hairline
        return VStack(alignment: .leading, spacing: 4) {
            SidebarCollectionHeader(createHelp: labels.createPlaylist) {
                newPlaylistName = ""
                showCreatePlaylist = true
            }

            SidebarCollectionRow(
                title: labels.mostPlayed,
                subtitle: labels.listeningHistory,
                artwork: .symbol("headphones"),
                isActive: navigation.section == .mostPlayed,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navMostPlayed
            ) {
                navigation.select(.mostPlayed)
            }

            SidebarCollectionRow(
                title: labels.favorites,
                subtitle: localizedSongCount(library.favorites.count, labels: labels),
                artwork: .favorites,
                isActive: navigation.section == .favorites,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navFavorites
            ) {
                navigation.select(.favorites)
            }

            SidebarCollectionRow(
                title: labels.downloads,
                subtitle: downloadsSubtitle,
                artwork: .symbol("arrow.down.to.line"),
                isActive: navigation.section == .downloads,
                isNarrow: isNarrow,
                reduceMotion: reduceMotion,
                hairline: line,
                identifier: MacShellIdentifiers.navDownloads
            ) {
                navigation.select(.downloads)
            }

            if library.playlists.isEmpty {
                SidebarEmptyPlaylistsCard {
                    newPlaylistName = ""
                    showCreatePlaylist = true
                }
                .padding(.top, 6)
                .padding(.horizontal, 4)
            } else {
                ForEach(library.playlists) { playlist in
                    SidebarPlaylistRow(
                        playlist: playlist,
                        covers: playlistCovers(for: playlist),
                        subtitle: playlistSubtitle(for: playlist, labels: labels),
                        isActive: navigation.section == .playlist(playlist.id),
                        isNarrow: isNarrow,
                        reduceMotion: reduceMotion,
                        hairline: line,
                        onSelect: { navigation.select(.playlist(playlist.id)) },
                        onRename: {
                            renameText = playlist.name
                            renamingPlaylist = playlist
                        },
                        onDelete: { deletingPlaylist = playlist },
                        onDropSongs: { songIds in addDroppedSongs(songIds, to: playlist) }
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private func localizedSongCount(_ count: Int, labels: SidebarLocalizedStrings) -> String {
        count == 1 ? labels.oneSong : String(format: labels.manySongsFormat, count)
    }

    private func playlistSubtitle(for playlist: PlaylistRecord, labels: SidebarLocalizedStrings) -> String {
        "\(labels.playlist) · \(localizedSongCount(MacPlaylistCache.entryIds(for: playlist).count, labels: labels))"
    }

    private func playlistCovers(for playlist: PlaylistRecord) -> [String] {
        MacPlaylistCache.mosaicCovers(
            for: playlist,
            songsById: library.songsById,
            songRevision: library.songRevision
        )
    }

    private func refreshRecapAvailability(revision: Int) async {
        guard lastRecapRevision != revision else { return }
        if lastRecapRevision != nil {
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !Task.isCancelled else { return }
        }
        do {
            let annual = try await MacRecapCache.annual(library: library)
            guard !Task.isCancelled else { return }
            lastRecapRevision = revision
            recapPeriodId = annual.summary?.periodId
        } catch {
            guard !Task.isCancelled else { return }
            recapPeriodId = nil
        }
    }

    private func submitNewPlaylist() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            playlistError = AppearancePreferences.localized("Escribe un nombre para la playlist.", locale: locale)
            return
        }
        do {
            let created = try library.createPlaylist(name: trimmed)
            newPlaylistName = ""
            navigation.select(.playlist(created.id))
        } catch {
            playlistError = libraryErrorMessage(error)
        }
    }

    private func submitRenamePlaylist() {
        guard let playlist = renamingPlaylist else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            playlistError = AppearancePreferences.localized("Escribe un nombre para la playlist.", locale: locale)
            return
        }
        do {
            try library.renamePlaylist(id: playlist.id, name: trimmed)
            renamingPlaylist = nil
        } catch {
            playlistError = libraryErrorMessage(error)
        }
    }

    private func confirmDeletePlaylist() {
        guard let playlist = deletingPlaylist else { return }
        deletingPlaylist = nil
        do {
            try library.deletePlaylist(id: playlist.id)
            navigation.handlePlaylistDeleted(playlist.id)
        } catch {
            playlistError = libraryErrorMessage(error)
        }
    }

    private func addDroppedSongs(_ songIds: [String], to playlist: PlaylistRecord) -> Bool {
        let validIds = songIds.filter { library.songsById[$0] != nil }
        guard !validIds.isEmpty else { return false }
        do {
            try library.addToPlaylist(id: playlist.id, songs: validIds.map { .saved($0) })
            NoticeCenter.shared.show(.addedToPlaylist(playlist.name))
            return true
        } catch {
            NoticeCenter.shared.fail("addToPlaylist", Alerts.failure(error))
            return false
        }
    }
}

// MARK: - Official Openfy Brand Mark (disc SVG geometry + openfy. wordmark)

/// Renders the official Openfy disc logo (`public/icons/openfy.svg`) with all Settings > Logotipo
/// variants (`auto`, `classic`, `lilac`/`color`, `custom`) and the `openfy.` wordmark.
struct OpenfyBrandMark: View {
    let size: CGFloat
    let isTinted: Bool

    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("openfy.logo") private var logoChoice = "auto"
    @AppStorage("openfy.logo.customPath") private var customLogoPath = ""

    private var discColors: (bg: Color, accent: Color) {
        switch logoChoice {
        case "classic":
            return (OpenfyColors.classicDark.bg, OpenfyColors.classicDark.accent)
        case "lilac", "color":
            if isTinted {
                return (colors.bg, colors.accent)
            }
            let targetStyle: ThemeStyle = themeStore.style == .classic ? .glass : themeStore.style
            let palette = OpenfyColors.resolve(
                style: targetStyle,
                mode: themeStore.mode,
                colorScheme: colorScheme,
                selection: themeStore.selection(for: targetStyle)
            )
            return (palette.isDark ? palette.bg : palette.tile, palette.accent)
        default:
            // "auto": follows active theme/mode and page tint on Album/Artist pages.
            if isTinted {
                return (colors.bg, colors.accent)
            }
            if colors.style == .classic {
                return (OpenfyColors.classicDark.bg, OpenfyColors.classicDark.accent)
            }
            return (colors.isDark ? colors.bg : colors.tile, colors.accent)
        }
    }

    private var wordmarkSize: CGFloat {
        size >= ShellMetrics.logoSizeWide ? 18 : 16
    }

    var body: some View {
        HStack(spacing: 7) {
            logoBadge
            HStack(spacing: 0) {
                Text(verbatim: "openfy")
                    .foregroundStyle(colors.text)
                Text(verbatim: ".")
                    .foregroundStyle(colors.style == .minimal ? colors.text : colors.accent)
            }
            .appFont(Theme.Typography(size: wordmarkSize, relativeTo: .headline, emphasis: .bold))
            .tracking(-0.6)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var logoBadge: some View {
        if logoChoice == "custom", !customLogoPath.isEmpty {
            ArtworkView(source: customLogoPath, resolution: .sized(size), isCircular: true)
                .frame(width: size, height: size)
        } else {
            let pair = discColors
            OpenfyBrandDisc(background: pair.bg, accent: pair.accent)
                .frame(width: size, height: size)
                .clipShape(Circle())
                .accessibilityHidden(true)
        }
    }
}

/// Exact geometric rendering of `public/icons/openfy.svg` (512 × 512 coordinate space).
private struct OpenfyBrandDisc: View {
    let background: Color
    let accent: Color

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 512.0
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)

            context.fill(
                Path(ellipseIn: CGRect(origin: .zero, size: canvasSize)),
                with: .color(background)
            )

            let outerR = 155.0 * s
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)),
                with: .color(accent)
            )

            let grooveR = 91.0 * s
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2)),
                with: .color(background),
                style: StrokeStyle(lineWidth: 18.0 * s)
            )

            let holeR = 29.0 * s
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - holeR, y: center.y - holeR, width: holeR * 2, height: holeR * 2)),
                with: .color(background)
            )

            var stem = Path()
            let stemX = center.x + (304.0 - 256.0) * s
            let stemTop = center.y + (161.0 - 256.0) * s
            stem.move(to: CGPoint(x: stemX, y: stemTop))
            stem.addLine(to: CGPoint(x: stemX, y: stemTop + 111.0 * s))
            context.stroke(
                stem,
                with: .color(accent),
                style: StrokeStyle(lineWidth: 33.0 * s, lineCap: .round)
            )
        }
    }
}

// MARK: - Sidebar Subviews

private struct SidebarSurfaceChrome: ViewModifier {
    let detailSurface: MacDetailSurface?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        // One structure for every style: a branch here would rebuild the whole sidebar and lose its scroll position.
        let isClay = colors.style == .clay
        content
            .clipShape(SidebarClip(radius: isClay ? ShellMetrics.clayShellRadius : nil))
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
                        .frame(width: 1.0 / max(displayScale, 1.0))
                        .accessibilityHidden(true)
                }
            }
            .padding(isClay ? ShellMetrics.clayOuterPadding : 0)
    }

    @ViewBuilder
    private var sidebarBackground: some View {
        let supportsBleed = colors.style != .minimal && colors.style != .clay && !reduceTransparency
        let bleed = supportsBleed ? detailSurface?.sidebarBleedColor : nil
        ZStack(alignment: .top) {
            if colors.style == .minimal || reduceTransparency {
                colors.surface
            } else {
                Rectangle().fill(.ultraThinMaterial)
                colors.surface.opacity(colors.isDark ? 0.72 : 0.78)
            }

            if let bleed {
                RadialGradient(
                    colors: [bleed.opacity(0.36), bleed.opacity(0.14), .clear],
                    center: UnitPoint(x: 0.85, y: 0.16),
                    startRadius: 10,
                    endRadius: 240
                )
                .frame(height: 290)
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

private struct SidebarCollectionHeader: View {
    let createHelp: String
    let onCreate: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text("Tu colección")
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 4)

            Button(action: onCreate) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(createHelp)
            .accessibilityLabel(Text("Crear playlist"))
            .accessibilityIdentifier(MacShellIdentifiers.createPlaylist)
        }
        .padding(.horizontal, 8)
    }
}

private struct SidebarNavRow: View {
    let title: String
    let systemImage: String
    let selectedImage: String
    let isActive: Bool
    let isNarrow: Bool
    let reduceMotion: Bool
    let hairline: CGFloat
    let identifier: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            SidebarNavRowLabel(
                title: title,
                systemImage: systemImage,
                selectedImage: selectedImage,
                isActive: isActive,
                isHovered: isHovered,
                isNarrow: isNarrow,
                hairline: hairline
            )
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
        .accessibilityIdentifier(identifier)
    }
}

private struct SidebarNavRowLabel: View {
    let title: String
    let systemImage: String
    let selectedImage: String
    let isActive: Bool
    let isHovered: Bool
    let isNarrow: Bool
    let hairline: CGFloat

    @Environment(\.openfyColors) private var colors

    private var rowHeight: CGFloat {
        isNarrow ? ShellMetrics.navRowHeightCompact : ShellMetrics.navRowHeightWide
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isActive ? selectedImage : systemImage)
                .font(.system(size: 14, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? colors.accent : colors.secondaryForeground)
                .frame(width: 18, alignment: .center)
                .accessibilityHidden(true)

            Text(title)
                .appFont(Theme.Typography(
                    size: isNarrow ? 12.5 : 13,
                    relativeTo: .body,
                    emphasis: isActive ? .semibold : .medium
                ))
                .foregroundStyle(isActive ? (colors.style == .clay ? colors.accentText : colors.text) : colors.secondaryForeground)
                .lineLimit(1)
                .minimumScaleFactor(0.9)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, isNarrow ? 8 : 10)
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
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

private struct SidebarCollectionRow: View {
    let title: String
    let subtitle: String
    let artwork: OpenfyArtworkKind
    let isActive: Bool
    let isNarrow: Bool
    let reduceMotion: Bool
    let hairline: CGFloat
    let isDropTargeted: Bool
    let identifier: String
    let action: () -> Void

    @State private var isHovered = false

    init(
        title: String,
        subtitle: String,
        artwork: OpenfyArtworkKind,
        isActive: Bool,
        isNarrow: Bool,
        reduceMotion: Bool,
        hairline: CGFloat,
        isDropTargeted: Bool = false,
        identifier: String,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.isActive = isActive
        self.isNarrow = isNarrow
        self.reduceMotion = reduceMotion
        self.hairline = hairline
        self.isDropTargeted = isDropTargeted
        self.identifier = identifier
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            SidebarCollectionRowLabel(
                title: title,
                subtitle: subtitle,
                artwork: artwork,
                isActive: isActive,
                isHovered: isHovered,
                isNarrow: isNarrow,
                hairline: hairline,
                isDropTargeted: isDropTargeted
            )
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}

private struct SidebarCollectionRowLabel: View {
    let title: String
    let subtitle: String
    let artwork: OpenfyArtworkKind
    let isActive: Bool
    let isHovered: Bool
    let isNarrow: Bool
    let hairline: CGFloat
    let isDropTargeted: Bool

    @Environment(\.openfyColors) private var colors

    private var thumbSize: CGFloat {
        isNarrow ? ShellMetrics.collectionThumbCompact : ShellMetrics.collectionThumbWide
    }

    private var thumbRadius: CGFloat {
        ShellMetrics.collectionThumbCornerRadius(for: colors.style)
    }

    var body: some View {
        HStack(spacing: isNarrow ? 8 : 10) {
            OpenfyArtwork(kind: artwork, resolutionSize: thumbSize, cornerRadius: thumbRadius)
                .frame(width: thumbSize, height: thumbSize)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .appFont(Theme.Typography(
                        size: isNarrow ? 12 : 12.5,
                        relativeTo: .footnote,
                        emphasis: .semibold
                    ))
                    .foregroundStyle(isActive && colors.style == .clay ? colors.accentText : colors.text)
                    .lineLimit(1)

                Text(subtitle)
                    .appFont(Theme.Typography(
                        size: isNarrow ? 10 : 11,
                        relativeTo: .caption2,
                        emphasis: .regular
                    ))
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, isNarrow ? 6 : 8)
        .padding(.vertical, isNarrow ? 4 : 5)
        .background { rowBackground }
        .overlay(alignment: .leading) {
            if isActive && colors.style != .clay {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(colors.accent)
                    .frame(width: ShellMetrics.activeIndicatorWidth, height: max(18, thumbSize - 10))
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(colors.accent, lineWidth: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colors.accent.opacity(0.14))
        } else if isActive {
            switch colors.style {
            case .clay:
                Color.clear
                    .openfySurface(.well, cornerRadius: 14)
            case .minimal:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(colors.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(colors.line, lineWidth: hairline)
                    )
            case .classic, .glass:
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(colors.raised)
            }
        } else if isHovered {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colors.overlay.opacity(0.06))
        }
    }
}

private struct SidebarPlaylistRow: View {
    let playlist: PlaylistRecord
    let covers: [String]
    let subtitle: String
    let isActive: Bool
    let isNarrow: Bool
    let reduceMotion: Bool
    let hairline: CGFloat
    let onSelect: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onDropSongs: ([String]) -> Bool

    @State private var isDropTargeted = false

    var body: some View {
        SidebarCollectionRow(
            title: playlist.name,
            subtitle: subtitle,
            artwork: .mosaic(covers),
            isActive: isActive,
            isNarrow: isNarrow,
            reduceMotion: reduceMotion,
            hairline: hairline,
            isDropTargeted: isDropTargeted,
            identifier: MacShellIdentifiers.playlistRow(playlist.id),
            action: onSelect
        )
        .dropDestination(for: MacDraggedSongs.self) { payloads, _ in
            let ids = payloads.flatMap(\.songIds)
            return onDropSongs(ids)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .contextMenu {
            Button("Abrir", action: onSelect)
            Button("Cambiar nombre", action: onRename)
            Divider()
            Button("Eliminar", role: .destructive, action: onDelete)
        }
    }
}

private struct SidebarEmptyPlaylistsCard: View {
    let onCreate: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Un lugar para cada momento.")
                .appFont(.caption.weight(.bold))
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("Crea tu primera playlist.")
                .appFont(.caption2)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onCreate) {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                    Text("Crear playlist")
                        .appFont(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(colors.text)
                .padding(.horizontal, 10)
                .frame(minHeight: ShellMetrics.minClickTarget)
                .openfySurface(.control, cornerRadius: colors.radii.control)
                .contentShape(RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous))
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .padding(.top, 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }
}

private struct SidebarPeerFooter: View {
    let peer: LinkPeer
    let isControlled: Bool
    let remote: RemoteState?
    let onOpenDevices: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    private var dotColor: Color {
        switch peer.status {
        case .online: return colors.accent
        case .connecting: return colors.textMuted
        case .offline, .suspended: return colors.statusOffline
        }
    }

    private var statusText: String {
        if isControlled, let track = remote?.track, remote?.status == .playing {
            return String(
                format: AppearancePreferences.localized("Sonando: %@", locale: locale),
                track.title
            )
        }
        switch peer.status {
        case .online:
            return AppearancePreferences.localized("Openfy Link · Conectado", locale: locale)
        case .connecting:
            return AppearancePreferences.localized("Conectando…", locale: locale)
        case .suspended:
            return peer.system == .iphone
                ? AppearancePreferences.localized("Abre Openfy en tu iPhone", locale: locale)
                : AppearancePreferences.localized("En reposo", locale: locale)
        case .offline:
            return peer.system == .iphone
                ? AppearancePreferences.localized("Abre Openfy en tu iPhone", locale: locale)
                : AppearancePreferences.localized("Sin conexión", locale: locale)
        }
    }

    private var deviceSymbol: String {
        switch peer.system {
        case .iphone: return "iphone"
        case .mac: return "laptopcomputer"
        case .pc: return "desktopcomputer"
        case .android: return "iphone"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            OpenfyDivider()
            Button(action: onOpenDevices) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: ShellMetrics.peerDotSize, height: ShellMetrics.peerDotSize)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(peer.name)
                            .appFont(.caption.weight(.semibold))
                            .foregroundStyle(colors.text)
                            .lineLimit(1)
                        Text(statusText)
                            .appFont(.caption2)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: deviceSymbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .openfySurface(.surface, cornerRadius: 11)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(AppearancePreferences.localized("Tus equipos", locale: locale))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(peer.name), \(statusText)")
            .accessibilityHint(Text("Abre Tus equipos en Ajustes"))
            .accessibilityIdentifier(MacShellIdentifiers.peerStatus)
        }
    }
}

/// Without a radius it cuts nothing, not even what scrolls under the title bar.
private struct SidebarClip: Shape {
    let radius: CGFloat?

    func path(in rect: CGRect) -> Path {
        guard let radius else { return Path(rect.insetBy(dx: -4_000, dy: -4_000)) }
        return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
    }
}

/// Observes `navigation.expanded` and `library.listeningRevision` outside `Sidebar.body`
/// so opening/closing `ExpandedPlayer` or listening updates never re-evaluate the sidebar.
private struct SidebarRecapDriver: View {
    let navigation: MacNavigation
    let library: LibraryRepository
    let onRefresh: @MainActor (Int) async -> Void

    var body: some View {
        let revision = navigation.expanded ? -1 : library.listeningRevision
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: revision) {
                guard revision >= 0 else { return }
                await onRefresh(revision)
            }
    }
}

@MainActor
private final class SidebarReadyDownloadCache {
    private var lastRevision: UInt64?
    private var lastTotalCount: Int = -1
    private var lastReadyCount: Int = 0

    func count(in library: LibraryRepository) -> Int {
        let revision = library.downloadRevision
        let total = library.downloads.count
        if lastRevision == revision && lastTotalCount == total {
            return lastReadyCount
        }
        var ready = 0
        for row in library.downloads.values where row.downloadState == .ready {
            ready += 1
        }
        lastRevision = revision
        lastTotalCount = total
        lastReadyCount = ready
        return ready
    }
}

/// Bounded main-actor cache of static sidebar strings per locale so section switches do not
/// repeat `Bundle.localizedString` and `Locale.Language` lookups 15+ times per redraw.
@MainActor
private struct SidebarLocalizedStrings {
    let home: String
    let library: String
    let history: String
    let recap: String
    let createPlaylist: String
    let mostPlayed: String
    let listeningHistory: String
    let favorites: String
    let downloads: String
    let onThisMac: String
    let downloadsOnThisMacFormat: String
    let oneSong: String
    let manySongsFormat: String
    let playlist: String

    private static var cache: [String: SidebarLocalizedStrings] = [:]

    static func forLocale(_ locale: Locale) -> SidebarLocalizedStrings {
        let key = locale.identifier
        if let cached = cache[key] { return cached }
        if cache.count >= 8 { cache.removeAll(keepingCapacity: true) }
        let built = SidebarLocalizedStrings(
            home: AppearancePreferences.localized("Inicio", locale: locale),
            library: AppearancePreferences.localized("Tu biblioteca", locale: locale),
            history: AppearancePreferences.localized("Historial", locale: locale),
            recap: AppearancePreferences.localized("Tu resumen", locale: locale),
            createPlaylist: AppearancePreferences.localized("Crear playlist", locale: locale),
            mostPlayed: AppearancePreferences.localized("Más reproducidas", locale: locale),
            listeningHistory: AppearancePreferences.localized("Tu historial de escucha", locale: locale),
            favorites: AppearancePreferences.localized("Tus favoritas", locale: locale),
            downloads: AppearancePreferences.localized("Descargas", locale: locale),
            onThisMac: AppearancePreferences.localized("En esta Mac", locale: locale),
            downloadsOnThisMacFormat: AppearancePreferences.localized("%lld en esta Mac", locale: locale),
            oneSong: AppearancePreferences.localized("1 canción", locale: locale),
            manySongsFormat: AppearancePreferences.localized("%lld canciones", locale: locale),
            playlist: AppearancePreferences.localized("Playlist", locale: locale)
        )
        cache[key] = built
        return built
    }
}
