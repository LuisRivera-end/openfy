import SwiftUI

/// Pure reorder command math shared by `QueuePanel` (drag-and-drop and Option+Arrow keys) and `MacPlayerTests`.
enum QueueReorder {
    enum Direction: Equatable, Sendable {
        case up, down
    }

    static func moveCommand(ids: [String], id: String, direction: Direction) -> RemoteCommand? {
        guard let index = ids.firstIndex(of: id) else { return nil }
        switch direction {
        case .up:
            guard index > 0 else { return nil }
            let target = ids[index - 1]
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        case .down:
            guard index + 1 < ids.count else { return nil }
            let target: String? = index + 2 < ids.count ? ids[index + 2] : nil
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        }
    }

    static func moveCommand(ids: [String], fromOffsets: IndexSet, toOffset: Int) -> RemoteCommand? {
        guard let from = fromOffsets.first, ids.indices.contains(from) else { return nil }
        guard toOffset != from && toOffset != from + 1 else { return nil }
        let clampedDestination = min(max(0, toOffset), ids.count)
        let id = ids[from]
        let before: String? = clampedDestination < ids.count ? ids[clampedDestination] : nil
        guard before != id else { return nil }
        return .queueMove(id: id, before: before)
    }

    static func adjacentSelection(ids: [String], current: String?, direction: Direction) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return direction == .down ? ids.first : ids.last
        }
        switch direction {
        case .up:
            return ids[max(0, index - 1)]
        case .down:
            return ids[min(ids.count - 1, index + 1)]
        }
    }

    static func moveCommand(upcoming: [QueueItem], id: String, direction: Direction) -> RemoteCommand? {
        moveCommand(ids: upcoming.map(\.id), id: id, direction: direction)
    }

    static func moveCommand(upcoming: [QueueItem], fromOffsets: IndexSet, toOffset: Int) -> RemoteCommand? {
        moveCommand(ids: upcoming.map(\.id), fromOffsets: fromOffsets, toOffset: toOffset)
    }

    static func adjacentSelection(upcoming: [QueueItem], current: String?, direction: Direction) -> String? {
        adjacentSelection(ids: upcoming.map(\.id), current: current, direction: direction)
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
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .subheadline) private var textHeight: CGFloat = 36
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
        intent: PlaybackIntent,
        link: LinkModel,
        playback: PlaybackController,
        mixSettings: MixSettings,
        library: LibraryRepository,
        downloads: DownloadManager,
        search: SearchModel,
        musicVideo: MusicVideoPlayer,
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
            Text(verbatim: actionError ?? "")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.queue")
    }

    // MARK: - Local Queue

    private var localQueueBody: some View {
        let upcoming = playback.upcoming
        let nextRound = playback.nextRound
        let showVideoCards = musicVideo.isEnabled && playback.current?.source == "youtube"
        let upcomingIds = upcoming.map(\.id)

        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                if let current = playback.current {
                    sectionHeading("Ahora suena")
                    currentTrackRow(current)
                }

                upNextHeader(upcomingCount: upcoming.count, context: contextName)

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

                        // A lazy stack visits every earlier row while scrolling, and a queue can hold thousands.
                        FixedRowWindow(items: upcoming, id: \.id, rowHeight: rowPitch(showVideoCards ? 42 : 38)) { index, item in
                            if showVideoCards {
                                videoQueueRow(item: item, index: index, total: upcoming.count)
                            } else {
                                upcomingRow(item: item, index: index, total: upcoming.count)
                            }
                        }
                    }

                    if !nextRound.isEmpty {
                        let countLabel = PlayerText.songCount(nextRound.count, locale: locale)
                        sectionHeadingVerbatim(PlayerText.format("Siguiente vuelta · %@", locale: locale, countLabel))
                            .padding(.top, Theme.Spacing.sm)

                        FixedRowWindow(items: nextRound, id: \.id, rowHeight: rowPitch(34)) { offset, item in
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
            handleLocalKeyPress(press, upcoming: upcoming)
        }
        .onChange(of: upcomingIds) { _, ids in
            if let selected = selectedItemId, !ids.contains(selected) {
                selectedItemId = nil
            }
        }
    }

    /// Art or two lines of text, the padding of the row and the gap to the next one.
    private func rowPitch(_ art: CGFloat) -> CGFloat {
        max(art, textHeight) + 12 + Theme.Spacing.sm
    }

    private func upNextHeader(upcomingCount: Int, context: String) -> some View {
        let countText = upcomingCount == 1
            ? PlayerText.localized("1 canción pendiente", locale: locale)
            : PlayerText.format("%lld canciones pendientes", locale: locale, upcomingCount)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text("A continuación")
                    .appFont(.init(size: 16, relativeTo: .subheadline, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                if upcomingCount > 0 {
                    Text(verbatim: countText)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.68))
                }
            }

            if !context.isEmpty {
                Text(verbatim: PlayerText.format("Desde %@ · Arrastra o usa ⌥↑ ⌥↓", locale: locale, context))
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
                accessibilityValue: PlayerTrackHelper.shuffleValue(state.shuffle, locale: locale)
            ) {
                intent.perform(.shuffle(MixAnalysis.nextShuffleMode(state.shuffle)))
            }

            queueModePill(
                title: "Repetir",
                symbol: state.repeatMode == .one ? "repeat.1" : "repeat",
                active: state.repeatMode != .off,
                sparkle: false,
                accessibilityLabel: "Repetir",
                accessibilityValue: PlayerTrackHelper.repeatValue(state.repeatMode, locale: locale)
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
                    accessibilityValue: PlayerText.localized(
                        mixSettings.isTransitionsActive ? "Activado" : "Desactivado",
                        locale: locale
                    )
                ) {
                    showTransitions = true
                }
            }
        }
    }

    private func queueModePill(
        title: LocalizedStringKey,
        symbol: String,
        active: Bool,
        sparkle: Bool,
        accessibilityLabel: LocalizedStringKey,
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
        .accessibilityValue(Text(verbatim: accessibilityValue))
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
                    Text(verbatim: track.title)
                        .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(colors.accentText)
                        .lineLimit(1)
                }
                if !track.artistLine.isEmpty {
                    Text(verbatim: track.artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = track.duration, duration.isFinite, duration > 0 {
                Text(verbatim: Theme.TimeFormat.mmss(duration))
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
        let removeLabel = PlayerText.format("Quitar %@ de la cola", locale: locale, track.title)
        let optionsLabel = PlayerText.format("Opciones de %@", locale: locale, track.title)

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
                Text(verbatim: track.title)
                    .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)

                if !track.artistLine.isEmpty {
                    Text(verbatim: track.artistLine)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = track.duration, duration.isFinite, duration > 0 {
                Text(verbatim: Theme.TimeFormat.mmss(duration))
                    .openfyFont(.labelSmall, monospacedDigits: true)
                    .foregroundStyle(colors.text.opacity(0.64))
            }

            Button {
                removeLocalItem(item)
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
            .accessibilityLabel(Text(verbatim: removeLabel))

            Menu {
                trackContextMenu(track: track, queueItem: item, index: index, total: total)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: optionsLabel))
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
        let playLabel = PlayerText.format("Reproducir %@", locale: locale, track.title)
        let optionsLabel = PlayerText.format("Opciones de %@", locale: locale, track.title)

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
                            .foregroundStyle(colors.onScrim)
                            .padding(4)
                            .background(colors.scrim.opacity(0.78), in: Circle())
                            .padding(3)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: playLabel))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title)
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
                        Text(verbatim: track.artistLine)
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
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: optionsLabel))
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
                    Text(verbatim: track.title)
                        .appFont(.init(size: 13, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(colors.text.opacity(0.88))
                        .lineLimit(1)
                    if !track.artistLine.isEmpty {
                        Text(verbatim: track.artistLine)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.text.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let duration = track.duration, duration.isFinite, duration > 0 {
                    Text(verbatim: Theme.TimeFormat.mmss(duration))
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
        let remoteQueue = link.remoteQueue
        let currentTrack: RemoteTrack? = {
            if let remoteQueue, remoteQueue.entries.indices.contains(remoteQueue.index) {
                return remoteQueue.entries[remoteQueue.index]
            }
            return state.track
        }()
        let upcoming: [RemoteTrack] = {
            guard let remoteQueue, remoteQueue.index + 1 < remoteQueue.entries.count else { return [] }
            return Array(remoteQueue.entries.dropFirst(remoteQueue.index + 1))
        }()
        let upcomingKeys = upcoming.map { $0.entry ?? $0.id }

        return ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                PlayerRemoteStatusPill(peer: peer, link: link, showContinueButton: true)

                if let current = currentTrack {
                    sectionHeadingVerbatim(PlayerText.format("Ahora suena en %@", locale: locale, peer.name))
                    remoteCurrentRow(current, isPlaying: isPlaying)
                }

                upNextHeader(upcomingCount: upcoming.count, context: "")

                modeControls

                if remoteQueue == nil {
                    HStack(spacing: Theme.Spacing.sm) {
                        OpenfySpinner(tint: colors.accentText, small: true)
                        Text("Cargando cola…")
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.text.opacity(0.76))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.md)
                    .accessibilityElement(children: .combine)
                } else if upcoming.isEmpty {
                    Text("No hay más canciones en la cola")
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, Theme.Spacing.md)
                } else {
                    sectionHeading("Siguiente en la cola")
                        .padding(.top, 2)

                    ForEach(Array(upcoming.enumerated()), id: \.offset) { index, track in
                        remoteUpcomingRow(
                            track: track,
                            key: track.entry ?? track.id,
                            index: index,
                            upcoming: upcoming,
                            upcomingKeys: upcomingKeys
                        )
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
            handleRemoteKeyPress(press, upcoming: upcoming, upcomingKeys: upcomingKeys)
        }
        .onChange(of: upcomingKeys) { _, ids in
            if let selected = selectedItemId, !ids.contains(selected) {
                selectedItemId = nil
            }
        }
    }

    private func remoteCurrentRow(_ track: RemoteTrack, isPlaying: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        return HStack(spacing: Theme.Spacing.sm) {
            ArtworkView(source: track.artwork, resolution: .sized(38), cornerRadius: colors.radii.art)
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    QueueMacPlayingIndicator(isPlaying: isPlaying && !reduceMotion, color: colors.accentText)
                    Text(verbatim: track.title)
                        .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(colors.accentText)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(shape.fill(colors.overlay.opacity(0.08)))
        .accessibilityElement(children: .combine)
        .accessibilityValue("Sonando")
    }

    private func remoteUpcomingRow(
        track: RemoteTrack,
        key: String,
        index: Int,
        upcoming: [RemoteTrack],
        upcomingKeys: [String]
    ) -> some View {
        let isSelected = selectedItemId == key
        let isHovered = hoveredItemId == key
        let isDropTarget = dropTargetId == key
        let total = upcoming.count
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        let removeLabel = PlayerText.format("Quitar %@ de la cola", locale: locale, track.title)
        let optionsLabel = PlayerText.format("Opciones de %@", locale: locale, track.title)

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
                Text(verbatim: track.title)
                    .appFont(.init(size: 14, relativeTo: .subheadline, emphasis: .semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)

                if !track.artist.isEmpty {
                    Text(verbatim: track.artist)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                removeRemoteItem(key: key, upcomingKeys: upcomingKeys)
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
            .accessibilityLabel(Text(verbatim: removeLabel))

            Menu {
                remoteTrackContextMenu(track: track, key: key, index: index, upcoming: upcoming, upcomingKeys: upcomingKeys)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(colors.text.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: optionsLabel))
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
                hoveredItemId = key
            } else if hoveredItemId == key {
                hoveredItemId = nil
            }
        }
        .onTapGesture(count: 2) {
            intent.perform(.jump(key))
        }
        .onTapGesture(count: 1) {
            selectedItemId = key
            listFocused = true
        }
        .draggable(key)
        .dropDestination(for: String.self) { droppedIds, _ in
            dropTargetId = nil
            guard let draggedKey = droppedIds.first, draggedKey != key else { return false }
            guard let fromIndex = upcomingKeys.firstIndex(of: draggedKey),
                  let targetIndex = upcomingKeys.firstIndex(of: key) else { return false }
            let destination = targetIndex > fromIndex ? targetIndex + 1 : targetIndex
            guard let command = QueueReorder.moveCommand(
                ids: upcomingKeys,
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: destination
            ) else { return false }
            intent.perform(command)
            selectedItemId = draggedKey
            return true
        } isTargeted: { targeted in
            dropTargetId = targeted ? key : (dropTargetId == key ? nil : dropTargetId)
        }
        .contextMenu {
            remoteTrackContextMenu(track: track, key: key, index: index, upcoming: upcoming, upcomingKeys: upcomingKeys)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func remoteTrackContextMenu(
        track: RemoteTrack,
        key: String,
        index: Int,
        upcoming: [RemoteTrack],
        upcomingKeys: [String]
    ) -> some View {
        Button {
            intent.perform(.jump(key))
        } label: {
            Label("Reproducir ahora", systemImage: "play.fill")
        }

        if upcoming.count > 1 {
            Button {
                moveRemote(key: key, upcoming: upcoming, upcomingKeys: upcomingKeys, direction: .up)
            } label: {
                Label("Subir", systemImage: "arrow.up")
            }
            .disabled(index == 0)

            Button {
                moveRemote(key: key, upcoming: upcoming, upcomingKeys: upcomingKeys, direction: .down)
            } label: {
                Label("Bajar", systemImage: "arrow.down")
            }
            .disabled(index + 1 >= upcoming.count)
        }

        if let url = PlayerTrackHelper.shareURL(for: track) {
            Divider()
            Button {
                PlatformActions.share([url])
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
            }
        }

        Divider()
        Button(role: .destructive) {
            removeRemoteItem(key: key, upcomingKeys: upcomingKeys)
        } label: {
            Label("Quitar de la cola", systemImage: "minus.circle")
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
                    moveLocal(queueItem.id, direction: .up)
                } label: {
                    Label("Subir", systemImage: "arrow.up")
                }
                .disabled(index == 0)

                Button {
                    moveLocal(queueItem.id, direction: .down)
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
                removeLocalItem(queueItem)
            } label: {
                Label("Quitar de la cola", systemImage: "minus.circle")
            }
        }
    }

    private func handleLocalKeyPress(_ press: KeyPress, upcoming: [QueueItem]) -> KeyPress.Result {
        guard !upcoming.isEmpty else { return .ignored }
        let option = press.modifiers.contains(.option)

        switch press.key {
        case .upArrow:
            if option, let id = selectedItemId {
                return moveLocal(id, direction: .up) ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(upcoming: upcoming, current: selectedItemId, direction: .up)
            return .handled

        case .downArrow:
            if option, let id = selectedItemId {
                return moveLocal(id, direction: .down) ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(upcoming: upcoming, current: selectedItemId, direction: .down)
            return .handled

        case .return:
            guard let id = selectedItemId else { return .ignored }
            intent.perform(.jump(id))
            return .handled

        case .delete, .deleteForward:
            guard let id = selectedItemId, let item = upcoming.first(where: { $0.id == id }) else { return .ignored }
            removeLocalItem(item)
            return .handled

        default:
            return .ignored
        }
    }

    private func handleRemoteKeyPress(
        _ press: KeyPress,
        upcoming: [RemoteTrack],
        upcomingKeys: [String]
    ) -> KeyPress.Result {
        guard !upcomingKeys.isEmpty else { return .ignored }
        let option = press.modifiers.contains(.option)

        switch press.key {
        case .upArrow:
            if option, let key = selectedItemId {
                return moveRemote(key: key, upcoming: upcoming, upcomingKeys: upcomingKeys, direction: .up)
                    ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(ids: upcomingKeys, current: selectedItemId, direction: .up)
            return .handled

        case .downArrow:
            if option, let key = selectedItemId {
                return moveRemote(key: key, upcoming: upcoming, upcomingKeys: upcomingKeys, direction: .down)
                    ? .handled : .ignored
            }
            selectedItemId = QueueReorder.adjacentSelection(ids: upcomingKeys, current: selectedItemId, direction: .down)
            return .handled

        case .return:
            guard let key = selectedItemId else { return .ignored }
            intent.perform(.jump(key))
            return .handled

        case .delete, .deleteForward:
            guard let key = selectedItemId, upcomingKeys.contains(key) else { return .ignored }
            removeRemoteItem(key: key, upcomingKeys: upcomingKeys)
            return .handled

        default:
            return .ignored
        }
    }

    @discardableResult
    private func moveLocal(_ id: String, direction: QueueReorder.Direction) -> Bool {
        let upcoming = playback.upcoming
        guard let command = QueueReorder.moveCommand(upcoming: upcoming, id: id, direction: direction) else {
            return false
        }
        intent.perform(command)
        selectedItemId = id
        if let newIndex = playback.upcoming.firstIndex(where: { $0.id == id }) {
            let title = playback.upcoming[newIndex].track.title
            PlatformFeedback.announce(PlayerText.format("%@, posición %lld", locale: locale, title, newIndex + 1))
        }
        return true
    }

    @discardableResult
    private func moveRemote(
        key: String,
        upcoming: [RemoteTrack],
        upcomingKeys: [String],
        direction: QueueReorder.Direction
    ) -> Bool {
        guard let currentIndex = upcomingKeys.firstIndex(of: key),
              let command = QueueReorder.moveCommand(ids: upcomingKeys, id: key, direction: direction) else {
            return false
        }
        let targetIndex = direction == .up ? currentIndex - 1 : currentIndex + 1
        intent.perform(command)
        selectedItemId = key
        let title = upcoming[currentIndex].title
        PlatformFeedback.announce(PlayerText.format("%@, posición %lld", locale: locale, title, targetIndex + 1))
        return true
    }

    private func removeLocalItem(_ item: QueueItem) {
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

    private func removeRemoteItem(key: String, upcomingKeys: [String]) {
        let nextSelected: String? = {
            guard selectedItemId == key, let idx = upcomingKeys.firstIndex(of: key) else {
                return selectedItemId
            }
            if idx + 1 < upcomingKeys.count { return upcomingKeys[idx + 1] }
            if idx > 0 { return upcomingKeys[idx - 1] }
            return nil
        }()
        intent.perform(.queueRemove(key))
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

    private func sectionHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .appFont(.init(size: 12, relativeTo: .footnote, emphasis: .semibold))
            .foregroundStyle(colors.text.opacity(0.68))
            .accessibilityAddTraits(.isHeader)
    }

    private func sectionHeadingVerbatim(_ title: String) -> some View {
        Text(verbatim: title)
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
