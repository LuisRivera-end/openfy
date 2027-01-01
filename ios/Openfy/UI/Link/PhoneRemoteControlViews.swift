#if os(iOS)
import SwiftUI

// MARK: - Remote Mini Player

/// Remote-control branch of `MiniPlayerView`, shown only when `link.target != nil`.
struct RemoteMiniPlayerBody: View {
    let peer: LinkPeer
    let isCompact: Bool
    let onTap: () -> Void

    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var containerCornerRadius: CGFloat {
        if isCompact { return OpenfyShellMetrics.tabBarHeight / 2 }
        switch colors.style {
        case .classic, .glass: return colors.radii.player
        case .clay: return colors.radii.card
        case .minimal: return colors.radii.shell
        }
    }

    private var artworkCornerRadius: CGFloat {
        colors.style == .minimal ? 4 : max(colors.radii.art, 8)
    }

    var body: some View {
        let state = intent?.state ?? RemoteState(status: .loading)
        let track = state.track
        let shape = RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous)
        let artworkSize: CGFloat = isCompact ? Theme.Size.miniArtwork : 40
        let deviceText = PhoneDevicePickerLogic.playingOnLabel(for: peer, locale: locale)

        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.xxs) {
                Button(action: onTap) {
                    HStack(spacing: isCompact ? 10 : Theme.Spacing.sm) {
                        if let track {
                            ArtworkView(
                                source: track.artwork,
                                resolution: .sized(Theme.Size.miniArtwork),
                                cornerRadius: artworkCornerRadius
                            )
                            .frame(width: artworkSize, height: artworkSize)
                        } else {
                            ZStack {
                                RoundedRectangle(cornerRadius: artworkCornerRadius, style: .continuous)
                                    .fill(colors.raised)
                                Image(systemName: PhoneDevicePickerLogic.iconName(for: peer.system))
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(colors.accentText)
                            }
                            .frame(width: artworkSize, height: artworkSize)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: track?.title ?? deviceText)
                                .appFont((isCompact ? Theme.Typography.footnote : .subheadline).weight(.semibold))
                                .foregroundStyle(colors.text)
                                .lineLimit(1)

                            remoteSubtitle(track: track, deviceText: deviceText, status: state.status)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: accessibilitySummary(track: track, deviceText: deviceText)))
                .accessibilityHint(Text("Abre el reproductor"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayer)

                HStack(spacing: 0) {
                    if track != nil {
                        remoteFavoriteButton(title: track?.title ?? "", isFavorite: state.favorite)
                    }
                    remotePlayPauseButton(status: state.status)
                    remoteNextButton(enabled: track != nil)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.leading, isCompact ? 10 : Theme.Spacing.sm)
            .padding(.trailing, Theme.Spacing.xxs)
            .padding(.vertical, 5)

            if let intent {
                RemoteMiniProgressTrack(
                    intent: intent,
                    duration: state.duration,
                    isPlaying: state.status == .playing
                )
                .padding(.horizontal, isCompact ? 30 : Theme.Spacing.md)
                .padding(.bottom, isCompact ? 3 : 4)
            }
        }
        .frame(minHeight: isCompact ? OpenfyShellMetrics.tabBarHeight : OpenfyShellMetrics.miniPlayerHeight)
        .openfyShellChrome(shape, interactive: true)
        .modifier(MiniPlayerOpenGesture(onOpen: onTap))
    }

    private func remoteSubtitle(track: RemoteTrack?, deviceText: String, status: RemoteStatus) -> some View {
        HStack(spacing: 4) {
            Image(systemName: PhoneDevicePickerLogic.iconName(for: peer.system))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(colors.accentText)
                .accessibilityHidden(true)

            Text(verbatim: deviceText)
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.accentText)
                .lineLimit(1)

            if status == .failed {
                Text(verbatim: "·")
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
                Text("Sin conexión")
                    .appFont(.caption)
                    .foregroundStyle(colors.danger)
                    .lineLimit(1)
            } else if let artist = track?.artist, !artist.isEmpty {
                Text(verbatim: "·")
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
                Text(verbatim: artist)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
        }
    }

    private func remoteFavoriteButton(title: String, isFavorite: Bool) -> some View {
        let activeColor = colors.isDark ? colors.accent : colors.accentText
        let labelKey = isFavorite ? "Quitar de favoritas: %@" : "Añadir a favoritas: %@"
        let label = PhoneDevicePickerLogic.formatted(labelKey, locale: locale, title)

        return Button {
            intent?.perform(.favorite(!isFavorite))
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.body.weight(.semibold))
                .foregroundStyle(isFavorite ? activeColor : colors.text)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(isFavorite ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerFavorite)
    }

    private func remotePlayPauseButton(status: RemoteStatus) -> some View {
        let isPlaying = status == .playing
        let isLoading = status == .loading

        return Button {
            intent?.perform(.toggle)
        } label: {
            Group {
                switch colors.style {
                case .clay:
                    playPauseIcon(isPlaying: isPlaying, isLoading: isLoading, foreground: colors.onAccent, font: .subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .openfySurface(.pebble)
                case .glass:
                    playPauseIcon(isPlaying: isPlaying, isLoading: isLoading, foreground: colors.onAccent, font: .subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(colors.accent))
                case .minimal:
                    let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                    playPauseIcon(isPlaying: isPlaying, isLoading: isLoading, foreground: colors.text, font: .subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(shape.fill(colors.surface))
                        .overlay(shape.strokeBorder(colors.glassBorder, lineWidth: hairline))
                case .classic:
                    playPauseIcon(isPlaying: isPlaying, isLoading: isLoading, foreground: colors.text, font: .title3)
                }
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(isPlaying ? "Pausar" : "Reproducir")))
        .accessibilityValue(isLoading ? Text("Cargando") : Text(""))
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerPlayPause)
    }

    @ViewBuilder
    private func playPauseIcon(isPlaying: Bool, isLoading: Bool, foreground: Color, font: Font) -> some View {
        if isLoading {
            ProgressView()
                .controlSize(.small)
                .tint(foreground)
        } else {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(font)
                .foregroundStyle(foreground)
        }
    }

    private func remoteNextButton(enabled: Bool) -> some View {
        Button {
            intent?.perform(.next)
        } label: {
            Image(systemName: "forward.fill")
                .font(.body)
                .foregroundStyle(enabled ? colors.text : colors.secondaryForeground.opacity(0.4))
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text("Siguiente"))
        .accessibilityIdentifier(OpenfyShellIdentifiers.miniPlayerNext)
    }

    private func accessibilitySummary(track: RemoteTrack?, deviceText: String) -> String {
        guard let track else { return deviceText }
        var parts = [track.title]
        if !track.artist.isEmpty { parts.append(track.artist) }
        parts.append(deviceText)
        return parts.joined(separator: ", ")
    }
}

