import Observation
import SwiftUI

/// Tracks the stage, cover, and transport rects for `MixCrossSceneView` only while the mix scene can appear.
/// Replaces anchor-preference propagation so `WavyProgress`'s 60 Hz canvas never triggers
/// preference-tree reductions while lyrics or queue are open.
@MainActor
@Observable
final class MixAnchorFrames {
    enum Slot: Hashable, Sendable {
        case stage
        case art
        case buttons
    }

    static let coordinateSpace = "openfy.expanded.mixStage"

    var stage: CGRect?
    var art: CGRect?
    var buttons: CGRect?

    func update(_ slot: Slot, to rect: CGRect) {
        switch slot {
        case .stage:
            guard stage != rect else { return }
            stage = rect
        case .art:
            guard art != rect else { return }
            art = rect
        case .buttons:
            guard buttons != rect else { return }
            buttons = rect
        }
    }
}

/// Full-window expanded player shown when `MacNavigation.expanded` is true.
/// Composition follows `ImmersiveLayout.resolve(width:height:lyrics:)`; all playback actions go through `PlaybackIntent`.
struct ExpandedPlayer: View {
    private let navigation: MacNavigation
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    private let mixSettings: MixSettings
    private let library: LibraryRepository
    private let downloads: DownloadManager
    private let search: SearchModel
    private let lyrics: LyricsModel
    @ObservedObject private var musicVideo: MusicVideoPlayer

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.locale) private var locale

    @State private var panel: PlayerPanel? = .lyrics
    @State private var showScenesSheet = false
    @State private var showTransitions = false
    @State private var showEqualizer = false
    @State private var playlistTarget: SongActionTarget?
    @State private var deleteLocalTarget: SongActionTarget?
    @State private var isDeleteLocalPresented = false
    @State private var downloadRemoval: String?
    @State private var notice: String?
    /// Stages side panel (1), native header menus (2), and AirPlay picker (3) across separate frames.
    @State private var stage = 0
    @State private var mixFrames = MixAnchorFrames()
    @State private var actionError: String?
    @State private var isActionErrorPresented = false

    init() {
        let mac = MacServices.shared
        self.navigation = mac.navigation
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        self.mixSettings = mac.services.mixSettings
        self.library = mac.services.library
        self.downloads = mac.services.downloads
        self.search = mac.services.search
        self.lyrics = mac.services.lyrics
        _musicVideo = ObservedObject(wrappedValue: mac.services.musicVideo)
    }

    init(
        navigation: MacNavigation,
        intent: PlaybackIntent,
        link: LinkModel,
        playback: PlaybackController,
        mixSettings: MixSettings,
        library: LibraryRepository,
        downloads: DownloadManager,
        search: SearchModel,
        musicVideo: MusicVideoPlayer,
        lyrics: LyricsModel
    ) {
        self.navigation = navigation
        self.intent = intent
        self.link = link
        self.playback = playback
        self.mixSettings = mixSettings
        self.library = library
        self.downloads = downloads
        self.search = search
        self.lyrics = lyrics
        _musicVideo = ObservedObject(wrappedValue: musicVideo)
    }

    private var playerColors: OpenfyColors {
        PlayerThemeColors.resolve(from: colors)
    }

    private var isRemote: Bool { link.target != nil }

    private var hasTrack: Bool {
        isRemote ? (intent.state.track != nil) : playback.hasCurrent
    }

    private var showingVideo: Bool {
        !isRemote && musicVideo.stage != .song && playback.current?.source == "youtube"
    }

    private var tracksMixAnchors: Bool {
        !isRemote && !showingVideo && panel == nil
    }

    var body: some View {
        GeometryReader { proxy in
            let showSidePanel = panel != nil
            let layout = ImmersiveLayout.resolve(
                width: proxy.size.width,
                height: proxy.size.height,
                lyrics: showSidePanel
            )
            let compact = proxy.size.width < 940 || proxy.size.height < 640

            ZStack {
                ExpandedStageBackdrop(
                    navigation: navigation,
                    intent: intent,
                    link: link,
                    playback: playback,
                    showingVideo: showingVideo,
                    panel: panel,
                    tracksMixAnchors: tracksMixAnchors,
                    playerColors: playerColors
                )

                if hasTrack {
                    VStack(spacing: 0) {
                        headerBar
                            .padding(.horizontal, 24)
                            .padding(.top, 14)
                            .padding(.bottom, 12)

                        centerArea(layout: layout, size: proxy.size)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 28)
                            .trackMixFrame(.stage, in: mixFrames, active: tracksMixAnchors)

                        bottomDock(compact: compact)
                            .padding(.horizontal, 24)
                            .padding(.top, 10)
                            .padding(.bottom, 18)
                    }
                    .coordinateSpace(name: MixAnchorFrames.coordinateSpace)
                    .overlay {
                        if tracksMixAnchors {
                            ExpandedMixOverlay(
                                playback: playback,
                                mixSettings: mixSettings,
                                mixFrames: mixFrames,
                                containerWidth: proxy.size.width
                            )
                        }
                    }
                } else {
                    emptyStage
                }

                VStack(spacing: Theme.Spacing.xs) {
                    PlayerFailureBanner(intent: intent, link: link, playback: playback)
                    if let notice {
                        Text(verbatim: notice)
                            .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                            .foregroundStyle(playerColors.text)
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.xs)
                            .background(playerColors.surface.opacity(0.92), in: Capsule())
                            .allowsHitTesting(false)
                            .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .padding(.top, 64)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(playerColors.text)
            .environment(\.openfyColors, playerColors)
        }
        .environmentObject(downloads)
        .environmentObject(playback)
        .noticeOverlay(edge: .top, inset: 64)
        .confirmsDownloadRemoval($downloadRemoval)
        .onExitCommand {
            handleEscape()
        }
        .onAppear {
            if let inherited = navigation.panel {
                // With the video on, the lyrics panel is not shown and Escape would seem to do nothing.
                panel = musicVideo.isEnabled && inherited == .lyrics ? nil : inherited
            }
            navigation.escapeExpanded = { handleEscape() }
        }
        .onDisappear { navigation.escapeExpanded = nil }
        .task {
            while stage < 3 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                stage += 1
            }
        }
        .onChange(of: musicVideo.isEnabled) { _, enabled in
            if enabled && panel == .lyrics {
                panel = nil
            }
        }
        .background {
            ExpandedNoticeObserver(
                intent: intent,
                link: link,
                playback: playback,
                locale: locale,
                onNotice: { notice = $0 }
            )
        }
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            guard !Task.isCancelled else { return }
            notice = nil
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environmentObject(library)
                .environmentObject(MacServices.shared.services.themeStore)
                .environment(\.openfyColors, colors)
                .frame(minWidth: 380, minHeight: 420)
        }
        .sheet(isPresented: $showScenesSheet) {
            PlayerScenesSheet(playback: playback)
                .environment(\.openfyColors, colors)
        }
        .sheet(isPresented: $showTransitions) {
            VStack(spacing: 0) {
                HStack {
                    Text("Transiciones y Mixup")
                        .openfyFont(.titleSmall)
                        .fontWeight(.bold)
                    Spacer(minLength: 0)
                    Button("Listo") { showTransitions = false }
                        .buttonStyle(AccentPillButtonStyle())
                }
                .padding(Theme.Spacing.md)
                .background(colors.surface)
                OpenfyDivider()
                TransitionsSettingsView()
                    .environmentObject(mixSettings)
                    .environment(\.openfyColors, colors)
            }
            .frame(minWidth: 460, minHeight: 480)
        }
        .sheet(isPresented: $showEqualizer) {
            VStack(spacing: 0) {
                HStack {
                    Text("Ecualizador")
                        .openfyFont(.titleSmall)
                        .fontWeight(.bold)
                    Spacer(minLength: 0)
                    Button("Cerrar") { showEqualizer = false }
                        .buttonStyle(AccentPillButtonStyle())
                }
                .padding(Theme.Spacing.md)
                .background(colors.surface)
                OpenfyDivider()
                EqualizerView()
                    .environment(\.openfyColors, colors)
            }
            .frame(minWidth: 480, minHeight: 520)
        }
        .alert(
            PlayerText.format("Eliminar «%@»", locale: locale, deleteLocalTarget?.title ?? ""),
            isPresented: $isDeleteLocalPresented
        ) {
            Button("Cancelar", role: .cancel) { deleteLocalTarget = nil }
            Button("Eliminar", role: .destructive) {
                guard let target = deleteLocalTarget else { return }
                deleteLocalTarget = nil
                do {
                    playback.removeLocalSong(id: target.songId)
                    _ = try library.deleteLocalSong(id: target.songId)
                } catch {
                    actionError = libraryErrorMessage(error)
                    isActionErrorPresented = true
                }
            }
        } message: {
            Text("Se eliminará esta canción importada de tu biblioteca y de las playlists donde aparezca.")
        }
        .onChange(of: isDeleteLocalPresented) { _, presented in
            if !presented { deleteLocalTarget = nil }
        }
        .alert(
            "No se pudo guardar",
            isPresented: $isActionErrorPresented
        ) {
            Button("Aceptar", role: .cancel) { actionError = nil }
        } message: {
            Text(verbatim: actionError ?? "")
        }
        .onChange(of: isActionErrorPresented) { _, presented in
            if !presented { actionError = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.expandedPlayer")
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Button {
                navigation.expanded = false
            } label: {
                Label("Cerrar", systemImage: "chevron.down")
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .foregroundStyle(playerColors.text)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(playerColors.overlay.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(playerColors.overlay.opacity(0.16), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .help("Cerrar reproductor (Esc)")
            .accessibilityLabel("Cerrar reproductor")
            .accessibilityIdentifier("openfy.expandedPlayer.close")

            if showingVideo {
                Label("Vídeo musical", systemImage: "play.rectangle")
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .foregroundStyle(playerColors.text.opacity(0.9))
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(playerColors.overlay.opacity(0.10), in: Capsule())
            }

            Spacer(minLength: 0)

            ExpandedHeaderCenterTitle(
                intent: intent,
                link: link,
                playback: playback,
                showingVideo: showingVideo,
                playerColors: playerColors
            )

            Spacer(minLength: 0)

            ExpandedHeaderTrailing(
                intent: intent,
                link: link,
                playback: playback,
                mixSettings: mixSettings,
                library: library,
                downloads: downloads,
                search: search,
                showingVideo: showingVideo,
                tracksMixAnchors: tracksMixAnchors,
                menusReady: stage >= 2,
                playerColors: playerColors,
                onAddToPlaylist: { playlistTarget = $0 },
                onDeleteLocal: {
                    deleteLocalTarget = $0
                    isDeleteLocalPresented = true
                },
                onRemoveDownload: { downloadRemoval = $0 },
                onOpenScenesEditor: { showScenesSheet = true },
                onOpenTransitions: { showTransitions = true },
                onOpenEqualizer: { showEqualizer = true },
                onDismissPlayer: { navigation.expanded = false },
                onNotice: { notice = $0 }
            )
        }
    }

    // MARK: - Center Area

    @ViewBuilder
    private func centerArea(layout: ImmersiveLayout, size: CGSize) -> some View {
        if showingVideo {
            videoCenter(layout: layout, size: size)
        } else {
            switch layout {
            case .split:
                splitStage(size: size)
            case .stacked:
                stackedStage
            case .cover:
                coverOnlyStage(size: size)
            }
        }
    }

    private func videoCenter(layout: ImmersiveLayout, size: CGSize) -> some View {
        let showQueue = panel == .queue

        return HStack(spacing: Theme.Spacing.lg) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ZStack {
                    VideoStage(fills: false)
                    PlayerVideoNoticeOverlay(
                        intent: intent,
                        musicVideo: musicVideo,
                        lyrics: lyrics,
                        captionInset: 18
                    )
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    ExpandedVideoCaption(
                        intent: intent,
                        link: link,
                        playback: playback,
                        playerColors: playerColors
                    )
                    Spacer(minLength: 0)
                    Text("Cambiar a canción en cualquier momento")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(playerColors.text.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showQueue && size.width >= ImmersiveLayout.splitMinWidth {
                sidePanelFrame {
                    QueuePanel(
                        intent: intent,
                        link: link,
                        playback: playback,
                        mixSettings: mixSettings,
                        library: library,
                        downloads: downloads,
                        search: search,
                        musicVideo: musicVideo,
                        onDismissPlayer: { navigation.expanded = false }
                    )
                }
                .frame(width: min(360, size.width * 0.34))
            }
        }
        .overlay {
            if showQueue && size.width < ImmersiveLayout.splitMinWidth {
                sidePanelFrame {
                    QueuePanel(
                        intent: intent,
                        link: link,
                        playback: playback,
                        mixSettings: mixSettings,
                        library: library,
                        downloads: downloads,
                        search: search,
                        musicVideo: musicVideo,
                        onDismissPlayer: { navigation.expanded = false }
                    )
                }
                .padding(.vertical, 8)
            }
        }
    }

    /// Height of everything around the cover. With less, the controls leave the smallest window.
    private var coverReserve: CGFloat { link.target == nil ? 296 : 340 }

    private func splitStage(size: CGSize) -> some View {
        let coverSide = max(180, min(360, min(size.width * 0.33, size.height - coverReserve)))

        return HStack(spacing: 36) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Spacer(minLength: 0)

                ExpandedArtworkSquare(
                    intent: intent,
                    link: link,
                    playback: playback,
                    library: library,
                    side: coverSide,
                    tracksMixAnchor: false,
                    mixFrames: mixFrames,
                    playerColors: playerColors
                )

                ExpandedTrackMetadata(
                    intent: intent,
                    link: link,
                    playback: playback,
                    library: library,
                    search: search,
                    navigation: navigation,
                    compact: false,
                    playerColors: playerColors
                )
                .frame(width: coverSide)
                .modifier(ExpandedMixHiddenModifier(playback: playback, enabled: tracksMixAnchors))

                if let peer = link.target {
                    remoteInfoNote(peer: peer)
                        .frame(width: coverSide)
                }

                Spacer(minLength: 0)
            }
            .frame(width: coverSide)

            sidePanelFrame {
                activePanelView
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(ExpandedMixHiddenModifier(playback: playback, enabled: tracksMixAnchors))
        }
        .frame(maxWidth: 1120, maxHeight: .infinity)
    }

    private var stackedStage: some View {
        sidePanelFrame {
            VStack(spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    ExpandedCompactArtwork(
                        intent: intent,
                        link: link,
                        playback: playback,
                        cornerRadius: playerColors.radii.art
                    )

                    ExpandedTrackMetadata(
                        intent: intent,
                        link: link,
                        playback: playback,
                        library: library,
                        search: search,
                        navigation: navigation,
                        compact: true,
                        playerColors: playerColors
                    )
                }
                .padding(.bottom, 4)

                OpenfyDivider()

                activePanelView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: 760, maxHeight: .infinity)
        .modifier(ExpandedMixHiddenModifier(playback: playback, enabled: tracksMixAnchors))
    }

    private func coverOnlyStage(size: CGSize) -> some View {
        let side = max(180, min(380, min(size.width * 0.44, size.height - coverReserve)))
        return VStack(spacing: Theme.Spacing.md) {
            Spacer(minLength: 0)

            ExpandedArtworkSquare(
                intent: intent,
                link: link,
                playback: playback,
                library: library,
                side: side,
                tracksMixAnchor: tracksMixAnchors,
                mixFrames: mixFrames,
                playerColors: playerColors
            )

            ExpandedTrackMetadata(
                intent: intent,
                link: link,
                playback: playback,
                library: library,
                search: search,
                navigation: navigation,
                compact: false,
                playerColors: playerColors
            )
            .frame(width: side)
            .modifier(ExpandedMixHiddenModifier(playback: playback, enabled: tracksMixAnchors))

            if let peer = link.target {
                remoteInfoNote(peer: peer)
                    .frame(width: side)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var activePanelView: some View {
        if stage > 0 { builtPanelView } else { StagedLoadingIndicator(tint: playerColors.accentText) }
    }

    @ViewBuilder
    private var builtPanelView: some View {
        switch panel {
        case .lyrics:
            LyricsPanel(
                intent: intent,
                link: link,
                playback: playback,
                lyrics: lyrics,
                fontSize: 23,
                topPaddingFraction: 0.22
            )
        case .queue:
            QueuePanel(
                intent: intent,
                link: link,
                playback: playback,
                mixSettings: mixSettings,
                library: library,
                downloads: downloads,
                search: search,
                musicVideo: musicVideo,
                onDismissPlayer: { navigation.expanded = false }
            )
        case nil:
            EmptyView()
        }
    }

    private func sidePanelFrame<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: playerColors.radii.shell, style: .continuous)
        return content()
            .padding(Theme.Spacing.md)
            .background {
                if reduceTransparency {
                    shape.fill(playerColors.surface.opacity(0.95))
                } else {
                    shape.fill(playerColors.scrim.opacity(0.36))
                }
            }
            .overlay(shape.strokeBorder(playerColors.overlay.opacity(0.10), lineWidth: 1))
            .clipShape(shape)
    }

    private func remoteInfoNote(peer: LinkPeer) -> some View {
        let shape = RoundedRectangle(cornerRadius: playerColors.radii.row, style: .continuous)
        return Text(verbatim: PlayerText.format("Las acciones de reproducción se ejecutan en %@.", locale: locale, peer.name))
            .openfyFont(.bodySmall)
            .foregroundStyle(playerColors.text.opacity(0.78))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(playerColors.overlay.opacity(0.08), in: shape)
            .overlay(shape.strokeBorder(playerColors.overlay.opacity(0.12), lineWidth: 1))
    }

    // MARK: - Bottom Dock

    private func bottomDock(compact: Bool) -> some View {
        let bigPictureKey: LocalizedStringKey = showingVideo ? "Pantalla completa" : "Big Picture"

        return VStack(spacing: compact ? 6 : 10) {
            PlayerProgressBar(intent: intent, link: link, playback: playback, compact: compact)
                .modifier(ExpandedMixHiddenModifier(playback: playback, enabled: tracksMixAnchors))

            ZStack {
                HStack(spacing: Theme.Spacing.xs) {
                    PlayerVideoToggle(
                        intent: intent,
                        link: link,
                        musicVideo: musicVideo,
                        playback: playback,
                        compact: compact,
                        accessibilityID: "openfy.expandedPlayer.videoToggle"
                    )

                    if showingVideo {
                        PlayerCaptionsToggle(
                            lyrics: lyrics,
                            musicVideo: musicVideo,
                            accessibilityID: "openfy.expandedPlayer.captions"
                        )
                    }

                    if !isRemote {
                        Group {
                            if stage >= 3 { AirPlayPicker() } else { Color.clear }
                        }
                        .frame(width: 32, height: 32)
                    }

                    DevicePickerButton(
                        link: link,
                        intent: intent,
                        openSettings: { MacServices.shared.windows?.openSettings(.devices) },
                        accessibilityID: "openfy.expandedPlayer.devicePicker"
                    )

                    Spacer(minLength: 0)

                    VolumeControl(intent: intent, link: link, playback: playback, sliderWidth: compact ? 64 : 88)

                    if !isRemote && !showingVideo {
                        Button {
                            showScenesSheet = true
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(playerColors.text.opacity(0.88))
                                .frame(width: 32, height: 32)
                                .background(playerColors.overlay.opacity(0.08), in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(OpenfyPressButtonStyle())
                        .help("Escenas, color y estilo")
                        .accessibilityLabel("Escenas, color y estilo")
                        .accessibilityIdentifier("openfy.expandedPlayer.scenes")
                    }

                    if !showingVideo {
                        panelToggleButton(.lyrics, title: "Letras", symbol: "quote.bubble")
                    }

                    panelToggleButton(.queue, title: "Cola", symbol: "list.bullet")

                    Button {
                        if isRemote {
                            intent.perform(.bigPictureOpen)
                        } else {
                            MacServices.shared.windows?.openBigPicture()
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(playerColors.text.opacity(0.88))
                            .frame(width: 32, height: 32)
                            .background(playerColors.overlay.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .help(bigPictureKey)
                    .accessibilityLabel(bigPictureKey)
                    .accessibilityIdentifier("openfy.player.bigPicture")
                }

                ExpandedTransportCluster(
                    intent: intent,
                    link: link,
                    playback: playback,
                    compact: compact,
                    playerColors: playerColors
                )
                .trackMixFrame(.buttons, in: mixFrames, active: tracksMixAnchors)
            }
        }
    }

    private func panelToggleButton(_ destination: PlayerPanel, title: LocalizedStringKey, symbol: String) -> some View {
        let selected = panel == destination
        return Button {
            panel = selected ? nil : destination
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? playerColors.accentText : playerColors.text.opacity(0.88))
                .frame(width: 32, height: 32)
                .background(
                    Circle().fill(selected ? playerColors.accent.opacity(0.18) : playerColors.overlay.opacity(0.08))
                )
                .overlay(
                    Circle().strokeBorder(selected ? playerColors.accentText.opacity(0.45) : Color.clear, lineWidth: 1)
                )
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("openfy.expandedPlayer.\(destination.rawValue)")
    }

    private var emptyStage: some View {
        VStack(spacing: Theme.Spacing.md) {
            Text("No hay ninguna canción en reproducción")
                .openfyFont(.titleSmall)
                .foregroundStyle(playerColors.text)
            Button("Cerrar reproductor") {
                navigation.expanded = false
            }
            .buttonStyle(AccentPillButtonStyle())
        }
    }

    private func handleEscape() {
        if showScenesSheet {
            showScenesSheet = false
        } else if showTransitions {
            showTransitions = false
        } else if showEqualizer {
            showEqualizer = false
        } else if panel != nil {
            panel = nil
        } else {
            navigation.expanded = false
        }
    }
}

// MARK: - Isolated Subviews (Prevent Monolithic ExpandedPlayer Redraws During Mixes)

@MainActor
private enum ExpandedMixSceneResolver {
    static func activeScene(playback: PlaybackController, enabled: Bool) -> MixSceneSnapshot? {
        guard enabled else { return nil }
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
}

private struct ExpandedMixHiddenModifier: ViewModifier {
    let playback: PlaybackController
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let hidden = !reduceMotion && ExpandedMixSceneResolver.activeScene(playback: playback, enabled: enabled) != nil
        content.mixHidden(hidden)
    }
}

private struct ExpandedStageBackdrop: View {
    let navigation: MacNavigation
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let showingVideo: Bool
    let panel: PlayerPanel?
    let tracksMixAnchors: Bool
    let playerColors: OpenfyColors

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isRemote = link.target != nil
        let artwork: String? = isRemote ? intent.state.track?.artwork : playback.current?.artwork
        let isPlaying: Bool = isRemote
            ? (intent.state.status == .playing || intent.state.status == .loading)
            : (playback.status == .playing || playback.status == .loading)
        let scene = ExpandedMixSceneResolver.activeScene(playback: playback, enabled: tracksMixAnchors)

        ZStack {
            if showingVideo {
                Color.black
            } else {
                // `SlidingCover` keeps the player a moment after it turns invisible. A frame delivered then may stay
                // in memory, so the picture stands still from the moment the player starts to close.
                AmbientBackground(artwork: artwork, isPlaying: isPlaying && navigation.expanded, lyrics: panel == .lyrics)
            }

            if let scene, !reduceMotion {
                MixCrossBackground(snapshot: scene, frozen: ScreenshotFixtures.mixScene?.progress)
                    .id(scene.hostStart)
            }

            if panel != nil && !showingVideo {
                playerColors.scrim
                    .opacity(panel == .lyrics ? 0.16 : 0.22)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: panel)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct ExpandedHeaderCenterTitle: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let showingVideo: Bool
    let playerColors: OpenfyColors

    @Environment(\.locale) private var locale

    var body: some View {
        if let peer = link.target {
            PlayerRemoteStatusPill(peer: peer, link: link, showContinueButton: true)
        } else if playback.isTransitionActive, let incoming = playback.current {
            Label {
                Text(verbatim: PlayerText.format("Mezclando con %@", locale: locale, incoming.title))
            } icon: {
                Image(systemName: "sparkles")
            }
            .openfyFont(.labelSmall)
            .fontWeight(.semibold)
            .foregroundStyle(playerColors.text)
            .padding(.horizontal, 12)
            .frame(minHeight: 30)
            .background(playerColors.overlay.opacity(0.12), in: Capsule())
            .lineLimit(1)
        } else if showingVideo {
            let title = playback.current?.title ?? ""
            let artist = playback.current?.artistLine ?? ""
            Text(verbatim: artist.isEmpty ? title : "\(title) — \(artist)")
                .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                .foregroundStyle(playerColors.text)
                .lineLimit(1)
        } else {
            let context = playback.queueContext ?? playback.current?.album ?? ""
            let trimmedContext = context.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(spacing: 1) {
                if trimmedContext.isEmpty {
                    Text("Sonando ahora")
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                } else {
                    Text("Reproduciendo desde")
                        .openfyFont(.labelSmall)
                        .foregroundStyle(playerColors.text.opacity(0.68))
                    Text(verbatim: trimmedContext)
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct ExpandedHeaderTrailing: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let mixSettings: MixSettings
    let library: LibraryRepository
    let downloads: DownloadManager
    let search: SearchModel
    let showingVideo: Bool
    let tracksMixAnchors: Bool
    let menusReady: Bool
    let playerColors: OpenfyColors
    let onAddToPlaylist: (SongActionTarget) -> Void
    let onDeleteLocal: (SongActionTarget) -> Void
    let onRemoveDownload: (String) -> Void
    let onOpenScenesEditor: () -> Void
    let onOpenTransitions: () -> Void
    let onOpenEqualizer: () -> Void
    let onDismissPlayer: () -> Void
    let onNotice: (String) -> Void

    var body: some View {
        let isRemote = link.target != nil
        let scene = ExpandedMixSceneResolver.activeScene(playback: playback, enabled: tracksMixAnchors)

        HStack(spacing: Theme.Spacing.xs) {
            if scene != nil {
                ExpandedMixLayoutPills(mixSettings: mixSettings, playerColors: playerColors)
            } else if showingVideo {
                Button {
                    MacServices.shared.windows?.openBigPicture()
                } label: {
                    Label("Pantalla completa", systemImage: "arrow.up.left.and.arrow.down.right")
                        .openfyFont(.labelSmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(playerColors.text)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(playerColors.overlay.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(playerColors.overlay.opacity(0.16), lineWidth: 1))
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel("Pantalla completa")
                .accessibilityIdentifier("openfy.expandedPlayer.videoFullscreen")
            } else if !isRemote {
                if menusReady {
                    PlayerSleepTimerControl(
                        playback: playback,
                        isRemote: false,
                        accessibilityID: "openfy.expandedPlayer.sleepTimer",
                        onNotice: onNotice
                    )
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "timer")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Temporizador")
                            .openfyFont(.labelSmall, monospacedDigits: true)
                            .fontWeight(.semibold)
                    }
                    .foregroundStyle(playerColors.text.opacity(0.9))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(Capsule().fill(playerColors.overlay.opacity(0.10)))
                    .overlay(Capsule().strokeBorder(playerColors.overlay.opacity(0.16), lineWidth: 1))
                    .fixedSize()
                    .accessibilityHidden(true)
                }
            }

            if menusReady {
                PlayerOptionsMenu(
                    intent: intent,
                    link: link,
                    playback: playback,
                    library: library,
                    downloads: downloads,
                    search: search,
                    accessibilityID: "openfy.expandedPlayer.options",
                    onAddToPlaylist: onAddToPlaylist,
                    onDeleteLocal: onDeleteLocal,
                    onRemoveDownload: onRemoveDownload,
                    onOpenScenesEditor: onOpenScenesEditor,
                    onOpenTransitions: onOpenTransitions,
                    onOpenEqualizer: onOpenEqualizer,
                    onDismissPlayer: onDismissPlayer,
                    onNotice: onNotice
                )
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: 32, height: 32)
                    .background(playerColors.overlay.opacity(0.10), in: Circle())
                    .overlay(Circle().strokeBorder(playerColors.overlay.opacity(0.16), lineWidth: 1))
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct ExpandedMixLayoutPills: View {
    @ObservedObject var mixSettings: MixSettings
    let playerColors: OpenfyColors

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MixScene.Arrangement.allCases, id: \.self) { arrangement in
                let selected = mixSettings.layout == arrangement
                Button {
                    mixSettings.setLayout(arrangement)
                } label: {
                    Text(Self.arrangementKey(arrangement))
                        .openfyFont(.labelSmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(selected ? playerColors.onAccent : playerColors.text.opacity(0.88))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(
                            Capsule().fill(selected ? playerColors.accent : playerColors.overlay.opacity(0.10))
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private static func arrangementKey(_ arrangement: MixScene.Arrangement) -> LocalizedStringKey {
        switch arrangement {
        case .pair: return "settings.playbackAndAppearance.mixLayoutPair"
        case .diagonal: return "settings.playbackAndAppearance.mixLayoutDiagonal"
        case .stacked: return "settings.playbackAndAppearance.mixLayoutStacked"
        }
    }
}

private struct ExpandedVideoCaption: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let playerColors: OpenfyColors

    @Environment(\.locale) private var locale

    var body: some View {
        let title = link.target == nil ? (playback.current?.title ?? "") : (intent.state.track?.title ?? "")
        let artist = link.target == nil ? (playback.current?.artistLine ?? "") : (intent.state.track?.artist ?? "")
        let videoCaption = artist.isEmpty
            ? PlayerText.format("%@ (Vídeo)", locale: locale, title)
            : PlayerText.format("%@ (Vídeo) · %@", locale: locale, title, artist)
        Text(verbatim: videoCaption)
            .openfyFont(.bodySmall)
            .foregroundStyle(playerColors.text.opacity(0.76))
            .lineLimit(1)
    }
}

private struct ExpandedCompactArtwork: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let cornerRadius: CGFloat

    var body: some View {
        let artwork = link.target == nil ? playback.current?.artwork : intent.state.track?.artwork
        ArtworkView(source: artwork, resolution: .sized(44), cornerRadius: cornerRadius)
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
    }
}

private struct ExpandedArtworkSquare: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    @ObservedObject var library: LibraryRepository
    let side: CGFloat
    let tracksMixAnchor: Bool
    let mixFrames: MixAnchorFrames
    let playerColors: OpenfyColors

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isRemote = link.target != nil
        let localTrack = isRemote ? nil : playback.current
        let remoteTrack = isRemote ? intent.state.track : nil
        let artwork = isRemote ? remoteTrack?.artwork : localTrack?.artwork
        let isPlaying: Bool = isRemote
            ? (intent.state.status == .playing || intent.state.status == .loading)
            : (playback.status == .playing || playback.status == .loading)
        let primaryArtist = localTrack?.artists.first ?? remoteTrack?.artist ?? ""
        let isDownloaded = localTrack.map { PlayerTrackHelper.isDownloaded($0, library: library) } ?? false
        let hiddenForMix = ExpandedMixSceneResolver.activeScene(playback: playback, enabled: tracksMixAnchor) != nil

        ArtworkView(source: artwork, resolution: .large, cornerRadius: playerColors.radii.player)
            .overlay {
                if !isRemote, !primaryArtist.isEmpty {
                    MotionArtworkOverlay(
                        artist: primaryArtist,
                        album: localTrack?.album,
                        isPlaying: isPlaying,
                        isDownloaded: isDownloaded
                    )
                    .environmentObject(library)
                    .clipShape(RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous))
                }
            }
            .frame(width: side, height: side)
            .background {
                RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous)
                    .fill(playerColors.scrim)
                    .shadow(color: playerColors.scrim.opacity(0.42), radius: 22, y: 10)
            }
            .scaleEffect(isPlaying || reduceMotion ? 1.0 : 0.94)
            .trackMixFrame(.art, in: mixFrames, active: tracksMixAnchor)
            .opacity(hiddenForMix ? 0 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isPlaying)
            .accessibilityHidden(true)
    }
}

private struct ExpandedTrackMetadata: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    // The song can enter the library while it plays, and its artist link comes from there.
    @ObservedObject var library: LibraryRepository
    let search: SearchModel
    let navigation: MacNavigation
    let compact: Bool
    let playerColors: OpenfyColors

    @Environment(\.locale) private var locale

    var body: some View {
        let isRemote = link.target != nil
        let localTrack = isRemote ? nil : playback.current
        let remoteTrack = isRemote ? intent.state.track : nil
        let title = isRemote ? (remoteTrack?.title ?? "") : (localTrack?.title ?? "")
        let artist = isRemote ? (remoteTrack?.artist ?? "") : (localTrack?.artistLine ?? "")
        let localTarget = localTrack.map {
            PlayerTrackHelper.actionTarget($0, library: library, search: search)
        }

        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .appFont(.init(size: compact ? 15 : 22, relativeTo: compact ? .headline : .title2, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(compact ? 1 : 2)
                    .minimumScaleFactor(0.85)

                artistLinks(artist: artist, target: localTarget)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ExpandedFavoriteButton(
                intent: intent,
                link: link,
                library: library,
                songId: localTrack?.songId,
                compact: compact,
                playerColors: playerColors
            )
        }
    }

    @ViewBuilder
    private func artistLinks(artist: String, target: SongActionTarget?) -> some View {
        if let target {
            let refs = PlayerTrackHelper.artistRefs(for: target)
            if refs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(refs.enumerated()), id: \.offset) { index, ref in
                            if let id = ref.id, !id.isEmpty {
                                let label = PlayerText.format("Ir al artista %@", locale: locale, ref.name)
                                Button {
                                    PlayerTrackHelper.openDetail(.artist(id: id, name: ref.name)) {
                                        navigation.expanded = false
                                    }
                                } label: {
                                    HStack(spacing: 2) {
                                        Text(verbatim: ref.name).openfyFont(.bodyMedium).lineLimit(1)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                            .accessibilityHidden(true)
                                    }
                                    .foregroundStyle(playerColors.text.opacity(0.78))
                                    .frame(minHeight: 24)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: label))
                            } else {
                                Text(verbatim: ref.name)
                                    .openfyFont(.bodyMedium)
                                    .foregroundStyle(playerColors.text.opacity(0.78))
                            }
                            if index + 1 < refs.count {
                                Text(verbatim: ", ")
                                    .openfyFont(.bodyMedium)
                                    .foregroundStyle(playerColors.text.opacity(0.78))
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
            } else if let artistTarget = target.artistTarget {
                let label = PlayerText.format("Ir al artista %@", locale: locale, artist)
                Button {
                    PlayerTrackHelper.openDetail(artistTarget) { navigation.expanded = false }
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: artist).openfyFont(.bodyMedium).lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(playerColors.text.opacity(0.78))
                    .frame(minHeight: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: label))
            } else if !artist.isEmpty {
                Text(verbatim: artist)
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(playerColors.text.opacity(0.78))
                    .lineLimit(1)
            }
        } else if !artist.isEmpty {
            Text(verbatim: artist)
                .openfyFont(.bodyMedium)
                .foregroundStyle(playerColors.text.opacity(0.78))
                .lineLimit(1)
        }
    }
}

private struct ExpandedFavoriteButton: View {
    let intent: PlaybackIntent
    let link: LinkModel
    @ObservedObject var library: LibraryRepository
    let songId: String?
    let compact: Bool
    let playerColors: OpenfyColors

    var body: some View {
        let isFavorite: Bool = {
            if link.target != nil { return intent.state.favorite }
            guard let songId else { return false }
            return library.favoriteIds.contains(songId)
        }()
        let favoriteKey: LocalizedStringKey = isFavorite ? "Quitar de favoritas" : "Añadir a favoritas"

        Button {
            intent.perform(.favorite(!isFavorite))
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: compact ? 18 : 21, weight: .medium))
                .foregroundStyle(isFavorite ? playerColors.accentText : playerColors.text.opacity(0.88))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(favoriteKey)
        .accessibilityLabel(favoriteKey)
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityIdentifier("openfy.expandedPlayer.favorite")
    }
}

private struct ExpandedTransportCluster: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let compact: Bool
    let playerColors: OpenfyColors

    var body: some View {
        let isRemote = link.target != nil
        let isPlaying: Bool = isRemote
            ? (intent.state.status == .playing || intent.state.status == .loading)
            : (playback.status == .playing || playback.status == .loading)
        let isLoading: Bool = isRemote ? (intent.state.status == .loading) : (playback.status == .loading)
        let canSkipNext = isRemote || playback.hasNext

        HStack(spacing: compact ? 10 : 16) {
            PlayerMacModeButton(shuffle: true, intent: intent, link: link, playback: playback, compact: compact)

            Button {
                intent.perform(.previous)
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: compact ? 18 : 20, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .help("Anterior")
            .accessibilityLabel("Anterior")

            PlayerTransportButton(
                size: compact ? 48 : 54,
                isPlaying: isPlaying,
                isLoading: isLoading
            ) {
                intent.perform(.toggle)
            }

            Button {
                intent.perform(.next)
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: compact ? 18 : 20, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .disabled(!canSkipNext)
            .opacity(canSkipNext ? 1 : 0.4)
            .help("Siguiente")
            .accessibilityLabel("Siguiente")

            PlayerMacModeButton(shuffle: false, intent: intent, link: link, playback: playback, compact: compact)
        }
    }
}

private struct ExpandedMixOverlay: View {
    let playback: PlaybackController
    @ObservedObject var mixSettings: MixSettings
    let mixFrames: MixAnchorFrames
    let containerWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrival = MixArrival()

    var body: some View {
        let scene = ExpandedMixSceneResolver.activeScene(playback: playback, enabled: true)
        ZStack { overlay(scene) }
            .mixSceneExit(scene, arrival: arrival, reduceMotion: reduceMotion)
    }

    @ViewBuilder
    private func overlay(_ scene: MixSceneSnapshot?) -> some View {
        if let scene,
           let art = mixFrames.art,
           let stage = mixFrames.stage,
           let buttons = mixFrames.buttons {
            let top = stage.minY
            let bottom = max(top + 1, buttons.minY - 12)
            let area = CGRect(x: 0, y: top, width: containerWidth, height: bottom - top)
            MixCrossSceneView(
                snapshot: scene,
                slot: art,
                stage: area,
                portrait: false,
                arrangement: ScreenshotFixtures.mixScene?.layout ?? mixSettings.layout,
                frozen: ScreenshotFixtures.mixScene?.progress,
                arrival: arrival
            )
            .id(scene.hostStart)
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
        }
    }
}

private struct ExpandedNoticeObserver: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let locale: Locale
    let onNotice: (String) -> Void

    private var shuffleMode: ShuffleMode {
        link.target == nil ? playback.shuffleMode : intent.state.shuffle
    }

    private var repeatMode: RepeatMode {
        link.target == nil ? playback.repeatMode : intent.state.repeatMode
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: shuffleMode) { _, value in
                let modeText = PlayerTrackHelper.shuffleValue(value, locale: locale)
                onNotice(PlayerText.format("Aleatorio: %@", locale: locale, modeText))
            }
            .onChange(of: repeatMode) { _, value in
                onNotice(PlayerTrackHelper.repeatValue(value, locale: locale))
            }
    }
}

private extension View {
    /// Measures a mix anchor frame only when the cover-only stage can present a mix scene.
    func trackMixFrame(
        _ slot: MixAnchorFrames.Slot,
        in store: MixAnchorFrames,
        active: Bool
    ) -> some View {
        background {
            if active {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named(MixAnchorFrames.coordinateSpace))
                    } action: { rect in
                        store.update(slot, to: rect)
                    }
            }
        }
    }
}
