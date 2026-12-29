import SwiftUI

/// Locale-aware string lookup for dynamic values, tooltips, accessibility values, and shared String-taking components.
enum PlayerText {
    static func localized(_ key: String, locale: Locale) -> String {
        AppearancePreferences.localized(key, locale: locale)
    }

    static func format(_ key: String, locale: Locale, _ args: CVarArg...) -> String {
        String(format: AppearancePreferences.localized(key, locale: locale), locale: locale, arguments: args)
    }

    static func songCount(_ count: Int, locale: Locale) -> String {
        if count == 1 {
            return localized("1 canción", locale: locale)
        }
        return format("%lld canciones", locale: locale, count)
    }
}

/// Always-dark semantic palette for the ambient player and Big Picture stages across all four themes.
@MainActor
enum PlayerThemeColors {
    private static var cached: (style: ThemeStyle, seed: String, colors: OpenfyColors)?

    static func resolve(from colors: OpenfyColors) -> OpenfyColors {
        if colors.isDark { return colors }
        if let cached, cached.style == colors.style, cached.seed == colors.seed {
            return cached.colors
        }
        let resolved = OpenfyColors.resolve(
            style: colors.style,
            mode: .dark,
            colorScheme: .dark,
            selection: colors.style.supportsColor ? .custom(colors.seed) : nil
        )
        cached = (colors.style, colors.seed, resolved)
        return resolved
    }
}

/// Resolves track metadata, targets, and navigation actions shared across ExpandedPlayer, QueuePanel, and BigPicture.
@MainActor
enum PlayerTrackHelper {
    static func actionTarget(
        _ track: Track,
        library: LibraryRepository,
        search: SearchModel
    ) -> SongActionTarget {
        if let record = library.songsById[track.songId] { return .record(record) }
        if let local = SongActionTarget.localActionTarget(track) { return local }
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
                duration: track.duration,
                artistRefs: track.artistRefs
            )
        )
    }

    static func playableTrack(for target: SongActionTarget) -> Track? {
        switch target {
        case let .youtube(song): return Track(song: song)
        case let .record(record): return record.track
        }
    }

    private static var artistRefsCache: [String: (metadata: String, refs: [YouTubeArtistRef])] = [:]

    static func artistRefs(for target: SongActionTarget) -> [YouTubeArtistRef] {
        switch target {
        case let .youtube(remote):
            return (remote.artistRefs ?? []).filter { !($0.id ?? "").isEmpty && !$0.name.isEmpty }
        case let .record(record):
            if let hit = artistRefsCache[record.id], hit.metadata == record.metadata {
                return hit.refs
            }
            let refs: [YouTubeArtistRef]
            if record.metadata.contains("\"artistRefs\""),
               let song = try? JSONDecoder().decode(YouTubeSong.self, from: Data(record.metadata.utf8)) {
                refs = (song.artistRefs ?? []).filter { !($0.id ?? "").isEmpty && !$0.name.isEmpty }
            } else {
                refs = []
            }
            if artistRefsCache.count >= 64 {
                artistRefsCache.removeAll(keepingCapacity: true)
            }
            artistRefsCache[record.id] = (record.metadata, refs)
            return refs
        }
    }

    static func shareURL(for target: SongActionTarget) -> URL? {
        guard !target.isLocal,
              let id = target.videoId,
              ListeningEntryCodec.isValidYouTubeVideoId(id) else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(id)")
    }

    static func shareURL(for remoteTrack: RemoteTrack) -> URL? {
        guard remoteTrack.id.hasPrefix("youtube:") else { return nil }
        let videoId = String(remoteTrack.id.dropFirst("youtube:".count))
        guard ListeningEntryCodec.isValidYouTubeVideoId(videoId) else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(videoId)")
    }

    static func isDownloaded(_ track: Track, library: LibraryRepository) -> Bool {
        track.isLocal
            || library.songsById[track.songId]?.offlineReady == true
            || library.downloads[track.songId]?.downloadState == .ready
    }

    static func openDetail(_ target: DetailModel.Target, onDismissPlayer: (() -> Void)? = nil) {
        onDismissPlayer?()
        MacServices.shared.navigation.expanded = false
        MacServices.shared.navigation.open(.detail(target))
        MacServices.shared.windows?.showMain()
    }

    static func shuffleValue(_ mode: ShuffleMode, locale: Locale = Locale(identifier: "es")) -> String {
        switch mode {
        case .off: return PlayerText.localized("Desactivado", locale: locale)
        case .shuffle: return PlayerText.localized("Activado", locale: locale)
        case .smart: return PlayerText.localized("Inteligente", locale: locale)
        }
    }

    static func repeatValue(_ mode: RepeatMode, locale: Locale = Locale(identifier: "es")) -> String {
        switch mode {
        case .off: return PlayerText.localized("Repetición: desactivada", locale: locale)
        case .all: return PlayerText.localized("Repetición: toda la cola", locale: locale)
        case .one: return PlayerText.localized("Repetición: una canción", locale: locale)
        }
    }
}

