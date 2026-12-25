import SwiftUI
import UIKit

struct PlayerView: View {
    let onOpenDetail: (DetailModel.Target) -> Void
    var onOpenBigPicture: (() -> Void)? = nil
    var initialBigPicture: Bool = false
    var initialBigPictureStyle: BigPictureStyle? = nil
    var fixtureBigPictureLyrics: [LyricsLine]? = nil

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var mixSettings: MixSettings
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var mode: Mode = .art
    @State private var pendingBigPictureDetail: DetailModel.Target?
    @State private var showOptionsMenu = false
    @State private var menuPage: MenuPage = .main
    @State private var pendingSheetAction: PendingSheetAction?
    @State private var downloadRemoval: String?
    @State private var playlistTarget: SongActionTarget?
    @State private var shareTarget: ShareURLItem?
    @State private var deleteLocalTarget: SongActionTarget?
    @State private var showEqualizer = false
    @State private var actionError: String?
    @State private var notice: String?
    @State private var favoriteChanges = 0
    @State private var showBigPicture = false
    @State private var bigPictureHasOverlay = false
    @State private var videoQueueToggle = 0
    @State private var videoQueueRevealed = false
    @State private var drag = PlayerDrag()

    private enum Mode { case art, lyrics, queue }

    private enum MenuPage: Equatable {
        case main
        case sleepTimer
        case artists
    }

    private enum PendingSheetAction {
        case addToPlaylist(SongActionTarget)
        case removeDownload(String)
        case deleteLocal(SongActionTarget)
        case equalizer
        case share(URL)
        case airPlay
        case navigate(DetailModel.Target)
    }

    /// Always-dark semantic tokens for the ambient player stage across all four themes and light/dark modes.
    private var playerColors: OpenfyColors {
        colors.isDark
            ? colors
            : OpenfyColors.resolve(
                style: colors.style,
                mode: .dark,
                colorScheme: .dark,
                selection: colors.style.supportsColor ? .custom(colors.seed) : nil
            )
    }

    private var sheetBackground: Color {
        colors.style == .glass ? colors.glassSolid : colors.surface
    }

