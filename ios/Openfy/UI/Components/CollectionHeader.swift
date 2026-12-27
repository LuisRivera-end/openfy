import SwiftUI

/// Visual appearance of `CollectionHeader`.
enum CollectionHeaderAppearance: Equatable, Hashable, Sendable {
    /// Follows the active theme style and light/dark mode (used by playlists and Most Played).
    case standard
    /// Dark tinted backdrop that stays dark across all four visual styles and light/dark modes
    /// (used by albums and Favorites).
    case tinted(tintHex: String? = nil)

    var isTinted: Bool {
        if case .tinted = self { return true }
        return false
    }
}

/// Download status displayed by the collection action bar button.
enum CollectionDownloadState: Equatable, Hashable, Sendable {
    /// Collection has downloadable tracks not yet saved offline.
    case idle
    /// One or more tracks are queued and waiting to download.
    case queued
    /// Tracks are actively downloading (`progress` normalized to `0...1`).
    case downloading(progress: Double)
    /// All downloadable tracks in this collection are available offline.
    case downloaded
    /// Automatic offline sync ("Mantener descargada") is enabled; `progress` is non-nil while syncing.
    case keptDownloaded(progress: Double? = nil)

    /// Clamped fractional progress in `0...1` when actively downloading or syncing.
    var clampedProgress: Double? {
        switch self {
        case let .downloading(progress):
            return Self.clamp(progress)
        case let .keptDownloaded(progress):
            return progress.map(Self.clamp)
        case .idle, .queued, .downloaded:
            return nil
        }
    }

    /// Spanish accessibility label describing the current download state.
    var accessibilityLabel: String {
        switch self {
        case .idle:
            return "Descargar"
        case .queued:
            return "Descarga en cola"
        case .downloading:
            return "Descargando"
        case .downloaded:
            return "Descargada"
        case let .keptDownloaded(progress):
            return progress == nil ? "Mantener descargada, activado" : "Mantener descargada, descargando"
        }
    }

    /// Percentage accessibility value when progress is known.
    var accessibilityValue: String {
        guard let fraction = clampedProgress else { return "" }
        let percent = Int((fraction * 100).rounded())
        return "\(percent) %"
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

extension OpenfyColors {
    /// Resolves a guaranteed-dark palette for tinted headers (albums and Favorites) across all styles
    /// and light/dark modes, using only existing Openfy theme tokens and the `ClayTint` contract.
    func resolvedTintedDark(tintHex: String?) -> OpenfyColors {
        let darkBase = OpenfyColors.resolve(
            style: style,
            mode: .dark,
            colorScheme: .dark,
            selection: style.supportsColor ? .custom(seed) : nil
        )

        if style == .clay {
            let effectiveHex = tintHex ?? darkBase.rawHex["favoritesTint"]
            return darkBase.applyingClayTint(ClayTint.from(effectiveHex))
        }

        guard let tintHex, !tintHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return darkBase
        }

        let tint = ClayTint.from(tintHex)
        let accentHex = darkBase.rawHex["accent"] ?? tint.accent
        let accentTextHex = Palette.ensureContrast(accentHex, against: tint.slab, target: 4.5)

        var updatedRaw = darkBase.rawHex
        updatedRaw["bg"] = tint.slab
        updatedRaw["surface"] = tint.surface
        updatedRaw["raised"] = tint.raised
        updatedRaw["text"] = tint.text
        updatedRaw["textMuted"] = tint.textMuted
        updatedRaw["accentText"] = accentTextHex
        updatedRaw["artworkFallback"] = tint.raised
        updatedRaw["tile"] = tint.raised

        return OpenfyColors(
            bg: tint.slabColor,
            surface: tint.surfaceColor,
            raised: tint.raisedColor,
            line: darkBase.line,
            text: tint.textColor,
            textMuted: tint.textMutedColor,
            accent: darkBase.accent,
            accentText: Color(openfyHex: accentTextHex),
            onAccent: darkBase.onAccent,
            focus: darkBase.focus,
            overlay: darkBase.overlay,
            scrim: darkBase.scrim,
            glass: tint.surfaceColor,
            glassSolid: tint.surfaceColor,
            glassBorder: darkBase.glassBorder,
            cardBorder: darkBase.cardBorder,
            glassShadow: darkBase.glassShadow,
            tile: tint.raisedColor,
            accentSoft: darkBase.accentSoft,
            accentHover: darkBase.accentHover,
            accentPressed: darkBase.accentPressed,
            artworkFallback: tint.raisedColor,
            frameEdge: darkBase.frameEdge,
            favoritesTint: darkBase.favoritesTint,
            atmosphereGlow: darkBase.atmosphereGlow,
            danger: darkBase.danger,
            statusOffline: darkBase.statusOffline,
            style: style,
            isDark: true,
            isLiquid: darkBase.isLiquid,
            adjusted: darkBase.adjusted,
            seed: darkBase.seed,
            radii: darkBase.radii,
            clay: nil,
            rawHex: updatedRaw
        )
    }
}

/// Circular download button reflecting idle, queued, downloading with progress, downloaded,
/// and "Mantener descargada" states.
struct CollectionDownloadButton: View {
    let state: CollectionDownloadState
    let style: IconCircleStyle
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    init(
        state: CollectionDownloadState,
        style: IconCircleStyle = .subtle,
        action: @escaping () -> Void
    ) {
        self.state = state
        self.style = style
        self.action = action
    }

