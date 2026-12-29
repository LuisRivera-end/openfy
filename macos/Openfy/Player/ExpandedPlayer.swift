import SwiftUI

/// Full-window expanded player shown when `MacNavigation.expanded` is true.
/// Composition follows `ImmersiveLayout.resolve(width:height:lyrics:)`; all playback actions go through `PlaybackIntent`.
struct ExpandedPlayer: View {
    private let navigation: MacNavigation
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    private let downloads: DownloadManager
    private let search: SearchModel
    private let lyrics: LyricsModel
    @ObservedObject private var mixSettings: MixSettings
    @ObservedObject private var library: LibraryRepository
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
    /// The lyrics or queue and the AirPlay control are built one frame later each: with the rest they block the opening.
    @State private var stage = 0
    @State private var actionError: String?
    @State private var isActionErrorPresented = false

    init() {
        let mac = MacServices.shared
        self.navigation = mac.navigation
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        self.downloads = mac.services.downloads
        self.search = mac.services.search
        self.lyrics = mac.services.lyrics
        _mixSettings = ObservedObject(wrappedValue: mac.services.mixSettings)
        _library = ObservedObject(wrappedValue: mac.services.library)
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
        self.downloads = downloads
        self.search = search
        self.lyrics = lyrics
        _mixSettings = ObservedObject(wrappedValue: mixSettings)
        _library = ObservedObject(wrappedValue: library)
        _musicVideo = ObservedObject(wrappedValue: musicVideo)
    }

    private var playerColors: OpenfyColors {
        PlayerThemeColors.resolve(from: colors)
    }

    private var isRemote: Bool { link.target != nil }

    private var showingVideo: Bool {
        !isRemote && musicVideo.stage != .song && playback.current?.source == "youtube"
    }

    private var tracksMixAnchors: Bool {
        !isRemote && !showingVideo && panel == nil
    }

