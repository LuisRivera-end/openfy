import SwiftUI

/// Classic Big Picture fullscreen stage for macOS.
/// Respects `ImmersiveLayout`, `big-picture.md` timings and positions, and `@Environment(\.bigPictureResting)`.
/// Never reads `PlaybackClock.position` directly; only small leaf views observe playhead ticks.
struct BigPictureClassic: View {
    private let onClose: () -> Void
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    @ObservedObject private var lyrics: LyricsModel
    @ObservedObject private var library: LibraryRepository
    @ObservedObject private var search: SearchModel
    @ObservedObject private var mixSettings: MixSettings
    @ObservedObject private var musicVideo: MusicVideoPlayer

    @Environment(\.openfyColors) private var colors
    @Environment(\.bigPictureResting) private var resting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true

    @State private var showLyricsColumn = true
    @State private var lyricsAnswered = false

    private static let topSlotHeight: CGFloat = 66
    private static let dockSlotHeight: CGFloat = 128

    init(onClose: @escaping () -> Void) {
        let mac = MacServices.shared
        self.onClose = onClose
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        _lyrics = ObservedObject(wrappedValue: mac.services.lyrics)
        _library = ObservedObject(wrappedValue: mac.services.library)
        _search = ObservedObject(wrappedValue: mac.services.search)
        _mixSettings = ObservedObject(wrappedValue: mac.services.mixSettings)
        _musicVideo = ObservedObject(wrappedValue: mac.services.musicVideo)
    }

    init(
        onClose: @escaping () -> Void,
        intent: PlaybackIntent,
        link: LinkModel,
        playback: PlaybackController,
        lyrics: LyricsModel,
        library: LibraryRepository,
        search: SearchModel,
        mixSettings: MixSettings,
        musicVideo: MusicVideoPlayer
    ) {
        self.onClose = onClose
        self.intent = intent
        self.link = link
        self.playback = playback
        _lyrics = ObservedObject(wrappedValue: lyrics)
        _library = ObservedObject(wrappedValue: library)
        _search = ObservedObject(wrappedValue: search)
        _mixSettings = ObservedObject(wrappedValue: mixSettings)
        _musicVideo = ObservedObject(wrappedValue: musicVideo)
    }

    private var playerColors: OpenfyColors {
        PlayerThemeColors.resolve(from: colors)
    }

    private var isRemote: Bool { link.target != nil }

    private var allowMotion: Bool {
        !reduceMotion && interfaceAnimations
    }

    private var compactDuration: Double {
        Double(ImmersiveLayout.BigPicture.compactMs) / 1000.0
    }

    private var layoutDuration: Double {
        Double(ImmersiveLayout.BigPicture.layoutMs) / 1000.0
    }

    private var showingVideo: Bool {
        !isRemote && musicVideo.stage != .song && playback.current?.source == "youtube"
    }

    private var activeMixScene: MixSceneSnapshot? {
        guard !isRemote, !showingVideo else { return nil }
        if ScreenshotFixtures.mixScene != nil, playback.queue.count >= 2 {
            let input = MixScene.DescribeInput(
                mode: "crossfade",
                durationSec: 6,
                planKind: "crossfade",
                outgoing: nil,
                incoming: nil
            )
            return MixSceneSnapshot(
                hostStart: 0,
                outgoing: playback.queue[1],
                incoming: playback.queue[0],
                input: input
            )
        }
        guard let snapshot = playback.mixScene, MixScene.presents(snapshot.duration) else { return nil }
        return snapshot
    }

    private var replacesInfo: Bool {
        activeMixScene != nil && !reduceMotion
    }

    private var lyricsStatusWire: (status: String?, pending: Bool) {
        if isRemote && intent.state.track?.id != playback.current?.songId {
            return (nil, false)
        }
        switch lyrics.state {
        case .idle:
            return (nil, false)
        case .loading:
            return (nil, true)
        case .failed:
            return ("error", false)
        case let .loaded(result):
            return (result.status == .synced && !result.lines.isEmpty ? "synced" : result.status.rawValue, false)
        }
    }