    private var diameter: CGFloat { 42 }

    var body: some View {
        Button(action: action) {
            buttonChrome
                .frame(width: diameter, height: diameter)
                .frame(
                    minWidth: OpenfyLayout.minTouchTarget,
                    minHeight: OpenfyLayout.minTouchTarget
                )
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityValue(state.accessibilityValue)
        .accessibilityAddTraits(isActiveState ? [.isButton, .isSelected] : .isButton)
    }

    private var isActiveState: Bool {
        switch state {
        case .downloaded, .keptDownloaded:
            return true
        case .idle, .queued, .downloading:
            return false
        }
    }

    @ViewBuilder
    private var buttonChrome: some View {
        switch state {
        case .idle:
            themedContainer {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isEnabled ? colors.text : colors.textMuted.opacity(0.55))
            }

        case .queued:
            themedContainer {
                ZStack {
                    Circle()
                        .stroke(colors.line, lineWidth: 2)
                        .frame(width: 24, height: 24)
                    if reduceMotion {
                        Image(systemName: "clock")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(colors.accent)
                    } else {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(colors.accent)
                    }
                }
            }

        case let .downloading(progress):
            let clamped = CollectionDownloadState.downloading(progress: progress).clampedProgress ?? 0
            themedContainer {
                progressRing(fraction: clamped, filledBackground: false)
            }

        case .downloaded:
            themedContainer {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(colors.accent)
            }

        case let .keptDownloaded(progress):
            if let fraction = CollectionDownloadState.keptDownloaded(progress: progress).clampedProgress {
                ZStack {
                    Circle().fill(colors.accentSoft)
                    progressRing(fraction: fraction, filledBackground: true)
                }
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(colors.accent, lineWidth: 1.25))
            } else {
                ZStack {
                    Circle().fill(colors.accent)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(colors.onAccent)
                }
                .clipShape(Circle())
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(colors.accent)
                        .background(Circle().fill(colors.bg).padding(1))
                        .offset(x: 2, y: 2)
                }
            }
        }
    }

    private func progressRing(fraction: Double, filledBackground: Bool) -> some View {
        let trackColor = filledBackground ? colors.accent.opacity(0.28) : colors.line
        return ZStack {
            Circle()
                .stroke(trackColor, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.06, fraction))
                .stroke(
                    colors.accent,
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: fraction)
            Image(systemName: "arrow.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(colors.accent)
        }
        .frame(width: 24, height: 24)
    }

    @ViewBuilder
    private func themedContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let inner = content()
            .frame(width: diameter, height: diameter)

        switch style {
        case .glass:
            inner.openfyGlass(Circle(), interactive: true)
        case .subtle:
            if colors.style == .classic {
                inner
            } else {
                standardSurface(inner)
            }
        case .normal:
            standardSurface(inner)
        }
    }

    @ViewBuilder
    private func standardSurface<Content: View>(_ content: Content) -> some View {
        switch colors.style {
        case .classic:
            content
                .background(Circle().fill(colors.raised))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(colors.line, lineWidth: 0.75))
        case .glass, .clay:
            content.openfySurface(.control, cornerRadius: diameter / 2)
        case .minimal:
            let hairline = max(1, 1.0 / max(displayScale, 1.0))
            content
                .background(Circle().fill(colors.surface))
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(colors.glassBorder, lineWidth: hairline))
        }
    }
}