/// Isolated remote mini progress bar. Only schedules periodic ticks when playing and active.
private struct RemoteMiniProgressTrack: View {
    let intent: PlaybackIntent
    let duration: Double
    let isPlaying: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if isPlaying && scenePhase == .active {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                bar(position: intent.position)
            }
        } else {
            bar(position: intent.position)
        }
    }

    private func bar(position: Double) -> some View {
        let fraction: Double = duration > 0 && position.isFinite
            ? min(max(position / duration, 0), 1)
            : 0
        let trackFill: Color = {
            if colors.style == .clay, let clay = colors.clay {
                return clay.well
            }
            return colors.text.opacity(colors.isDark ? 0.24 : 0.16)
        }()
        let activeFill = colors.isDark ? colors.accent : colors.accentText

        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(trackFill)
                Capsule()
                    .fill(activeFill)
                    .frame(width: max(0, proxy.size.width * fraction))
            }
        }
        .frame(height: OpenfyShellMetrics.miniPlayerProgressHeight)
        .accessibilityHidden(true)
    }
}

// MARK: - Remote Expanded Player Stage

/// Full remote-control stage rendered inside `PlayerView` when `link.target != nil`.
/// Extracted into its own file so `PlayerView` stays well within Swift's type-checker limits.
struct RemotePlayerStage: View {
    let peer: LinkPeer
    let playerColors: OpenfyColors
    let sheetColors: OpenfyColors
    let drag: PlayerDrag
    let onDismiss: () -> Void

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var mode: RemoteMode = .art
    @State private var showPicker = false
    @State private var isHandingOff = false

    private enum RemoteMode { case art, lyrics, queue }

    private var supportsLyrics: Bool {
        PhoneDevicePickerLogic.supports("lyrics", peer: peer) || link?.remoteLyrics != nil
    }

    private var supportsQueue: Bool {
        PhoneDevicePickerLogic.supports("queue", peer: peer) || link?.remoteQueue != nil
    }

    private var supportsBigPicture: Bool {
        PhoneDevicePickerLogic.supports("bigPicture", peer: peer)
    }

