import SwiftUI

/// Pure reorder command math shared by `QueuePanel` (drag-and-drop and Option+Arrow keys) and `MacPlayerTests`.
enum QueueReorder {
    enum Direction: Equatable, Sendable {
        case up, down
    }

    static func moveCommand(upcoming: [QueueItem], id: String, direction: Direction) -> RemoteCommand? {
        guard let index = upcoming.firstIndex(where: { $0.id == id }) else { return nil }
        switch direction {
        case .up:
            guard index > 0 else { return nil }
            let target = upcoming[index - 1].id
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        case .down:
            guard index + 1 < upcoming.count else { return nil }
            let target: String? = index + 2 < upcoming.count ? upcoming[index + 2].id : nil
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        }
    }

    static func moveCommand(upcoming: [QueueItem], fromOffsets: IndexSet, toOffset: Int) -> RemoteCommand? {
        guard let from = fromOffsets.first, upcoming.indices.contains(from) else { return nil }
        guard toOffset != from && toOffset != from + 1 else { return nil }
        let clampedDestination = min(max(0, toOffset), upcoming.count)
        let id = upcoming[from].id
        let before: String? = clampedDestination < upcoming.count ? upcoming[clampedDestination].id : nil
        guard before != id else { return nil }
        return .queueMove(id: id, before: before)
    }

    static func adjacentSelection(upcoming: [QueueItem], current: String?, direction: Direction) -> String? {
        guard !upcoming.isEmpty else { return nil }
        guard let current, let index = upcoming.firstIndex(where: { $0.id == current }) else {
            return direction == .down ? upcoming.first?.id : upcoming.last?.id
        }
        switch direction {
        case .up:
            return upcoming[max(0, index - 1)].id
        case .down:
            return upcoming[min(upcoming.count - 1, index + 1)].id
        }
    }
}

/// Queue panel content used both in the shell's right side panel and inside the expanded player / Big Picture.
/// The shell provides the outer chrome, title, close button, and Escape dismissal; this view renders the content.
struct QueuePanel: View {
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    @ObservedObject private var mixSettings: MixSettings
    @ObservedObject private var library: LibraryRepository
    @ObservedObject private var downloads: DownloadManager
    @ObservedObject private var search: SearchModel
    @ObservedObject private var musicVideo: MusicVideoPlayer
    private let onOpenCurrentOptions: (() -> Void)?
    private let onDismissPlayer: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedItemId: String?
    @State private var hoveredItemId: String?
    @State private var dropTargetId: String?
    @State private var showTransitions = false
    @State private var playlistTarget: SongActionTarget?
    @State private var downloadRemoval: String?
    @State private var actionError: String?
    @FocusState private var listFocused: Bool

    init() {
        let mac = MacServices.shared
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        _mixSettings = ObservedObject(wrappedValue: mac.services.mixSettings)
        _library = ObservedObject(wrappedValue: mac.services.library)
        _downloads = ObservedObject(wrappedValue: mac.services.downloads)
        _search = ObservedObject(wrappedValue: mac.services.search)
        _musicVideo = ObservedObject(wrappedValue: mac.services.musicVideo)
        self.onOpenCurrentOptions = nil
        self.onDismissPlayer = nil
    }

    init(
        intent: PlaybackIntent = MacServices.shared.intent,
        link: LinkModel = MacServices.shared.link,
        playback: PlaybackController = MacServices.shared.services.playback,
        mixSettings: MixSettings = MacServices.shared.services.mixSettings,
        library: LibraryRepository = MacServices.shared.services.library,
        downloads: DownloadManager = MacServices.shared.services.downloads,
        search: SearchModel = MacServices.shared.services.search,
        musicVideo: MusicVideoPlayer = MacServices.shared.services.musicVideo,
        onOpenCurrentOptions: (() -> Void)? = nil,
        onDismissPlayer: (() -> Void)? = nil
    ) {
        self.intent = intent
        self.link = link
        self.playback = playback
        _mixSettings = ObservedObject(wrappedValue: mixSettings)
        _library = ObservedObject(wrappedValue: library)
        _downloads = ObservedObject(wrappedValue: downloads)
        _search = ObservedObject(wrappedValue: search)
        _musicVideo = ObservedObject(wrappedValue: musicVideo)
        self.onOpenCurrentOptions = onOpenCurrentOptions
        self.onDismissPlayer = onDismissPlayer
    }

