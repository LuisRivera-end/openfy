import SwiftUI

struct PlayerView: View {
    var makeDetail: (@MainActor (DetailModel.Target) -> DetailModel)? = nil
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var mixSettings: MixSettings
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var search: SearchModel
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var mode: Mode = .art
    @State private var tint: String?
    @State private var playlistTarget: SongActionTarget?
    @State private var showEqualizer = false
    @State private var actionError: String?
    @State private var notice: String?
    @State private var favoriteChanges = 0

    private enum Mode { case art, lyrics, queue }

    private var scene: MixSceneSnapshot? {
        guard mode == .art else { return nil }
        if ScreenshotFixtures.mixScene != nil, playback.queue.count >= 2 {
            let input = MixScene.DescribeInput(mode: "crossfade", durationSec: 6, planKind: "crossfade",
                                               outgoing: nil, incoming: nil)
            return MixSceneSnapshot(hostStart: 0, outgoing: playback.queue[1], incoming: playback.queue[0], input: input)
        }
        guard let snapshot = playback.mixScene, MixScene.presents(snapshot.duration) else { return nil }
        return snapshot
    }

    private var replacesInfo: Bool { scene != nil && !reduceMotion }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if let track = playback.current {
                    let target = actionTarget(track)
                    let context = playback.queueContext ?? track.album ?? (track.artistLine.isEmpty ? track.title : track.artistLine)
                    let wide = proxy.size.width > proxy.size.height * 1.2
                    let compact = wide || proxy.size.height < 680 || typeSize.isAccessibilitySize
                    let controlLimit: DynamicTypeSize = wide || proxy.size.height < 550 ? .xLarge : .accessibility1
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 0))
                    layout {
                        VStack(spacing: 4) {
                            header(target, context: context)
                                .dynamicTypeSize(...controlLimit)
                            center(track, context: context)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .mixAnchor(.stage)
                                .clipped()
                                .padding(.bottom, mode == .art || wide ? 0 : compact ? 8 : 16)
                                .layoutPriority(-1)
                        }
                        controls(track, target: target, compact: compact, wide: wide)
                            .mixHidden(wide && replacesInfo)
                            .dynamicTypeSize(...controlLimit)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(wide ? 0 : 1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, proxy.size.width < 360 ? 12 : 20)
                    .padding(.top, wide ? 0 : 14)
                    .padding(.bottom, compact ? 2 : 14)
                    .foregroundStyle(colors.text)
                    .buttonStyle(.plain)
                    .background { atmosphere(track) }
                    .overlayPreferenceValue(MixAnchorKey.self) { anchors in
                        mixOverlay(anchors, wide: wide)
                    }
                }
            }
            .allowsMediaRotation(playlistTarget == nil && !showEqualizer)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: DetailModel.Target.self) { destination in
                if let makeDetail {
                    DetailView(model: makeDetail(destination))
                        .toolbar(.visible, for: .navigationBar)
                }
            }
        }
        .sheet(item: $playlistTarget) { AddToPlaylistSheet(target: $0) }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cerrar") { showEqualizer = false }
                        }
                    }
            }
        }
        .alert("No se pudo guardar", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) { Button("Aceptar", role: .cancel) {} } message: { Text(actionError ?? "") }
        .onChange(of: playback.shuffleMode) { _, value in notice = "Aleatorio: \(value.playerValue)" }
        .onChange(of: playback.repeatMode) { _, value in notice = value.playerValue }
        .sensoryFeedback(.selection, trigger: playback.shuffleMode)
        .sensoryFeedback(.selection, trigger: playback.repeatMode)
        .task(id: notice) {
            guard notice != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            notice = nil
        }
    }

    @ViewBuilder
    private func mixOverlay(_ anchors: [MixAnchor: Anchor<CGRect>], wide: Bool) -> some View {
        if let scene {
            GeometryReader { bounds in
                if let art = anchors[.art], let stage = anchors[.stage], let buttons = anchors[.buttons] {
                    let top = bounds[stage].minY
                    let bottom = wide ? bounds.size.height - 56 : bounds[buttons].minY
                    let area = CGRect(x: 0, y: top, width: bounds.size.width, height: max(1, bottom - top))
                    MixCrossSceneView(snapshot: scene, slot: bounds[art], stage: area,
                                      portrait: !wide, arrangement: ScreenshotFixtures.mixScene?.layout ?? mixSettings.layout,
                                      frozen: ScreenshotFixtures.mixScene?.progress)
                        .id(scene.hostStart)
                    if wide && replacesInfo {
                        transport(size: 52)
                            .buttonStyle(.plain)
                            .foregroundStyle(colors.text)
                            .frame(maxWidth: 380)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
        }
    }

    private func atmosphere(_ track: Track) -> some View {
        ZStack {
            colors.bg
            if colors.usesSystemGlass {
                if !reduceTransparency {
                    GeometryReader { bounds in
                        let side = max(bounds.size.width, bounds.size.height)
                        // Use the cover's cache key and fallback, including late remote loads.
                        ArtworkView(source: track.artwork, resolution: .large, cornerRadius: 0)
                            .frame(width: side, height: side)
                            .saturation(1.6)
                            .blur(radius: 46, opaque: true)
                            .position(x: bounds.size.width * 0.65, y: bounds.size.height / 2)
                            .id(track.artwork)
                            .transition(.opacity)
                    }
                    .clipped()
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: track.artwork)
                    LinearGradient(stops: [
                        .init(color: colors.bg.opacity(0.88), location: 0),
                        .init(color: colors.bg.opacity(mode == .art ? 0.38 : 0.92), location: 0.34),
                        .init(color: colors.bg.opacity(0.93), location: 0.64),
                        .init(color: colors.bg.opacity(0.96), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                if let tint {
                    let pigment = Color(openfyHex: tint)
                    if reduceTransparency {
                        pigment.opacity(0.12)
                    } else {
                        LinearGradient(stops: [
                            .init(color: pigment.opacity(0.08), location: 0),
                            .init(color: pigment.opacity(mode == .art ? 0.42 : 0.08), location: 0.32),
                            .init(color: pigment.opacity(0.04), location: 0.64)
                        ], startPoint: .top, endPoint: .bottom)
                            .saturation(1.5)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: colors.usesSystemGlass ? track.artwork : nil) {
            let source = colors.usesSystemGlass ? track.artwork : nil
            let hex = await ClayTint.extractHex(fromArtwork: source)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { tint = hex }
        }
    }

    private func actionTarget(_ track: Track) -> SongActionTarget {
        if let record = library.songsById[track.songId] { return .record(record) }
        if !track.isLocal, let song = search.songs.first(where: { $0.videoId == track.videoId }) {
            return .youtube(song)
        }
        return .youtube(YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists,
                                    album: track.album, artwork: track.artwork, duration: track.duration))
    }

    private func header(_ target: SongActionTarget, context: String) -> some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").frame(width: 44, height: 44).contentShape(Circle())
            }
            .openfyGlass(Circle(), interactive: true)
            .accessibilityLabel("Cerrar reproductor")

            VStack(spacing: 1) {
                if playback.isTransitionActive, scene == nil, let incoming = playback.current {
                    Text(playback.transitionLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.text)
                        .accessibilityLabel(Text("Mezclando con \(incoming.title)"))
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    Text("Sonando ahora").font(.caption)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                Text(context).font(.subheadline.weight(.semibold))
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: playback.isTransitionActive)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)

            Menu {
                SongActionsMenuContent(target: target, onAddToPlaylist: { playlistTarget = target },
                                       onError: { actionError = $0 }, canNavigate: makeDetail != nil, showsEqualizer: false)
                Divider()
                timerMenu
                Button("Abrir ecualizador", systemImage: "slider.horizontal.3") { showEqualizer = true }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Circle())
            }
            .openfyGlass(Circle(), interactive: true)
            .accessibilityLabel("Opciones de la canción")
        }
    }

    private var timerMenu: some View {
        Menu {
            ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) min") { playback.setSleepTimer(minutes: minutes) }
            }
            Button("Al terminar la canción") { playback.setSleepAtTrackEnd() }
            if playback.sleepTimerEnd != nil || playback.sleepAtTrackEnd {
                Button("Cancelar temporizador", role: .destructive) { playback.cancelSleepTimer() }
            }
        } label: {
            Label(timerTitle, systemImage: "timer")
        }
    }

    private var timerTitle: String {
        if let end = playback.sleepTimerEnd {
            return "Temporizador · \(Theme.TimeFormat.mmss(max(0, end.timeIntervalSinceNow)))"
        }
        return playback.sleepAtTrackEnd ? "Temporizador · Al terminar la canción" : "Temporizador"
    }

    private func center(_ track: Track, context: String) -> some View {
        ZStack(alignment: .top) {
            switch mode {
            case .art:
                GeometryReader { bounds in
                    let size = max(0, min(bounds.size.height - 16, bounds.size.width * 0.87))
                    ArtworkView(source: track.artwork, resolution: .large, cornerRadius: colors.radii.art)
                        .frame(width: size, height: size)
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
                        .scaleEffect(playback.isPlaying || reduceMotion ? 1 : 0.92)
                        .mixAnchor(.art)
                        .opacity(scene == nil ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: playback.isPlaying)
                        .position(x: bounds.size.width / 2, y: bounds.size.height / 2)
                        .accessibilityHidden(true)
                }
            case .lyrics: LyricsView(embedded: true)
            case .queue: QueueView(context: context)
            }
            if let notice {
                Text(notice).font(.footnote.bold()).padding(10)
                    .background(colors.surface, in: Capsule())
                    .allowsHitTesting(false)
            }
            if case let .failed(message) = playback.status {
                Button { playback.play() } label: {
                    Label("\(message) Reintentar", systemImage: "arrow.clockwise")
                        .font(.subheadline).padding(12).frame(minHeight: 44)
                        .background(colors.surface, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func controls(_ track: Track, target: SongActionTarget, compact: Bool, wide: Bool) -> some View {
        VStack(spacing: compact ? 0 : 8) {
            metadata(track, target: target, compact: compact)
                .mixHidden(replacesInfo)
            PlayerProgress().id(track.songId)
                .mixHidden(replacesInfo)
            transport(size: wide ? 52 : compact ? 60 : 72)
                .mixAnchor(.buttons)
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").accessibilityHidden(true)
                SystemVolumeView().frame(height: 44)
                Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
            }
            .font(.footnote)
            .frame(height: 44)
            HStack(spacing: 12) {
                switchButton(.lyrics, "Letras", "quote.bubble")
                AirPlayButton().frame(width: 52, height: 44)
                    .openfyGlass(Capsule(), interactive: true)
                    .accessibilityLabel("AirPlay")
                switchButton(.queue, "Cola", "list.bullet")
            }
        }
    }

    private func metadata(_ track: Track, target: SongActionTarget, compact: Bool) -> some View {
        let favorite = library.favoriteIds.contains(track.songId)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title)
                    .font(compact ? .headline : .title2.bold())
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .accessibilityLabel(track.title)
                if let artist = target.artistTarget, makeDetail != nil {
                    let refs = artistRefs(target)
                    if refs.count > 1 {
                        Menu {
                            ForEach(refs, id: \.self) { ref in
                                if let id = ref.id {
                                    NavigationLink(ref.name, value: DetailModel.Target.artist(id: id, name: ref.name))
                                }
                            }
                        } label: { artistLabel(track.artistLine) }
                    } else {
                        NavigationLink(value: artist) { artistLabel(track.artistLine) }
                    }
                } else {
                    Text(track.artistLine).lineLimit(1).padding(.top, 3)
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                do {
                    switch target {
                    case let .youtube(song): try library.toggleFavorite(song)
                    case let .record(song): try library.toggleFavorite(id: song.id)
                    }
                    favoriteChanges += 1
                } catch { actionError = libraryErrorMessage(error) }
            } label: {
                Image(systemName: favorite ? "heart.fill" : "heart").font(.title3)
                    .foregroundStyle(favorite ? colors.accentText : colors.text)
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .openfyGlass(Circle(), interactive: true)
            .accessibilityLabel(favorite ? "Quitar de favoritas" : "Añadir a favoritas")
            .sensoryFeedback(.selection, trigger: favoriteChanges)
        }
    }

    private func artistRefs(_ target: SongActionTarget) -> [YouTubeArtistRef] {
        let song: YouTubeSong?
        switch target {
        case .youtube(let remote): song = remote
        case .record(let record):
            song = try? JSONDecoder().decode(YouTubeSong.self, from: Data(record.metadata.utf8))
        }
        return (song?.artistRefs ?? []).filter { !($0.id ?? "").isEmpty && !$0.name.isEmpty }
    }

    private func artistLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.right").font(.caption)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func transport(size: CGFloat) -> some View {
        HStack(spacing: 0) {
            PlayerModeButton(shuffle: true)
            Spacer(minLength: 0)
            Button { playback.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 25))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Anterior")
            Spacer(minLength: 0)
            Button { playback.togglePlayPause() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.44))
                    .frame(width: size, height: size).contentShape(Circle())
            }
            .openfyGlass(Circle(), interactive: true)
            .accessibilityLabel(playback.isPlaying ? "Pausar" : "Reproducir")
            Spacer(minLength: 0)
            Button { playback.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 25))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Siguiente")
            .disabled(!playback.hasNext)
            .opacity(playback.hasNext ? 1 : 0.45)
            Spacer(minLength: 0)
            PlayerModeButton(shuffle: false)
        }
    }

    private func switchButton(_ destination: Mode, _ title: String, _ symbol: String) -> some View {
        let selected = mode == destination
        return Button {
            mode = selected ? .art : destination
        } label: {
            PlayerControlLabel(title: title, symbol: symbol)
                .foregroundStyle(selected ? colors.accentText : colors.text)
                .overlay(alignment: .bottom) {
                    if selected { Capsule().frame(width: 18, height: 3).padding(.bottom, 3) }
                }
        }
        .openfyGlass(Capsule(), interactive: true)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Mostrar portada" : "")
    }
}