    var body: some View {
        let state = intent?.state ?? RemoteState(status: .loading)

        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height * 1.2
            let compact = wide || proxy.size.height < 680 || typeSize.isAccessibilitySize
            let horizontalPadding: CGFloat = proxy.size.width < 360 ? 16 : 24

            Group {
                if let track = state.track {
                    if typeSize.isAccessibilitySize && mode == .art {
                        ScrollView {
                            stageContent(track: track, state: state, wide: wide, compact: compact)
                                .frame(minHeight: proxy.size.height)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        stageContent(track: track, state: state, wide: wide, compact: compact)
                    }
                } else {
                    idleStage(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, wide ? 4 : 12)
            .padding(.bottom, compact ? 4 : 12)
            .foregroundStyle(playerColors.text)
            .buttonStyle(.plain)
            .background {
                ZStack {
                    AmbientBackground(artwork: state.track?.artwork, isPlaying: state.status == .playing)
                    if mode != .art {
                        playerColors.scrim
                            .opacity(mode == .lyrics ? 0.18 : 0.24)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: mode)
                    }
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .environment(\.openfyColors, playerColors)
        }
        .sheet(isPresented: $showPicker) {
            PhoneDevicePickerSheet()
                .environment(\.openfyColors, sheetColors)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: peer.capabilities) { _, _ in
            if mode == .lyrics && !supportsLyrics { mode = .art }
            if mode == .queue && !supportsQueue { mode = .art }
        }
    }

    @ViewBuilder
    private func stageContent(track: RemoteTrack, state: RemoteState, wide: Bool, compact: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: wide ? 4 : 8) {
                remoteHeader
                centerStage(track: track, state: state)
                    .frame(minHeight: typeSize.isAccessibilitySize && mode == .art ? 160 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, mode == .art || wide ? 0 : (compact ? 8 : 12))
                    .layoutPriority(-1)
            }

            controlsSection(track: track, state: state, compact: compact, wide: wide)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(wide ? 0 : 1)
        }
    }

    private var remoteHeader: some View {
        let deviceText = PhoneDevicePickerLogic.playingOnLabel(for: peer, locale: locale)

        return HStack(spacing: Theme.Spacing.xs) {
            Button(action: onDismiss) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text("Cerrar reproductor"))

            Button {
                showPicker = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: PhoneDevicePickerLogic.iconName(for: peer.system))
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                    Text(verbatim: deviceText)
                        .appFont(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(playerColors.accentText)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(playerColors.accent.opacity(0.18), in: Capsule())
                .overlay(Capsule().strokeBorder(playerColors.accentText.opacity(0.45), lineWidth: 1))
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Text(verbatim: deviceText))
            .accessibilityHint(Text("Cambiar de equipo"))
            .accessibilityIdentifier(PhoneLinkIdentifiers.remoteBanner)

            Button {
                continueOnThisPhone()
            } label: {
                Group {
                    if isHandingOff {
                        ProgressView().tint(playerColors.text)
                    } else {
                        Image(systemName: "iphone.and.arrow.forward")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(playerColors.text)
                    }
                }
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .disabled(isHandingOff)
            .accessibilityLabel(Text("Continuar aquí"))
        }
        .modifier(PlayerDragGesture(
            drag: drag,
            isEnabled: !typeSize.isAccessibilitySize,
            onDismiss: onDismiss
        ))
    }

    @ViewBuilder
    private func centerStage(track: RemoteTrack, state: RemoteState) -> some View {
        switch mode {
        case .art:
            remoteCoverStage(track: track, isPlaying: state.status == .playing)
        case .lyrics:
            RemoteLyricsContent()
                .clipped()
        case .queue:
            RemoteQueueContent(peer: peer, sheetColors: sheetColors)
                .clipped()
        }
    }

    private func remoteCoverStage(track: RemoteTrack, isPlaying: Bool) -> some View {
        GeometryReader { bounds in
            let side = max(0, min(bounds.size.height - 20, bounds.size.width * 0.92))
            ArtworkView(source: track.artwork, resolution: .large, cornerRadius: playerColors.radii.player)
                .frame(width: side, height: side)
                .background {
                    RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous)
                        .fill(playerColors.scrim)
                        .shadow(color: playerColors.scrim.opacity(0.38), radius: 18, y: 8)
                }
                .scaleEffect(isPlaying || reduceMotion ? 1 : 0.92)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isPlaying)
                .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
                .accessibilityHidden(true)
        }
        .modifier(PlayerDragGesture(
            drag: drag,
            isEnabled: !typeSize.isAccessibilitySize,
            allowsSkip: true,
            hasNext: true,
            onDismiss: onDismiss,
            onSkip: { skip in
                switch skip {
                case .next: intent?.perform(.next)
                case .previous: intent?.perform(.previous)
                }
            }
        ))
    }

    private func controlsSection(track: RemoteTrack, state: RemoteState, compact: Bool, wide: Bool) -> some View {
        VStack(spacing: compact ? 6 : 10) {
            remoteMetadata(track: track, favorite: state.favorite, compact: compact)

            if let intent {
                RemotePlayerProgress(
                    intent: intent,
                    duration: state.duration,
                    isPlaying: state.status == .playing,
                    compact: compact
                )
                .id(track.id)
            }

            remoteTransport(state: state, size: wide ? 54 : compact ? 60 : 72)
                .padding(.vertical, compact ? 0 : 4)

            if let volume = state.volume {
                RemoteVolumeBar(
                    volume: volume,
                    muted: state.muted,
                    onSetVolume: { intent?.perform(.volume($0)) },
                    onToggleMute: {
                        intent?.perform(.mute(!state.muted))
                    }
                )
            }

            remoteActionRow(state: state)
        }
    }

    private func remoteMetadata(track: RemoteTrack, favorite: Bool, compact: Bool) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title)
                    .appFont(.init(size: compact ? 18 : 22, relativeTo: compact ? .headline : .title2, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)

                if !track.artist.isEmpty {
                    Text(verbatim: track.artist)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(playerColors.text.opacity(0.80))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                intent?.perform(.favorite(!favorite))
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(favorite ? playerColors.accentText : playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text(LocalizedStringKey(favorite ? "Quitar de favoritas" : "Añadir a favoritas")))
            .accessibilityAddTraits(favorite ? .isSelected : [])
        }
    }

    private func remoteTransport(state: RemoteState, size: CGFloat) -> some View {
        let shuffleActive = state.shuffle != .off
        let repeatActive = state.repeatMode != .off

        return HStack(spacing: 0) {
            Button {
                intent?.perform(.shuffle(MixAnalysis.nextShuffleMode(state.shuffle)))
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .overlay(alignment: .bottom) {
                        if shuffleActive {
                            Circle().fill(playerColors.accentText).frame(width: 4.5, height: 4.5).padding(.bottom, 3)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if state.shuffle == .smart {
                            Image(systemName: "sparkles").font(.system(size: 11, weight: .bold)).padding(2)
                        }
                    }
                    .foregroundStyle(shuffleActive ? playerColors.accentText : playerColors.text)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text("Reproducción aleatoria"))
            .accessibilityAddTraits(shuffleActive ? .isSelected : [])

            Spacer(minLength: 0)

            Button {
                intent?.perform(.previous)
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text("Anterior"))

            Spacer(minLength: 0)

            PlayerTransportButton(
                size: size,
                isPlaying: state.status == .playing,
                isLoading: state.status == .loading
            ) {
                intent?.perform(.toggle)
            }

            Spacer(minLength: 0)

            Button {
                intent?.perform(.next)
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text("Siguiente"))

            Spacer(minLength: 0)

            Button {
                intent?.perform(.repeatMode(state.repeatMode.next))
            } label: {
                Image(systemName: state.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .overlay(alignment: .bottom) {
                        if repeatActive {
                            Circle().fill(playerColors.accentText).frame(width: 4.5, height: 4.5).padding(.bottom, 3)
                        }
                    }
                    .foregroundStyle(repeatActive ? playerColors.accentText : playerColors.text)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text("Repetir"))
            .accessibilityAddTraits(repeatActive ? .isSelected : [])
        }
    }

    private func remoteActionRow(state: RemoteState) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            PhoneDevicePickerButton()

            Spacer(minLength: 0)

            if supportsLyrics {
                remoteModeToggle(.lyrics, title: "Letras", symbol: "quote.bubble")
            }

            if supportsBigPicture {
                let isOpen = state.bigPicture
                let label = PhoneDevicePickerLogic.formatted(
                    isOpen ? "Cerrar Big Picture en %@" : "Abrir Big Picture en %@",
                    locale: locale,
                    peer.name
                )
                Button {
                    intent?.perform(isOpen ? .bigPictureClose : .bigPictureOpen)
                } label: {
                    Image(systemName: isOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isOpen ? playerColors.accentText : playerColors.text)
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .overlay(alignment: .bottom) {
                            if isOpen {
                                Circle().fill(playerColors.accentText).frame(width: 4.5, height: 4.5).padding(.bottom, 3)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityAddTraits(isOpen ? .isSelected : [])
                .accessibilityIdentifier(PhoneLinkIdentifiers.remoteBigPicture)
            }

            if supportsQueue {
                remoteModeToggle(.queue, title: "Cola", symbol: "list.bullet")
            }
        }
        .padding(.bottom, 2)
    }

    private func remoteModeToggle(_ destination: RemoteMode, title: LocalizedStringKey, symbol: String) -> some View {
        let selected = mode == destination
        return Button {
            mode = selected ? .art : destination
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(selected ? playerColors.accentText : playerColors.text)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .overlay(alignment: .bottom) {
                    if selected {
                        Circle().fill(playerColors.accentText).frame(width: 4.5, height: 4.5).padding(.bottom, 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func idleStage(state: RemoteState) -> some View {
        VStack(spacing: Theme.Spacing.lg) {
            remoteHeader
            Spacer(minLength: 0)

            Image(systemName: PhoneDevicePickerLogic.iconName(for: peer.system))
                .font(.system(size: 42, weight: .medium))
                .foregroundStyle(playerColors.accentText)
                .accessibilityHidden(true)

            if state.status == .loading {
                ProgressView().tint(playerColors.accentText)
                Text("Conectando…")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(playerColors.text)
            } else {
                Text(verbatim: PhoneDevicePickerLogic.formatted(
                    "No hay ninguna canción en reproducción en %@",
                    locale: locale,
                    peer.name
                ))
                .openfyFont(.titleSmall)
                .foregroundStyle(playerColors.text)
                .multilineTextAlignment(.center)
            }

            Button {
                link?.select(nil)
            } label: {
                Text("Volver a este iPhone")
                    .frame(maxWidth: 260)
            }
            .buttonStyle(AccentPillButtonStyle())

            Spacer(minLength: 0)
        }
    }

    private func continueOnThisPhone() {
        guard let link, !isHandingOff else { return }
        isHandingOff = true
        Task { @MainActor in
            defer { isHandingOff = false }
            do {
                try await link.continueHere(from: peer)
            } catch is CancellationError {
                return
            } catch {
                NoticeCenter.shared.failLink(error as? LinkFailure, fallbackKey: "errors.handoffFailed") {
                    continueOnThisPhone()
                }
            }
        }
    }
}

/// Isolated remote scrubber using `WavyProgress`. Only schedules ticks while playing and active.
private struct RemotePlayerProgress: View {
    let intent: PlaybackIntent
    let duration: Double
    let isPlaying: Bool
    let compact: Bool

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if isPlaying && scenePhase == .active {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                WavyProgress(
                    position: intent.position,
                    duration: duration,
                    isPlaying: true,
                    compact: compact,
                    onSeek: { intent.perform(.seek($0)) }
                )
            }
        } else {
            WavyProgress(
                position: intent.position,
                duration: duration,
                isPlaying: false,
                compact: compact,
                onSeek: { intent.perform(.seek($0)) }
            )
        }
    }
}

/// Volume slider shown in remote control mode only when the remote peer reports `volume != nil` (Mac).
struct RemoteVolumeBar: View {
    let volume: Float
    let muted: Bool
    let onSetVolume: (Float) -> Void
    let onToggleMute: () -> Void

    @Environment(\.openfyColors) private var colors

    /// The Mac answers later than the finger moves: until it does, the slider shows what was chosen here.
    @State private var draft: Double?
    @State private var editing = false

    private var shown: Double { draft ?? (muted ? 0 : Double(volume)) }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { shown },
            set: { draft = $0; onSetVolume(Float($0)) }
        )
    }

    private var iconName: String {
        if muted || volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button(action: onToggleMute) {
                Image(systemName: iconName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(muted ? colors.text.opacity(0.55) : colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text(LocalizedStringKey(muted ? "Activar sonido" : "Silenciar")))
            .accessibilityIdentifier(PhoneLinkIdentifiers.remoteVolumeMute)

            Slider(value: sliderBinding, in: 0...1) { active in
                // Once per drag, so volume changes can still be merged while a request is in flight.
                if active && muted { onToggleMute() }
                editing = active
            }
                .tint(colors.accentText)
                .accessibilityLabel(Text("Volumen"))
                .accessibilityValue(
                    muted ? Text("Silenciado") : Text(verbatim: "\(Int((volume * 100).rounded())) %")
                )
                .accessibilityIdentifier(PhoneLinkIdentifiers.remoteVolumeSlider)

            Text(verbatim: "\(Int((shown * 100).rounded())) %")
                .openfyFont(.labelSmall, monospacedDigits: true)
                .foregroundStyle(colors.text.opacity(0.76))
                .frame(minWidth: 38, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .task(id: editing ? nil : draft) {
            guard !editing, draft != nil else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            draft = nil
        }
    }
}

// MARK: - Remote Queue

/// Remote-control branch of `QueueView`, reading `link.remoteQueue` and routing actions through `PlaybackIntent`.
struct RemoteQueueContent: View {
    let peer: LinkPeer
    var sheetColors: OpenfyColors? = nil

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var menuEntry: RemoteQueueEntry?

    private struct RemoteQueueEntry: Identifiable {
        let id: String
        let track: RemoteTrack
    }

    private var modalColors: OpenfyColors { sheetColors ?? colors }
    private var modalBackground: Color { modalColors.style == .glass ? modalColors.glassSolid : modalColors.surface }

    var body: some View {
        let state = intent?.state ?? RemoteState(status: .loading)
        let remoteQueue = link?.remoteQueue
        let currentTrack: RemoteTrack? = {
            if let remoteQueue, remoteQueue.entries.indices.contains(remoteQueue.index) {
                return remoteQueue.entries[remoteQueue.index]
            }
            return state.track
        }()
        let upcomingEntries: [RemoteQueueEntry] = {
            guard let remoteQueue, remoteQueue.index + 1 < remoteQueue.entries.count else { return [] }
            return remoteQueue.entries.dropFirst(remoteQueue.index + 1).enumerated().map { offset, track in
                RemoteQueueEntry(id: track.entry ?? "\(track.id)-\(offset)", track: track)
            }
        }()
        let upcomingKeys = upcomingEntries.map(\.id)

        List {
            if let track = currentTrack {
                Text(verbatim: PhoneDevicePickerLogic.formatted("Ahora suena en %@", locale: locale, peer.name))
                    .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                    .foregroundStyle(colors.text.opacity(0.72))
                    .accessibilityAddTraits(.isHeader)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: Theme.Spacing.sm, trailing: 0))

                remoteRowContent(track, active: true, isPlaying: state.status == .playing)
                    .accessibilityValue(Text("Sonando"))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("A continuación")
                    .appFont(.init(size: 16, relativeTo: .subheadline, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                remoteControls(state: state)
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 8, trailing: 0))

            if remoteQueue == nil {
                HStack(spacing: Theme.Spacing.sm) {
                    ProgressView().tint(colors.accentText)
                    Text("Cargando cola…")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.text.opacity(0.72))
                }
                .padding(.vertical, Theme.Spacing.md)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } else if upcomingEntries.isEmpty {
                Text("No hay más canciones en la cola")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.text.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.md)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } else {
                ForEach(upcomingEntries) { item in
                    HStack(spacing: 0) {
                        Button {
                            if let key = item.track.entry ?? (item.track.id.isEmpty ? nil : item.track.id) {
                                intent?.perform(.jump(key))
                            }
                        } label: {
                            remoteRowContent(item.track, active: false, isPlaying: false)
                        }
                        .buttonStyle(.plain)

                        if upcomingEntries.count > 1 {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(colors.text.opacity(0.62))
                                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                                .accessibilityHidden(true)
                        }

                        Button {
                            menuEntry = item
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(colors.text.opacity(0.84))
                                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Opciones de la pista"))
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            intent?.perform(.queueRemove(item.id))
                            Haptics.light()
                        } label: {
                            Label("Quitar de la cola", systemImage: "minus.circle")
                        }
                    }
                    .moveDisabled(upcomingEntries.count < 2)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                }
                .onMove { offsets, destination in
                    if let command = PhoneDevicePickerLogic.remoteMoveCommand(
                        keys: upcomingKeys,
                        fromOffsets: offsets,
                        toOffset: destination
                    ) {
                        intent?.perform(command)
                    }
                }
            }
        }
        .listStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.queue")
        .contentMargins(.bottom, 16, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .sheet(item: $menuEntry) { item in
            let isFirst = item.id == upcomingKeys.first
            let isLast = item.id == upcomingKeys.last
            OpenfySheetMenu(
                header: OpenfySheetMenuHeader(
                    title: item.track.title,
                    subtitle: item.track.artist,
                    artwork: .remote(item.track.artwork)
                ),
                items: [
                    OpenfySheetMenuItem(
                        title: AppearancePreferences.localized("Subir", locale: locale),
                        systemImage: "arrow.up",
                        isDisabled: isFirst
                    ) {
                        if let command = PhoneDevicePickerLogic.remoteMoveCommand(keys: upcomingKeys, id: item.id, down: false) {
                            intent?.perform(command)
                        }
                    },
                    OpenfySheetMenuItem(
                        title: AppearancePreferences.localized("Bajar", locale: locale),
                        systemImage: "arrow.down",
                        isDisabled: isLast
                    ) {
                        if let command = PhoneDevicePickerLogic.remoteMoveCommand(keys: upcomingKeys, id: item.id, down: true) {
                            intent?.perform(command)
                        }
                    },
                    OpenfySheetMenuItem(
                        title: AppearancePreferences.localized("Quitar de la cola", locale: locale),
                        systemImage: "minus.circle",
                        role: .destructive
                    ) {
                        intent?.perform(.queueRemove(item.id))
                        Haptics.light()
                    }
                ],
                dismissesSheet: true,
                scrollable: true
            )
            .environment(\.openfyColors, modalColors)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(modalColors.radii.shell)
            .presentationBackground(modalBackground)
        }
    }

    private func remoteControls(state: RemoteState) -> some View {
        let shuffleActive = state.shuffle != .off
        let repeatActive = state.repeatMode != .off

        return HStack(spacing: Theme.Spacing.xs) {
            modeButton(
                title: AppearancePreferences.localized("Aleatorio", locale: locale),
                symbol: "shuffle",
                active: shuffleActive,
                hasSparkle: state.shuffle == .smart
            ) {
                intent?.perform(.shuffle(MixAnalysis.nextShuffleMode(state.shuffle)))
            }

            modeButton(
                title: AppearancePreferences.localized("Repetir", locale: locale),
                symbol: state.repeatMode == .one ? "repeat.1" : "repeat",
                active: repeatActive,
                hasSparkle: false
            ) {
                intent?.perform(.repeatMode(state.repeatMode.next))
            }
        }
        .buttonStyle(.plain)
    }

    private func modeButton(
        title: String,
        symbol: String,
        active: Bool,
        hasSparkle: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Button(action: action) {
            PlayerControlLabel(title: title, symbol: symbol)
                .foregroundStyle(active ? colors.accentText : colors.text)
                .overlay(alignment: .bottom) {
                    if active {
                        Circle().fill(colors.accentText).frame(width: 4.5, height: 4.5).padding(.bottom, 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hasSparkle {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(colors.accentText)
                            .padding(.top, 5)
                            .padding(.trailing, 7)
                    }
                }
                .background(shape.fill(colors.overlay.opacity(active ? 0.14 : 0.08)))
                .clipShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func remoteRowContent(_ track: RemoteTrack, active: Bool, isPlaying: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            ArtworkView(source: track.artwork, resolution: .sized(40), cornerRadius: colors.radii.art)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if active {
                        Circle()
                            .fill(colors.accentText)
                            .frame(width: 6, height: 6)
                            .opacity(isPlaying && !reduceMotion && scenePhase == .active ? 1 : 0.7)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: track.title)
                        .appFont(.init(size: 15, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(active ? colors.accentText : colors.text)
                        .lineLimit(1)
                }

                if !track.artist.isEmpty {
                    Text(verbatim: track.artist)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: OpenfyLayout.rowMinHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Remote Lyrics

/// Remote-control branch of `LyricsView`, reading `link.remoteLyrics` and seeking via `PlaybackIntent`.
struct RemoteLyricsContent: View {
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @Environment(\.openfyColors) private var colors

    var body: some View {
        let state = intent?.state ?? RemoteState(status: .loading)

        if state.track == nil {
            if state.status == .loading {
                loadingState
            } else {
                emptyState(systemImage: "music.note.list", title: "Reproduce una canción para ver su letra.")
            }
        } else if let remoteLyrics = link?.remoteLyrics {
            let lines = remoteLyrics.lines.map { LyricsLine(time: Double($0.startMs) / 1000.0, text: $0.text) }
            if lines.isEmpty {
                emptyState(systemImage: "quote.bubble", title: "No encontramos letras para esta canción.")
            } else if remoteLyrics.isPlain {
                ScrollView {
                    Text(verbatim: lines.map(\.text).joined(separator: "\n"))
                        .appFont(.init(size: 24, relativeTo: .title2, emphasis: .bold))
                        .foregroundStyle(colors.text)
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Theme.Spacing.lg)
                }
                .scrollIndicators(.hidden)
            } else if let intent {
                RemoteLyricsViewport(
                    lines: lines,
                    intent: intent,
                    isPlaying: state.status == .playing,
                    trackId: state.track?.id
                )
            }
        } else {
            loadingState
        }
    }

    private var loadingState: some View {
        VStack(spacing: Theme.Spacing.md) {
            ProgressView().tint(colors.accentText)
            Text("Buscando letra…")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text.opacity(0.76))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func emptyState(systemImage: String, title: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.title)
                .foregroundStyle(colors.text.opacity(0.72))
                .accessibilityHidden(true)
            Text(title)
                .appFont(.init(size: 24, relativeTo: .title2, emphasis: .bold))
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Isolated remote lyrics viewport that ticks `intent.position` only while playing and active.
private struct RemoteLyricsViewport: View {
    let lines: [LyricsLine]
    let intent: PlaybackIntent
    let isPlaying: Bool
    let trackId: String?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var autoScrollPaused = false

    var body: some View {
        let ticking = isPlaying && scenePhase == .active
        TimelineView(.animation(minimumInterval: 0.25, paused: !ticking)) { _ in
            syncedList(position: intent.position)
        }
        .onChange(of: trackId) { _, _ in
            autoScrollPaused = false
        }
    }

    private func syncedList(position: Double) -> some View {
        let activeIndex: Int? = {
            if let active = activeLyricsLine(lines: lines, time: position) { return active }
            guard !isPlaying, !lines.isEmpty else { return nil }
            return lines.firstIndex { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? 0
        }()

        return ZStack(alignment: .bottom) {
            GeometryReader { viewport in
                let anchorTop = max(24, viewport.size.height * 0.28)
                let anchorBottom = max(40, viewport.size.height - anchorTop - 56)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                            ForEach(lines.indices, id: \.self) { index in
                                remoteLineRow(index: index, line: lines[index], activeIndex: activeIndex)
                                    .id(index)
                            }
                        }
                        .padding(.top, anchorTop)
                        .padding(.bottom, anchorBottom)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 10).onChanged { _ in
                            if !autoScrollPaused { autoScrollPaused = true }
                        }
                    )
                    .onAppear {
                        scrollTo(activeIndex, proxy: proxy, animated: false)
                    }
                    .onChange(of: activeIndex) { _, next in
                        guard !autoScrollPaused else { return }
                        scrollTo(next, proxy: proxy, animated: !reduceMotion)
                    }
                    .onChange(of: autoScrollPaused) { _, paused in
                        guard !paused else { return }
                        scrollTo(activeIndex, proxy: proxy, animated: !reduceMotion)
                    }
                }
            }

            if autoScrollPaused {
                Button {
                    autoScrollPaused = false
                } label: {
                    Label("Seguir reproducción", systemImage: "arrow.down.circle.fill")
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.onAccent)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .background(colors.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .padding(.bottom, Theme.Spacing.md)
                .accessibilityLabel(Text("Seguir reproducción"))
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: autoScrollPaused)
    }

    @ViewBuilder
    private func remoteLineRow(index: Int, line: LyricsLine, activeIndex: Int?) -> some View {
        let isActive = activeIndex == index
        let isPast = activeIndex.map { index < $0 } ?? false
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            Text(verbatim: "···")
                .appFont(.init(size: 22, relativeTo: .title3, emphasis: .bold))
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(0.36))
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            Button {
                intent.perform(.seek(line.time))
                autoScrollPaused = false
            } label: {
                Text(verbatim: line.text)
                    .foregroundStyle(isActive ? colors.text : colors.text.opacity(isPast ? 0.64 : 0.68))
                    .appFont(.init(size: 26, relativeTo: .title2, emphasis: .bold))
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .scaleEffect(isActive || reduceMotion ? 1.0 : 0.96, anchor: .leading)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(reduceMotion ? nil : .smooth(duration: 0.38), value: isActive)
            .accessibilityLabel(Text(verbatim: line.text))
            .accessibilityHint(Text("Toca dos veces para ir a este momento"))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    private func scrollTo(_ target: Int?, proxy: ScrollViewProxy, animated: Bool) {
        guard let target, lines.indices.contains(target) else { return }
        let anchor = UnitPoint(x: 0.5, y: 0.30)
        if animated {
            let line = lines[target]
            let next = lines[(target + 1)...].first { $0.time > line.time }?.time
            withAnimation(.smooth(duration: LyricsMotion.scrollDuration(line: line, nextTime: next))) {
                proxy.scrollTo(target, anchor: anchor)
            }
        } else {
            proxy.scrollTo(target, anchor: anchor)
        }
    }
}
#endif
