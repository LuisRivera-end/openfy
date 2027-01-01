import SwiftUI

struct QueueView: View {
    let context: String
    var sheetColors: OpenfyColors? = nil
    var onOpenCurrentOptions: (() -> Void)? = nil

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var settings: MixSettings
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showTransitions = false
    @State private var menuItem: QueueItem?

    private var modalColors: OpenfyColors {
        sheetColors ?? colors
    }

    private var modalBackground: Color {
        modalColors.style == .glass ? modalColors.glassSolid : modalColors.surface
    }

    var body: some View {
        if let peer = link?.target {
            RemoteQueueContent(peer: peer, sheetColors: sheetColors)
        } else {
            localQueueBody
        }
    }

    private var localQueueBody: some View {
        let items = playback.upcoming
        let upcomingRound = playback.nextRound

        return List {
            if let track = playback.current {
                sectionHeading("Ahora suena")
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: Theme.Spacing.sm, trailing: 0))
                currentRow(track)
                    .modifier(TrackSwipeActions(track: track))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("A continuación")
                        .appFont(.init(size: 16, relativeTo: .subheadline, emphasis: .bold))
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)

                    if !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Desde \(context)")
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.text.opacity(0.72))
                            .lineLimit(1)
                    }
                }
                .padding(.top, Theme.Spacing.xxs)

                controls
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 8, trailing: 0))

            if items.isEmpty && upcomingRound.isEmpty {
                Text("No hay más canciones en la cola")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.text.opacity(0.72))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.md)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            ForEach(items) { item in
                HStack(spacing: 0) {
                    Button {
                        playback.jump(toEntry: item.id)
                    } label: {
                        songRowContent(item.track, active: false)
                    }
                    .buttonStyle(.plain)

                    if items.count > 1 {
                        // Keep a non-button drag surface for List's long-press reorder gesture.
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(colors.text.opacity(0.62))
                            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                            .accessibilityHidden(true)
                    }

                    Button {
                        menuItem = item
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(colors.text.opacity(0.84))
                            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Opciones de la pista")
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        removeFromQueue(item)
                    } label: {
                        Label("Quitar de la cola", systemImage: "minus.circle")
                    }
                }
                .moveDisabled(items.count < 2)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            }
            .onMove { offsets, destination in
                // Ignore stale offsets if playback advanced during the drag.
                let current = playback.upcoming
                let ids = items.map(\.id)
                guard current.map(\.id) == ids else { return }
                playback.moveUpcoming(fromOffsets: offsets, toOffset: destination)
            }

            if !upcomingRound.isEmpty {
                sectionHeading("Siguiente vuelta · \(songCountText(upcomingRound.count))")
                    .padding(.top, Theme.Spacing.sm)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0))

                ForEach(Array(upcomingRound.enumerated()), id: \.element.id) { offset, item in
                    let track = item.track
                    Button {
                        playback.jumpToNextRound(offset)
                    } label: {
                        songRowContent(track, active: false)
                            .padding(.trailing, Theme.Size.minTouchTarget)
                    }
                    .buttonStyle(.plain)
                    .modifier(TrackSwipeActions(track: track))
                    .moveDisabled(true)
                    .accessibilityHint("Reproduce esta canción en la siguiente vuelta")
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                }
            }
        }
        .listStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.queue")
        .contentMargins(.bottom, 16, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .mask(queueEdgeFadeMask)
        .clipped()
        .sheet(item: $menuItem) { item in
            let currentItems = playback.upcoming
            let isFirst = item.id == currentItems.first?.id
            let isLast = item.id == currentItems.last?.id
            OpenfySheetMenu(
                header: OpenfySheetMenuHeader(
                    title: item.track.title,
                    subtitle: item.track.artistLine,
                    artwork: .remote(item.track.artwork)
                ),
                items: [
                    OpenfySheetMenuItem(
                        title: "Subir",
                        systemImage: "arrow.up",
                        isDisabled: isFirst
                    ) {
                        move(item.id, down: false)
                    },
                    OpenfySheetMenuItem(
                        title: "Bajar",
                        systemImage: "arrow.down",
                        isDisabled: isLast
                    ) {
                        move(item.id, down: true)
                    },
                    OpenfySheetMenuItem(
                        title: "Quitar de la cola",
                        systemImage: "minus.circle",
                        role: .destructive
                    ) {
                        removeFromQueue(item)
                    },
                ],
                dismissesSheet: true,
                scrollable: true
            )
            .environment(\.openfyColors, modalColors)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(modalColors.radii.shell)
            .presentationBackground(modalBackground)
        }
        .sheet(isPresented: $showTransitions) {
            NavigationStack {
                TransitionsSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { showTransitions = false }
                        }
                    }
            }
            .environment(\.openfyColors, modalColors)
            .tint(modalColors.accentText)
        }
    }

    // MARK: - Subviews

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .semibold))
            .foregroundStyle(colors.text.opacity(0.72))
            .accessibilityAddTraits(.isHeader)
    }

    private func currentRow(_ track: Track) -> some View {
        let isClay = colors.style == .clay
        return HStack(spacing: 0) {
            songRowContent(track, active: true)
                .accessibilityValue("Sonando")

            if let onOpenCurrentOptions {
                Button(action: onOpenCurrentOptions) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(colors.text.opacity(0.84))
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Opciones de la pista actual")
            }
        }
        .padding(.horizontal, isClay ? 8 : 0)
        .background {
            if isClay {
                RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
                    .fill(colors.overlay.opacity(0.08))
            }
        }
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.xs) {
            queueModeButton(
                title: "Aleatorio",
                symbol: "shuffle",
                active: playback.shuffleMode != .off,
                hasSparkle: playback.shuffleMode == .smart,
                accessibilityLabel: "Reproducción aleatoria",
                accessibilityValue: shuffleValue(playback.shuffleMode)
            ) {
                playback.cycleShuffleMode()
            }

            queueModeButton(
                title: "Repetir",
                symbol: playback.repeatMode == .one ? "repeat.1" : "repeat",
                active: playback.repeatMode != .off,
                hasSparkle: false,
                accessibilityLabel: "Repetir en reproductor ampliado",
                accessibilityValue: repeatValue(playback.repeatMode)
            ) {
                playback.cycleRepeatMode()
            }

            queueModeButton(
                title: "Mixup",
                symbol: "sparkles",
                active: settings.isTransitionsActive,
                hasSparkle: false,
                accessibilityLabel: "Mixup",
                accessibilityValue: settings.isTransitionsActive ? "Activado" : "Desactivado"
            ) {
                showTransitions = true
            }
        }
        .buttonStyle(.plain)
    }

    /// Unified queue mode control sharing the exact same single active indicator dot as the player transport & action row.
    private func queueModeButton(
        title: String,
        symbol: String,
        active: Bool,
        hasSparkle: Bool,
        accessibilityLabel: String,
        accessibilityValue: String,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Button(action: action) {
            PlayerControlLabel(title: title, symbol: symbol)
                .foregroundStyle(active ? colors.accentText : colors.text)
                .overlay(alignment: .bottom) {
                    if active {
                        Circle()
                            .fill(colors.accentText)
                            .frame(width: 4.5, height: 4.5)
                            .padding(.bottom, 4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hasSparkle {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(colors.accentText)
                            .padding(.top, 5)
                            .padding(.trailing, 7)
                    }
                }
                .background(shape.fill(colors.overlay.opacity(active ? 0.14 : 0.08)))
                .clipShape(shape)
                .overlay {
                    if colors.style == .minimal {
                        shape.strokeBorder(active ? colors.accentText.opacity(0.6) : colors.overlay.opacity(0.18), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func songRowContent(_ track: Track, active: Bool) -> some View {
        let isClay = colors.style == .clay
        return HStack(spacing: Theme.Spacing.sm) {
            ArtworkView(source: track.artwork, resolution: .sized(40), cornerRadius: colors.radii.art)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if active {
                        QueuePlayingIndicator(
                            isPlaying: playback.isPlaying && !reduceMotion,
                            color: colors.accentText
                        )
                    }
                    Text(track.title)
                        .appFont(.init(size: 15, relativeTo: .subheadline, emphasis: .semibold))
                        .foregroundStyle(isClay && active ? colors.accentText : colors.text)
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
        }
        .frame(minHeight: OpenfyLayout.rowMinHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var queueEdgeFadeMask: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, colors.overlay], startPoint: .top, endPoint: .bottom)
                .frame(height: 16)
            Rectangle().fill(colors.overlay)
            LinearGradient(colors: [colors.overlay, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
        }
    }

    // MARK: - Helpers

    private func removeFromQueue(_ item: QueueItem) {
        playback.removeUpcoming(id: item.id)
        Haptics.light()
    }

    private func move(_ id: String, down: Bool) {
        guard let offset = playback.upcoming.firstIndex(where: { $0.id == id }) else { return }
        playback.moveUpcoming(fromOffsets: IndexSet(integer: offset), toOffset: offset + (down ? 2 : -1))
    }

    private func shuffleValue(_ mode: ShuffleMode) -> String {
        switch mode {
        case .off: return "Desactivado"
        case .shuffle: return "Activado"
        case .smart: return "Inteligente"
        }
    }

    private func repeatValue(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return "Repetición: desactivada"
        case .all: return "Repetición: toda la cola"
        case .one: return "Repetición: una canción"
        }
    }
}

/// Compact 3-bar equalizer glyph indicating the currently playing track in the queue.
private struct QueuePlayingIndicator: View {
    let isPlaying: Bool
    let color: Color

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if isPlaying {
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: scenePhase != .active)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(alignment: .bottom, spacing: 1.5) {
                    bar(height: 4 + 6 * CGFloat(0.5 + 0.5 * sin(t * 7.5)))
                    bar(height: 4 + 7 * CGFloat(0.5 + 0.5 * sin(t * 9.2 + 1.4)))
                    bar(height: 4 + 5 * CGFloat(0.5 + 0.5 * sin(t * 6.4 + 2.8)))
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

    private func bar(height: CGFloat) -> some View {
        Capsule()
            .fill(color)
            .frame(width: 2.5, height: height)
    }
}