    private var scene: MixSceneSnapshot? {
        guard mode == .art, !showingVideo else { return nil }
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

    private var replacesInfo: Bool { scene != nil && !reduceMotion }

    private var showingVideo: Bool {
        musicVideo.stage != .song && playback.current?.source == "youtube" && mode == .art
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("player")
        NavigationStack {
            GeometryReader { proxy in
                if let track = playback.current {
                    let target = actionTarget(track)
                    let context = playback.queueContext ?? track.album ?? (track.artistLine.isEmpty ? track.title : track.artistLine)
                    let immersive = ImmersiveLayout.resolve(
                        width: proxy.size.width,
                        height: proxy.size.height,
                        lyrics: mode == .lyrics
                    )
                    let isSplit = immersive == .split
                    let wide = isSplit || proxy.size.width > proxy.size.height * 1.2
                    let compact = wide || proxy.size.height < 680 || typeSize.isAccessibilitySize
                    Group {
                        if showingVideo {
                            if showBigPicture {
                                Color.black
                            } else if proxy.size.width > proxy.size.height || bigPictureHasOverlay {
                                // A portrait-only sheet must keep its landscape presenter alive during rotation.
                                BigPictureView(onOpenDetail: onOpenDetail, onDismiss: { dismiss() },
                                               managesOrientation: false,
                                               onOverlayChange: { bigPictureHasOverlay = $0 },
                                               inlineVideo: true)
                            } else {
                                portraitVideo(track, target: target, compact: compact, size: proxy.size)
                            }
                        } else if typeSize.isAccessibilitySize && mode == .art {
                            ScrollView {
                                playerStage(
                                    track: track,
                                    target: target,
                                    context: context,
                                    immersive: immersive,
                                    wide: wide,
                                    compact: compact,
                                    size: proxy.size
                                )
                                .frame(minHeight: proxy.size.height)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        } else {
                            playerStage(
                                track: track,
                                target: target,
                                context: context,
                                immersive: immersive,
                                wide: wide,
                                compact: compact,
                                size: proxy.size
                            )
                        }
                    }
                    .background {
                        ZStack {
                            if showingVideo {
                                Color.black
                            } else {
                                AmbientBackground(artwork: track.artwork, isPlaying: playback.isPlaying)
                            }
                            if let scene, !reduceMotion {
                                MixCrossBackground(snapshot: scene, frozen: ScreenshotFixtures.mixScene?.progress)
                                    .id(scene.hostStart)
                            }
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
            }
            .allowsMediaRotation(
                playlistTarget == nil
                && !showEqualizer
                && !showOptionsMenu
                && shareTarget == nil
                && downloadRemoval == nil
                && !bigPictureHasOverlay
            )
            .toolbar(.hidden, for: .navigationBar)
        }
        .backSwipe(enabled: !showBigPicture && !bigPictureHasOverlay) { dismiss() }
        .noticeOverlay(edge: .top, inset: 64)
        .modifier(PlayerDismissMotion(drag: drag))
        .accessibilityAction(.escape) { dismiss() }
        .confirmsDownloadRemoval($downloadRemoval)
        .sheet(isPresented: $showOptionsMenu, onDismiss: performPendingSheetAction) {
            if let track = playback.current {
                optionsSheet(track: track, target: actionTarget(track))
            }
        }
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environment(\.openfyColors, colors)
        }
        .sheet(item: $shareTarget) { item in
            PlayerShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { showEqualizer = false }
                        }
                    }
            }
            .environment(\.openfyColors, colors)
            .tint(colors.accentText)
        }
        .alert("No se pudo guardar", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .alert(
            "Eliminar «\(deleteLocalTarget?.title ?? "")»",
            isPresented: Binding(
                get: { deleteLocalTarget != nil },
                set: { if !$0 { deleteLocalTarget = nil } }
            )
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
                }
            }
        } message: {
            Text("Se eliminará esta canción importada de tu biblioteca y de las playlists donde aparezca.")
        }
        .fullScreenCover(isPresented: $showBigPicture, onDismiss: {
            guard let target = pendingBigPictureDetail else { return }
            pendingBigPictureDetail = nil
            onOpenDetail(target)
        }) {
            BigPictureView(
                onOpenDetail: { target in
                    pendingBigPictureDetail = target
                    showBigPicture = false
                },
                onDismiss: { showBigPicture = false },
                initialStyle: initialBigPictureStyle,
                fixtureLyrics: fixtureBigPictureLyrics,
                managesOrientation: false,
                onOverlayChange: { bigPictureHasOverlay = $0 }
            )
            .environment(\.openfyColors, colors)
            .backSwipe(enabled: !bigPictureHasOverlay) { showBigPicture = false }
        }
        .onAppear {
            if initialBigPicture {
                showBigPicture = true
            }
        }
        .onChange(of: musicVideo.presentationID) { _, _ in
            pendingBigPictureDetail = nil
            mode = .art
        }
        .onChange(of: musicVideo.isEnabled) { _, enabled in
            if enabled { mode = .art }
        }
        .onChange(of: playback.shuffleMode) { _, value in
            notice = "Aleatorio: \(value.playerValue)"
        }
        .onChange(of: playback.repeatMode) { _, value in
            notice = value.playerValue
        }
        .sensoryFeedback(.selection, trigger: playback.shuffleMode)
        .sensoryFeedback(.selection, trigger: playback.repeatMode)
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            notice = nil
        }
    }

    // MARK: - Main Stage Layout

    @ViewBuilder
    private func playerStage(
        track: Track,
        target: SongActionTarget,
        context: String,
        immersive: ImmersiveLayout,
        wide: Bool,
        compact: Bool,
        size: CGSize
    ) -> some View {
        let horizontalPadding: CGFloat = size.width < 360 ? 16 : 24

        Group {
            if typeSize.isAccessibilitySize && mode != .art {
                VStack(spacing: Theme.Spacing.sm) {
                    center(track, context: context)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)

                    ScrollView {
                        VStack(spacing: Theme.Spacing.sm) {
                            header(context: playback.queueContext)
                            controls(track, target: target, compact: compact, wide: wide)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: size.height * 0.55)
                }
            } else if immersive == .split {
                VStack(spacing: Theme.Spacing.sm) {
                    header(context: playback.queueContext)

                    HStack(spacing: Theme.Spacing.lg) {
                        VStack(spacing: Theme.Spacing.md) {
                            coverStage(track)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .mixAnchor(.stage)
                            controls(track, target: target, compact: true, wide: true)
                                .mixHidden(replacesInfo)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        LyricsView(embedded: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                let layout = wide ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    VStack(spacing: wide ? 4 : 8) {
                        header(context: playback.queueContext)
                        center(track, context: context)
                            .frame(minHeight: typeSize.isAccessibilitySize && mode == .art ? 160 : 0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .mixAnchor(.stage)
                            .padding(.bottom, mode == .art || wide ? 0 : (compact ? 8 : 12))
                            .layoutPriority(-1)
                    }

                    controls(track, target: target, compact: compact, wide: wide)
                        .mixHidden(wide && replacesInfo)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(wide ? 0 : 1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, wide ? 4 : 12)
        .padding(.bottom, compact ? 4 : 12)
        .foregroundStyle(playerColors.text)
        .buttonStyle(.plain)
        .overlayPreferenceValue(MixAnchorKey.self) { anchors in
            mixOverlay(anchors, wide: wide)
        }
    }

    // MARK: - Cruce (MixCrossSceneView)

    @ViewBuilder
    private func mixOverlay(_ anchors: [MixAnchor: Anchor<CGRect>], wide: Bool) -> some View {
        if let scene {
            GeometryReader { bounds in
                if let art = anchors[.art], let stage = anchors[.stage], let buttons = anchors[.buttons] {
                    let top = bounds[stage].minY
                    let bottom = wide ? bounds.size.height - 56 : bounds[buttons].minY
                    let area = CGRect(x: 0, y: top, width: bounds.size.width, height: max(1, bottom - top))
                    MixCrossSceneView(
                        snapshot: scene,
                        slot: bounds[art],
                        stage: area,
                        portrait: !wide,
                        arrangement: ScreenshotFixtures.mixScene?.layout ?? mixSettings.layout,
                        frozen: ScreenshotFixtures.mixScene?.progress
                    )
                    .id(scene.hostStart)
                    if wide && replacesInfo {
                        transport(size: 52)
                            .buttonStyle(.plain)
                            .foregroundStyle(playerColors.text)
                            .frame(maxWidth: 380)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Header

    private func header(context: String?) -> some View {
        let trimmedContext = context?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: Theme.Spacing.xs) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Cerrar reproductor")

            VStack(spacing: 1) {
                if playback.isTransitionActive, scene == nil, let incoming = playback.current {
                    Text(playback.transitionLabel)
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                        .accessibilityLabel(Text("Mezclando con \(incoming.title)"))
                        .transition(reduceMotion ? .identity : .opacity)
                } else if trimmedContext.isEmpty {
                    Text("Sonando ahora")
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    Text("Reproduciendo desde")
                        .openfyFont(.labelSmall)
                        .foregroundStyle(playerColors.text.opacity(0.72))
                        .transition(reduceMotion ? .identity : .opacity)
                    Text(trimmedContext)
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: playback.isTransitionActive)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)

            Button {
                openOptionsMenu()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Opciones de la canción")
        }
        .modifier(PlayerDragGesture(
            drag: drag,
            isEnabled: headerDragEnabled,
            onDismiss: { dismiss() }
        ))
    }

    /// At accessibility sizes the header scrolls with the rest of the player.
    private var headerDragEnabled: Bool {
        !typeSize.isAccessibilitySize && !(showingVideo && videoQueueRevealed)
    }

    private func skipFromArtwork(_ skip: PlayerGesture.Skip) {
        switch skip {
        case .next: playback.next()
        case .previous: playback.previous()
        }
    }

    // MARK: - Center Stage

    private func center(_ track: Track, context: String) -> some View {
        ZStack(alignment: .top) {
            switch mode {
            case .art:
                coverStage(track)
            case .lyrics:
                LyricsView(embedded: true)
                    .clipped()
            case .queue:
                QueueView(
                    context: context,
                    sheetColors: colors,
                    onOpenCurrentOptions: { openOptionsMenu() }
                )
                .clipped()
            }

            if let notice {
                Text(notice)
                    .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                    .foregroundStyle(playerColors.text)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(playerColors.surface.opacity(0.92), in: Capsule())
                    .padding(.top, Theme.Spacing.xs)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity)
            }

            if case let .failed(message) = playback.status {
                Button {
                    playback.play()
                } label: {
                    Label("\(message) Reintentar", systemImage: "arrow.clockwise")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(playerColors.text)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.vertical, Theme.Spacing.sm)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .background(
                            playerColors.surface.opacity(0.92),
                            in: RoundedRectangle(cornerRadius: playerColors.radii.card, style: .continuous)
                        )
                }
                .padding(.top, Theme.Spacing.xs)
            }
        }
    }

    private func portraitVideo(_ track: Track, target: SongActionTarget, compact: Bool, size: CGSize) -> some View {
        let gutter: CGFloat = size.width < 360 ? 16 : 24
        return MusicVideoScroll(size: size, toggle: videoQueueToggle, revealed: $videoQueueRevealed) {
            VStack(spacing: 0) {
                header(context: playback.queueContext)
                    .padding(.horizontal, gutter)
                    .padding(.top, 12)
                Spacer(minLength: 12)
                MusicVideoStage()
                    .frame(width: size.width, height: size.width * 9 / 16)
                    .overlay(alignment: .top) {
                        if let notice {
                            Text(notice)
                                .openfyFont(.bodySmall)
                                .padding(8)
                                .background(.black.opacity(0.8), in: Capsule())
                                .padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                    }
                Spacer(minLength: 20)
                controls(track, target: target, compact: compact, wide: false)
                    .padding(.horizontal, gutter)
                    .padding(.bottom, compact ? 4 : 12)
            }
            .frame(minHeight: size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .clipped()
        .foregroundStyle(playerColors.text)
        .buttonStyle(.plain)
    }

    private func coverStage(_ track: Track) -> some View {
        let primaryArtist = track.artists.first ?? track.artistLine
        let isDownloaded = track.isLocal
            || library.songsById[track.songId]?.offlineReady == true
            || library.downloads[track.songId]?.downloadState == .ready

        return GeometryReader { bounds in
            let side = max(0, min(bounds.size.height - 20, bounds.size.width * 0.92))
            ArtworkView(source: track.artwork, resolution: .large, cornerRadius: playerColors.radii.player)
                .overlay {
                    if !primaryArtist.isEmpty {
                        MotionArtworkOverlay(
                            artist: primaryArtist,
                            album: track.album,
                            isPlaying: playback.isPlaying && !showBigPicture,
                            isDownloaded: isDownloaded
                        )
                        .clipShape(RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous))
                    }
                }
                .frame(width: side, height: side)
                // Cast one shadow from the silhouette, independent of the video and image layers.
                .background {
                    RoundedRectangle(cornerRadius: playerColors.radii.player, style: .continuous)
                        .fill(playerColors.scrim)
                        .shadow(color: playerColors.scrim.opacity(0.38), radius: 18, y: 8)
                }
                .scaleEffect(playback.isPlaying || reduceMotion ? 1 : 0.92)
                .mixAnchor(.art)
                .opacity(scene == nil ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: playback.isPlaying)
                .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
                .accessibilityHidden(true)
        }
        .modifier(PlayerDragGesture(
            drag: drag,
            isEnabled: scene == nil && !typeSize.isAccessibilitySize,
            allowsSkip: true,
            hasNext: playback.hasNext,
            onDismiss: { dismiss() },
            onSkip: skipFromArtwork
        ))
    }

    // MARK: - Controls

    private func controls(_ track: Track, target: SongActionTarget, compact: Bool, wide: Bool) -> some View {
        VStack(spacing: compact ? 4 : 10) {
            metadata(track, target: target, compact: compact)
                .mixHidden(replacesInfo)

            PlayerProgress(compact: compact)
                .id(track.songId)
            .mixHidden(replacesInfo)

            transport(size: wide ? 54 : compact ? 60 : 72)
                .padding(.vertical, compact ? 0 : 4)
                .mixAnchor(.buttons)

            actionRow
        }
    }

    private func metadata(_ track: Track, target: SongActionTarget, compact: Bool) -> some View {
        let favorite = library.favoriteIds.contains(track.songId)
        return HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .appFont(.init(size: compact ? 18 : 22, relativeTo: compact ? .headline : .title2, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                    .accessibilityLabel(track.title)

                artistLinksRow(track: track, target: target)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                toggleFavorite(target)
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(favorite ? playerColors.accentText : playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(favorite ? "Quitar de favoritas" : "Añadir a favoritas")
            .accessibilityAddTraits(favorite ? .isSelected : [])
            .sensoryFeedback(.selection, trigger: favoriteChanges)
        }
    }

    @ViewBuilder
    private func artistLinksRow(track: Track, target: SongActionTarget) -> some View {
        let refs = artistRefs(target)
        if refs.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(refs.enumerated()), id: \.offset) { index, ref in
                        if let id = ref.id, !id.isEmpty {
                            Button {
                                onOpenDetail(.artist(id: id, name: ref.name))
                            } label: {
                                HStack(spacing: 2) {
                                    Text(ref.name)
                                        .openfyFont(.bodyMedium)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .accessibilityHidden(true)
                                }
                                .foregroundStyle(playerColors.text.opacity(0.80))
                                .frame(minHeight: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Ir al artista \(ref.name)")
                        } else {
                            Text(ref.name)
                                .openfyFont(.bodyMedium)
                                .foregroundStyle(playerColors.text.opacity(0.80))
                                .lineLimit(1)
                        }

                        if index < refs.count - 1 {
                            Text(", ")
                                .openfyFont(.bodyMedium)
                                .foregroundStyle(playerColors.text.opacity(0.80))
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .frame(height: Theme.Size.minTouchTarget)
            .padding(.vertical, -8)
        } else if let artist = target.artistTarget {
            Button {
                onOpenDetail(artist)
            } label: {
                HStack(spacing: 3) {
                    Text(track.artistLine)
                        .openfyFont(.bodyMedium)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(playerColors.text.opacity(0.80))
                .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -8)
            .accessibilityLabel("Ir al artista \(track.artistLine)")
        } else if !track.artistLine.isEmpty {
            Text(track.artistLine)
                .openfyFont(.bodyMedium)
                .foregroundStyle(playerColors.text.opacity(0.80))
                .lineLimit(1)
                .padding(.top, 2)
        }
    }

    private func transport(size: CGFloat) -> some View {
        HStack(spacing: 0) {
            PlayerModeButton(shuffle: true)
            Spacer(minLength: 0)

            Button {
                playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Anterior")

            Spacer(minLength: 0)

            PlayerTransportButton(
                size: size,
                isPlaying: playback.isPlaying,
                isLoading: playback.status == .loading,
                action: playback.togglePlayPause
            )

            Spacer(minLength: 0)

            Button {
                playback.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Siguiente")
            .disabled(!playback.hasNext)
            .opacity(playback.hasNext ? 1 : 0.4)

            Spacer(minLength: 0)
            PlayerModeButton(shuffle: false)
        }
    }

    private var actionRow: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if playback.current?.source == "youtube" || musicVideo.isEnabled {
                MusicVideoToggle()
            }

            if !showingVideo {
                AirPlayButton()
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .accessibilityLabel("AirPlay")
            }

            Spacer(minLength: 0)

            if showingVideo {
                VideoCaptionsButton()
            } else {
                actionToggleButton(.lyrics, title: "Letras", symbol: "quote.bubble")
            }

            Button {
                if showingVideo {
                    OrientationLock.setVideoFullscreen(true)
                } else if let onOpenBigPicture {
                    onOpenBigPicture()
                } else {
                    showBigPicture = true
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(showingVideo ? Text("Pantalla completa") : Text("Big Picture"))
            .accessibilityIdentifier("openfy.player.bigPicture")

            if showingVideo {
                Button { videoQueueToggle += 1 } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(videoQueueRevealed ? playerColors.accentText : playerColors.text)
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .contentShape(Circle())
                }
                .accessibilityLabel(videoQueueRevealed ? Text("Cerrar cola") : Text("Cola"))
                .accessibilityIdentifier("openfy.video.queue")
            } else {
                actionToggleButton(.queue, title: "Cola", symbol: "list.bullet")
            }
        }
        .padding(.bottom, 2)
    }

    /// Quiet destination toggle matching Android's bottom row with a single unified active dot indicator.
    private func actionToggleButton(_ destination: Mode, title: String, symbol: String) -> some View {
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
                        Circle()
                            .fill(playerColors.accentText)
                            .frame(width: 4.5, height: 4.5)
                            .padding(.bottom, 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Mostrar portada" : "")
    }

    // MARK: - Options Sheet Menu (OpenfySheetMenu)

    private func openOptionsMenu() {
        menuPage = .main
        pendingSheetAction = nil
        showOptionsMenu = true
    }

    @ViewBuilder
    private func optionsSheet(track: Track, target: SongActionTarget) -> some View {
        let content: OpenfySheetMenu = {
            switch menuPage {
            case .main:
                return OpenfySheetMenu(
                    header: OpenfySheetMenuHeader(
                        title: track.title,
                        subtitle: track.artistLine,
                        artwork: .remote(track.artwork)
                    ),
                    items: mainMenuItems(track: track, target: target),
                    dismissesSheet: true,
                    scrollable: true
                )
            case .sleepTimer:
                return OpenfySheetMenu(
                    header: OpenfySheetMenuHeader(
                        title: "Temporizador",
                        subtitle: sleepTimerSubtitle ?? "Pausa la reproducción automáticamente"
                    ),
                    items: sleepTimerMenuItems(),
                    dismissesSheet: true,
                    scrollable: true
                )
            case .artists:
                return OpenfySheetMenu(
                    header: OpenfySheetMenuHeader(
                        title: "Ir al artista",
                        subtitle: track.title,
                        artwork: .remote(track.artwork)
                    ),
                    items: artistSubmenuItems(target: target),
                    dismissesSheet: true,
                    scrollable: true
                )
            }
        }()

        content
            .environment(\.openfyColors, colors)
            .presentationDetents([.fraction(0.78), .large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(colors.radii.shell)
            .presentationBackground(sheetBackground)
    }

    private func mainMenuItems(track: Track, target: SongActionTarget) -> [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = []
        let isFavorite = library.favoriteIds.contains(target.songId)

        items.append(
            OpenfySheetMenuItem(
                id: "favorite",
                title: isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                systemImage: isFavorite ? "heart.fill" : "heart",
                role: isFavorite ? .accent : .standard
            ) {
                toggleFavorite(target)
            }
        )

        if let playable = playableTrack(for: target) {
            items.append(
                OpenfySheetMenuItem(
                    id: "play-next",
                    title: "Reproducir a continuación",
                    systemImage: "text.insert"
                ) {
                    playback.userPlayNext([playable])
                }
            )
            items.append(
                OpenfySheetMenuItem(
                    id: "add-queue",
                    title: "Añadir a la cola",
                    systemImage: "text.append"
                ) {
                    playback.userAddToQueue([playable])
                }
            )
        }

        if target.canDownload {
            items.append(contentsOf: downloadMenuItems(target: target))
        }

        if let album = target.albumTarget {
            items.append(
                OpenfySheetMenuItem(
                    id: "go-album",
                    title: "Ir al álbum",
                    systemImage: "opticaldisc"
                ) {
                    pendingSheetAction = .navigate(album)
                }
            )
        }

        let refs = artistRefs(target)
        if refs.count > 1 {
            items.append(
                OpenfySheetMenuItem(
                    id: "go-artist",
                    title: "Ir al artista",
                    systemImage: "person.circle",
                    hasSubmenu: true,
                    dismissOnTap: false
                ) {
                    menuPage = .artists
                }
            )
        } else if let artist = target.artistTarget {
            items.append(
                OpenfySheetMenuItem(
                    id: "go-artist",
                    title: "Ir al artista",
                    systemImage: "person.circle"
                ) {
                    pendingSheetAction = .navigate(artist)
                }
            )
        }

        if target.isLocal {
            items.append(
                OpenfySheetMenuItem(
                    id: "delete-local",
                    title: "Eliminar de la biblioteca",
                    systemImage: "trash",
                    role: .destructive
                ) {
                    pendingSheetAction = .deleteLocal(target)
                }
            )
        }

        items.append(
            OpenfySheetMenuItem(
                id: "add-playlist",
                title: "Añadir a playlist",
                systemImage: "text.badge.plus"
            ) {
                pendingSheetAction = .addToPlaylist(target)
            }
        )

        if !target.isLocal,
           let id = target.videoId,
           ListeningEntryCodec.isValidYouTubeVideoId(id),
           let url = URL(string: "https://music.youtube.com/watch?v=\(id)") {
            items.append(
                OpenfySheetMenuItem(
                    id: "share",
                    title: "Compartir",
                    systemImage: "square.and.arrow.up"
                ) {
                    pendingSheetAction = .share(url)
                }
            )
        }

        let timerActive = playback.sleepTimerEnd != nil || playback.sleepAtTrackEnd
        items.append(
            OpenfySheetMenuItem(
                id: "sleep-timer",
                title: "Temporizador",
                subtitle: sleepTimerSubtitle,
                systemImage: "timer",
                role: timerActive ? .accent : .standard,
                hasSubmenu: true,
                dismissOnTap: false
            ) {
                menuPage = .sleepTimer
            }
        )

        items.append(
            OpenfySheetMenuItem(
                id: "airplay",
                title: "AirPlay",
                systemImage: "airplayaudio"
            ) {
                pendingSheetAction = .airPlay
            }
        )

        items.append(
            OpenfySheetMenuItem(
                id: "equalizer",
                title: "Abrir ecualizador",
                systemImage: "slider.horizontal.3"
            ) {
                pendingSheetAction = .equalizer
            }
        )

        return items
    }

    private func downloadMenuItems(target: SongActionTarget) -> [OpenfySheetMenuItem] {
        let state = library.downloads[target.songId]?.downloadState
        switch state {
        case nil, .removed, .removing:
            return [
                OpenfySheetMenuItem(id: "download", title: "Descargar", systemImage: "arrow.down.circle") {
                    enqueueDownload(target)
                }
            ]
        case .queued, .downloading:
            return [
                OpenfySheetMenuItem(id: "pause-download", title: "Pausar descarga", systemImage: "pause.circle") {
                    downloads.pause(target.songId)
                },
                removeDownloadItem(target, state: state)
            ]
        case .paused:
            return [
                OpenfySheetMenuItem(id: "resume-download", title: "Reanudar descarga", systemImage: "play.circle") {
                    downloads.resume(target.songId)
                },
                removeDownloadItem(target, state: state)
            ]
        case .verifying, .ready:
            return [
                removeDownloadItem(target, state: state)
            ]
        case .error:
            return [
                OpenfySheetMenuItem(id: "retry-download", title: "Reintentar descarga", systemImage: "arrow.clockwise") {
                    downloads.retry(target.songId)
                },
                removeDownloadItem(target, state: state)
            ]
        }
    }

    private func removeDownloadItem(_ target: SongActionTarget, state: DownloadState?) -> OpenfySheetMenuItem {
        OpenfySheetMenuItem(
            id: "remove-download",
            title: DownloadRemoval.title(for: state),
            systemImage: "trash",
            role: .destructive
        ) {
            pendingSheetAction = .removeDownload(target.songId)
        }
    }

    private func sleepTimerMenuItems() -> [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = [
            OpenfySheetMenuItem(
                id: "timer-back",
                title: "Volver",
                systemImage: "chevron.left",
                dismissOnTap: false
            ) {
                menuPage = .main
            }
        ]

        for minutes in [5, 15, 30, 45, 60] {
            items.append(
                OpenfySheetMenuItem(
                    id: "timer-\(minutes)",
                    title: "\(minutes) min",
                    systemImage: "clock"
                ) {
                    playback.setSleepTimer(minutes: minutes)
                    notice = "Temporizador: \(minutes) min"
                }
            )
        }

        items.append(
            OpenfySheetMenuItem(
                id: "timer-track-end",
                title: "Al terminar la canción",
                systemImage: "music.note",
                isChecked: playback.sleepAtTrackEnd
            ) {
                playback.setSleepAtTrackEnd()
                notice = "Temporizador: al terminar la canción"
            }
        )

        if playback.sleepTimerEnd != nil || playback.sleepAtTrackEnd {
            items.append(
                OpenfySheetMenuItem(
                    id: "timer-cancel",
                    title: "Cancelar temporizador",
                    systemImage: "xmark.circle",
                    role: .destructive
                ) {
                    playback.cancelSleepTimer()
                    notice = "Temporizador cancelado"
                }
            )
        }

        return items
    }

    private func artistSubmenuItems(target: SongActionTarget) -> [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = [
            OpenfySheetMenuItem(
                id: "artists-back",
                title: "Volver",
                systemImage: "chevron.left",
                dismissOnTap: false
            ) {
                menuPage = .main
            }
        ]

        for ref in artistRefs(target) {
            if let id = ref.id, !id.isEmpty {
                items.append(
                    OpenfySheetMenuItem(
                        id: "artist-\(id)",
                        title: ref.name,
                        systemImage: "person.circle"
                    ) {
                        pendingSheetAction = .navigate(.artist(id: id, name: ref.name))
                    }
                )
            }
        }
        return items
    }

    private var sleepTimerSubtitle: String? {
        if let end = playback.sleepTimerEnd {
            return Theme.TimeFormat.mmss(max(0, end.timeIntervalSinceNow))
        }
        return playback.sleepAtTrackEnd ? "Al terminar la canción" : nil
    }

    private func performPendingSheetAction() {
        guard let action = pendingSheetAction else { return }
        pendingSheetAction = nil
        switch action {
        case let .addToPlaylist(target):
            playlistTarget = target
        case let .removeDownload(songId):
            downloadRemoval = songId
        case let .deleteLocal(target):
            deleteLocalTarget = target
        case .equalizer:
            showEqualizer = true
        case let .share(url):
            shareTarget = ShareURLItem(url: url)
        case .airPlay:
            AirPlayRoutePicker.present()
        case let .navigate(destination):
            onOpenDetail(destination)
        }
    }

    // MARK: - Helpers

    private func actionTarget(_ track: Track) -> SongActionTarget {
        if let record = library.songsById[track.songId] { return .record(record) }
        if track.isLocal {
            return .record(SongRecord(
                id: track.songId, title: track.title, artist: track.artistLine, album: track.album,
                artwork: track.artwork, source: track.source, path: track.localPath
            ))
        }
        if let song = search.songs.first(where: { $0.videoId == track.videoId }) {
            return .youtube(song)
        }
        return .youtube(
            YouTubeSong(
                videoId: track.videoId,
                title: track.title,
                artists: track.artists,
                album: track.album,
                artwork: track.artwork,
                duration: track.duration
            )
        )
    }

    private func playableTrack(for target: SongActionTarget) -> Track? {
        switch target {
        case let .youtube(song): return Track(song: song)
        case let .record(record): return record.track
        }
    }

    private func toggleFavorite(_ target: SongActionTarget) {
        do {
            switch target {
            case let .youtube(song): try library.toggleFavorite(song)
            case let .record(song): try library.toggleFavorite(id: song.id)
            }
            favoriteChanges += 1
        } catch {
            actionError = libraryErrorMessage(error)
        }
    }

    private func enqueueDownload(_ target: SongActionTarget) {
        switch target {
        case let .youtube(song):
            downloads.enqueue(song)
        case let .record(record):
            downloads.enqueue(songId: record.id)
        }
    }

    private func artistRefs(_ target: SongActionTarget) -> [YouTubeArtistRef] {
        let song: YouTubeSong?
        switch target {
        case let .youtube(remote): song = remote
        case let .record(record):
            song = try? JSONDecoder().decode(YouTubeSong.self, from: Data(record.metadata.utf8))
        }
        return (song?.artistRefs ?? []).filter { !($0.id ?? "").isEmpty && !$0.name.isEmpty }
    }
}

// MARK: - Shared Player Subcomponents

struct PlayerControlLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .appFont(.init(size: 12, relativeTo: .caption, emphasis: .semibold))
            }
            .fixedSize()
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
        }
        .frame(minWidth: Theme.Size.minTouchTarget, maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
        .contentShape(Capsule())
    }
}

private extension ShuffleMode {
    var playerValue: String {
        switch self {
        case .off: return "Desactivado"
        case .shuffle: return "Activado"
        case .smart: return "Inteligente"
        }
    }
}

private extension RepeatMode {
    var playerValue: String {
        switch self {
        case .off: return "Repetición: desactivada"
        case .all: return "Repetición: toda la cola"
        case .one: return "Repetición: una canción"
        }
    }
}

/// Reads the playhead on its own, so its two updates per second never redraw the whole player.
private struct PlayerProgress: View {
    let compact: Bool
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        WavyProgress(
            position: playback.position,
            duration: playback.duration,
            isPlaying: playback.isPlaying,
            compact: compact,
            onSeek: { playback.seek(to: $0) }
        )
    }
}

struct PlayerModeButton: View {
    let shuffle: Bool
    var showTitle = false
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    var body: some View {
        let active = shuffle ? playback.shuffleMode != .off : playback.repeatMode != .off
        let symbol = shuffle ? "shuffle" : playback.repeatMode == .one ? "repeat.1" : "repeat"
        Button {
            if shuffle { playback.cycleShuffleMode() } else { playback.cycleRepeatMode() }
        } label: {
            Group {
                if showTitle {
                    PlayerControlLabel(title: shuffle ? "Aleatorio" : "Repetir", symbol: symbol)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
            }
            .overlay(alignment: .bottom) {
                if active {
                    Circle()
                        .fill(colors.accentText)
                        .frame(width: 4.5, height: 4.5)
                        .padding(.bottom, 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if shuffle && playback.shuffleMode == .smart {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .padding(2)
                }
            }
            .foregroundStyle(active ? colors.accentText : colors.text)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(shuffle ? "Reproducción aleatoria" : "Repetir en reproductor ampliado")
        .accessibilityValue(shuffle ? playback.shuffleMode.playerValue : playback.repeatMode.playerValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct PlayerTransportButton: View {
    let size: CGFloat
    let isPlaying: Bool
    let isLoading: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var playerColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if playerColors.style == .clay {
                PlayCircleButton(
                    isPlaying: isPlaying,
                    size: size,
                    useClayPebble: true,
                    action: action
                )
            } else {
                Button {
                    action()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(playerColors.scrim)
                        .offset(x: isPlaying ? 0 : 1.5)
                        .frame(width: size, height: size)
                        .background(Circle().fill(playerColors.overlay))
                        .contentShape(Circle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(isPlaying ? "Pausar" : "Reproducir")
            }
        }
        // The ring can extend beyond the button without affecting transport layout or taps.
        .background {
            if isLoading && !reduceMotion {
                PlayerLoadingRing(color: playerColors.overlay, diameter: size + 8)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityValue(isLoading ? "Cargando" : "")
    }
}

private struct PlayerLoadingRing: View {
    let color: Color
    let diameter: CGFloat

    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
            .accessibilityHidden(true)
    }
}

private struct ShareURLItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct PlayerShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
