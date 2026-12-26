import SwiftUI

/// Common Big Picture top bar and bottom dock shared by Classic and Scenes modes inside `BigPictureWindow`.
/// Resting state arrives via `visible` and `@Environment(\.bigPictureResting)`.
struct BigPictureDock: View {
    private let visible: Bool
    private let onClose: () -> Void
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    @ObservedObject private var mixSettings: MixSettings
    @ObservedObject private var library: LibraryRepository
    @ObservedObject private var downloads: DownloadManager
    @ObservedObject private var search: SearchModel
    @ObservedObject private var musicVideo: MusicVideoPlayer
    @ObservedObject private var lyrics: LyricsModel

    @Environment(\.openfyColors) private var colors
    @Environment(\.bigPictureResting) private var resting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.locale) private var locale
    @AppStorage("openfy.bigPictureStyle") private var storedStyleRaw = BigPictureStyle.classic.rawValue
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true

    @State private var showQueuePopover = false
    @State private var showScenesSheet = false
    @State private var showTransitions = false
    @State private var showEqualizer = false
    @State private var playlistTarget: SongActionTarget?
    @State private var deleteLocalTarget: SongActionTarget?
    @State private var downloadRemoval: String?
    @State private var notice: String?
    @State private var actionError: String?

    init(visible: Bool, onClose: @escaping () -> Void) {
        let mac = MacServices.shared
        self.visible = visible
        self.onClose = onClose
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        _mixSettings = ObservedObject(wrappedValue: mac.services.mixSettings)
        _library = ObservedObject(wrappedValue: mac.services.library)
        _downloads = ObservedObject(wrappedValue: mac.services.downloads)
        _search = ObservedObject(wrappedValue: mac.services.search)
        _musicVideo = ObservedObject(wrappedValue: mac.services.musicVideo)
        _lyrics = ObservedObject(wrappedValue: mac.services.lyrics)
    }

    init(
        visible: Bool,
        onClose: @escaping () -> Void,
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
        self.visible = visible
        self.onClose = onClose
        self.intent = intent
        self.link = link
        self.playback = playback
        _mixSettings = ObservedObject(wrappedValue: mixSettings)
        _library = ObservedObject(wrappedValue: library)
        _downloads = ObservedObject(wrappedValue: downloads)
        _search = ObservedObject(wrappedValue: search)
        _musicVideo = ObservedObject(wrappedValue: musicVideo)
        _lyrics = ObservedObject(wrappedValue: lyrics)
    }

    private var playerColors: OpenfyColors {
        PlayerThemeColors.resolve(from: colors)
    }

    private var isRemote: Bool { link.target != nil }

    private var activeStyle: BigPictureStyle {
        KineticLyrics.bigPictureStyle(storedStyleRaw)
    }

    private var showingVideo: Bool {
        !isRemote && musicVideo.stage != .song && playback.current?.source == "youtube"
    }

    private var hasModalOpen: Bool {
        showQueuePopover || showScenesSheet || showTransitions || showEqualizer
            || playlistTarget != nil || deleteLocalTarget != nil || downloadRemoval != nil
    }

    private var controlsShown: Bool {
        hasModalOpen || (visible && !resting)
    }

    private var allowMotion: Bool {
        !reduceMotion && interfaceAnimations
    }

    private var transitionDuration: Double {
        Double(ImmersiveLayout.BigPicture.compactMs) / 1000.0
    }

    var body: some View {
        let state = intent.state

        Color.clear
            .allowsHitTesting(false)
            .overlay(alignment: .top) {
                topChrome(state: state)
            }
            .overlay(alignment: .bottom) {
                bottomChrome(state: state)
            }
            .overlay(alignment: .top) {
                if let notice {
                    Text(verbatim: notice)
                        .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(playerColors.text)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.vertical, Theme.Spacing.xs)
                        .background(playerColors.surface.opacity(0.92), in: Capsule())
                        .padding(.top, 68)
                        .allowsHitTesting(false)
                        .transition(allowMotion ? .opacity : .identity)
                }
            }
            .foregroundStyle(playerColors.text)
            .environment(\.openfyColors, playerColors)
            .animation(allowMotion ? .easeInOut(duration: transitionDuration) : nil, value: controlsShown)
            .environmentObject(downloads)
            .confirmsDownloadRemoval($downloadRemoval)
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
            .alert(
                "No se pudo guardar",
                isPresented: Binding(
                    get: { actionError != nil },
                    set: { if !$0 { actionError = nil } }
                )
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(verbatim: actionError ?? "")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("openfy.bigPicture.dock")
    }

    // MARK: - Top Bar

    private func topChrome(state: RemoteState) -> some View {
        ZStack {
            HStack(spacing: Theme.Spacing.xs) {
                Button(action: onClose) {
                    Label("Salir de Big Picture (Esc)", systemImage: "arrow.down.right.and.arrow.up.left")
                        .openfyFont(.labelSmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(playerColors.text)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(playerColors.overlay.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(playerColors.overlay.opacity(0.18), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel("Salir de Big Picture")
                .accessibilityIdentifier("openfy.bigPicture.exit")

                PlayerVideoToggle(
                    intent: intent,
                    link: link,
                    musicVideo: musicVideo,
                    playback: playback,
                    accessibilityID: "openfy.bigPicture.top.videoToggle"
                )

                Spacer(minLength: 0)

                if let peer = link.target {
                    PlayerRemoteStatusPill(
                        peer: peer,
                        link: link,
                        showContinueButton: true,
                        bannerAccessibilityID: "openfy.bigPicture.top.remoteBanner",
                        continueAccessibilityID: "openfy.bigPicture.top.continueHere"
                    )
                    Spacer(minLength: 0)
                }

                HStack(spacing: Theme.Spacing.xs) {
                    if !isRemote && !showingVideo {
                        if activeStyle == .scenes {
                            Button {
                                showScenesSheet = true
                            } label: {
                                Label("Elegir escena", systemImage: "slider.horizontal.3")
                                    .openfyFont(.labelSmall)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(playerColors.text)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 32)
                                    .background(playerColors.overlay.opacity(0.12), in: Capsule())
                                    .overlay(Capsule().strokeBorder(playerColors.overlay.opacity(0.18), lineWidth: 1))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(OpenfyPressButtonStyle())
                            .accessibilityIdentifier("openfy.bigPicture.scenePicker")
                        }

                        styleTogglePill
                    }

                    PlayerSleepTimerControl(
                        playback: playback,
                        isRemote: isRemote,
                        accessibilityID: "openfy.bigPicture.sleepTimer"
                    ) { notice = $0 }

                    queueButton

                    PlayerOptionsMenu(
                        intent: intent,
                        link: link,
                        playback: playback,
                        library: library,
                        downloads: downloads,
                        search: search,
                        accessibilityID: "openfy.bigPicture.options",
                        onAddToPlaylist: { playlistTarget = $0 },
                        onDeleteLocal: { deleteLocalTarget = $0 },
                        onRemoveDownload: { downloadRemoval = $0 },
                        onOpenScenesEditor: { showScenesSheet = true },
                        onOpenTransitions: { showTransitions = true },
                        onOpenEqualizer: { showEqualizer = true },
                        onDismissPlayer: onClose,
                        onNotice: { notice = $0 }
                    )
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 16)
            .padding(.bottom, 18)
            .background {
                if !reduceTransparency {
                    LinearGradient(
                        colors: [playerColors.scrim.opacity(0.68), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
            }
            .opacity(controlsShown ? 1 : 0)
            .allowsHitTesting(controlsShown)
            .accessibilityHidden(!controlsShown)

            // Keep remote target name always visible even when controls rest.
            if !controlsShown, let peer = link.target {
                PlayerRemoteStatusPill(
                    peer: peer,
                    link: link,
                    showContinueButton: false,
                    bannerAccessibilityID: "openfy.bigPicture.resting.remoteBanner"
                )
                .padding(.top, 16)
                .allowsHitTesting(false)
            }
        }
    }

    private var styleTogglePill: some View {
        let isScenes = activeStyle == .scenes
        return Button {
            storedStyleRaw = isScenes ? BigPictureStyle.classic.rawValue : BigPictureStyle.scenes.rawValue
        } label: {
            Label("Cambiar estilo de Big Picture", systemImage: "sparkles")
                .openfyFont(.labelSmall)
                .fontWeight(.semibold)
                .foregroundStyle(isScenes ? playerColors.accentText : playerColors.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(
                    Capsule().fill(isScenes ? playerColors.accent.opacity(0.18) : playerColors.overlay.opacity(0.12))
                )
                .overlay(
                    Capsule().strokeBorder(
                        isScenes ? playerColors.accentText.opacity(0.45) : playerColors.overlay.opacity(0.18),
                        lineWidth: 1
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("Cambiar estilo de Big Picture")
        .accessibilityValue(Text(verbatim: PlayerText.localized(activeStyle.displayName, locale: locale)))
        .accessibilityAddTraits(isScenes ? .isSelected : [])
        .accessibilityIdentifier("openfy.bigPicture.style")
    }

    private var queueButton: some View {
        Button {
            showQueuePopover.toggle()
        } label: {
            Label("Cola", systemImage: "list.bullet")
                .openfyFont(.labelSmall)
                .fontWeight(.semibold)
                .foregroundStyle(showQueuePopover ? playerColors.accentText : playerColors.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(
                    Capsule().fill(showQueuePopover ? playerColors.accent.opacity(0.18) : playerColors.overlay.opacity(0.12))
                )
                .overlay(
                    Capsule().strokeBorder(
                        showQueuePopover ? playerColors.accentText.opacity(0.45) : playerColors.overlay.opacity(0.18),
                        lineWidth: 1
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel("Cola de reproducción")
        .accessibilityIdentifier("openfy.bigPicture.queue")
        .popover(isPresented: $showQueuePopover, arrowEdge: .bottom) {
            QueuePanel(
                intent: intent,
                link: link,
                playback: playback,
                mixSettings: mixSettings,
                library: library,
                downloads: downloads,
                search: search,
                musicVideo: musicVideo,
                onDismissPlayer: onClose
            )
            .padding(Theme.Spacing.md)
            .frame(width: 360, height: 480)
            .background(playerColors.surface)
            .environment(\.openfyColors, playerColors)
        }
    }

    // MARK: - Bottom Bar

    private func bottomChrome(state: RemoteState) -> some View {
        let isPlaying = state.status == .playing || state.status == .loading
        let canSkipNext = isRemote || playback.hasNext

        return VStack(spacing: 10) {
            PlayerProgressBar(intent: intent, link: link, compact: false)
                .id(state.track?.id ?? "")

            ZStack {
                HStack(spacing: Theme.Spacing.xs) {
                    PlayerVideoToggle(
                        intent: intent,
                        link: link,
                        musicVideo: musicVideo,
                        playback: playback,
                        accessibilityID: "openfy.bigPicture.dock.videoToggle"
                    )

                    if showingVideo {
                        PlayerCaptionsToggle(
                            lyrics: lyrics,
                            musicVideo: musicVideo,
                            accessibilityID: "openfy.bigPicture.dock.captions"
                        )
                    }

                    if !isRemote {
                        AirPlayPicker()
                            .frame(width: 32, height: 32)
                    }

                    DevicePickerButton(
                        link: link,
                        intent: intent,
                        openSettings: { MacServices.shared.windows?.openSettings(.devices) },
                        accessibilityID: "openfy.bigPicture.dock.devicePicker"
                    )

                    Spacer(minLength: 0)

                    VolumeControl(intent: intent, sliderWidth: 92)

                    Button {
                        showQueuePopover.toggle()
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(showQueuePopover ? playerColors.accentText : playerColors.text.opacity(0.88))
                            .frame(width: 32, height: 32)
                            .background(playerColors.overlay.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .help("Cola de reproducción")
                    .accessibilityLabel("Cola de reproducción")
                    .accessibilityIdentifier("openfy.bigPicture.dock.queue")

                    Button(action: onClose) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(playerColors.text.opacity(0.88))
                            .frame(width: 32, height: 32)
                            .background(playerColors.overlay.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .help("Salir de Big Picture (Esc)")
                    .accessibilityLabel("Salir de Big Picture")
                    .accessibilityIdentifier("openfy.bigPicture.dock.exit")
                }

                HStack(spacing: 18) {
                    PlayerMacModeButton(shuffle: true, intent: intent)

                    Button {
                        intent.perform(.previous)
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(playerColors.text)
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .help("Anterior")
                    .accessibilityLabel("Anterior")

                    PlayerTransportButton(
                        size: 56,
                        isPlaying: isPlaying,
                        isLoading: state.status == .loading
                    ) {
                        intent.perform(.toggle)
                    }

                    Button {
                        intent.perform(.next)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(playerColors.text)
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .disabled(!canSkipNext)
                    .opacity(canSkipNext ? 1 : 0.4)
                    .help("Siguiente")
                    .accessibilityLabel("Siguiente")

                    PlayerMacModeButton(shuffle: false, intent: intent)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 22)
        .background {
            if !reduceTransparency {
                LinearGradient(
                    colors: [.clear, playerColors.scrim.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
        }
        .opacity(controlsShown ? 1 : 0)
        .allowsHitTesting(controlsShown)
        .accessibilityHidden(!controlsShown)
    }
}
