import SwiftUI
import UIKit

/// Fullscreen Big Picture playback stage supporting Classic and Scenes (kinetic lyrics) styles,
/// portrait and landscape orientations, auto-hiding controls, motion artwork, gestures,
/// and integration hooks for screenshot fixtures and Phase 7 music video playback.
struct BigPictureView: View {
    let onOpenDetail: (DetailModel.Target) -> Void
    var onDismiss: (() -> Void)? = nil
    /// Optional style override for screenshot fixtures or deep links; defaults to `@AppStorage("openfy.bigPictureStyle")`.
    var initialStyle: BigPictureStyle? = nil
    /// Optional synced lyrics fallback used only when `LyricsModel` has not loaded synced lines (e.g., offline screenshot fixtures).
    var fixtureLyrics: [LyricsLine]? = nil
    /// Initial auto-hide state (defaults to `false`, controls visible).
    var initialIdle: Bool = false
    /// When `true` (default), manages `allowsMediaRotation` directly. Pass `false` when hosted by `PlayerView`.
    var managesOrientation: Bool = true
    /// Reports modal overlay presentation state so hosts that own orientation can coordinate rotation locks.
    var onOverlayChange: ((Bool) -> Void)? = nil
    /// Landscape video opened by rotating the regular player.
    var inlineVideo = false
    @EnvironmentObject private var musicVideo: MusicVideoPlayer
    private var isVideoMode: Bool { musicVideo.stage != .song && playback.current?.source == "youtube" }

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var lyrics: LyricsModel
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var search: SearchModel
    @EnvironmentObject private var mixSettings: MixSettings
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    @AppStorage("openfy.bigPictureStyle") private var storedStyleRaw = BigPictureStyle.classic.rawValue
    @AppStorage("openfy.ambientMotion") private var ambientMotion = true
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true

    @State private var activeStyleOverride: BigPictureStyle?
    @State private var isIdle = false
    @State private var activityToken = 0
    @State private var dragDismissOffset: CGFloat = 0
    @State private var artworkSwipeOffset: CGFloat = 0

    // Live high-frequency position anchor (matching LyricsView.swift for 30 FPS word sync over 2 Hz player ticks).
    @State private var anchorPosition: Double = 0
    @State private var anchorDate: Date = Date()

    // Cached kinetic precomputations & cover tint for Scenes style.
    @State private var cachedKineticTrackId: String = ""
    @State private var cachedKineticLines: [LyricsLine] = []
    @State private var cachedKineticWords: [KineticWord] = []
    @State private var cachedSections: [SceneSection] = [SceneSection(index: 0, start: 0, scene: .aurora)]
    @State private var sampledCoverTint: SceneRgb?
    @State private var scenesRuntime = ScenesShaderRuntime()
    @State private var studioFailed = false
    @State private var editingScenes = false
    private var usesStudio: Bool { isScenes && !studioFailed && !isVideoMode }

    // Modal overlays & sheets.
    @State private var showQueueSheet = false
    @State private var videoQueueToggle = 0
    @State private var videoQueueRevealed = false
    @State private var showOptionsMenu = false
    @State private var menuPage: MenuPage = .main
    @State private var pendingSheetAction: PendingSheetAction?
    @State private var downloadRemoval: String?
    @State private var playlistTarget: SongActionTarget?
    @State private var shareTarget: BigPictureShareItem?
    @State private var showEqualizer = false
    @State private var actionError: String?
    @State private var favoriteChanges = 0

    private static let idleHideDelaySeconds: Double = 4.0
    private static let nextCardPreviewSeconds: Double = 10.0

    private enum MenuPage: Equatable {
        case main
        case sleepTimer
        case artists
    }

    private enum PendingSheetAction {
        case addToPlaylist(SongActionTarget)
        case removeDownload(String)
        case equalizer
        case share(URL)
        case airPlay
        case navigate(DetailModel.Target)
    }

    /// Always-dark semantic palette for the fullscreen ambient stage across all four themes and light/dark modes.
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

    private var activeStyle: BigPictureStyle {
        activeStyleOverride ?? KineticLyrics.bigPictureStyle(storedStyleRaw)
    }

    private var isScenes: Bool {
        activeStyle == .scenes
    }

    private var allowMotion: Bool {
        !reduceMotion && interfaceAnimations
    }

    private var hasPresentedOverlay: Bool {
        editingScenes || showQueueSheet || showOptionsMenu || playlistTarget != nil || shareTarget != nil || showEqualizer
            || downloadRemoval != nil
    }

    private var effectiveIdle: Bool {
        guard !hasPresentedOverlay, !UIAccessibility.isVoiceOverRunning else { return false }
        if isVideoMode {
            return MusicVideoSync.controlsHidden(overlay: true, idle: isIdle,
                                                 playing: playback.status == .playing, queueOpen: videoQueueRevealed)
        }
        return isIdle
    }

    /// Real synced lyrics from `LyricsModel`, falling back to `fixtureLyrics` only when explicitly injected.
    private var resolvedSyncedLines: [LyricsLine]? {
        if case let .loaded(result) = lyrics.state, result.status == .synced, !result.lines.isEmpty {
            return result.lines
        }
        if let fixtureLyrics, !fixtureLyrics.isEmpty {
            return fixtureLyrics
        }
        return nil
    }

    private var hasRealSyncedLyrics: Bool {
        if case let .loaded(result) = lyrics.state, result.status == .synced, !result.lines.isEmpty {
            return true
        }
        return false
    }