    private var activeMixScene: MixSceneSnapshot? {
        guard tracksMixAnchors else { return nil }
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

    var body: some View {
        let state = intent.state
        let isPlaying = state.status == .playing || state.status == .loading

        GeometryReader { proxy in
            let showSidePanel = panel != nil
            let layout = ImmersiveLayout.resolve(
                width: proxy.size.width,
                height: proxy.size.height,
                lyrics: showSidePanel
            )
            let compact = proxy.size.width < 940 || proxy.size.height < 640

            ZStack {
                stageBackground(artwork: state.track?.artwork, isPlaying: isPlaying)

                if let track = state.track {
                    VStack(spacing: 0) {
                        headerBar(track: track)
                            .padding(.horizontal, 24)
                            .padding(.top, 14)
                            .padding(.bottom, 12)

                        centerArea(track: track, state: state, layout: layout, size: proxy.size)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 28)

                        bottomDock(state: state, compact: compact)
                            .padding(.horizontal, 24)
                            .padding(.top, 10)
                            .padding(.bottom, 18)
                    }
                    .overlayPreferenceValue(MixAnchorKey.self) { anchors in
                        mixOverlay(anchors)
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
                panel = inherited
            }
            navigation.escapeExpanded = { handleEscape() }
        }
        .onDisappear { navigation.escapeExpanded = nil }
        .task {
            while stage < 2 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                stage += 1
            }
        }
        .onChange(of: musicVideo.isEnabled) { _, enabled in
            if enabled && panel == .lyrics {
                panel = nil
            }
        }
        .onChange(of: intent.state.shuffle) { _, value in
            let modeText = PlayerTrackHelper.shuffleValue(value, locale: locale)
            notice = PlayerText.format("Aleatorio: %@", locale: locale, modeText)
        }
        .onChange(of: intent.state.repeatMode) { _, value in
            notice = PlayerTrackHelper.repeatValue(value, locale: locale)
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

    // MARK: - Background

    private func stageBackground(artwork: String?, isPlaying: Bool) -> some View {
        ZStack {
            if showingVideo {
                Color.black
            } else {
                AmbientBackground(artwork: artwork, isPlaying: isPlaying, lyrics: panel == .lyrics)
            }

            if let scene = activeMixScene, !reduceMotion {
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

    // MARK: - Header

    private func headerBar(track: RemoteTrack) -> some View {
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

            headerCenterTitle(track: track)

            Spacer(minLength: 0)

            HStack(spacing: Theme.Spacing.xs) {
                if activeMixScene != nil {
                    mixLayoutPills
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
                } else {
                    PlayerSleepTimerControl(
                        playback: playback,
                        isRemote: isRemote,
                        accessibilityID: "openfy.expandedPlayer.sleepTimer"
                    ) { notice = $0 }
                }

                PlayerOptionsMenu(
                    intent: intent,
                    link: link,
                    playback: playback,
                    library: library,
                    downloads: downloads,
                    search: search,
                    accessibilityID: "openfy.expandedPlayer.options",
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
    }

    @ViewBuilder
    private func headerCenterTitle(track: RemoteTrack) -> some View {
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
            Text(verbatim: track.artist.isEmpty ? track.title : "\(track.title) — \(track.artist)")
                .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                .foregroundStyle(playerColors.text)
                .lineLimit(1)
        } else {
            let trimmedContext = (playback.queueContext ?? track.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

    private var mixLayoutPills: some View {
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

    // MARK: - Center Area

    @ViewBuilder
    private func centerArea(
        track: RemoteTrack,
        state: RemoteState,
        layout: ImmersiveLayout,
        size: CGSize
    ) -> some View {
        if showingVideo {
            videoCenter(track: track, layout: layout, size: size)
        } else {
            switch layout {
            case .split:
                splitStage(track: track, state: state, size: size)
            case .stacked:
                stackedStage(track: track, state: state)
            case .cover:
                coverOnlyStage(track: track, state: state, size: size)
            }
        }
    }

    private func videoCenter(track: RemoteTrack, layout: ImmersiveLayout, size: CGSize) -> some View {
        let showQueue = panel == .queue
        let videoCaption = track.artist.isEmpty
            ? PlayerText.format("%@ (Vídeo)", locale: locale, track.title)
            : PlayerText.format("%@ (Vídeo) · %@", locale: locale, track.title, track.artist)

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
                    Text(verbatim: videoCaption)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(playerColors.text.opacity(0.76))
                        .lineLimit(1)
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

    private func splitStage(track: RemoteTrack, state: RemoteState, size: CGSize) -> some View {
        let coverSide = max(180, min(360, min(size.width * 0.33, size.height - coverReserve)))

        return HStack(spacing: 36) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Spacer(minLength: 0)

                artworkSquare(
                    track: track,
                    side: coverSide,
                    isPlaying: state.status == .playing || state.status == .loading,
                    tracksMixAnchor: false
                )

                trackMetadata(track: track, state: state, compact: false)
                    .frame(width: coverSide)
                    .mixHidden(replacesInfo)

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
            .mixHidden(replacesInfo)
        }
        .frame(maxWidth: 1120, maxHeight: .infinity)
    }

    private func stackedStage(track: RemoteTrack, state: RemoteState) -> some View {
        sidePanelFrame {
            VStack(spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    ArtworkView(source: track.artwork, resolution: .sized(44), cornerRadius: playerColors.radii.art)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)

                    trackMetadata(track: track, state: state, compact: true)
                }
                .padding(.bottom, 4)

                OpenfyDivider()

                activePanelView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: 760, maxHeight: .infinity)
        .mixHidden(replacesInfo)
    }

    private func coverOnlyStage(track: RemoteTrack, state: RemoteState, size: CGSize) -> some View {
        let side = max(180, min(380, min(size.width * 0.44, size.height - coverReserve)))
        return VStack(spacing: Theme.Spacing.md) {
            Spacer(minLength: 0)

            artworkSquare(
                track: track,
                side: side,
                isPlaying: state.status == .playing || state.status == .loading,
                tracksMixAnchor: tracksMixAnchors
            )

            trackMetadata(track: track, state: state, compact: false)
                .frame(width: side)
                .mixHidden(replacesInfo)

            if let peer = link.target {
                remoteInfoNote(peer: peer)
                    .frame(width: side)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(ConditionalMixAnchor(active: tracksMixAnchors, anchor: .stage))
    }

    @ViewBuilder
    private var activePanelView: some View {
        if stage > 0 { builtPanelView } else { Color.clear }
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

    private func artworkSquare(
        track: RemoteTrack,
        side: CGFloat,
        isPlaying: Bool,
        tracksMixAnchor: Bool
    ) -> some View {
        let localTrack = isRemote ? nil : playback.current
        let primaryArtist = localTrack?.artists.first ?? track.artist
        let isDownloaded = localTrack.map { PlayerTrackHelper.isDownloaded($0, library: library) } ?? false

        return ArtworkView(source: track.artwork, resolution: .large, cornerRadius: playerColors.radii.player)
            .overlay {
                if !isRemote, !primaryArtist.isEmpty {
                    MotionArtworkOverlay(
                        artist: primaryArtist,
                        album: localTrack?.album ?? track.album,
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
            .modifier(ConditionalMixAnchor(active: tracksMixAnchor, anchor: .art))
            .opacity(activeMixScene == nil ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isPlaying)
            .accessibilityHidden(true)
    }

    private func trackMetadata(track: RemoteTrack, state: RemoteState, compact: Bool) -> some View {
        let localTarget = (!isRemote ? playback.current : nil).map {
            PlayerTrackHelper.actionTarget($0, library: library, search: search)
        }
        let favoriteKey: LocalizedStringKey = state.favorite ? "Quitar de favoritas" : "Añadir a favoritas"

        return HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: track.title)
                    .appFont(.init(size: compact ? 15 : 22, relativeTo: compact ? .headline : .title2, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(compact ? 1 : 2)
                    .minimumScaleFactor(0.85)

                artistLinks(track: track, target: localTarget)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                intent.perform(.favorite(!state.favorite))
            } label: {
                Image(systemName: state.favorite ? "heart.fill" : "heart")
                    .font(.system(size: compact ? 18 : 21, weight: .medium))
                    .foregroundStyle(state.favorite ? playerColors.accentText : playerColors.text.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .help(favoriteKey)
            .accessibilityLabel(favoriteKey)
            .accessibilityAddTraits(state.favorite ? .isSelected : [])
            .accessibilityIdentifier("openfy.expandedPlayer.favorite")
        }
    }

    @ViewBuilder
    private func artistLinks(track: RemoteTrack, target: SongActionTarget?) -> some View {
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
            } else if let artist = target.artistTarget {
                let label = PlayerText.format("Ir al artista %@", locale: locale, track.artist)
                Button {
                    PlayerTrackHelper.openDetail(artist) { navigation.expanded = false }
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: track.artist).openfyFont(.bodyMedium).lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(playerColors.text.opacity(0.78))
                    .frame(minHeight: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: label))
            } else if !track.artist.isEmpty {
                Text(verbatim: track.artist)
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(playerColors.text.opacity(0.78))
                    .lineLimit(1)
            }
        } else if !track.artist.isEmpty {
            Text(verbatim: track.artist)
                .openfyFont(.bodyMedium)
                .foregroundStyle(playerColors.text.opacity(0.78))
                .lineLimit(1)
        }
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

    // MARK: - Cruce Overlay

    @ViewBuilder
    private func mixOverlay(_ anchors: [MixAnchor: Anchor<CGRect>]) -> some View {
        if let scene = activeMixScene {
            GeometryReader { bounds in
                if let art = anchors[.art], let stage = anchors[.stage], let buttons = anchors[.buttons] {
                    let top = bounds[stage].minY
                    let bottom = max(top + 1, bounds[buttons].minY - 12)
                    let area = CGRect(x: 0, y: top, width: bounds.size.width, height: bottom - top)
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

    // MARK: - Bottom Dock

    private func bottomDock(state: RemoteState, compact: Bool) -> some View {
        let isPlaying = state.status == .playing || state.status == .loading
        let canSkipNext = isRemote || playback.hasNext
        let bigPictureKey: LocalizedStringKey = showingVideo ? "Pantalla completa" : "Big Picture"

        return VStack(spacing: compact ? 6 : 10) {
            PlayerProgressBar(intent: intent, link: link, compact: compact)
                .id(state.track?.id ?? "")
                .mixHidden(replacesInfo)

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
                            if stage > 1 { AirPlayPicker() } else { Color.clear }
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

                    VolumeControl(intent: intent, sliderWidth: compact ? 64 : 88)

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

                HStack(spacing: compact ? 10 : 16) {
                    PlayerMacModeButton(shuffle: true, intent: intent, compact: compact)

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
                        isLoading: state.status == .loading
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

                    PlayerMacModeButton(shuffle: false, intent: intent, compact: compact)
                }
                .modifier(ConditionalMixAnchor(active: tracksMixAnchors, anchor: .buttons))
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

/// Only publishes `MixAnchorKey` preferences when cover-only mix transitions can actually render,
/// eliminating `MixAnchorKey.reduce` preference passes while Lyrics or Queue panels are open.
private struct ConditionalMixAnchor: ViewModifier {
    let active: Bool
    let anchor: MixAnchor

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content.mixAnchor(anchor)
        } else {
            content
        }
    }
}