/// Reads `PlaybackIntent.position` in its own leaf view so playhead updates never redraw the outer player.
struct PlayerProgressBar: View {
    let intent: PlaybackIntent
    let link: LinkModel
    var playback: PlaybackController? = nil
    var compact: Bool = false
    var showTimestamps: Bool = true
    var onSeekPerformed: (() -> Void)? = nil

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if link.target == nil, let playback {
            let isPlaying = playback.status == .playing || playback.status == .loading
            WavyProgress(
                position: playback.songPosition,
                duration: playback.duration,
                isPlaying: isPlaying,
                compact: compact,
                showTimestamps: showTimestamps
            ) { seconds in
                intent.perform(.seek(seconds))
                onSeekPerformed?()
            }
        } else {
            let state = intent.state
            let isPlaying = state.status == .playing || state.status == .loading
            let isRemoteTicking = link.target != nil && state.status == .playing && scenePhase == .active

            if isRemoteTicking {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    WavyProgress(
                        position: intent.position,
                        duration: state.duration,
                        isPlaying: isPlaying,
                        compact: compact,
                        showTimestamps: showTimestamps
                    ) { seconds in
                        intent.perform(.seek(seconds))
                        onSeekPerformed?()
                    }
                }
            } else {
                WavyProgress(
                    position: intent.position,
                    duration: state.duration,
                    isPlaying: isPlaying,
                    compact: compact,
                    showTimestamps: showTimestamps
                ) { seconds in
                    intent.perform(.seek(seconds))
                    onSeekPerformed?()
                }
            }
        }
    }
}

/// Isolated resting progress bar for Big Picture so `BigPictureClassic` never observes `PlaybackClock.position`.
struct PlayerMiniProgress: View {
    let intent: PlaybackIntent
    let link: LinkModel

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let state = intent.state
        let isRemoteTicking = link.target != nil && state.status == .playing && scenePhase == .active

        if isRemoteTicking {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                BigPictureMiniProgress(position: intent.position, duration: state.duration)
            }
        } else {
            BigPictureMiniProgress(position: intent.position, duration: state.duration)
        }
    }
}