    private var isLyricsLoading: Bool {
        if case .loading = lyrics.state, fixtureLyrics == nil {
            return true
        }
        return false
    }

    private var idleTaskKey: String {
        "\(activityToken)-\(hasPresentedOverlay)-\(scenePhase == .active)-\(isIdle)-\(isVideoMode)-\(isVideoMode && playback.status == .playing)"
    }

    var body: some View {
        Group {
            if managesOrientation {
                stageRoot
                    .allowsMediaRotation(!hasPresentedOverlay)
            } else {
                stageRoot
            }
        }
        .statusBarHidden(true)
        .noticeOverlay(edge: .top, inset: 64, failures: true)
        .confirmsDownloadRemoval($downloadRemoval)
        .persistentSystemOverlays(effectiveIdle ? .hidden : .automatic)
        .onAppear {
            if let initialStyle {
                activeStyleOverride = initialStyle
            }
            isIdle = initialIdle && !ScreenshotFixtures.active && !UIAccessibility.isVoiceOverRunning
            syncClockAnchor(position: playback.position)
            rebuildKineticCacheIfNeeded()
            updateScreenAwake()
            onOverlayChange?(hasPresentedOverlay)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            onOverlayChange?(false)
        }
        .onChange(of: musicVideo.presentationID) { _, _ in
            bumpControlsActivity()
        }
        .onChange(of: videoQueueRevealed) { _, _ in bumpControlsActivity() }
        .onChange(of: hasPresentedOverlay) { _, presented in
            onOverlayChange?(presented)
            if presented {
                isIdle = false
            } else {
                bumpControlsActivity()
            }
        }
        .onChange(of: playback.position) { _, newPosition in
            syncClockAnchor(position: newPosition)
        }
        .onChange(of: playback.status) { _, _ in
            if isVideoMode { editingScenes = false; bumpControlsActivity() }
            syncClockAnchor(position: playback.position)
            updateScreenAwake()
        }
        .onChange(of: scenePhase) { _, _ in
            updateScreenAwake()
        }
        .onChange(of: playback.current?.songId) { _, _ in
            syncClockAnchor(position: playback.position)
            rebuildKineticCacheIfNeeded()
        }
        .onChange(of: lyrics.state) { _, _ in
            rebuildKineticCacheIfNeeded()
        }
        .task(id: playback.current?.artwork ?? "") {
            let source = playback.current?.artwork
            if usesStudio { return }
            if let cached = ScenesTintCache.shared.cached(for: source) {
                sampledCoverTint = cached
                return
            }
            sampledCoverTint = nil
            let tint = await ScenesTintCache.shared.load(source: source)
            guard !Task.isCancelled else { return }
            sampledCoverTint = tint
        }
        .task(id: idleTaskKey) {
            guard !ScreenshotFixtures.active, !isIdle,
                  !hasPresentedOverlay,
                  scenePhase == .active,
                  !UIAccessibility.isVoiceOverRunning else { return }
            do {
                if isVideoMode {
                    guard playback.status == .playing, !videoQueueRevealed else { return }
                    try await Task.sleep(for: .milliseconds(MusicVideoSync.hideControlsMs))
                } else {
                    try await Task.sleep(for: .seconds(Self.idleHideDelaySeconds))
                }
            } catch {
                return
            }
            guard !Task.isCancelled, !hasPresentedOverlay, !UIAccessibility.isVoiceOverRunning else { return }
            if allowMotion {
                withAnimation(.easeInOut(duration: 0.30)) {
                    isIdle = true
                }
            } else {
                isIdle = true
            }
        }
        .sheet(isPresented: $showQueueSheet) {
            if let track = playback.current {
                let context = playback.queueContext ?? track.album ?? (track.artistLine.isEmpty ? track.title : track.artistLine)
                NavigationStack {
                    QueueView(
                        context: context,
                        sheetColors: colors,
                        onOpenCurrentOptions: {
                            showQueueSheet = false
                            openOptionsMenu()
                        }
                    )
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .background(playerColors.bg.ignoresSafeArea())
                    .navigationTitle("Cola")
                    .background(NavigationTitleFont().frame(width: 0, height: 0))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { showQueueSheet = false }
                        }
                    }
                }
                .confirmsDownloadRemoval()
                .environment(\.openfyColors, playerColors)
                .tint(playerColors.accentText)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(colors.radii.shell)
            }
        }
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
            BigPictureShareSheet(items: [item.url])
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
    }

    // MARK: - Root Stage

    @ViewBuilder
    private var stageRoot: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let isLandscape = size.width > size.height
            let idle = effectiveIdle

            if isVideoMode, let track = playback.current {
                GeometryReader { screen in
                    MusicVideoScroll(size: screen.size, insets: proxy.safeAreaInsets,
                                     toggle: videoQueueToggle, revealed: $videoQueueRevealed) {
                        fullscreenVideo(track, landscape: isLandscape, idle: idle, insets: proxy.safeAreaInsets)
                            .frame(width: screen.size.width, height: screen.size.height)
                    }
                }
                .ignoresSafeArea()
            } else if let track = playback.current {
                let target = actionTarget(track)
                let lines = resolvedSyncedLines
                let hasSynced = lines != nil
                let playingNow = playback.status == .playing
                let scenesAnimating = playingNow && ambientMotion && !reduceMotion && scenePhase == .active
                let scenesReducedWords = reduceMotion || !ambientMotion || !interfaceAnimations

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !(isScenes && !usesStudio && playingNow && hasSynced))) { timeline in
                    let livePos = livePosition(at: timeline.date)
                    let currentSection = KineticLyrics.sceneAt(sections: cachedSections, position: livePos)
                    let scenesPalette = ScenesPaletteEngine.resolve(scene: currentSection.scene, cover: sampledCoverTint)
                    let currentStack: KineticStack = (isScenes && !usesStudio && hasSynced)
                        ? KineticLyrics.kineticStack(words: cachedKineticWords, position: livePos)
                        : KineticStack(prev: nil, current: nil, next: nil, progress: 0)
                    let fullLine: String? = {
                        guard let currentWord = currentStack.current,
                              cachedKineticLines.indices.contains(currentWord.line) else { return nil }
                        let trimmed = cachedKineticLines[currentWord.line].text.trimmingCharacters(in: .whitespacesAndNewlines)
                        return trimmed.isEmpty ? nil : trimmed
                    }()

                    ZStack {
                        if usesStudio {
                            SceneStudio(lines: lines, favorite: library.favoriteIds.contains(track.songId),
                                        idle: idle, editing: editingScenes, insets: proxy.safeAreaInsets,
                                        onMenu: { editingScenes = $0; bumpControlsActivity() },
                                        onActivity: { if !isIdle { bumpControlsActivity() } },
                                        onTap: toggleIdleControls,
                                        onFavorite: { bumpControlsActivity(); toggleFavorite(target) },
                                        onFailure: { editingScenes = false; studioFailed = true })
                                .ignoresSafeArea()
                                .simultaneousGesture(dismissDragGesture)
                        } else {
                            backgroundLayer(
                                track: track, hasSynced: hasSynced, currentSection: currentSection,
                                palette: scenesPalette, scenesAnimating: scenesAnimating
                            )
                            .ignoresSafeArea()
                            .onTapGesture { toggleIdleControls() }
                            .gesture(dismissDragGesture)
                        }

                        if isScenes && !idle && !usesStudio {
                            VStack(spacing: 0) {
                                LinearGradient(
                                    colors: [.black.opacity(0.88), .black.opacity(0.72), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: isLandscape ? 100 : 150)
                                Spacer(minLength: 0)
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.80), .black.opacity(0.92)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: isLandscape ? 180 : 240)
                            }
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .transition(allowMotion ? .opacity : .identity)
                        }

                        VStack(spacing: 0) {
                            topBar(idle: idle)
                                .frame(height: 52)
                                .padding(.horizontal, isLandscape ? OpenfyLayout.gutter : Theme.Spacing.md)
                                .padding(.top, isLandscape ? 4 : 6)
                                .simultaneousGesture(dismissDragGesture)

                            mainStage(
                                track: track,
                                target: target,
                                lines: lines,
                                stack: currentStack,
                                fullLine: fullLine,
                                palette: scenesPalette,
                                livePos: livePos,
                                isLandscape: isLandscape,
                                idle: idle,
                                scenesReducedWords: scenesReducedWords,
                                size: size
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            bottomDock(
                                track: track,
                                idle: idle,
                                isLandscape: isLandscape,
                                hasScenesLyrics: isScenes && hasSynced
                            )
                        }
                        .padding(.bottom, isLandscape ? 6 : 12)
                        .opacity(editingScenes ? 0 : 1)
                        .allowsHitTesting(!editingScenes)
                        .accessibilityHidden(editingScenes)

                        if !editingScenes, let nextItem = previewNextItem(livePos: livePos) {
                            VStack {
                                Spacer(minLength: 0)
                                HStack {
                                    Spacer(minLength: 0)
                                    BigPictureNextCard(
                                        track: nextItem.track,
                                        remainingSeconds: max(0, playback.duration - livePos),
                                        isPlaying: playback.isPlaying,
                                        isLoading: playback.status == .loading
                                    ) {
                                        bumpControlsActivity()
                                        playback.next()
                                    }
                                    .transition(allowMotion ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
                                }
                            }
                            .padding(.trailing, OpenfyLayout.gutter)
                            .padding(.bottom, idle ? 16 : (isLandscape ? 104 : 132))
                            .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
                        }
                    }
                    .offset(y: dragDismissOffset)
                    .foregroundStyle(playerColors.text)
                    .environment(\.openfyColors, playerColors)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("openfy.bigPicture")
                }
            } else {
                emptyStage
                    .environment(\.openfyColors, playerColors)
            }
        }
    }

    private func fullscreenVideo(_ track: Track, landscape: Bool, idle: Bool, insets: EdgeInsets) -> some View {
        ZStack {
            MusicVideoStage(captionInset: idle ? 24 : (landscape ? 134 : 164))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { toggleIdleControls() }
                .simultaneousGesture(dismissDragGesture)

            if !idle {
                VStack(spacing: 0) {
                    topBar(idle: false, videoLandscape: landscape)
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .padding(.top, 6 + insets.top)
                        .padding(.bottom, 28)
                        .background {
                            LinearGradient(colors: [.black.opacity(0.88), .clear], startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea()
                        }
                    Spacer(minLength: 0)
                    Group {
                        if landscape {
                            videoTransport(track)
                        } else {
                            bottomDock(track: track, idle: false, isLandscape: false, hasScenesLyrics: false)
                        }
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 8 + insets.bottom)
                    .background {
                        LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea()
                    }
                }
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .transition(allowMotion ? .opacity : .identity)
            }
        }
        .offset(y: dragDismissOffset)
        .foregroundStyle(playerColors.text)
        .environment(\.openfyColors, playerColors)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.bigPicture")
    }

    private var emptyStage: some View {
        ZStack {
            playerColors.scrim.ignoresSafeArea()
            VStack(spacing: Theme.Spacing.md) {
                Text("No hay ninguna canción en reproducción")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(playerColors.text)
                Button("Salir de Big Picture") {
                    closeBigPicture()
                }
                .buttonStyle(AccentPillButtonStyle())
            }
            .padding(OpenfyLayout.gutter)
        }
    }

    // MARK: - Background Layer

    @ViewBuilder
    private func backgroundLayer(
        track: Track,
        hasSynced: Bool,
        currentSection: SceneSection,
        palette: ScenesPalette,
        scenesAnimating: Bool
    ) -> some View {
        if isScenes {
            BigPictureScenesBackground(
                artwork: track.artwork,
                scene: currentSection.scene,
                palette: palette,
                hasWords: hasSynced,
                isPlaying: playback.isPlaying,
                animating: scenesAnimating,
                trackId: track.songId,
                runtime: scenesRuntime
            )
        } else {
            AmbientBackground(
                artwork: track.artwork,
                isPlaying: playback.isPlaying,
                lyrics: hasSynced
            )
        }
    }

    // MARK: - Top Bar

    private func topBar(idle: Bool, videoLandscape: Bool = false) -> some View {
        ZStack {
            if !idle {
                HStack(spacing: Theme.Spacing.xs) {
                    Button {
                        closeBigPicture()
                    } label: {
                        Image(systemName: inlineVideo ? "chevron.down" : "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(playerColors.text)
                            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .accessibilityLabel(inlineVideo ? "Cerrar reproductor" : "Salir de Big Picture")
                    .accessibilityIdentifier("openfy.bigPicture.exit")

                    if isVideoMode, let track = playback.current {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).openfyFont(.titleSmall)
                            Text(track.artistLine).openfyFont(.bodySmall).foregroundStyle(.white.opacity(0.8))
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if playback.current?.source == "youtube" || musicVideo.isEnabled {
                        MusicVideoToggle(compact: (isVideoMode && !videoLandscape) || usesStudio)
                            .onChange(of: musicVideo.isEnabled) { _, _ in bumpControlsActivity() }
                    }
                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        if !isVideoMode {
                            if usesStudio {
                                Button {
                                    bumpControlsActivity()
                                    editingScenes = true
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                        .contentShape(Circle())
                                }
                                .accessibilityLabel("Elegir escena")
                                .accessibilityIdentifier("openfy.bigPicture.scenePicker")
                            }
                            styleToggleButton
                        } else if !videoLandscape {
                            VideoCaptionsButton()
                                .simultaneousGesture(TapGesture().onEnded { bumpControlsActivity() })
                        }

                        if !videoLandscape { queueButton }

                        Button {
                            bumpControlsActivity()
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
                        .accessibilityIdentifier("openfy.bigPicture.options")
                    }
                }
                .transition(allowMotion ? .opacity.combined(with: .move(edge: .top)) : .identity)
            }
        }
        .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
    }

    private var queueButton: some View {
        Button {
            bumpControlsActivity()
            if isVideoMode { videoQueueToggle += 1 }
            else { showQueueSheet = true }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(videoQueueRevealed ? playerColors.accentText : playerColors.text)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(videoQueueRevealed ? Text("Cerrar cola") : Text("Cola de reproducción"))
        .accessibilityIdentifier("openfy.bigPicture.queue")
    }

    private func videoTransport(_ track: Track) -> some View {
        let favorite = library.favoriteIds.contains(track.songId)
        return VStack(spacing: 0) {
            WavyProgress(position: playback.position, duration: playback.duration, isPlaying: playback.isPlaying,
                         compact: true, showTimestamps: false) { seconds in
                bumpControlsActivity()
                playback.seek(to: seconds)
            }
            .id(track.songId)
            HStack(spacing: 2) {
                Button { playback.previous() } label: {
                    Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Anterior")
                Button { playback.togglePlayPause() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(playback.isPlaying ? Text("Pausar") : Text("Reproducir"))
                Button { playback.next() } label: {
                    Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Siguiente")
                .disabled(!playback.hasNext)
                Text("\(Theme.TimeFormat.mmss(playback.position)) / \(Theme.TimeFormat.mmss(playback.duration))")
                    .openfyFont(.labelSmall, monospacedDigits: true)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button { videoQueueToggle += 1 } label: {
                    Image(systemName: videoQueueRevealed ? "chevron.down" : "chevron.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(videoQueueRevealed ? Text("Cerrar cola") : Text("A continuación"))
                Spacer(minLength: 0)
                PlayerModeButton(shuffle: false)
                VideoCaptionsButton()
                queueButton
                Button { toggleFavorite(actionTarget(track)) } label: {
                    Image(systemName: favorite ? "heart.fill" : "heart")
                        .foregroundStyle(favorite ? playerColors.accentText : playerColors.text)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(favorite ? Text("Quitar de favoritas") : Text("Añadir a favoritas"))
                Button {
                    if inlineVideo { OrientationLock.setVideoFullscreen(false) }
                    else { closeBigPicture() }
                } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Salir de pantalla completa")
                .accessibilityIdentifier("openfy.video.exitFullscreen")
            }
            .font(.system(size: 19, weight: .semibold))
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { bumpControlsActivity() })
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private var styleToggleButton: some View {
        Button {
            bumpControlsActivity()
            toggleBigPictureStyle()
        } label: {
            ZStack {
                Circle()
                    .fill(isScenes ? playerColors.accent.opacity(0.20) : .clear)
                    .overlay(
                        Circle()
                            .strokeBorder(isScenes ? playerColors.accentText : .clear, lineWidth: 1)
                    )
                    .frame(width: 36, height: 36)

                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isScenes ? playerColors.accentText : playerColors.text)
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("Cambiar estilo de Big Picture")
        .accessibilityValue(activeStyle.displayName)
        .accessibilityAddTraits(isScenes ? .isSelected : [])
        .accessibilityIdentifier("openfy.bigPicture.style")
    }

    // MARK: - Main Stage

    @ViewBuilder
    private func mainStage(
        track: Track,
        target: SongActionTarget,
        lines: [LyricsLine]?,
        stack: KineticStack,
        fullLine: String?,
        palette: ScenesPalette,
        livePos: Double,
        isLandscape: Bool,
        idle: Bool,
        scenesReducedWords: Bool,
        size: CGSize
    ) -> some View {
        if usesStudio, lines != nil || isLyricsLoading {
            Spacer(minLength: 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isScenes, (lines != nil || isLyricsLoading) {
            // Scenes style with synced lyrics (or while lyrics are resolving): kinetic stack + compact song block.
            VStack(spacing: 6) {
                if lines != nil {
                    BigPictureScenesStack(
                        stack: stack,
                        fullLine: fullLine,
                        palette: palette,
                        isLandscape: isLandscape,
                        reducedWords: scenesReducedWords,
                        runtime: scenesRuntime
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleIdleControls() }
                } else {
                    Spacer(minLength: 0)
                }

                ScenesCompactSongBlock(
                    track: track,
                    isFavorite: library.favoriteIds.contains(track.songId),
                    position: livePos,
                    duration: playback.duration,
                    isIdle: idle,
                    reducedMotion: !allowMotion,
                    onOpenArtist: target.artistTarget.map { artist in
                        {
                            bumpControlsActivity()
                            onOpenDetail(artist)
                        }
                    },
                    onToggleFavorite: {
                        bumpControlsActivity()
                        toggleFavorite(target)
                    }
                )
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, idle ? 4 : 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .simultaneousGesture(dismissDragGesture)
        } else if !isScenes, let lines {
            // Classic style with synced lyrics.
            classicWithLyricsStage(
                track: track,
                target: target,
                lines: lines,
                livePos: livePos,
                isLandscape: isLandscape,
                idle: idle,
                size: size
            )
        } else {
            // No synced lyrics (both Classic and Scenes): centered cover + metadata (+ idle mini progress).
            coverOnlyStage(
                track: track,
                target: target,
                livePos: livePos,
                isLandscape: isLandscape,
                idle: idle,
                overScenesBackdrop: isScenes,
                size: size
            )
        }
    }

    @ViewBuilder
    private func classicWithLyricsStage(
        track: Track,
        target: SongActionTarget,
        lines: [LyricsLine],
        livePos: Double,
        isLandscape: Bool,
        idle: Bool,
        size: CGSize
    ) -> some View {
        if isLandscape {
            HStack(alignment: .center, spacing: 24) {
                VStack(spacing: 6) {
                    GeometryReader { artworkSpace in
                        let side = max(0, min(290, min(artworkSpace.size.height, min(artworkSpace.size.width, size.width * 0.34))))
                        bigPictureArtwork(track: track, side: side, idle: idle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    compactMetadata(track: track, target: target)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    if idle {
                        BigPictureMiniProgress(position: livePos, duration: playback.duration)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                            .transition(allowMotion ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
                    }
                }
                .frame(maxWidth: 300, maxHeight: .infinity)
                .simultaneousGesture(dismissDragGesture)

                classicLyricsPane(lines: lines, livePos: livePos)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, OpenfyLayout.gutter)
            .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
        } else {
            VStack(spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    bigPictureArtwork(track: track, side: 64, idle: false, enableTrackSwipe: false)
                    compactMetadata(track: track, target: target)
                }
                .padding(.horizontal, OpenfyLayout.gutter)

                classicLyricsPane(lines: lines, livePos: livePos)
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if idle {
                    BigPictureMiniProgress(position: livePos, duration: playback.duration)
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .padding(.bottom, 4)
                        .transition(allowMotion ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
                }
            }
            .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
        }
    }

    @ViewBuilder
    private func classicLyricsPane(lines: [LyricsLine], livePos: Double) -> some View {
        Group {
            if hasRealSyncedLyrics {
                LyricsView(embedded: true)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            bumpControlsActivity()
                        }
                    )
            } else {
                BigPictureFixtureLyricsList(
                    lines: lines,
                    currentTime: livePos,
                    reduceMotion: !allowMotion,
                    onSelectLine: { time in
                        bumpControlsActivity()
                        playback.seek(to: time)
                        syncClockAnchor(position: time)
                    }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.bigPicture.classic.lyrics")
    }

    private func coverOnlyStage(
        track: Track,
        target: SongActionTarget,
        livePos: Double,
        isLandscape: Bool,
        idle: Bool,
        overScenesBackdrop: Bool,
        size: CGSize
    ) -> some View {
        let coverSide: CGFloat = isLandscape
            ? min(290, max(120, size.height * (idle ? 0.56 : 0.44)))
            : min(320, max(160, min(size.width * 0.78, size.height * (idle ? 0.48 : 0.40))))
        let metadataWidth: CGFloat = isLandscape ? min(320, size.width * 0.56) : coverSide

        return VStack(spacing: isLandscape ? 14 : 20) {
            Spacer(minLength: 0)

            bigPictureArtwork(track: track, side: coverSide, idle: idle)

            VStack(spacing: 8) {
                compactMetadata(track: track, target: target)
                if idle {
                    BigPictureMiniProgress(position: livePos, duration: playback.duration)
                        .transition(allowMotion ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
                }
            }
            .frame(maxWidth: metadataWidth)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if overScenesBackdrop {
                // Keep centered cover metadata legible over bright contour/aurora highlights.
                RadialGradient(
                    stops: [
                        .init(color: playerColors.scrim.opacity(0.68), location: 0.0),
                        .init(color: playerColors.scrim.opacity(0.42), location: 0.55),
                        .init(color: .clear, location: 1.0),
                    ],
                    center: UnitPoint(x: 0.5, y: 0.60),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.55
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            toggleIdleControls()
        }
        .simultaneousGesture(dismissDragGesture)
        .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
    }

    private func bigPictureArtwork(
        track: Track,
        side: CGFloat,
        idle: Bool,
        enableTrackSwipe: Bool = true
    ) -> some View {
        let radius = side < 80 ? playerColors.radii.art : playerColors.radii.player
        let primaryArtist = track.artists.first ?? track.artistLine
        let isDownloaded = isTrackDownloaded(track)
        let scale: CGFloat = (idle && allowMotion) ? 1.06 : 1.0

        return ArtworkView(source: track.artwork, resolution: side < 80 ? .sized(side) : .large, cornerRadius: radius)
            .overlay {
                if !primaryArtist.isEmpty {
                    MotionArtworkOverlay(
                        artist: primaryArtist,
                        album: track.album,
                        isPlaying: playback.isPlaying,
                        isDownloaded: isDownloaded
                    )
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                }
            }
            .frame(width: side, height: side)
            .shadow(color: playerColors.scrim.opacity(0.40), radius: side < 80 ? 6 : 18, x: 0, y: side < 80 ? 3 : 8)
            .scaleEffect(scale)
            .offset(x: enableTrackSwipe ? artworkSwipeOffset : 0)
            .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
            .accessibilityHidden(true)
            .onTapGesture {
                toggleIdleControls()
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 28)
                    .onChanged { drag in
                        guard enableTrackSwipe else { return }
                        if abs(drag.translation.width) > abs(drag.translation.height) * 1.3 {
                            artworkSwipeOffset = max(-72, min(72, drag.translation.width * 0.45))
                        }
                    }
                    .onEnded { drag in
                        guard enableTrackSwipe else { return }
                        let dx = drag.translation.width
                        let horizontal = abs(dx) > abs(drag.translation.height) * 1.3
                        if horizontal && dx < -64 && playback.hasNext {
                            bumpControlsActivity()
                            playback.next()
                        } else if horizontal && dx > 64 {
                            bumpControlsActivity()
                            playback.previous()
                        }
                        if allowMotion {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                artworkSwipeOffset = 0
                            }
                        } else {
                            artworkSwipeOffset = 0
                        }
                    }
            )
    }

    private func compactMetadata(track: Track, target: SongActionTarget) -> some View {
        let isFavorite = library.favoriteIds.contains(track.songId)
        return HStack(alignment: .center, spacing: Theme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .appFont(.init(size: typeSize.isAccessibilitySize ? 20 : 18, relativeTo: .headline, emphasis: .bold))
                    .foregroundStyle(playerColors.text)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)

                if !track.artistLine.isEmpty {
                    if let artist = target.artistTarget {
                        Button {
                            bumpControlsActivity()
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
                            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Ir al artista \(track.artistLine)")
                    } else {
                        Text(track.artistLine)
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(playerColors.text.opacity(0.80))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                bumpControlsActivity()
                toggleFavorite(target)
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(isFavorite ? playerColors.accentText : playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(isFavorite ? "Quitar de favoritas" : "Añadir a favoritas")
            .accessibilityAddTraits(isFavorite ? .isSelected : [])
            .sensoryFeedback(.selection, trigger: favoriteChanges)
        }
    }

    // MARK: - Bottom Transport Dock

    private func bottomDock(
        track: Track,
        idle: Bool,
        isLandscape: Bool,
        hasScenesLyrics: Bool
    ) -> some View {
        let dockHeight: CGFloat = {
            if !idle {
                if playerColors.style == .clay {
                    return isLandscape ? 116 : 128
                }
                return isLandscape ? 98 : 114
            }
            return hasScenesLyrics ? 8 : 16
        }()

        return ZStack {
            if !idle {
                VStack(spacing: isLandscape ? 2 : 6) {
                    WavyProgress(
                        position: playback.position,
                        duration: playback.duration,
                        isPlaying: playback.isPlaying,
                        compact: isLandscape,
                        onSeek: { seconds in
                            bumpControlsActivity()
                            playback.seek(to: seconds)
                            syncClockAnchor(position: seconds)
                        }
                    )
                    .id(track.songId)

                    transportRow(playButtonSize: isLandscape ? 50 : 58)
                        .frame(maxWidth: 500)
                }
                .frame(maxWidth: isVideoMode ? .infinity : 500)
                .padding(.horizontal, OpenfyLayout.gutter)
                .transition(allowMotion ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: isVideoMode ? nil : dockHeight)
        .clipped()
        .animation(allowMotion ? .easeInOut(duration: 0.28) : nil, value: idle)
    }

    private func transportRow(playButtonSize: CGFloat) -> some View {
        HStack(spacing: 0) {
            PlayerModeButton(shuffle: true)
                .simultaneousGesture(TapGesture().onEnded { bumpControlsActivity() })

            Spacer(minLength: 0)

            Button {
                bumpControlsActivity()
                playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(playerColors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel("Anterior")

            Spacer(minLength: 0)

            primaryPlayPauseButton(size: playButtonSize)

            Spacer(minLength: 0)

            Button {
                bumpControlsActivity()
                playback.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .semibold))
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
                .simultaneousGesture(TapGesture().onEnded { bumpControlsActivity() })
        }
    }

    @ViewBuilder
    private func primaryPlayPauseButton(size: CGFloat) -> some View {
        if playerColors.style == .clay {
            PlayCircleButton(
                isPlaying: playback.isPlaying,
                size: size,
                useClayPebble: true
            ) {
                bumpControlsActivity()
                playback.togglePlayPause()
            }
        } else {
            Button {
                bumpControlsActivity()
                playback.togglePlayPause()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(playerColors.scrim)
                    .offset(x: playback.isPlaying ? 0 : 1.5)
                    .frame(width: size, height: size)
                    .background(Circle().fill(playerColors.overlay))
                    .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(playback.isPlaying ? "Pausar" : "Reproducir")
        }
    }

    // MARK: - Gestures & Controls Visibility

    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 28)
            .onChanged { drag in
                guard !hasPresentedOverlay, !videoQueueRevealed else { return }
                if drag.translation.height > 0 && drag.translation.height > abs(drag.translation.width) * 1.4 {
                    dragDismissOffset = min(140, drag.translation.height * 0.60)
                }
            }
            .onEnded { drag in
                let shouldDismiss = !videoQueueRevealed && dragDismissOffset > 0 && drag.translation.height > 90
                    && drag.translation.height > abs(drag.translation.width) * 1.4
                if shouldDismiss {
                    dragDismissOffset = 0
                    closeBigPicture()
                } else if allowMotion {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        dragDismissOffset = 0
                    }
                } else {
                    dragDismissOffset = 0
                }
            }
    }

    private func toggleIdleControls() {
        guard !ScreenshotFixtures.active, !hasPresentedOverlay else { return }
        if isVideoMode && playback.status != .playing { return }
        if UIAccessibility.isVoiceOverRunning {
            isIdle = false
            return
        }
        if isIdle {
            if allowMotion {
                withAnimation(.easeInOut(duration: 0.28)) {
                    isIdle = false
                }
            } else {
                isIdle = false
            }
            activityToken += 1
        } else {
            if allowMotion {
                withAnimation(.easeInOut(duration: 0.28)) {
                    isIdle = true
                }
            } else {
                isIdle = true
            }
        }
    }

    private func bumpControlsActivity() {
        if isIdle {
            if allowMotion {
                withAnimation(.easeInOut(duration: 0.24)) {
                    isIdle = false
                }
            } else {
                isIdle = false
            }
        }
        activityToken += 1
    }

    private func toggleBigPictureStyle() {
        let next: BigPictureStyle = isScenes ? .classic : .scenes
        studioFailed = false
        editingScenes = false
        activeStyleOverride = next
        storedStyleRaw = next.rawValue
        rebuildKineticCacheIfNeeded()
    }

    private func closeBigPicture() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    // MARK: - Kinetic Cache, Live Clock & Up Next Preview

    private func syncClockAnchor(position: Double) {
        anchorPosition = position
        anchorDate = Date()
        scenesRuntime.syncAnchor(position: position, isPlaying: playback.status == .playing)
    }

    private func livePosition(at date: Date) -> Double {
        guard playback.status == .playing else {
            return playback.position
        }
        let elapsed = max(0, min(date.timeIntervalSince(anchorDate), 0.75))
        return anchorPosition + elapsed
    }

    private func rebuildKineticCacheIfNeeded() {
        let trackId = playback.current?.songId ?? ""
        let lines = resolvedSyncedLines ?? []
        if trackId == cachedKineticTrackId && lines == cachedKineticLines {
            return
        }
        cachedKineticTrackId = trackId
        cachedKineticLines = lines
        let words = lines.isEmpty ? [] : KineticLyrics.kineticWords(lines: lines, trackId: trackId)
        cachedKineticWords = words
        cachedSections = KineticLyrics.sceneSections(words: words, trackId: trackId)
        scenesRuntime.words = words
    }

    private func previewNextItem(livePos: Double) -> QueueItem? {
        guard !playback.isTransitionActive,
              playback.duration > Self.nextCardPreviewSeconds,
              playback.status == .playing || playback.status == .loading || playback.status == .paused,
              let next = playback.upcoming.first else {
            return nil
        }
        let remaining = playback.duration - livePos
        guard remaining >= 0 && remaining <= Self.nextCardPreviewSeconds else { return nil }
        return next
    }

    @MainActor
    private func updateScreenAwake() {
        let keepAwake = scenePhase == .active && playback.isPlaying && !ScreenshotFixtures.active
        UIApplication.shared.isIdleTimerDisabled = keepAwake
    }

    private func isTrackDownloaded(_ track: Track) -> Bool {
        track.isLocal
            || library.songsById[track.songId]?.offlineReady == true
            || library.downloads[track.songId]?.downloadState == .ready
    }

    // MARK: - Song Options Sheet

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
                },
            ]
        case .queued, .downloading:
            return [
                OpenfySheetMenuItem(id: "pause-download", title: "Pausar descarga", systemImage: "pause.circle") {
                    downloads.pause(target.songId)
                },
                removeDownloadItem(target, state: state),
            ]
        case .paused:
            return [
                OpenfySheetMenuItem(id: "resume-download", title: "Reanudar descarga", systemImage: "play.circle") {
                    downloads.resume(target.songId)
                },
                removeDownloadItem(target, state: state),
            ]
        case .verifying, .ready:
            return [
                removeDownloadItem(target, state: state),
            ]
        case .error:
            return [
                OpenfySheetMenuItem(id: "retry-download", title: "Reintentar descarga", systemImage: "arrow.clockwise") {
                    downloads.retry(target.songId)
                },
                removeDownloadItem(target, state: state),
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
            },
        ]

        for minutes in [5, 15, 30, 45, 60] {
            items.append(
                OpenfySheetMenuItem(
                    id: "timer-\(minutes)",
                    title: "\(minutes) min",
                    systemImage: "clock"
                ) {
                    playback.setSleepTimer(minutes: minutes)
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
            },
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
        case .equalizer:
            showEqualizer = true
        case let .share(url):
            shareTarget = BigPictureShareItem(url: url)
        case .airPlay:
            AirPlayRoutePicker.present()
        case let .navigate(destination):
            onOpenDetail(destination)
        }
    }

    // MARK: - Track Action Helpers

    static func localActionTarget(_ track: Track) -> SongActionTarget? {
        guard track.isLocal else { return nil }
        return .record(SongRecord(
            id: track.songId, title: track.title, artist: track.artistLine, album: track.album,
            artwork: track.artwork, source: track.source, path: track.localPath
        ))
    }

    private func actionTarget(_ track: Track) -> SongActionTarget {
        if let record = library.songsById[track.songId] { return .record(record) }
        if let local = Self.localActionTarget(track) { return local }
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
        case let .youtube(song): downloads.enqueue(song)
        case let .record(record): downloads.enqueue(songId: record.id)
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

// MARK: - Supporting Views

private struct BigPictureNextCard: View {
    let track: Track
    let remainingSeconds: Double
    let isPlaying: Bool
    let isLoading: Bool
    let onTap: () -> Void

    @Environment(\.openfyColors) private var colors

    private var countdownText: String {
        let secs = Int(ceil(max(0, remainingSeconds)))
        if isLoading || secs == 0 {
            return "Preparando reproducción…"
        }
        if !isPlaying {
            return "En pausa · \(secs) s"
        }
        return "Empieza en \(secs) s"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        Button(action: onTap) {
            HStack(spacing: Theme.Spacing.xs) {
                ArtworkView(source: track.artwork, resolution: .sized(44), cornerRadius: colors.radii.art)
                    .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 1) {
                    Text("A continuación")
                        .openfyFont(.labelSmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                    Text(track.title)
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                    if !track.artistLine.isEmpty {
                        Text(track.artistLine)
                            .openfyFont(.labelSmall)
                            .foregroundStyle(colors.text.opacity(0.74))
                            .lineLimit(1)
                    }
                    Text(countdownText)
                        .openfyFont(.labelSmall, monospacedDigits: true)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .frame(width: 212)
            .background(colors.scrim.opacity(0.74), in: shape)
            .overlay(shape.strokeBorder(colors.overlay.opacity(0.14), lineWidth: 0.75))
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("A continuación: \(track.title), \(track.artistLine). \(countdownText)")
        .accessibilityHint("Toca para reproducir ahora")
        .accessibilityIdentifier("openfy.bigPicture.nextCard")
    }
}

/// Synced lyrics list used in Classic Big Picture only when offline fixture lyrics are injected.
private struct BigPictureFixtureLyricsList: View {
    let lines: [LyricsLine]
    let currentTime: Double
    let reduceMotion: Bool
    let onSelectLine: (Double) -> Void

    @Environment(\.openfyColors) private var colors

    private var activeIndex: Int? {
        if let active = activeLyricsLine(lines: lines, time: currentTime) {
            return active
        }
        return lines.firstIndex { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        let isActive = activeIndex == index
                        let isPast = activeIndex.map { index < $0 } ?? false
                        if !trimmed.isEmpty {
                            Button {
                                onSelectLine(line.time)
                            } label: {
                                Text(line.text)
                                    .appFont(.init(size: 24, relativeTo: .title2, emphasis: .bold))
                                    .foregroundStyle(isActive ? colors.text : colors.text.opacity(isPast ? 0.70 : 0.76))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(index)
                            .accessibilityAddTraits(isActive ? .isSelected : [])
                        }
                    }
                }
                .padding(.vertical, Theme.Spacing.xl)
            }
            .onAppear {
                if let activeIndex {
                    proxy.scrollTo(activeIndex, anchor: UnitPoint(x: 0.5, y: 0.32))
                }
            }
            .onChange(of: activeIndex) { _, target in
                guard let target else { return }
                if reduceMotion {
                    proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.32))
                } else {
                    withAnimation(.easeInOut(duration: 0.28)) {
                        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.32))
                    }
                }
            }
        }
    }
}

private struct BigPictureShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct BigPictureShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