struct PlayerControlLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title).font(.caption.weight(.semibold))
            }
            .fixedSize()
            Image(systemName: symbol)
        }
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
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
                    Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
            }
            .overlay(alignment: .bottom) {
                if active { Circle().frame(width: 5, height: 5).padding(.bottom, 3) }
            }
            .overlay(alignment: .topTrailing) {
                if shuffle && playback.shuffleMode == .smart {
                    Image(systemName: "sparkles").font(.system(size: 12, weight: .bold)).padding(2)
                }
            }
            .foregroundStyle(active ? colors.accentText : colors.text)
        }
        .accessibilityLabel(shuffle ? "Reproducción aleatoria" : "Repetir en reproductor ampliado")
        .accessibilityValue(shuffle ? playback.shuffleMode.playerValue : playback.repeatMode.playerValue)
    }
}

private struct PlayerProgress: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var fraction: CGFloat? = nil

    var body: some View {
        let duration = playback.duration
        let ratio = fraction ?? (duration > 0 ? CGFloat(min(1, max(0, playback.position / duration))) : 0)
        let time = Double(ratio) * duration
        VStack(spacing: -6) {
            GeometryReader { bounds in
                let width = max(1, bounds.size.width)
                let height: CGFloat = fraction == nil ? 4 : 9
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.text.opacity(0.5)).frame(height: height)
                    Capsule().fill(colors.accentText).frame(width: ratio * width, height: height)
                    if fraction != nil {
                        Circle().fill(colors.accentText).frame(width: 14, height: 14)
                            .offset(x: ratio * width - 7)
                    }
                }
                .frame(width: width, height: 44, alignment: .leading)
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : .spring(duration: 0.18), value: fraction == nil)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($fraction) { drag, state, _ in
                        state = min(1, max(0, drag.location.x / width))
                    }
                    .onEnded { drag in
                        let target = Double(min(1, max(0, drag.location.x / width))) * duration
                        if duration > 0 { playback.seek(to: target) }
                    })
            }
            .frame(height: 44)
            HStack {
                Text(Theme.TimeFormat.mmss(time))
                Spacer()
                Text("-" + Theme.TimeFormat.mmss(duration - time))
            }
            .font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Posición de reproducción")
        .accessibilityValue("\(Theme.TimeFormat.mmss(time)) de \(Theme.TimeFormat.mmss(duration))")
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            playback.seek(to: min(duration, max(0, time + (direction == .increment ? 10 : -10))))
        }
    }
}