/// Collection search pill («Buscar en esta colección») paired with an optional filter/sort button
/// and live match count indicator.
struct CollectionSearchField: View {
    @Binding var text: String
    let placeholder: String
    let hasActiveFilters: Bool
    let filteredCount: Int?
    let onFilter: (() -> Void)?
    let onSubmit: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @FocusState private var isFocused: Bool

    init(
        text: Binding<String>,
        placeholder: String = "Buscar en esta colección",
        hasActiveFilters: Bool = false,
        filteredCount: Int? = nil,
        onFilter: (() -> Void)? = nil,
        onSubmit: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.hasActiveFilters = hasActiveFilters
        self.filteredCount = filteredCount
        self.onFilter = onFilter
        self.onSubmit = onSubmit
    }

    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
    }

    private var filterAccessibilityLabel: String {
        hasActiveFilters ? "Filtros y orden, filtros activos" : "Filtros y orden"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                searchFieldContainer

                if let onFilter {
                    IconCircleButton(
                        systemImage: "line.3.horizontal.decrease",
                        accessibilityLabel: filterAccessibilityLabel,
                        style: .normal,
                        size: 44,
                        isSelected: hasActiveFilters,
                        badgeVisible: hasActiveFilters,
                        action: onFilter
                    )
                }
            }

            if let filteredCount {
                Text(filteredCount == 1 ? "1 coincidencia" : "\(filteredCount) coincidencias")
                    .openfyFont(.bodySmall, monospacedDigits: true)
                    .foregroundStyle(colors.secondaryForeground)
                    .padding(.leading, 14)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
    }

    private var searchFieldContainer: some View {
        let fieldRow = HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            TextField(
                "",
                text: $text,
                prompt: Text(placeholder).foregroundColor(colors.secondaryForeground)
            )
            .openfyFont(.bodyLarge)
            .foregroundStyle(colors.text)
            .tint(colors.accent)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled(true)
            .submitLabel(.search)
            .focused($isFocused)
            .onSubmit {
                onSubmit?()
            }
            .accessibilityLabel(placeholder)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(
                            minWidth: OpenfyLayout.minTouchTarget,
                            minHeight: OpenfyLayout.minTouchTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Borrar búsqueda")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty ? 14 : 2)
        .frame(minHeight: OpenfyLayout.minTouchTarget)

        return styledFieldSurface(fieldRow)
            .overlay {
                if isFocused {
                    fieldShape.strokeBorder(colors.focus, lineWidth: 2)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: text.isEmpty)
    }

    @ViewBuilder
    private func styledFieldSurface<Content: View>(_ content: Content) -> some View {
        switch colors.style {
        case .clay:
            content.openfySurface(.well, cornerRadius: colors.radii.control)
        case .glass:
            content.openfySurface(.control, cornerRadius: colors.radii.control)
        case .minimal:
            let hairline = max(1, 1.0 / max(displayScale, 1.0))
            content
                .background(fieldShape.fill(colors.surface))
                .clipShape(fieldShape)
                .overlay(fieldShape.strokeBorder(colors.glassBorder, lineWidth: hairline))
        case .classic:
            content
                .background(fieldShape.fill(colors.raised))
                .clipShape(fieldShape)
                .overlay(fieldShape.strokeBorder(colors.line, lineWidth: 0.75))
        }
    }
}

/// Collection hero header combining large artwork or 2x2 mosaic, title, metadata,
/// action bar (`aleatorio · descargar · ⋯` on the left, `PlayCircleButton` on the right),
/// optional `CollectionSearchField`, and a tinted always-dark variant for albums and Favorites.
struct CollectionHeader: View {
    let artwork: OpenfyArtworkKind
    let title: String
    let meta: String
    let description: String?
    let appearance: CollectionHeaderAppearance
    let isPlaying: Bool
    let canPlay: Bool
    let downloadState: CollectionDownloadState?
    let searchText: Binding<String>?
    let searchPlaceholder: String
    let hasActiveFilters: Bool
    let filteredCount: Int?
    let onPlay: () -> Void
    let onShuffle: (() -> Void)?
    let onDownload: (() -> Void)?
    let onMore: (() -> Void)?
    let onFilter: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.colorScheme) private var colorScheme

    init(
        artwork: OpenfyArtworkKind,
        title: String,
        meta: String,
        description: String? = nil,
        appearance: CollectionHeaderAppearance = .standard,
        isPlaying: Bool = false,
        canPlay: Bool = true,
        downloadState: CollectionDownloadState? = nil,
        searchText: Binding<String>? = nil,
        searchPlaceholder: String = "Buscar en esta colección",
        hasActiveFilters: Bool = false,
        filteredCount: Int? = nil,
        onPlay: @escaping () -> Void,
        onShuffle: (() -> Void)? = nil,
        onDownload: (() -> Void)? = nil,
        onMore: (() -> Void)? = nil,
        onFilter: (() -> Void)? = nil
    ) {
        self.artwork = artwork
        self.title = title
        self.meta = meta
        self.description = description
        self.appearance = appearance
        self.isPlaying = isPlaying
        self.canPlay = canPlay
        self.downloadState = downloadState
        self.searchText = searchText
        self.searchPlaceholder = searchPlaceholder
        self.hasActiveFilters = hasActiveFilters
        self.filteredCount = filteredCount
        self.onPlay = onPlay
        self.onShuffle = onShuffle
        self.onDownload = onDownload
        self.onMore = onMore
        self.onFilter = onFilter
    }

    private var effectiveColors: OpenfyColors {
        switch appearance {
        case .standard:
            return colors
        case let .tinted(tintHex):
            return colors.resolvedTintedDark(tintHex: tintHex)
        }
    }

    private var effectiveColorScheme: ColorScheme {
        appearance.isTinted ? .dark : colorScheme
    }

    var body: some View {
        let active = effectiveColors
        let isTinted = appearance.isTinted
        let secondaryStyle: IconCircleStyle = isTinted ? .glass : .subtle

        VStack(spacing: 16) {
            artworkHero(colors: active)

            VStack(spacing: 4) {
                Text(title)
                    .openfyFont(.headlineMedium)
                    .foregroundStyle(active.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if !meta.isEmpty {
                    Text(meta)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(active.secondaryForeground)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let description, !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(description)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(active.secondaryForeground)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                if let onShuffle {
                    IconCircleButton(
                        systemImage: "shuffle",
                        accessibilityLabel: "Aleatorio",
                        style: secondaryStyle,
                        size: 42,
                        action: onShuffle
                    )
                    .disabled(!canPlay)
                }

                if let downloadState, let onDownload {
                    CollectionDownloadButton(
                        state: downloadState,
                        style: secondaryStyle,
                        action: onDownload
                    )
                }

                if let onMore {
                    IconCircleButton(
                        systemImage: "ellipsis",
                        accessibilityLabel: "Opciones de la colección",
                        style: secondaryStyle,
                        size: 42,
                        action: onMore
                    )
                }

                Spacer(minLength: 12)

                PlayCircleButton(
                    isPlaying: isPlaying,
                    size: 56,
                    action: onPlay
                )
                .disabled(!canPlay)
            }
            .frame(maxWidth: .infinity)

            if let searchText {
                CollectionSearchField(
                    text: searchText,
                    placeholder: searchPlaceholder,
                    hasActiveFilters: hasActiveFilters,
                    filteredCount: filteredCount,
                    onFilter: onFilter
                )
            }
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .padding(.top, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background {
            headerBackground(colors: active)
        }
        .environment(\.openfyColors, active)
        .environment(\.colorScheme, effectiveColorScheme)
    }

    @ViewBuilder
    private func artworkHero(colors active: OpenfyColors) -> some View {
        let coverSize: CGFloat = 184
        let coverRadius = active.radii.card
        let coverShadow: Color = {
            switch active.style {
            case .minimal:
                return .clear
            case .clay:
                return active.clay?.dropAmbient ?? .clear
            case .glass, .classic:
                return active.glassShadow.opacity(active.isDark ? 0.42 : 0.18)
            }
        }()

        OpenfyArtwork(
            kind: artwork,
            resolutionSize: coverSize,
            cornerRadius: coverRadius,
            isCircular: false
        )
        .frame(width: coverSize, height: coverSize)
        .shadow(
            color: coverShadow,
            radius: active.style == .minimal ? 0 : 14,
            x: 0,
            y: active.style == .minimal ? 0 : 8
        )
    }

    @ViewBuilder
    private func headerBackground(colors active: OpenfyColors) -> some View {
        switch appearance {
        case .standard:
            Color.clear
        case let .tinted(tintHex):
            let hasExplicitTint = tintHex.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            let topWash: Color = hasExplicitTint
                ? active.raised
                : active.favoritesTint.opacity(0.72)
            LinearGradient(
                colors: [topWash, active.bg],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}