    var body: some View {
        let state = intent.state
        let isPlaying = state.status == .playing || state.status == .loading

        GeometryReader { proxy in
            let size = proxy.size
            let layout = ImmersiveLayout.resolve(
                width: size.width,
                height: size.height,
                lyrics: showLyricsColumn
            )

            ZStack {
                if showingVideo {
                    videoStageLayer
                } else if let track = state.track {
                    ambientBackdrop(track: track, isPlaying: isPlaying, hasLyrics: layout == .split)

                    classicContent(track: track, state: state, layout: layout, size: size)
                        .mixAnchor(.stage)
                        .overlayPreferenceValue(MixAnchorKey.self) { anchors in
                            mixOverlay(anchors)
                        }

                    BigPictureNextCardWatcher(
                        intent: intent,
                        link: link,
                        playback: playback,
                        mixSettings: mixSettings,
                        viewport: size,
                        dockTop: size.height - Self.dockSlotHeight,
                        resting: resting,
                        avoidRect: layout == .cover ? centeredAvoidRect(size: size) : nil,
                        allowMotion: allowMotion
                    )
                } else {
                    emptyStage
                }

                PlayerFailureBanner(intent: intent, link: link, playback: playback)
                    .padding(.top, Self.topSlotHeight + 8)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(playerColors.text)
            .environment(\.openfyColors, playerColors)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("openfy.bigPicture")
        }
        .onAppear {
            updateLyricsLayout(animate: false)
        }
        .onChange(of: lyrics.state) { _, _ in
            updateLyricsLayout(animate: lyricsAnswered)
        }
        .onChange(of: intent.state.track?.id) { _, _ in
            updateLyricsLayout(animate: lyricsAnswered)
        }
    }

    // MARK: - Video & Backdrop

    private var videoStageLayer: some View {
        ZStack {
            VideoStage(fills: true)
                .ignoresSafeArea()
            PlayerVideoNoticeOverlay(
                intent: intent,
                musicVideo: musicVideo,
                lyrics: lyrics,
                captionInset: resting ? 24 : Self.dockSlotHeight + 12
            )
        }
    }

    private func ambientBackdrop(track: RemoteTrack, isPlaying: Bool, hasLyrics: Bool) -> some View {
        ZStack {
            AmbientBackground(artwork: track.artwork, isPlaying: isPlaying, lyrics: hasLyrics)
            if let scene = activeMixScene, !reduceMotion {
                MixCrossBackground(snapshot: scene, frozen: ScreenshotFixtures.mixScene?.progress)
                    .id(scene.hostStart)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: - Classic Stage Compositions

    @ViewBuilder
    private func classicContent(
        track: RemoteTrack,
        state: RemoteState,
        layout: ImmersiveLayout,
        size: CGSize
    ) -> some View {
        let bottomClearance: CGFloat = resting ? 24 : (Self.dockSlotHeight + 20)

        switch layout {
        case .split:
            splitStage(track: track, state: state, size: size, bottomClearance: bottomClearance)
        case .cover:
            coverStage(track: track, state: state, size: size, bottomClearance: bottomClearance)
        case .stacked:
            stackedStage(track: track, state: state, bottomClearance: bottomClearance)
        }
    }

    private func splitStage(
        track: RemoteTrack,
        state: RemoteState,
        size: CGSize,
        bottomClearance: CGFloat
    ) -> some View {
        let sideMargin = ImmersiveLayout.BigPicture.sideMargin
        let availableHeight = max(220, size.height - Self.topSlotHeight - bottomClearance)
        let leftColumnBase = min(520, max(300, size.width * 0.30))
        let baseSide = max(180, min(leftColumnBase, min(availableHeight - 108, size.height * 0.50)))
        let maxRestScale = min(
            ImmersiveLayout.BigPicture.compactScale,
            (availableHeight - 96) / max(1, baseSide)
        )
        let scale: CGFloat = (resting && allowMotion) ? max(1.0, maxRestScale) : 1.0
        let coverSide = baseSide * scale
        let columnGap = min(116, max(44, size.width * 0.055))
        let contentWidth = min(1520, size.width - sideMargin * 2)
        let lyricsTopOffset = coverSide * ImmersiveLayout.BigPicture.lyricsTop
        let extraRightShift = resting ? min(sideMargin * 0.45, (coverSide - baseSide) * 0.5) : 0

        return HStack(alignment: .center, spacing: columnGap) {
            VStack(alignment: .leading, spacing: 18) {
                artworkView(track: track, side: coverSide, isPlaying: state.status == .playing || state.status == .loading)

                metadataBlock(track: track, state: state, large: true)
                    .frame(width: coverSide)
                    .mixHidden(replacesInfo)

                if resting {
                    PlayerMiniProgress(intent: intent, link: link)
                        .frame(width: coverSide)
                        .mixHidden(replacesInfo)
                        .transition(allowMotion ? .opacity : .identity)
                }
            }
            .frame(width: coverSide, alignment: .leading)

            LyricsPanel(
                intent: intent,
                link: link,
                playback: playback,
                lyrics: lyrics,
                fontSize: resting ? 28 : 25,
                topPaddingFraction: ImmersiveLayout.BigPicture.lyricsTop,
                edgeFadeFraction: ImmersiveLayout.BigPicture.lyricsEdge,
                bottomInset: resting ? 24 : 20
            )
            .padding(.top, max(0, lyricsTopOffset - 32))
            .frame(maxWidth: .infinity, maxHeight: availableHeight)
            .offset(x: extraRightShift)
            .mixHidden(replacesInfo)
            .accessibilityIdentifier("openfy.bigPicture.classic.lyrics")
        }
        .frame(maxWidth: contentWidth, maxHeight: availableHeight)
        .padding(.horizontal, sideMargin)
        .padding(.top, Self.topSlotHeight)
        .padding(.bottom, bottomClearance)
        .animation(allowMotion ? .easeInOut(duration: compactDuration) : nil, value: resting)
    }

    private func coverStage(
        track: RemoteTrack,
        state: RemoteState,
        size: CGSize,
        bottomClearance: CGFloat
    ) -> some View {
        let availableHeight = max(220, size.height - Self.topSlotHeight - bottomClearance)
        let leftColumnBase = min(520, max(300, size.width * 0.30))
        let baseSide = max(180, min(leftColumnBase, min(availableHeight - 108, size.height * 0.50)))
        let maxRestScale = min(
            ImmersiveLayout.BigPicture.compactScale,
            (availableHeight - 96) / max(1, baseSide)
        )
        let scale: CGFloat = (resting && allowMotion) ? max(1.0, maxRestScale) : 1.0
        let coverSide = baseSide * scale

        return VStack(spacing: 18) {
            Spacer(minLength: 0)

            artworkView(track: track, side: coverSide, isPlaying: state.status == .playing || state.status == .loading)

            VStack(spacing: 10) {
                metadataBlock(track: track, state: state, large: true)

                if resting {
                    PlayerMiniProgress(intent: intent, link: link)
                        .transition(allowMotion ? .opacity : .identity)
                }
            }
            .frame(width: coverSide)
            .mixHidden(replacesInfo)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, Self.topSlotHeight)
        .padding(.bottom, bottomClearance)
        .animation(allowMotion ? .easeInOut(duration: compactDuration) : nil, value: resting)
    }

    private func stackedStage(
        track: RemoteTrack,
        state: RemoteState,
        bottomClearance: CGFloat
    ) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.sm) {
                artworkView(track: track, side: 64, isPlaying: state.status == .playing || state.status == .loading)
                metadataBlock(track: track, state: state, large: false)
            }
            .mixHidden(replacesInfo)

            LyricsPanel(
                intent: intent,
                link: link,
                playback: playback,
                lyrics: lyrics,
                fontSize: 23,
                topPaddingFraction: 0.20,
                edgeFadeFraction: ImmersiveLayout.BigPicture.lyricsEdge,
                bottomInset: 16
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mixHidden(replacesInfo)
            .accessibilityIdentifier("openfy.bigPicture.classic.lyrics")

            if resting {
                PlayerMiniProgress(intent: intent, link: link)
                    .mixHidden(replacesInfo)
                    .transition(allowMotion ? .opacity : .identity)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, Self.topSlotHeight + 8)
        .padding(.bottom, bottomClearance)
        .animation(allowMotion ? .easeInOut(duration: compactDuration) : nil, value: resting)
    }

    // MARK: - Artwork & Metadata

    private func artworkView(track: RemoteTrack, side: CGFloat, isPlaying: Bool) -> some View {
        let radius = side < 80 ? playerColors.radii.art : playerColors.radii.player
        let localTrack = isRemote ? nil : playback.current
        let primaryArtist = localTrack?.artists.first ?? track.artist
        let isDownloaded = localTrack.map { PlayerTrackHelper.isDownloaded($0, library: library) } ?? false

        return ArtworkView(source: track.artwork, resolution: side < 80 ? .sized(side) : .large, cornerRadius: radius)
            .overlay {
                if !isRemote, !primaryArtist.isEmpty {
                    MotionArtworkOverlay(
                        artist: primaryArtist,
                        album: localTrack?.album ?? track.album,
                        isPlaying: isPlaying,
                        isDownloaded: isDownloaded
                    )
                    .environmentObject(library)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
            }
            .frame(width: side, height: side)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(playerColors.scrim)
                    .shadow(color: playerColors.scrim.opacity(0.42), radius: side < 80 ? 8 : 24, y: side < 80 ? 4 : 10)
            }
            .mixAnchor(.art)
            .opacity(activeMixScene == nil ? 1 : 0)
            .accessibilityHidden(true)
    }

    private func metadataBlock(track: RemoteTrack, state: RemoteState, large: Bool) -> some View {
        let localTarget = (!isRemote ? playback.current : nil).map {
            PlayerTrackHelper.actionTarget($0, library: library, search: search)
        }

        return HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .appFont(.init(size: large ? 26 : 18, relativeTo: large ? .title : .headline, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)

                if !track.artist.isEmpty {
                    if let artist = localTarget?.artistTarget {
                        Button {
                            PlayerTrackHelper.openDetail(artist, onDismissPlayer: onClose)
                        } label: {
                            HStack(spacing: 3) {
                                Text(track.artist)
                                    .openfyFont(large ? .bodyLarge : .bodyMedium)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(playerColors.text.opacity(0.78))
                            .frame(minHeight: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Ir al artista \(track.artist)")
                    } else {
                        Text(track.artist)
                            .openfyFont(large ? .bodyLarge : .bodyMedium)
                            .foregroundStyle(playerColors.text.opacity(0.78))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                intent.perform(.favorite(!state.favorite))
            } label: {
                Image(systemName: state.favorite ? "heart.fill" : "heart")
                    .font(.system(size: large ? 23 : 19, weight: .medium))
                    .foregroundStyle(state.favorite ? playerColors.accentText : playerColors.text.opacity(0.88))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .help(state.favorite ? "Quitar de favoritas" : "Añadir a favoritas")
            .accessibilityLabel(state.favorite ? "Quitar de favoritas" : "Añadir a favoritas")
            .accessibilityAddTraits(state.favorite ? .isSelected : [])
        }
    }

    // MARK: - Cruce & Empty Stage

    @ViewBuilder
    private func mixOverlay(_ anchors: [MixAnchor: Anchor<CGRect>]) -> some View {
        if let scene = activeMixScene {
            GeometryReader { bounds in
                if let art = anchors[.art], let stage = anchors[.stage] {
                    let top = bounds[stage].minY + Self.topSlotHeight
                    let bottom = bounds.size.height - (resting ? 24 : Self.dockSlotHeight)
                    let area = CGRect(x: 0, y: top, width: bounds.size.width, height: max(1, bottom - top))
                    MixCrossSceneView(
                        snapshot: scene,
                        slot: bounds[art],
                        stage: area,
                        portrait: false,
                        arrangement: ScreenshotFixtures.mixScene?.layout ?? mixSettings.layout,
                        frozen: ScreenshotFixtures.mixScene?.progress
                    )
                    .id(scene.hostStart)
                }
            }
        }
    }

    private var emptyStage: some View {
        ZStack {
            playerColors.scrim.ignoresSafeArea()
            VStack(spacing: Theme.Spacing.md) {
                Text("No hay ninguna canción en reproducción")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(playerColors.text)
                Button("Salir de Big Picture", action: onClose)
                    .buttonStyle(AccentPillButtonStyle())
            }
            .padding(OpenfyLayout.gutter)
        }
    }

    private func centeredAvoidRect(size: CGSize) -> CGRect {
        let side = min(520, max(300, size.width * 0.30)) * (resting ? ImmersiveLayout.BigPicture.compactScale : 1.0)
        let x = (size.width - side) / 2
        let y = (size.height - side) / 2
        return CGRect(x: x, y: y, width: side, height: side + 96)
    }

    private func updateLyricsLayout(animate: Bool) {
        let wire = lyricsStatusWire
        let next = ImmersiveLayout.bigPictureLyrics(
            status: wire.status,
            pending: wire.pending,
            previous: showLyricsColumn
        )
        if !wire.pending {
            lyricsAnswered = true
        }
        guard next != showLyricsColumn else { return }
        if animate && allowMotion {
            withAnimation(.easeInOut(duration: layoutDuration)) {
                showLyricsColumn = next
            }
        } else {
            showLyricsColumn = next
        }
    }
}

// MARK: - Up Next Card Watcher (isolated playhead reader)

/// Reads `PlaybackIntent.position` strictly for the 10-second Up Next card so `BigPictureClassic` never redraws on ticks.
private struct BigPictureNextCardWatcher: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    @ObservedObject var mixSettings: MixSettings
    let viewport: CGSize
    let dockTop: CGFloat
    let resting: Bool
    let avoidRect: CGRect?
    let allowMotion: Bool

    @Environment(\.openfyColors) private var colors

    private var mixesTransitions: Bool {
        link.target == nil && mixSettings.transitionMode != .off
    }

    private var upcomingTrack: Track? {
        guard link.target == nil,
              !playback.isTransitionActive,
              !mixesTransitions,
              playback.repeatMode != .one else { return nil }
        guard let nextIndex = ImmersiveLayout.nextAutomaticIndex(
            count: playback.queue.count,
            index: playback.index,
            repeatMode: playback.repeatMode.rawValue
        ), playback.queue.indices.contains(nextIndex), nextIndex != playback.index else {
            return nil
        }
        return playback.queue[nextIndex]
    }

    var body: some View {
        let state = intent.state
        let remaining = ImmersiveLayout.upcomingSeconds(position: intent.position, duration: state.duration)
        let shouldShow = (state.status == .playing || state.status == .paused || state.status == .loading)
            && remaining != nil
            && upcomingTrack != nil
        let bounds = ImmersiveLayout.nextCardBounds(
            viewport: viewport,
            contentRight: viewport.width - ImmersiveLayout.BigPicture.sideMargin,
            contentWidth: min(1520, viewport.width - 2 * ImmersiveLayout.BigPicture.sideMargin),
            dockTop: dockTop,
            idle: resting,
            avoid: avoidRect
        )
        let cardDuration = Double(ImmersiveLayout.BigPicture.cardEnterMs) / 1000.0

        ZStack(alignment: .topLeading) {
            if shouldShow, let next = upcomingTrack, let secs = remaining {
                BigPictureNextCardView(
                    track: next,
                    remainingSeconds: secs,
                    isPlaying: state.status == .playing,
                    isLoading: state.status == .loading,
                    scale: bounds.scale
                ) {
                    intent.perform(.next)
                }
                .frame(width: bounds.width, height: bounds.height)
                .position(x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)
                .transition(allowMotion ? .opacity.combined(with: .move(edge: .trailing)) : .identity)
            }
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .animation(allowMotion ? .easeOut(duration: cardDuration) : nil, value: shouldShow)
        .animation(allowMotion ? .easeInOut(duration: cardDuration) : nil, value: resting)
    }
}

private struct BigPictureNextCardView: View {
    let track: Track
    let remainingSeconds: Int
    let isPlaying: Bool
    let isLoading: Bool
    let scale: CGFloat
    let onSelect: () -> Void

    @Environment(\.openfyColors) private var colors

    private var countdownText: String {
        if isLoading || remainingSeconds == 0 {
            return "Preparando reproducción…"
        }
        if !isPlaying {
            return "En pausa · \(remainingSeconds) s"
        }
        return "Empieza en \(remainingSeconds) s"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        let artSide = min(107, max(54, 72 * scale))

        Button(action: onSelect) {
            HStack(spacing: Theme.Spacing.sm) {
                ArtworkView(source: track.artwork, resolution: .sized(artSide), cornerRadius: colors.radii.art)
                    .frame(width: artSide, height: artSide)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("A continuación")
                            .openfyFont(.labelSmall)
                            .fontWeight(.semibold)
                            .foregroundStyle(colors.accentText)
                        Text("· \(countdownText)")
                            .openfyFont(.labelSmall, monospacedDigits: true)
                            .foregroundStyle(colors.accentText.opacity(0.88))
                            .lineLimit(1)
                    }

                    Text(track.title)
                        .appFont(.init(size: 16 * min(1.15, scale), relativeTo: .headline, emphasis: .bold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if !track.artistLine.isEmpty {
                            Text(track.artistLine)
                                .openfyFont(.bodySmall)
                                .foregroundStyle(colors.text.opacity(0.76))
                                .lineLimit(1)
                        }
                        if let duration = track.duration, duration.isFinite, duration > 0 {
                            Text("· \(Theme.TimeFormat.mmss(duration))")
                                .openfyFont(.labelSmall, monospacedDigits: true)
                                .foregroundStyle(colors.text.opacity(0.62))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Theme.Spacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.scrim.opacity(0.82), in: shape)
            .overlay(shape.strokeBorder(colors.overlay.opacity(0.16), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("A continuación: \(track.title), \(track.artistLine). \(countdownText)")
        .accessibilityHint("Haz clic para reproducir ahora")
        .accessibilityIdentifier("openfy.bigPicture.nextCard")
    }
}