/// Shuffle or repeat toggle routed exclusively through `PlaybackIntent`.
struct PlayerMacModeButton: View {
    let shuffle: Bool
    let intent: PlaybackIntent
    var link: LinkModel? = nil
    var playback: PlaybackController? = nil
    var compact: Bool = false
    var onAction: (() -> Void)? = nil

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    var body: some View {
        let isLocal = link != nil && link?.target == nil && playback != nil
        let shuffleMode: ShuffleMode = shuffle
            ? (isLocal ? (playback?.shuffleMode ?? .off) : intent.state.shuffle)
            : .off
        let repeatMode: RepeatMode = !shuffle
            ? (isLocal ? (playback?.repeatMode ?? .off) : intent.state.repeatMode)
            : .off
        let active = shuffle ? shuffleMode != .off : repeatMode != .off
        let symbol = shuffle ? "shuffle" : (repeatMode == .one ? "repeat.1" : "repeat")
        let size: CGFloat = compact ? 32 : 36
        let valueText = shuffle
            ? PlayerTrackHelper.shuffleValue(shuffleMode, locale: locale)
            : PlayerTrackHelper.repeatValue(repeatMode, locale: locale)
        let helpText = shuffle
            ? PlayerText.format("Aleatorio: %@", locale: locale, valueText)
            : valueText

        Button {
            if shuffle {
                intent.perform(.shuffle(MixAnalysis.nextShuffleMode(shuffleMode)))
            } else {
                intent.perform(.repeatMode(repeatMode.next))
            }
            onAction?()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: compact ? 15 : 17, weight: .semibold))
                .frame(width: size, height: size)
                .overlay(alignment: .bottom) {
                    if active {
                        Circle()
                            .fill(colors.accentText)
                            .frame(width: 4, height: 4)
                            .padding(.bottom, 2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if shuffle && shuffleMode == .smart {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .padding(2)
                    }
                }
                .foregroundStyle(active ? colors.accentText : colors.text.opacity(0.84))
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(helpText)
        .accessibilityLabel(shuffle ? LocalizedStringKey("Reproducción aleatoria") : LocalizedStringKey("Repetir"))
        .accessibilityValue(Text(verbatim: valueText))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Always-visible remote control status badge with a one-click handoff back to this Mac.
struct PlayerRemoteStatusPill: View {
    let peer: LinkPeer
    let link: LinkModel
    var showContinueButton: Bool = true
    var bannerAccessibilityID: String = "openfy.player.remoteBanner"
    var continueAccessibilityID: String = "openfy.player.continueHere"

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @State private var handingOff = false
    @State private var handoffTask: Task<Void, Never>?

    var body: some View {
        let controllingText = PlayerText.format("Controlando %@", locale: locale, peer.name)
        let continueLabel = PlayerText.format("Continuar en esta Mac desde %@", locale: locale, peer.name)

        HStack(spacing: Theme.Spacing.xs) {
            HStack(spacing: 6) {
                Image(systemName: DevicePickerLogic.iconName(for: peer.system))
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                Text(verbatim: controllingText)
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(colors.accentText)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(colors.accent.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(colors.accentText.opacity(0.45), lineWidth: 1))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(bannerAccessibilityID)

            if showContinueButton && peer.canControl {
                Button {
                    startContinueHere()
                } label: {
                    Group {
                        if handingOff {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Continuar en esta Mac")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 28)
                    .background(colors.accent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(handingOff)
                .accessibilityLabel(Text(verbatim: continueLabel))
                .accessibilityIdentifier(continueAccessibilityID)
            }
        }
    }

    private func startContinueHere() {
        handoffTask?.cancel()
        handingOff = true
        handoffTask = Task { @MainActor in
            defer {
                handingOff = false
                handoffTask = nil
            }
            do {
                try await link.continueHere(from: peer)
            } catch is CancellationError {
                return
            } catch {
                NoticeCenter.shared.fail("action", AlertFailure(cause: "unavailable")) {
                    startContinueHere()
                }
            }
        }
    }
}

/// Sleep timer pill button + native menu (hidden automatically when controlling a remote device).
struct PlayerSleepTimerControl: View {
    let playback: PlaybackController
    let isRemote: Bool
    var accessibilityID: String = "openfy.player.sleepTimer"
    var onNotice: ((String) -> Void)? = nil

    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var scenePhase

    private var isActive: Bool {
        playback.sleepTimerEnd != nil || playback.sleepAtTrackEnd
    }

    var body: some View {
        if !isRemote {
            Menu {
                PlayerSleepTimerMenuItems(playback: playback, onNotice: onNotice)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityHidden(true)
                    timerText
                        .openfyFont(.labelSmall, monospacedDigits: true)
                        .fontWeight(.semibold)
                }
                .foregroundStyle(isActive ? colors.accentText : colors.text.opacity(0.9))
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background(
                    Capsule().fill(isActive ? colors.accent.opacity(0.16) : colors.overlay.opacity(0.10))
                )
                .overlay(
                    Capsule().strokeBorder(
                        isActive ? colors.accentText.opacity(0.45) : colors.overlay.opacity(0.16),
                        lineWidth: 1
                    )
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Temporizador")
            .accessibilityIdentifier(accessibilityID)
        }
    }

    @ViewBuilder
    private var timerText: some View {
        if let end = playback.sleepTimerEnd {
            if scenePhase == .active {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, end.timeIntervalSince(context.date))
                    Text(verbatim: Theme.TimeFormat.mmss(remaining))
                }
            } else {
                Text(verbatim: Theme.TimeFormat.mmss(max(0, end.timeIntervalSinceNow)))
            }
        } else if playback.sleepAtTrackEnd {
            Text("Fin de canción")
        } else {
            Text("Temporizador")
        }
    }
}

/// Shared sleep timer menu commands reused by the top bar pill and the options menu.
struct PlayerSleepTimerMenuItems: View {
    let playback: PlaybackController
    var onNotice: ((String) -> Void)? = nil

    @Environment(\.locale) private var locale

    var body: some View {
        ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
            Button {
                playback.setSleepTimer(minutes: minutes)
                onNotice?(PlayerText.format("Temporizador: %lld min", locale: locale, minutes))
            } label: {
                Text(verbatim: PlayerText.format("%lld min", locale: locale, minutes))
            }
        }

        Button {
            playback.setSleepAtTrackEnd()
            onNotice?(PlayerText.localized("Temporizador: al terminar la canción", locale: locale))
        } label: {
            if playback.sleepAtTrackEnd {
                Label("Al terminar la canción", systemImage: "checkmark")
            } else {
                Text("Al terminar la canción")
            }
        }

        if playback.sleepTimerEnd != nil || playback.sleepAtTrackEnd {
            Divider()
            Button("Cancelar temporizador", role: .destructive) {
                playback.cancelSleepTimer()
                onNotice?(PlayerText.localized("Temporizador cancelado", locale: locale))
            }
        }
    }
}

/// Playback failure card with Retry supporting both local and remote playback states.
struct PlayerFailureBanner: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var dismissedMessage: String?
    @State private var online = NetworkReachability.shared.isOnline

    private var activeMessage: String? {
        if let peer = link.target {
            if intent.state.status == .failed {
                let key = peer.canControl
                    ? "No se pudo reproducir en %@."
                    : "Se perdió la conexión con %@."
                return PlayerText.format(key, locale: locale, peer.name)
            }
            if let failure = link.failure {
                return DevicePickerLogic.failureMessage(for: failure, locale: locale)
            }
            return nil
        }
        if case let .failed(message) = playback.status {
            return message
        }
        return nil
    }

    private var canRetry: Bool {
        if let peer = link.target {
            return peer.canControl
        }
        return Alerts.playbackRetry(recovery: playback.recoveryAction, online: online)
    }

    var body: some View {
        ZStack {
            if let message = activeMessage, dismissedMessage != message {
                let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(colors.danger)
                        .accessibilityHidden(true)

                    Text(verbatim: message)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.text)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if canRetry {
                        Button("Reintentar") {
                            dismissedMessage = nil
                            intent.perform(.play)
                        }
                        .buttonStyle(.plain)
                        .openfyFont(.labelMedium)
                        .fontWeight(.semibold)
                        .foregroundStyle(colors.accentText)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(colors.accent.opacity(0.16), in: Capsule())
                        .accessibilityIdentifier("openfy.player.failure.retry")
                    }

                    Button {
                        dismissedMessage = message
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(colors.text.opacity(0.76))
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cerrar aviso")
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .frame(maxWidth: 540)
                .openfyShellChrome(shape)
                .transition(reduceMotion ? .identity : .opacity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("openfy.player.failureCard")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: activeMessage)
        .onChange(of: currentIsFailed) { _, failed in
            online = NetworkReachability.shared.isOnline
            if !failed { dismissedMessage = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openfyNetworkBecameOnline)) { _ in
            online = true
        }
    }

    private var currentIsFailed: Bool {
        if link.target != nil {
            return intent.state.status == .failed
        }
        if case .failed = playback.status {
            return true
        }
        return false
    }
}

/// Switches between audio and music video via `PlaybackIntent`.
struct PlayerVideoToggle: View {
    let intent: PlaybackIntent
    let link: LinkModel
    @ObservedObject var musicVideo: MusicVideoPlayer
    let playback: PlaybackController
    var compact: Bool = false
    var accessibilityID: String = "openfy.video.toggle"
    var onToggle: (() -> Void)? = nil

    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale

    private struct Discovery: Equatable {
        let track: Track?
        let access: MusicVideoPlayer.Access
        let active: Bool
        let remote: Bool
    }

    var body: some View {
        let isRemote = link.target != nil
        let isEnabled = isRemote ? intent.state.videoMode : musicVideo.isEnabled
        let offered: Bool = {
            if isRemote {
                return isEnabled || (intent.state.track?.id.hasPrefix("youtube:") == true)
            }
            return musicVideo.canOffer(playback.current)
        }()
        let request = Discovery(
            track: playback.current,
            access: musicVideo.access,
            active: scenePhase == .active,
            remote: isRemote
        )

        Group {
            if offered {
                toggleButton(isEnabled: isEnabled)
            }
        }
        .task(id: request) {
            guard !request.remote, request.active, !musicVideo.isEnabled, let track = request.track else { return }
            await musicVideo.resolve(track)
        }
    }

    private func toggleButton(isEnabled: Bool) -> some View {
        let icon = isEnabled ? "music.note" : "play.rectangle"
        let title = PlayerText.localized(isEnabled ? "Cambiar a canción" : "Cambiar a vídeo", locale: locale)

        return Button {
            intent.perform(.video(!isEnabled))
            onToggle?()
        } label: {
            Group {
                if compact {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(colors.overlay.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                } else {
                    Label {
                        Text(verbatim: title)
                    } icon: {
                        Image(systemName: icon)
                    }
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(colors.overlay.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(colors.overlay.opacity(0.16), lineWidth: 1))
                    .contentShape(Capsule())
                }
            }
            .foregroundStyle(colors.text)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(title)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier(accessibilityID)
    }
}

/// Captions toggle shown during local music video playback when synced lyrics are available.
struct PlayerCaptionsToggle: View {
    @ObservedObject var lyrics: LyricsModel
    @ObservedObject var musicVideo: MusicVideoPlayer
    var accessibilityID: String = "openfy.video.captions"
    var onToggle: (() -> Void)? = nil

    @Environment(\.openfyColors) private var colors

    private var hasSyncedLyrics: Bool {
        if case let .loaded(result) = lyrics.state, result.status == .synced, !result.lines.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        if hasSyncedLyrics {
            Button {
                musicVideo.captionsEnabled.toggle()
                onToggle?()
            } label: {
                Label(
                    musicVideo.captionsEnabled ? LocalizedStringKey("Subtítulos: sí") : LocalizedStringKey("Subtítulos"),
                    systemImage: musicVideo.captionsEnabled ? "captions.bubble.fill" : "captions.bubble"
                )
                .openfyFont(.labelSmall)
                .fontWeight(.semibold)
                .lineLimit(1)
                .foregroundStyle(musicVideo.captionsEnabled ? colors.accentText : colors.text)
                .padding(.horizontal, 11)
                .frame(minHeight: 30)
                .background(
                    Capsule().fill(
                        musicVideo.captionsEnabled ? colors.accent.opacity(0.16) : colors.overlay.opacity(0.12)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        musicVideo.captionsEnabled ? colors.accentText.opacity(0.45) : colors.overlay.opacity(0.16),
                        lineWidth: 1
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .help("Subtítulos")
            .accessibilityLabel("Subtítulos")
            .accessibilityAddTraits(musicVideo.captionsEnabled ? .isSelected : [])
            .accessibilityIdentifier(accessibilityID)
        }
    }
}

extension OpenfyColors {
    /// Text and icons over `scrim`, which is dark in every theme. `overlay` is dark in the light ones.
    var onScrim: Color { .white }
}

/// Video access notices, retry state, and synchronized captions rendered over C2b's `VideoStage`.
struct PlayerVideoNoticeOverlay: View {
    let intent: PlaybackIntent
    @ObservedObject var musicVideo: MusicVideoPlayer
    @ObservedObject var lyrics: LyricsModel
    var captionInset: CGFloat = 16

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    var body: some View {
        ZStack {
            switch musicVideo.access {
            case .checking:
                ProgressView()
                    .tint(colors.overlay)
                    .padding(12)
                    .background(colors.scrim.opacity(0.75), in: Circle())
                    .accessibilityLabel("Cargando vídeo")
            case .constrained:
                notice("Vídeo desactivado en el modo de datos reducidos.")
            case .offline:
                notice("Se necesita conexión para ver el vídeo.")
            case .consent:
                notice("¿Permitir vídeo con conexiones de uso medido?", actionKey: "Permitir") {
                    musicVideo.authorizeCellular()
                }
            case .stream:
                if musicVideo.stage == .failed {
                    notice("No se pudo cargar el vídeo.", actionKey: "Reintentar") {
                        musicVideo.retry()
                    }
                } else if musicVideo.captionsEnabled {
                    PlayerVideoCaptionsLeaf(intent: intent, lyrics: lyrics, inset: captionInset)
                }
            }
        }
    }

    private func notice(
        _ text: LocalizedStringKey,
        actionKey: String? = nil,
        perform: @escaping () -> Void = {}
    ) -> some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text(text)
                .openfyFont(.bodyMedium)
                .multilineTextAlignment(.center)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.sm) {
                if let actionKey {
                    OpenfyPill(PlayerText.localized(actionKey, locale: locale), variant: .primary, action: perform)
                }
                OpenfyPill(
                    PlayerText.localized("Volver a canción", locale: locale),
                    systemImage: "music.note",
                    variant: .secondary
                ) {
                    intent.perform(.video(false))
                }
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.scrim.opacity(0.84))
    }
}

/// Isolated captions leaf that reads `intent.position` without invalidating the video stage.
private struct PlayerVideoCaptionsLeaf: View {
    let intent: PlaybackIntent
    @ObservedObject var lyrics: LyricsModel
    let inset: CGFloat

    @Environment(\.openfyColors) private var colors

    var body: some View {
        if case let .loaded(result) = lyrics.state,
           result.status == .synced,
           let index = activeLyricsLine(lines: result.lines, time: intent.position),
           !result.lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(verbatim: result.lines[index].text)
                .openfyFont(.titleSmall)
                .foregroundStyle(colors.overlay)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(colors.scrim.opacity(0.82), in: RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous))
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
        }
    }
}

/// Complete `"..."` options menu for the current track, adapting cleanly when controlling a remote peer.
struct PlayerOptionsMenu: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let library: LibraryRepository
    let downloads: DownloadManager
    let search: SearchModel
    var accessibilityID: String = "openfy.player.options"
    var onAddToPlaylist: ((SongActionTarget) -> Void)? = nil
    var onDeleteLocal: ((SongActionTarget) -> Void)? = nil
    var onRemoveDownload: ((String) -> Void)? = nil
    var onOpenScenesEditor: (() -> Void)? = nil
    var onOpenTransitions: (() -> Void)? = nil
    var onOpenEqualizer: (() -> Void)? = nil
    var onDismissPlayer: (() -> Void)? = nil
    var onNotice: ((String) -> Void)? = nil

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Menu {
            MacOnDemandMenu {
                PlayerOptionsMenuContent(
                    intent: intent,
                    link: link,
                    playback: playback,
                    library: library,
                    downloads: downloads,
                    search: search,
                    onAddToPlaylist: onAddToPlaylist,
                    onDeleteLocal: onDeleteLocal,
                    onRemoveDownload: onRemoveDownload,
                    onOpenScenesEditor: onOpenScenesEditor,
                    onOpenTransitions: onOpenTransitions,
                    onOpenEqualizer: onOpenEqualizer,
                    onDismissPlayer: onDismissPlayer,
                    onNotice: onNotice
                )
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(colors.text)
                .frame(width: 32, height: 32)
                .background(colors.overlay.opacity(0.10), in: Circle())
                .overlay(Circle().strokeBorder(colors.overlay.opacity(0.16), lineWidth: 1))
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Opciones de la canción")
        .accessibilityLabel("Opciones de la canción")
        .accessibilityIdentifier(accessibilityID)
    }
}

/// Evaluates track/library/download menu items only inside the `Menu` body so the outer button label
/// never invalidates during track switches, mixes, or download progress updates.
private struct PlayerOptionsMenuContent: View {
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    @ObservedObject var library: LibraryRepository
    @ObservedObject var downloads: DownloadManager
    @ObservedObject var search: SearchModel
    var onAddToPlaylist: ((SongActionTarget) -> Void)? = nil
    var onDeleteLocal: ((SongActionTarget) -> Void)? = nil
    var onRemoveDownload: ((String) -> Void)? = nil
    var onOpenScenesEditor: (() -> Void)? = nil
    var onOpenTransitions: (() -> Void)? = nil
    var onOpenEqualizer: (() -> Void)? = nil
    var onDismissPlayer: (() -> Void)? = nil
    var onNotice: ((String) -> Void)? = nil

    @Environment(\.locale) private var locale
    @AppStorage("openfy.bigPictureStyle") private var storedBigPictureStyle = BigPictureStyle.classic.rawValue

    var body: some View {
        if let peer = link.target {
            remoteMenu(peer: peer, state: intent.state)
        } else if let track = playback.current {
            localMenu(track: track, isFavorite: library.favoriteIds.contains(track.songId))
        }
    }

    @ViewBuilder
    private func remoteMenu(peer: LinkPeer, state: RemoteState) -> some View {
        Button {
            intent.perform(.favorite(!state.favorite))
        } label: {
            Label(
                state.favorite ? LocalizedStringKey("Quitar de favoritas") : LocalizedStringKey("Añadir a favoritas"),
                systemImage: state.favorite ? "heart.fill" : "heart"
            )
        }

        if let remoteTrack = state.track, let url = PlayerTrackHelper.shareURL(for: remoteTrack) {
            Button {
                PlatformActions.share([url])
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }

        Divider()

        let remoteBigPictureTitle = PlayerText.format(
            state.bigPicture ? "Cerrar Big Picture en %@" : "Abrir Big Picture en %@",
            locale: locale,
            peer.name
        )
        Button {
            intent.perform(state.bigPicture ? .bigPictureClose : .bigPictureOpen)
        } label: {
            Label {
                Text(verbatim: remoteBigPictureTitle)
            } icon: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
        }

        Button {
            link.select(nil)
        } label: {
            Label("Volver a controlar esta Mac", systemImage: "laptopcomputer")
        }
    }

    @ViewBuilder
    private func localMenu(track: Track, isFavorite: Bool) -> some View {
        let target = PlayerTrackHelper.actionTarget(track, library: library, search: search)

        Button {
            intent.perform(.favorite(!isFavorite))
        } label: {
            Label(
                isFavorite ? LocalizedStringKey("Quitar de favoritas") : LocalizedStringKey("Añadir a favoritas"),
                systemImage: isFavorite ? "heart.fill" : "heart"
            )
        }

        if let playable = PlayerTrackHelper.playableTrack(for: target) {
            Button {
                intent.perform(.queuePlayNext([playable]))
                if let notice = OpenfyNotice.enqueued(count: 1, next: true) {
                    NoticeCenter.shared.show(notice)
                }
            } label: {
                Label("Reproducir a continuación", systemImage: "text.insert")
            }

            Button {
                intent.perform(.queueAdd([playable]))
                if let notice = OpenfyNotice.enqueued(count: 1, next: false) {
                    NoticeCenter.shared.show(notice)
                }
            } label: {
                Label("Añadir a la cola", systemImage: "text.append")
            }
        }

        if target.canDownload {
            downloadItems(target: target)
        }

        Divider()

        if let album = target.albumTarget {
            Button {
                PlayerTrackHelper.openDetail(album, onDismissPlayer: onDismissPlayer)
            } label: {
                Label("Ir al álbum", systemImage: "opticaldisc")
            }
        }

        let refs = PlayerTrackHelper.artistRefs(for: target)
        if refs.count > 1 {
            Menu {
                ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                    if let id = ref.id, !id.isEmpty {
                        Button {
                            PlayerTrackHelper.openDetail(.artist(id: id, name: ref.name), onDismissPlayer: onDismissPlayer)
                        } label: {
                            Text(verbatim: ref.name)
                        }
                    }
                }
            } label: {
                Label("Ir al artista", systemImage: "person.circle")
            }
        } else if let artist = target.artistTarget {
            Button {
                PlayerTrackHelper.openDetail(artist, onDismissPlayer: onDismissPlayer)
            } label: {
                Label("Ir al artista", systemImage: "person.circle")
            }
        }

        if let onAddToPlaylist {
            Button {
                onAddToPlaylist(target)
            } label: {
                Label("Añadir a playlist", systemImage: "text.badge.plus")
            }
        }

        if let url = PlayerTrackHelper.shareURL(for: target) {
            Button {
                PlatformActions.share([url])
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }

        if target.isLocal, let onDeleteLocal {
            Button(role: .destructive) {
                onDeleteLocal(target)
            } label: {
                Label("Eliminar de la biblioteca", systemImage: "trash")
            }
        }

        Divider()

        Menu {
            PlayerSleepTimerMenuItems(playback: playback, onNotice: onNotice)
        } label: {
            Label("Temporizador", systemImage: "timer")
        }

        if let onOpenScenesEditor {
            Button {
                onOpenScenesEditor()
            } label: {
                Label("Escenas, color y estilo…", systemImage: "sparkles")
            }
        }

        Menu {
            ForEach(BigPictureStyle.allCases, id: \.self) { style in
                let styleTitle = PlayerText.localized(style.displayName, locale: locale)
                Button {
                    storedBigPictureStyle = style.rawValue
                } label: {
                    if KineticLyrics.bigPictureStyle(storedBigPictureStyle) == style {
                        Label {
                            Text(verbatim: styleTitle)
                        } icon: {
                            Image(systemName: "checkmark")
                        }
                    } else {
                        Text(verbatim: styleTitle)
                    }
                }
            }
        } label: {
            Label("Estilo de Big Picture", systemImage: "rectangle.inset.filled")
        }

        if let onOpenTransitions {
            Button {
                onOpenTransitions()
            } label: {
                Label("Transiciones y Mixup", systemImage: "waveform.path.ecg")
            }
        }

        Button {
            if let windows = MacServices.shared.windows {
                windows.openSettings(.equalizer)
            } else {
                onOpenEqualizer?()
            }
        } label: {
            Label("Abrir ecualizador", systemImage: "slider.horizontal.3")
        }

        if let windows = MacServices.shared.windows {
            Button {
                windows.toggleMiniPlayer()
            } label: {
                Label("Minirreproductor", systemImage: "pip")
            }
        }
    }

    @ViewBuilder
    private func downloadItems(target: SongActionTarget) -> some View {
        let state = target.resolvedDownloadState(library.downloads[target.songId]?.downloadState)
        switch state {
        case nil, .removed, .removing:
            Button {
                switch target {
                case let .youtube(song): downloads.enqueue(song)
                case let .record(record): downloads.enqueue(songId: record.id)
                }
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }
        case .queued, .downloading:
            Button { downloads.pause(target.songId) } label: {
                Label("Pausar descarga", systemImage: "pause.circle")
            }
            removeDownloadButton(songId: target.songId, state: state)
        case .paused:
            Button { downloads.resume(target.songId) } label: {
                Label("Reanudar descarga", systemImage: "play.circle")
            }
            removeDownloadButton(songId: target.songId, state: state)
        case .verifying, .ready:
            removeDownloadButton(songId: target.songId, state: state)
        case .error:
            Button { downloads.retry(target.songId) } label: {
                Label("Reintentar descarga", systemImage: "arrow.clockwise")
            }
            removeDownloadButton(songId: target.songId, state: state)
        }
    }

    @ViewBuilder
    private func removeDownloadButton(songId: String, state: DownloadState?) -> some View {
        let title = PlayerText.localized(DownloadRemoval.title(for: state), locale: locale)
        Button(role: .destructive) {
            onRemoveDownload?(songId)
        } label: {
            Label {
                Text(verbatim: title)
            } icon: {
                Image(systemName: "trash")
            }
        }
    }
}

/// Modal editor exposing the shared Scenes, Color, and Style tabs directly from the player.
struct PlayerScenesSheet: View {
    private let playback: PlaybackController

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    @State private var failed = false
    @State private var ready = false

    init() {
        self.playback = MacServices.shared.services.playback
    }

    init(playback: PlaybackController) {
        self.playback = playback
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Escenas, color y estilo")
                    .openfyFont(.titleSmall)
                    .fontWeight(.bold)
                    .foregroundStyle(colors.text)
                Spacer(minLength: 0)
                Button("Listo") {
                    dismiss()
                }
                .buttonStyle(AccentPillButtonStyle())
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .background(colors.surface)

            OpenfyDivider()

            ZStack {
                colors.scrim
                if failed {
                    VStack(spacing: Theme.Spacing.md) {
                        Text("No se pudo abrir el estudio de escenas.")
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.onScrim)
                        OpenfyPill(PlayerText.localized("Reintentar", locale: locale), variant: .primary) {
                            ready = false
                            failed = false
                        }
                    }
                } else {
                    SceneStudio(settings: true, onReady: { ready = true }, onFailure: { failed = true })
                        .environmentObject(playback)
                    if !ready {
                        // WebKit paints its own background while the page loads.
                        colors.scrim
                        ProgressView()
                            .tint(colors.onScrim)
                            .environment(\.colorScheme, .dark)
                    }
                }
            }
            .frame(minWidth: 760, minHeight: 520)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.scenesSheet")
    }
}