    private var isRemote: Bool { link.target != nil }

    private var contextName: String {
        if let context = playback.queueContext?.trimmingCharacters(in: .whitespacesAndNewlines), !context.isEmpty {
            return context
        }
        if let album = playback.current?.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            return album
        }
        if let artist = playback.current?.artistLine, !artist.isEmpty {
            return artist
        }
        return playback.current?.title ?? ""
    }

    var body: some View {
        Group {
            if let peer = link.target {
                remoteQueueBody(peer: peer)
            } else {
                localQueueBody
            }
        }
        .foregroundStyle(colors.text)
        .environmentObject(downloads)
        .confirmsDownloadRemoval($downloadRemoval)
        .sheet(item: $playlistTarget) { target in
            AddToPlaylistSheet(target: target)
                .environmentObject(library)
                .environmentObject(MacServices.shared.services.themeStore)
                .environment(\.openfyColors, colors)
                .frame(minWidth: 380, minHeight: 420)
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
        .alert(
            "No se pudo guardar",
            isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.queue")
    }

    // MARK: - Local Queue

    private var localQueueBody: some View {
        let upcoming = playback.upcoming
        let nextRound = playback.nextRound
        let showVideoCards = musicVideo.isEnabled && playback.current?.source == "youtube"

        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                if let current = playback.current {
                    sectionHeading("Ahora suena")
                    currentTrackRow(current)
                }

                upNextHeader(upcomingCount: upcoming.count)

                modeControls

                if upcoming.isEmpty && nextRound.isEmpty {
                    Text("No hay más canciones en la cola")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Theme.Spacing.md)
                } else {
                    if !upcoming.isEmpty {
                        sectionHeading("Siguiente en la cola")
                            .padding(.top, 2)

                        ForEach(Array(upcoming.enumerated()), id: \.element.id) { index, item in
                            if showVideoCards {
                                videoQueueRow(item: item, index: index, total: upcoming.count)
                            } else {
                                upcomingRow(item: item, index: index, total: upcoming.count)
                            }
                        }
                    }

                    if !nextRound.isEmpty {
                        sectionHeading("Siguiente vuelta · \(songCountText(nextRound.count))")
                            .padding(.top, Theme.Spacing.sm)

                        ForEach(Array(nextRound.enumerated()), id: \.element.id) { offset, item in
                            nextRoundRow(item: item, offset: offset)
                        }
                    }
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
        .mask(queueEdgeFadeMask)
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(phases: .down) { press in
            handleKeyPress(press, upcoming: upcoming)
        }
        .onChange(of: upcoming.map(\.id)) { _, ids in
            if let selected = selectedItemId, !ids.contains(selected) {
                selectedItemId = nil
            }
        }
    }

    private func upNextHeader(upcomingCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text("A continuación")
                    .appFont(.init(size: 16, relativeTo: .subheadline, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                if upcomingCount > 0 {
                    Text(upcomingCount == 1 ? "1 canción pendiente" : "\(upcomingCount) canciones pendientes")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.68))
                }
            }

            if !contextName.isEmpty {
                Text("Desde \(contextName) · Arrastra o usa ⌥↑ ⌥↓")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.68))
                    .lineLimit(1)
            } else {
                Text("Arrastra o usa ⌥↑ ⌥↓")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.68))
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    private var modeControls: some View {
        let state = intent.state
        return HStack(spacing: Theme.Spacing.xs) {
            queueModePill(
                title: "Aleatorio",
                symbol: "shuffle",
                active: state.shuffle != .off,
                sparkle: state.shuffle == .smart,
                accessibilityLabel: "Reproducción aleatoria",
                accessibilityValue: PlayerTrackHelper.shuffleValue(state.shuffle)
            ) {
                intent.perform(.shuffle(MixAnalysis.nextShuffleMode(state.shuffle)))
            }

            queueModePill(
                title: "Repetir",
                symbol: state.repeatMode == .one ? "repeat.1" : "repeat",
                active: state.repeatMode != .off,
                sparkle: false,
                accessibilityLabel: "Repetir",
                accessibilityValue: PlayerTrackHelper.repeatValue(state.repeatMode)
            ) {
                intent.perform(.repeatMode(state.repeatMode.next))
            }

            if !isRemote {
                queueModePill(
                    title: "Mixup",
                    symbol: "sparkles",
                    active: mixSettings.isTransitionsActive,
                    sparkle: false,
                    accessibilityLabel: "Mixup",
                    accessibilityValue: mixSettings.isTransitionsActive ? mixSettings.summaryText : "Desactivado"
                ) {
                    showTransitions = true
                }
            }
        }
    }

    private func queueModePill(
        title: String,
        symbol: String,
        active: Bool,
        sparkle: Bool,
        accessibilityLabel: String,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(active ? colors.accentText : colors.text)
            .frame(maxWidth: .infinity, minHeight: 32)
            .overlay(alignment: .topTrailing) {
                if sparkle {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(colors.accentText)
                        .padding(4)
                }
            }
            .background(shape.fill(active ? colors.accent.opacity(0.16) : colors.overlay.opacity(0.08)))
            .overlay(
                shape.strokeBorder(
                    active ? colors.accentText.opacity(0.45) : colors.overlay.opacity(0.14),
                    lineWidth: 1
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func currentTrackRow(_ track: Track) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        let isPlaying = intent.state.status == .playing || intent.state.status == .loading

        return HStack(spacing: Theme.Spacing.sm) {
            ArtworkView(source: track.artwork, resolution: .sized(38), cornerRadius: colors.radii.art)
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    QueueMacPlayingIndicator(isPlaying: isPlaying && !reduceMotion, color: colors.accentText)
                    Text(track.title)
                        .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(colors.accentText)
                        .lineLimit(1)
                }
                if !track.artistLine.isEmpty {
                    Text(track.artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = track.duration, duration.isFinite, duration > 0 {
                Text(Theme.TimeFormat.mmss(duration))
                    .openfyFont(.labelSmall, monospacedDigits: true)
                    .foregroundStyle(colors.text.opacity(0.66))
            }

            if let onOpenCurrentOptions {
                Button(action: onOpenCurrentOptions) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(colors.text.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Opciones de la pista actual")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(shape.fill(colors.overlay.opacity(0.08)))
        .contextMenu {
            trackContextMenu(track: track, queueItem: nil, index: nil, total: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("Sonando")
    }

    private func upcomingRow(item: QueueItem, index: Int, total: Int) -> some View {
        let track = item.track
        let isSelected = selectedItemId == item.id
        let isHovered = hoveredItemId == item.id
        let isDropTarget = dropTargetId == item.id
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)

        return HStack(spacing: Theme.Spacing.xs) {
            if total > 1 {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(isHovered || isSelected ? 0.8 : 0.45))
                    .frame(width: 20, height: 28)
                    .accessibilityHidden(true)
            }

            ArtworkView(source: track.artwork, resolution: .sized(36), cornerRadius: colors.radii.art)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)

                if !track.artistLine.isEmpty {
                    Text(track.artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = track.duration, duration.isFinite, duration > 0 {
                Text(Theme.TimeFormat.mmss(duration))
                    .openfyFont(.labelSmall, monospacedDigits: true)
                    .foregroundStyle(colors.text.opacity(0.64))
            }

            Button {
                removeItem(item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(0.74))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(isHovered || isSelected ? 1 : 0.45)
            .help("Quitar de la cola")
            .accessibilityLabel("Quitar \(track.title) de la cola")

            Menu {
                trackContextMenu(track: track, queueItem: item, index: index, total: total)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Opciones de \(track.title)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            shape.fill(
                isSelected ? colors.accent.opacity(0.16)
                    : (isHovered ? colors.overlay.opacity(0.07) : Color.clear)
            )
        )
        .overlay(
            shape.strokeBorder(
                isDropTarget ? colors.accent : (isSelected ? colors.accentText.opacity(0.6) : Color.clear),
                lineWidth: isDropTarget ? 2 : 1
            )
        )
        .contentShape(shape)
        .onHover { hovering in
            if hovering {
                hoveredItemId = item.id
            } else if hoveredItemId == item.id {
                hoveredItemId = nil
            }
        }
        .onTapGesture(count: 2) {
            intent.perform(.jump(item.id))
        }
        .onTapGesture(count: 1) {
            selectedItemId = item.id
            listFocused = true
        }
        .draggable(item.id)
        .dropDestination(for: String.self) { droppedIds, _ in
            dropTargetId = nil
            guard let draggedId = droppedIds.first, draggedId != item.id else { return false }
            let current = playback.upcoming
            guard let fromIndex = current.firstIndex(where: { $0.id == draggedId }),
                  let targetIndex = current.firstIndex(where: { $0.id == item.id }) else { return false }
            let destination = targetIndex > fromIndex ? targetIndex + 1 : targetIndex
            guard let command = QueueReorder.moveCommand(
                upcoming: current,
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: destination
            ) else { return false }
            intent.perform(command)
            selectedItemId = draggedId
            return true
        } isTargeted: { targeted in
            dropTargetId = targeted ? item.id : (dropTargetId == item.id ? nil : dropTargetId)
        }
        .contextMenu {
            trackContextMenu(track: track, queueItem: item, index: index, total: total)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func videoQueueRow(item: QueueItem, index: Int, total: Int) -> some View {
        let track = item.track
        let card = musicVideo.queueCard(track)
        let isSelected = selectedItemId == item.id
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)

        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                intent.perform(.jump(item.id))
            } label: {
                ZStack {
                    if let videoId = card.videoId {
                        ArtworkView(
                            source: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
                            resolution: .sized(120),
                            cornerRadius: colors.radii.art,
                            aspectRatio: 16.0 / 9.0
                        )
                    } else {
                        ArtworkView(source: track.artwork, resolution: .sized(72), cornerRadius: colors.radii.art)
                    }
                }
                .frame(width: 72, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: colors.radii.art, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if card.kind == .audio {
                        Image(systemName: "music.note")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(colors.overlay)
                            .padding(4)
                            .background(colors.scrim.opacity(0.78), in: Circle())
                            .padding(3)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reproducir \(track.title)")

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .appFont(.init(size: 13, relativeTo: .subheadline, emphasis: .semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if card.kind == .audio {
                        Text("Solo audio")
                            .openfyFont(.labelSmall)
                            .foregroundStyle(colors.accentText)
                    }
                    if !track.artistLine.isEmpty {
                        Text(track.artistLine)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.text.opacity(0.72))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                trackContextMenu(track: track, queueItem: item, index: index, total: total)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Opciones de \(track.title)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(shape.fill(isSelected ? colors.accent.opacity(0.16) : colors.overlay.opacity(0.04)))
        .contentShape(shape)
        .onTapGesture(count: 2) { intent.perform(.jump(item.id)) }
        .onTapGesture(count: 1) {
            selectedItemId = item.id
            listFocused = true
        }
        .contextMenu {
            trackContextMenu(track: track, queueItem: item, index: index, total: total)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await musicVideo.resolveVisible(track)
        }
    }

    private func nextRoundRow(item: QueueItem, offset: Int) -> some View {
        let track = item.track
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)

        return Button {
            playback.jumpToNextRound(offset)
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                ArtworkView(source: track.artwork, resolution: .sized(34), cornerRadius: colors.radii.art)
                    .frame(width: 34, height: 34)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .appFont(.init(size: 13, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(colors.text.opacity(0.88))
                        .lineLimit(1)
                    if !track.artistLine.isEmpty {
                        Text(track.artistLine)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.text.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let duration = track.duration, duration.isFinite, duration > 0 {
                    Text(Theme.TimeFormat.mmss(duration))
                        .openfyFont(.labelSmall, monospacedDigits: true)
                        .foregroundStyle(colors.text.opacity(0.58))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(shape.fill(colors.overlay.opacity(0.03)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu {
            trackContextMenu(track: track, queueItem: nil, index: nil, total: 0)
        }
        .accessibilityHint("Reproduce esta canción en la siguiente vuelta")
    }

    // MARK: - Remote Queue

    private func remoteQueueBody(peer: LinkPeer) -> some View {
        let state = intent.state
        let isPlaying = state.status == .playing || state.status == .loading

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                PlayerRemoteStatusPill(peer: peer, link: link, showContinueButton: true)

                if let track = state.track {
                    sectionHeading("Ahora suena en \(peer.name)")
                    let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
                    HStack(spacing: Theme.Spacing.sm) {
                        ArtworkView(source: track.artwork, resolution: .sized(40), cornerRadius: colors.radii.art)
                            .frame(width: 40, height: 40)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                QueueMacPlayingIndicator(isPlaying: isPlaying && !reduceMotion, color: colors.accentText)
                                Text(track.title)
                                    .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                                    .foregroundStyle(colors.accentText)
                                    .lineLimit(1)
                            }
                            if !track.artist.isEmpty {
                                Text(track.artist)
                                    .openfyFont(.bodySmall)
                                    .foregroundStyle(colors.text.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(shape.fill(colors.overlay.opacity(0.08)))
                }

                modeControls

                Text("Controlas la reproducción de \(peer.name). Pulsa «Continuar en esta Mac» para traer la cola aquí.")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Spacing.xs)
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    // MARK: - Context Menu & Helpers

    @ViewBuilder
    private func trackContextMenu(track: Track, queueItem: QueueItem?, index: Int?, total: Int) -> some View {
        let target = PlayerTrackHelper.actionTarget(track, library: library, search: search)
        let isFavorite = library.favoriteIds.contains(target.songId)

        if let queueItem {
            Button {
                intent.perform(.jump(queueItem.id))
            } label: {
                Label("Reproducir ahora", systemImage: "play.fill")
            }

            if let index, total > 1 {
                Button {
                    move(queueItem.id, direction: .up)
                } label: {
                    Label("Subir", systemImage: "arrow.up")
                }
                .disabled(index == 0)

                Button {
                    move(queueItem.id, direction: .down)
                } label: {
                    Label("Bajar", systemImage: "arrow.down")
                }
                .disabled(index + 1 >= total)
            }

            Divider()
        }

        Button {
            toggleFavorite(target)
        } label: {
            Label(
                isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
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

        if let album = target.albumTarget {
            Button {
                PlayerTrackHelper.openDetail(album, onDismissPlayer: onDismissPlayer)
            } label: {
                Label("Ir al álbum", systemImage: "opticaldisc")
            }
        }

        if let artist = target.artistTarget {
            Button {
                PlayerTrackHelper.openDetail(artist, onDismissPlayer: onDismissPlayer)
            } label: {
                Label("Ir al artista", systemImage: "person.circle")
            }
        }

        Button {
            playlistTarget = target
        } label: {
            Label("Añadir a playlist", systemImage: "text.badge.plus")
        }

        if let url = PlayerTrackHelper.shareURL(for: target) {
            Button {
                PlatformActions.share([url])
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }

        if let queueItem {
            Divider()
            Button(role: .destructive) {
                removeItem(queueItem)
            } label: {
                Label("Quitar de la cola", systemImage: "minus.circle")
            }
        }
    }

    private func handleKeyPress(_ press: KeyPress, upcoming: [QueueItem]) -> KeyPress.Result {
        guard !upcoming.isEmpty else { return .ignored }
        let option = press.modifiers.contains(.option)

        switch press.key {
        case .upArrow:
            if option, let id = selectedItemId {
                return move(id, direction: .up) ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(upcoming: upcoming, current: selectedItemId, direction: .up)
            return .handled

        case .downArrow:
            if option, let id = selectedItemId {
                return move(id, direction: .down) ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(upcoming: upcoming, current: selectedItemId, direction: .down)
            return .handled

        case .return:
            guard let id = selectedItemId else { return .ignored }
            intent.perform(.jump(id))
            return .handled

        case .delete, .deleteForward:
            guard let id = selectedItemId, let item = upcoming.first(where: { $0.id == id }) else { return .ignored }
            removeItem(item)
            return .handled

        default:
            return .ignored
        }
    }

    @discardableResult
    private func move(_ id: String, direction: QueueReorder.Direction) -> Bool {
        let upcoming = playback.upcoming
        guard let command = QueueReorder.moveCommand(upcoming: upcoming, id: id, direction: direction) else {
            return false
        }
        intent.perform(command)
        selectedItemId = id
        if let newIndex = playback.upcoming.firstIndex(where: { $0.id == id }) {
            let title = playback.upcoming[newIndex].track.title
            PlatformFeedback.announce("\(title), posición \(newIndex + 1)")
        }
        return true
    }

    private func removeItem(_ item: QueueItem) {
        let upcoming = playback.upcoming
        let nextSelected: String? = {
            guard selectedItemId == item.id, let idx = upcoming.firstIndex(where: { $0.id == item.id }) else {
                return selectedItemId
            }
            if idx + 1 < upcoming.count { return upcoming[idx + 1].id }
            if idx > 0 { return upcoming[idx - 1].id }
            return nil
        }()
        intent.perform(.queueRemove(item.id))
        selectedItemId = nextSelected
    }

    private func toggleFavorite(_ target: SongActionTarget) {
        do {
            switch target {
            case let .youtube(song): try library.toggleFavorite(song)
            case let .record(song): try library.toggleFavorite(id: song.id)
            }
        } catch {
            actionError = libraryErrorMessage(error)
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .appFont(.init(size: 12, relativeTo: .footnote, emphasis: .semibold))
            .foregroundStyle(colors.text.opacity(0.68))
            .accessibilityAddTraits(.isHeader)
    }

    private var queueEdgeFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, colors.overlay], startPoint: .top, endPoint: .bottom)
                .frame(height: 10)
            Rectangle().fill(colors.overlay)
            LinearGradient(colors: [colors.overlay, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 18)
        }
    }
}

/// Compact 3-bar equalizer glyph indicating the currently playing track in the macOS queue.
private struct QueueMacPlayingIndicator: View {
    let isPlaying: Bool
    let color: Color

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if isPlaying {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: scenePhase != .active)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(alignment: .bottom, spacing: 1.5) {
                    Capsule().fill(color).frame(width: 2.5, height: 4 + 6 * CGFloat(0.5 + 0.5 * sin(t * 7.5)))
                    Capsule().fill(color).frame(width: 2.5, height: 4 + 7 * CGFloat(0.5 + 0.5 * sin(t * 9.2 + 1.4)))
                    Capsule().fill(color).frame(width: 2.5, height: 4 + 5 * CGFloat(0.5 + 0.5 * sin(t * 6.4 + 2.8)))
                }
                .frame(width: 11, height: 11, alignment: .bottom)
            }
            .accessibilityHidden(true)
        } else {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
        }
    }
}
