import SwiftUI

/// Floating glass mini-player capsule centered at the bottom of `MainWindow`.
/// Every playback state read and action flows strictly through `PlaybackIntent`
/// (never `PlaybackController` directly), and live playback position is isolated
/// inside `FloatingPlayerProgressBar` so ticks never redraw this capsule or the window.
struct FloatingPlayer: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let navigation: MacNavigation
    let windows: (any MacWindows)?
    let isNarrow: Bool
    var isCovered: Bool = false

    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frozenState = FloatingPlayerFrozenState()

    var body: some View {
        let state = shownState()
        Group {
            if let track = state.track {
                activeCapsule(track: track, state: state)
            } else {
                FloatingEmptyCapsule()
            }
        }
        .animation(
            reduceMotion ? nil : .spring(response: ShellMetrics.capsuleDuration, dampingFraction: 0.86),
            value: state.track != nil
        )
    }

    /// Behind the expanded player it keeps the last state, so nothing redraws for nobody.
    private func shownState() -> RemoteState {
        guard !isCovered else { return frozenState.last }
        let live = intent.state
        frozenState.last = live
        return live
    }

    // MARK: - Active Capsule

    private func activeCapsule(track: RemoteTrack, state: RemoteState) -> some View {
        let height = ShellMetrics.floatingHeight(isNarrow: isNarrow)

        return HStack(spacing: isNarrow ? 10 : 16) {
            transportCluster(state: state)
            centerTrackAndProgress(track: track, state: state)
                .frame(minWidth: 180, maxWidth: .infinity)
            toolsCluster(state: state)
        }
        .padding(.horizontal, isNarrow ? 12 : 16)
        .frame(maxWidth: ShellMetrics.floatingMaxWidth)
        .frame(height: height)
        .background {
            FloatingCapsuleChrome(height: height, interactive: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(MacShellIdentifiers.floatingPlayer)
    }

    // MARK: - Left: Transport Cluster

    private func transportCluster(state: RemoteState) -> some View {
        let btnSize = isNarrow ? ShellMetrics.floatingButtonSizeCompact : ShellMetrics.floatingButtonSizeWide
        let playSize = isNarrow ? ShellMetrics.floatingPlaySizeCompact : ShellMetrics.floatingPlaySizeWide

        return HStack(spacing: isNarrow ? 2 : 4) {
            if !isNarrow {
                shuffleButton(mode: state.shuffle, size: btnSize)
            }

            CapsuleIconButton(
                systemImage: "backward.fill",
                label: AppearancePreferences.localized("Anterior", locale: locale),
                size: btnSize,
                iconSize: 13,
                identifier: MacShellIdentifiers.floatingPrevious
            ) {
                intent.perform(.previous)
            }

            playPauseButton(status: state.status, size: playSize)

            CapsuleIconButton(
                systemImage: "forward.fill",
                label: AppearancePreferences.localized("Siguiente", locale: locale),
                size: btnSize,
                iconSize: 13,
                identifier: MacShellIdentifiers.floatingNext
            ) {
                intent.perform(.next)
            }

            if !isNarrow {
                repeatButton(mode: state.repeatMode, size: btnSize)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func shuffleButton(mode: ShuffleMode, size: CGFloat) -> some View {
        let isActive = mode != .off
        let label = shuffleAccessibilityLabel(for: mode)
        return CapsuleIconButton(
            systemImage: mode == .smart ? "sparkles" : "shuffle",
            label: label,
            size: size,
            iconSize: 13,
            isActive: isActive,
            identifier: MacShellIdentifiers.floatingShuffle
        ) {
            intent.perform(.shuffle(MixAnalysis.nextShuffleMode(mode)))
        }
    }

    private func repeatButton(mode: RepeatMode, size: CGFloat) -> some View {
        let isActive = mode != .off
        let label = repeatAccessibilityLabel(for: mode)
        return CapsuleIconButton(
            systemImage: mode == .one ? "repeat.1" : "repeat",
            label: label,
            size: size,
            iconSize: 13,
            isActive: isActive,
            identifier: MacShellIdentifiers.floatingRepeat
        ) {
            intent.perform(.repeatMode(mode.next))
        }
    }

    private func playPauseButton(status: RemoteStatus, size: CGFloat) -> some View {
        let isPlaying = status == .playing
        let isLoading = status == .loading
        let labelKey = isPlaying ? "Pausar" : "Reproducir"

        return Button {
            intent.perform(.toggle)
        } label: {
            FloatingPlayPauseVisual(isPlaying: isPlaying, isLoading: isLoading, size: size)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(AppearancePreferences.localized(labelKey, locale: locale))
        .accessibilityLabel(Text(LocalizedStringKey(labelKey)))
        .accessibilityValue(isLoading ? Text("Cargando") : Text(""))
        .accessibilityIdentifier(MacShellIdentifiers.floatingPlayPause)
    }

    // MARK: - Center: Track Info, Favorite & Isolated Progress Bar

    private func centerTrackAndProgress(track: RemoteTrack, state: RemoteState) -> some View {
        let coverSize = isNarrow ? ShellMetrics.floatingCoverCompact : ShellMetrics.floatingCoverWide
        let btnSize = isNarrow ? ShellMetrics.floatingButtonSizeCompact : ShellMetrics.floatingButtonSizeWide

        return VStack(spacing: 5) {
            HStack(spacing: 10) {
                Button {
                    navigation.expanded = true
                } label: {
                    HStack(spacing: 10) {
                        FloatingTrackCover(source: track.artwork, size: coverSize)

                        FloatingTrackMetadata(
                            title: track.title,
                            artist: track.artist,
                            status: state.status,
                            peerName: link.target?.name,
                            locale: locale
                        )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(AppearancePreferences.localized("Ampliar reproductor", locale: locale))
                .accessibilityLabel(trackAccessibilityLabel(track: track))
                .accessibilityHint(Text("Abre el reproductor"))

                FloatingFavoriteButton(
                    trackTitle: track.title,
                    isFavorite: state.favorite,
                    size: btnSize,
                    locale: locale,
                    action: { intent.perform(.favorite(!state.favorite)) }
                )
            }

            FloatingPlayerProgressBar(
                intent: intent,
                duration: state.duration,
                isPlaying: state.status == .playing,
                isRemote: link.target != nil,
                isCovered: isCovered,
                onSeek: { seconds in intent.perform(.seek(seconds)) }
            )
        }
    }

    // MARK: - Right: Tools Cluster

    private func toolsCluster(state: RemoteState) -> some View {
        let btnSize = isNarrow ? ShellMetrics.floatingButtonSizeCompact : ShellMetrics.floatingButtonSizeWide

        return HStack(spacing: isNarrow ? 1 : 2) {
            CapsuleIconButton(
                systemImage: "quote.bubble",
                label: AppearancePreferences.localized("Letras", locale: locale),
                size: btnSize,
                iconSize: 13.5,
                isPanelOpen: navigation.panel == .lyrics,
                identifier: MacShellIdentifiers.floatingLyrics
            ) {
                navigation.togglePanel(.lyrics)
            }

            CapsuleIconButton(
                systemImage: "list.bullet",
                label: AppearancePreferences.localized("Cola de reproducción", locale: locale),
                size: btnSize,
                iconSize: 13.5,
                isPanelOpen: navigation.panel == .queue,
                identifier: MacShellIdentifiers.floatingQueue
            ) {
                navigation.togglePanel(.queue)
            }

            // Hidden when controlling an iPhone (`state.volume == nil`).
            if let volume = state.volume {
                FloatingVolumeButton(
                    volume: volume,
                    muted: state.muted,
                    size: btnSize,
                    locale: locale,
                    onSetVolume: { value in
                        if state.muted && value > 0 { intent.perform(.mute(false)) }
                        intent.perform(.volume(value))
                    },
                    onToggleMute: { intent.perform(.mute(!state.muted)) }
                )
            }

            DevicePickerButton()

            CapsuleIconButton(
                systemImage: "arrow.up.left.and.arrow.down.right",
                label: AppearancePreferences.localized("Ampliar reproductor", locale: locale),
                size: btnSize,
                iconSize: 12.5,
                identifier: MacShellIdentifiers.floatingExpand
            ) {
                navigation.expanded = true
            }

            FloatingMoreMenuButton(
                intent: intent,
                navigation: navigation,
                windows: windows,
                isNarrow: isNarrow,
                shuffle: state.shuffle,
                repeatMode: state.repeatMode,
                hasVolume: state.volume != nil,
                muted: state.muted,
                panel: navigation.panel,
                size: btnSize,
                shuffleLabel: shuffleAccessibilityLabel(for: state.shuffle),
                repeatLabel: repeatAccessibilityLabel(for: state.repeatMode)
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - Formatting Helpers

    private func shuffleAccessibilityLabel(for mode: ShuffleMode) -> String {
        let base = AppearancePreferences.localized("Aleatorio", locale: locale)
        let stateKey: String
        switch mode {
        case .off: stateKey = "Desactivado"
        case .shuffle: stateKey = "Activado"
        case .smart: stateKey = "Inteligente"
        }
        return "\(base): \(AppearancePreferences.localized(stateKey, locale: locale))"
    }

    private func repeatAccessibilityLabel(for mode: RepeatMode) -> String {
        let base = AppearancePreferences.localized("Repetir", locale: locale)
        let stateKey: String
        switch mode {
        case .off: stateKey = "Desactivado"
        case .all: stateKey = "Toda la cola"
        case .one: stateKey = "Una canción"
        }
        return "\(base): \(AppearancePreferences.localized(stateKey, locale: locale))"
    }

    private func trackAccessibilityLabel(track: RemoteTrack) -> String {
        var parts = [track.title]
        if !track.artist.isEmpty { parts.append(track.artist) }
        if let peer = link.target {
            parts.append(String(
                format: AppearancePreferences.localized("Controlando %@", locale: locale),
                peer.name
            ))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Isolated Progress Bar (Only View Observing Live Position)

/// Dedicated child view that reads `PlaybackIntent.position`.
/// Keeping this observation isolated prevents playback ticks from invalidating `FloatingPlayer` or `MainWindow`.
private struct FloatingPlayerProgressBar: View {
    let intent: PlaybackIntent
    let duration: Double
    let isPlaying: Bool
    let isRemote: Bool
    let isCovered: Bool
    let onSeek: (Double) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowVisibility) private var windowVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragFraction: Double?
    @State private var isHovered = false
    @State private var frozenPosition = FloatingPlayerFrozenPosition()

    private var barHeight: CGFloat {
        (isHovered || dragFraction != nil)
            ? ShellMetrics.floatingProgressActiveHeight
            : ShellMetrics.floatingProgressHeight
    }

    var body: some View {
        // When covered by `ExpandedPlayer`, skip live position observation so ticks never redraw this capsule.
        if isCovered {
            interactiveBar(livePosition: frozenPosition.last)
        } else if isRemote && isPlaying && scenePhase == .active && (windowVisibility?.isVisible ?? true) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                liveBar()
            }
        } else {
            liveBar()
        }
    }

    private func liveBar() -> some View {
        let pos = intent.position
        frozenPosition.last = pos
        return interactiveBar(livePosition: pos)
    }

    private func interactiveBar(livePosition: Double) -> some View {
        let safeDuration = duration.isFinite && duration > 0 ? duration : 0
        let liveFraction = safeDuration > 0 ? min(max(livePosition / safeDuration, 0), 1) : 0
        let shownFraction = dragFraction ?? liveFraction
        let shownSeconds = shownFraction * safeDuration

        return VStack(spacing: 2) {
            if dragFraction != nil && safeDuration > 0 {
                FloatingProgressDragLabels(
                    shownSeconds: shownSeconds,
                    remainingSeconds: max(0, safeDuration - shownSeconds)
                )
            }

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                FloatingProgressBarTrack(
                    width: width,
                    shownFraction: shownFraction,
                    barHeight: barHeight
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard safeDuration > 0 else { return }
                            dragFraction = min(max(Double(value.location.x / width), 0), 1)
                        }
                        .onEnded { value in
                            guard safeDuration > 0 else {
                                dragFraction = nil
                                return
                            }
                            let fraction = min(max(Double(value.location.x / width), 0), 1)
                            dragFraction = nil
                            onSeek(fraction * safeDuration)
                        }
                )
            }
            .frame(height: 12)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Progreso de reproducción"))
        .accessibilityValue(
            safeDuration > 0
                ? Text("\(Theme.TimeFormat.mmss(shownSeconds)) de \(Theme.TimeFormat.mmss(safeDuration))")
                : Text("0:00")
        )
        .accessibilityAdjustableAction { direction in
            guard safeDuration > 0 else { return }
            let delta: Double = direction == .increment ? 10 : -10
            let target = min(max(livePosition + delta, 0), safeDuration)
            onSeek(target)
        }
        .accessibilityIdentifier(MacShellIdentifiers.floatingProgress)
    }
}

private struct FloatingProgressDragLabels: View {
    let shownSeconds: Double
    let remainingSeconds: Double

    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack {
            Text(verbatim: Theme.TimeFormat.mmss(shownSeconds))
            Spacer(minLength: 8)
            Text(verbatim: "−\(Theme.TimeFormat.mmss(remainingSeconds))")
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(colors.secondaryForeground)
        .accessibilityHidden(true)
    }
}

private struct FloatingProgressBarTrack: View {
    let width: CGFloat
    let shownFraction: Double
    let barHeight: CGFloat

    @Environment(\.openfyColors) private var colors

    private var trackFill: Color {
        if colors.style == .clay, let clay = colors.clay {
            return clay.well
        }
        return colors.overlay.opacity(colors.isDark ? 0.20 : 0.16)
    }

    private var activeFill: Color {
        switch colors.style {
        case .classic: return colors.text
        case .glass, .clay, .minimal: return colors.accent
        }
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(trackFill)
            Capsule()
                .fill(activeFill)
                .frame(width: width * shownFraction)
        }
        .frame(height: barHeight)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Supporting Subviews

/// Keeps shell chrome switching inside `.background` so `FloatingPlayer` retains its child identity across styles.
private struct FloatingCapsuleChrome: View {
    let height: CGFloat
    let interactive: Bool

    @Environment(\.openfyColors) private var colors

    private var cornerRadius: CGFloat {
        switch colors.style {
        case .clay: return ShellMetrics.clayFloatingRadius
        case .minimal: return ShellMetrics.minimalFloatingRadius
        case .classic, .glass: return height / 2
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .openfyShellChrome(shape, interactive: interactive)
            .accessibilityHidden(true)
    }
}

private struct FloatingEmptyCapsule: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: colors.style == .minimal ? 6 : 10, style: .continuous)
                    .fill(colors.artworkFallback)
                Image(systemName: "music.note")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(colors.secondaryForeground)
            }
            .frame(width: ShellMetrics.floatingCoverWide, height: ShellMetrics.floatingCoverWide)
            .accessibilityHidden(true)

            ZStack {
                Circle()
                    .fill(colors.raised)
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.textMuted.opacity(0.5))
                    .offset(x: 1)
            }
            .frame(width: ShellMetrics.floatingPlaySizeWide, height: ShellMetrics.floatingPlaySizeWide)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(width: ShellMetrics.floatingEmptyWidth, height: ShellMetrics.floatingEmptyHeight)
        .background {
            FloatingCapsuleChrome(height: ShellMetrics.floatingEmptyHeight, interactive: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("No hay ninguna canción en reproducción"))
        .accessibilityIdentifier(MacShellIdentifiers.floatingEmpty)
    }
}

private struct FloatingPlayPauseVisual: View {
    let isPlaying: Bool
    let isLoading: Bool
    let size: CGFloat

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private var glyphColor: Color {
        switch colors.style {
        case .clay, .glass: return colors.onAccent
        case .minimal: return colors.text
        case .classic: return colors.bg
        }
    }

    var body: some View {
        let glyphSize = max(13, size * 0.40)
        let hitShape = RoundedRectangle(
            cornerRadius: colors.style == .minimal ? 10 : size / 2,
            style: .continuous
        )

        playPauseGlyph(size: glyphSize, color: glyphColor)
            .frame(width: size, height: size)
            .background {
                switch colors.style {
                case .clay:
                    Color.clear.openfySurface(.pebble)
                case .glass:
                    Circle().fill(colors.accent)
                case .minimal:
                    let hairline = 1.0 / max(displayScale, 1.0)
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    shape.fill(colors.surface)
                        .overlay(shape.strokeBorder(colors.glassBorder, lineWidth: hairline))
                case .classic:
                    Circle().fill(colors.text)
                }
            }
            .contentShape(hitShape)
    }

    private static func isDarkInk(_ color: Color) -> Bool {
        let ink = color.resolve(in: EnvironmentValues())
        return 0.2126 * ink.linearRed + 0.7152 * ink.linearGreen + 0.0722 * ink.linearBlue < 0.4
    }

    @ViewBuilder
    private func playPauseGlyph(size: CGFloat, color: Color) -> some View {
        if isLoading {
            ProgressView()
                .controlSize(.small)
                // AppKit ignores the tint and draws the spinner for the appearance, white on white in the dark theme.
                .environment(\.colorScheme, Self.isDarkInk(color) ? .light : .dark)
        } else {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
                .offset(x: isPlaying ? 0 : 1)
        }
    }
}

private struct FloatingTrackCover: View {
    let source: ArtworkSource
    let size: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let coverRadius: CGFloat = colors.style == .minimal ? 4 : 8
        ArtworkView(
            source: source,
            resolution: .sized(size),
            cornerRadius: coverRadius
        )
        .frame(width: size, height: size)
    }
}

private struct FloatingTrackMetadata: View {
    let title: String
    let artist: String
    let status: RemoteStatus
    let peerName: String?
    let locale: Locale

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .appFont(Theme.Typography(size: 13, relativeTo: .footnote, emphasis: .semibold))
                .foregroundStyle(colors.text)
                .lineLimit(1)

            trackSubtitle
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var trackSubtitle: some View {
        if let peerName {
            let prefix = String(
                format: AppearancePreferences.localized("Controlando %@", locale: locale),
                peerName
            )
            HStack(spacing: 4) {
                Text(prefix)
                    .appFont(Theme.Typography(size: 11.5, relativeTo: .caption, emphasis: .semibold))
                    .foregroundStyle(colors.accentText)
                    .lineLimit(1)
                if !artist.isEmpty {
                    Text(verbatim: "·")
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                    Text(artist)
                        .appFont(Theme.Typography(size: 11.5, relativeTo: .caption))
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
        } else if status == .failed {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Error de reproducción")
                    .appFont(Theme.Typography(size: 11.5, relativeTo: .caption))
                    .lineLimit(1)
            }
            .foregroundStyle(colors.danger)
        } else if !artist.isEmpty {
            Text(artist)
                .appFont(Theme.Typography(size: 11.5, relativeTo: .caption))
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(1)
        }
    }
}

private struct FloatingFavoriteButton: View {
    let trackTitle: String
    let isFavorite: Bool
    let size: CGFloat
    let locale: Locale
    let action: () -> Void

    var body: some View {
        let labelFormat = isFavorite
            ? AppearancePreferences.localized("Quitar de favoritas: %@", locale: locale)
            : AppearancePreferences.localized("Añadir a favoritas: %@", locale: locale)
        let label = String(format: labelFormat, trackTitle)

        Button(action: action) {
            FloatingFavoriteIcon(isFavorite: isFavorite, size: size)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isFavorite ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(MacShellIdentifiers.floatingFavorite)
    }
}

private struct FloatingFavoriteIcon: View {
    let isFavorite: Bool
    let size: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Image(systemName: isFavorite ? "heart.fill" : "heart")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isFavorite ? (colors.isDark ? colors.accent : colors.accentText) : colors.secondaryForeground)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }
}

private struct FloatingVolumeButton: View {
    let volume: Float
    let muted: Bool
    let size: CGFloat
    let locale: Locale
    let onSetVolume: (Float) -> Void
    let onToggleMute: () -> Void

    @State private var isPopoverPresented = false

    private var symbol: String {
        if muted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        let label = AppearancePreferences.localized("Volumen", locale: locale)

        Button {
            isPopoverPresented.toggle()
        } label: {
            FloatingVolumeIcon(symbol: symbol, muted: muted, size: size)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(muted ? Text("Silenciado") : Text("\(Int((volume * 100).rounded())) %"))
        .accessibilityIdentifier(MacShellIdentifiers.floatingVolume)
        .popover(isPresented: $isPopoverPresented, arrowEdge: .top) {
            FloatingVolumePopover(
                volume: volume,
                muted: muted,
                onSetVolume: onSetVolume,
                onToggleMute: onToggleMute
            )
        }
    }
}

private struct FloatingVolumeIcon: View {
    let symbol: String
    let muted: Bool
    let size: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(muted ? colors.textMuted : colors.secondaryForeground)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }
}

private struct CapsuleIconButton: View {
    let systemImage: String
    let label: String
    let size: CGFloat
    let iconSize: CGFloat
    var isActive = false
    var isPanelOpen = false
    let identifier: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            CapsuleIconLabel(
                systemImage: systemImage,
                size: size,
                iconSize: iconSize,
                isActive: isActive,
                isPanelOpen: isPanelOpen,
                isHovered: isHovered
            )
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits((isActive || isPanelOpen) ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: ShellMetrics.selectionDuration)) {
                    isHovered = hovering
                }
            }
        }
    }
}

private struct CapsuleIconLabel: View {
    let systemImage: String
    let size: CGFloat
    let iconSize: CGFloat
    let isActive: Bool
    let isPanelOpen: Bool
    let isHovered: Bool

    @Environment(\.openfyColors) private var colors

    private var foreground: Color {
        if isPanelOpen || isActive {
            return colors.isDark ? colors.accent : colors.accentText
        }
        return isHovered ? colors.text : colors.secondaryForeground
    }

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background {
                if isPanelOpen {
                    Circle().fill(colors.accent.opacity(0.20))
                } else if isHovered {
                    Circle().fill(colors.overlay.opacity(0.10))
                }
            }
            .contentShape(Circle())
    }
}

private struct FloatingVolumePopover: View {
    let volume: Float
    let muted: Bool
    let onSetVolume: (Float) -> Void
    let onToggleMute: () -> Void

    @Environment(\.openfyColors) private var colors

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { muted ? 0 : Double(volume) },
            set: { onSetVolume(Float($0)) }
        )
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleMute) {
                Image(systemName: muted || volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(muted ? colors.textMuted : colors.text)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(muted ? Text("Activar sonido") : Text("Silenciar"))

            Slider(value: sliderBinding, in: 0...1)
                .frame(width: 136)
                .tint(colors.accent)
                .accessibilityLabel(Text("Volumen"))

            Text(verbatim: "\(Int(((muted ? 0 : volume) * 100).rounded())) %")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(colors.secondaryForeground)
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

@MainActor
private final class FloatingPlayerFrozenState {
    var last = RemoteState()
}

@MainActor
private final class FloatingPlayerFrozenPosition {
    var last: Double = 0
}

/// Narrow-input native `Menu` so track switches and favorite toggles do not rebuild the pop-up menu.
private struct FloatingMoreMenuButton: View {
    let intent: PlaybackIntent
    let navigation: MacNavigation
    let windows: (any MacWindows)?
    let isNarrow: Bool
    let shuffle: ShuffleMode
    let repeatMode: RepeatMode
    let hasVolume: Bool
    let muted: Bool
    let panel: PlayerPanel?
    let size: CGFloat
    let shuffleLabel: String
    let repeatLabel: String

    @Environment(\.locale) private var locale

    var body: some View {
        Menu {
            if isNarrow {
                Button(shuffleLabel) {
                    intent.perform(.shuffle(MixAnalysis.nextShuffleMode(shuffle)))
                }
                Button(repeatLabel) {
                    intent.perform(.repeatMode(repeatMode.next))
                }
                Divider()
            }

            Button(panel == .lyrics ? "Ocultar letras" : "Letras") {
                navigation.togglePanel(.lyrics)
            }
            Button(panel == .queue ? "Ocultar cola" : "Cola de reproducción") {
                navigation.togglePanel(.queue)
            }

            if hasVolume {
                Divider()
                Button(muted ? "Activar sonido" : "Silenciar") {
                    intent.perform(.mute(!muted))
                }
            }

            Divider()

            Button("Ampliar reproductor") {
                navigation.expanded = true
            }
            Button("Minirreproductor") {
                windows?.toggleMiniPlayer()
            }
            Button("Big Picture") {
                windows?.openBigPicture()
            }
        } label: {
            FloatingMoreMenuLabel(size: size)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: size, height: size)
        .help(AppearancePreferences.localized("Más opciones", locale: locale))
        .accessibilityLabel(Text("Más opciones"))
        .accessibilityIdentifier(MacShellIdentifiers.floatingMore)
    }
}

private struct FloatingMoreMenuLabel: View {
    let size: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(colors.secondaryForeground)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }
}
