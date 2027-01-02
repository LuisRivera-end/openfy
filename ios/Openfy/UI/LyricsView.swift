import SwiftUI

/// Lyrics view supporting synchronized line/word highlighting (while playing and paused),
/// plain text, instrumental, not-found, loading, and retryable error states.
struct LyricsView: View {
    var embedded = false
    @EnvironmentObject private var lyrics: LyricsModel
    @EnvironmentObject private var playback: PlaybackController
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var clock: LyricsClock?
    @State private var lastBoundary = Date.distantPast
    @State private var autoScrollPaused = false

    private struct Wake: Equatable {
        let clock: LyricsClock
        let hidden: Bool
    }

    var body: some View {
        if link?.target != nil {
            VStack(spacing: 0) {
                if !embedded {
                    remoteHeader
                    OpenfyDivider()
                }
                RemoteLyricsContent()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("openfy.player.lyrics")
            }
            .background { if !embedded { colors.bg.ignoresSafeArea() } }
        } else {
            localBody
        }
    }

    private var remoteHeader: some View {
        let track = intent?.state.track
        return HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                if let title = track?.title {
                    Text(verbatim: title)
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                } else {
                    Text("Letras")
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                }

                if let artist = track?.artist, !artist.isEmpty {
                    Text(verbatim: artist)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.76))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Cerrar letras"))
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .padding(.vertical, Theme.Spacing.xs)
    }

    private var localBody: some View {
        VStack(spacing: 0) {
            if !embedded {
                header
                OpenfyDivider()
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("openfy.player.lyrics")
        }
        .background { if !embedded { colors.bg.ignoresSafeArea() } }
        .onAppear {
            syncClockAnchor(position: playback.position)
        }
        .onChange(of: playback.position) { _, newPosition in
            syncClockAnchor(position: newPosition, smooth: true)
        }
        .onChange(of: playback.status) { _, _ in
            syncClockAnchor(position: playback.position)
        }
        .onChange(of: playback.current?.songId) { _, _ in
            syncClockAnchor(position: playback.position)
            autoScrollPaused = false
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(playback.current?.title ?? "Letras")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                    .lineLimit(1)

                if let artist = playback.current?.artistLine, !artist.isEmpty {
                    Text(artist)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.76))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar letras")
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .padding(.vertical, Theme.Spacing.xs)
    }

    // MARK: - Content states

    @ViewBuilder
    private var content: some View {
        switch lyrics.state {
        case .idle:
            statusMessage(
                systemImage: "music.note.list",
                title: "Reproduce una canción para ver su letra.",
                source: nil,
                showRetry: false
            )

        case .loading:
            VStack(spacing: Theme.Spacing.md) {
                ProgressView()
                    .tint(colors.accentText)
                Text("Buscando letra…")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.text.opacity(0.76))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)

        case let .failed(message):
            statusMessage(
                systemImage: "exclamationmark.triangle",
                title: message,
                iconColor: colors.danger,
                source: nil,
                showRetry: true
            )

        case let .loaded(result):
            loadedContent(result)
        }
    }

    @ViewBuilder
    private func loadedContent(_ result: LyricsResult) -> some View {
        switch result.status {
        case .notFound:
            statusMessage(
                systemImage: "quote.bubble",
                title: "No encontramos letras para esta canción.",
                source: nil,
                showRetry: true
            )

        case .instrumental:
            statusMessage(
                systemImage: "music.note",
                title: "Instrumental",
                source: result.source,
                showRetry: false
            )

        case .error:
            let message = result.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            statusMessage(
                systemImage: "exclamationmark.triangle",
                title: message.isEmpty ? LyricsRepository.defaultErrorMessage : message,
                iconColor: colors.danger,
                source: nil,
                showRetry: true
            )

        case .synced where !result.lines.isEmpty:
            syncedContent(lines: result.lines, source: result.source)

        case .plain, .synced:
            plainContent(text: result.plainText, source: result.source)
        }
    }

    // MARK: - Synchronized lyrics

    private func syncedContent(lines: [LyricsLine], source: LyricsSource) -> some View {
        let clock = self.clock ?? LyricsClock(position: playback.position, playing: playback.status == .playing)
        let time = clock.time(at: lastBoundary)
        let activeIndex = resolvedActiveIndex(lines: lines, time: time, isPlaying: clock.playing)

        return ZStack(alignment: .bottom) {
            SyncedLyricsListView(
                lines: lines,
                activeIndex: activeIndex,
                clock: clock,
                credit: sourceCredit(for: source),
                colors: colors,
                reduceMotion: reduceMotion,
                autoScrollPaused: autoScrollPaused,
                onManualScrollStarted: {
                    if !autoScrollPaused {
                        autoScrollPaused = true
                    }
                },
                onSelectLine: { time in
                    playback.seek(to: time)
                    syncClockAnchor(position: time)
                    autoScrollPaused = false
                }
            )

            if autoScrollPaused {
                Button {
                    autoScrollPaused = false
                } label: {
                    Label("Seguir reproducción", systemImage: "arrow.down.circle.fill")
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.onAccent)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .background(colors.accent, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .padding(.bottom, Theme.Spacing.md)
                .accessibilityLabel("Seguir reproducción")
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: autoScrollPaused)
        .task(id: Wake(clock: clock, hidden: scenePhase == .background)) {
            // The player supplies a fresh clock twice a second. Wake between samples
            // only when a line starts, including several short lines in one sample.
            guard clock.playing, scenePhase != .background else { return }
            var index = (activeIndex ?? -1) + 1
            while index < lines.count, let wake = clock.wakeDate(for: lines[index].time) {
                do {
                    try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow)))
                } catch { return }
                guard !Task.isCancelled else { return }
                lastBoundary = Date()
                index += 1
            }
        }
    }

    // MARK: - Plain lyrics

    private func plainContent(text: String, source: LyricsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(text)
                    .appFont(.init(size: 26, relativeTo: .title2, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineSpacing(6)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let credit = sourceCredit(for: source) {
                    Text(credit)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.68))
                        .padding(.top, Theme.Spacing.sm)
                }
            }
            .padding(.horizontal, embedded ? 0 : OpenfyLayout.gutter)
            .padding(.vertical, Theme.Spacing.lg)
        }
        .mask(lyricsEdgeFadeMask(colors.overlay))
    }

    // MARK: - Status & empty views

    private func statusMessage(
        systemImage: String,
        title: String,
        iconColor: Color? = nil,
        source: LyricsSource?,
        showRetry: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.title)
                .foregroundStyle(iconColor ?? colors.text.opacity(0.72))
                .accessibilityHidden(true)

            Text(title)
                .appFont(.init(size: 24, relativeTo: .title2, emphasis: .bold))
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showRetry {
                Button {
                    lyrics.refresh()
                } label: {
                    Text("Reintentar")
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                        .padding(.horizontal, Theme.Spacing.lg)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .background(
                            RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                                .strokeBorder(colors.text.opacity(0.28), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous))
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .padding(.top, Theme.Spacing.xs)
            }

            if let source, let credit = sourceCredit(for: source) {
                Text(credit)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.68))
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(.horizontal, embedded ? 0 : OpenfyLayout.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: - Helpers

    private func syncClockAnchor(position: Double, smooth: Bool = false) {
        clock = LyricsClock(position: position, playing: playback.status == .playing, previous: smooth ? clock : nil)
    }

    /// Keeps the current line highlighted while paused, including paused playback before the first timed line.
    private func resolvedActiveIndex(lines: [LyricsLine], time: Double, isPlaying: Bool) -> Int? {
        if let active = activeLyricsLine(lines: lines, time: time) {
            return active
        }
        guard !isPlaying, !lines.isEmpty else { return nil }
        return lines.firstIndex { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? 0
    }

    private func sourceCredit(for source: LyricsSource) -> String? {
        switch source {
        case .lrclib:
            return "Fuente: LRCLIB"
        case .youtube:
            return "Fuente: YouTube Music"
        case .embedded:
            return "Fuente: Letra incrustada"
        case .none:
            return nil
        }
    }
}

private func lyricsEdgeFadeMask(_ opaque: Color) -> some View {
    VStack(spacing: 0) {
        LinearGradient(colors: [.clear, opaque], startPoint: .top, endPoint: .bottom)
            .frame(height: 24)
        Rectangle().fill(opaque)
        LinearGradient(colors: [opaque, .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 32)
    }
}

// MARK: - Synchronized lyrics scroll list

private struct SyncedLyricsListView: View {
    let lines: [LyricsLine]
    let activeIndex: Int?
    let clock: LyricsClock
    let credit: String?
    let colors: OpenfyColors
    let reduceMotion: Bool
    let autoScrollPaused: Bool
    let onManualScrollStarted: () -> Void
    let onSelectLine: (Double) -> Void

    var body: some View {
        GeometryReader { viewport in
            let anchorTop = max(24, viewport.size.height * 0.28)
            let anchorBottom = max(40, viewport.size.height - anchorTop - 56)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        ForEach(lines.indices, id: \.self) { index in
                            lineRow(index: index, line: lines[index])
                                .id(index)
                        }

                        if let credit {
                            Text(credit)
                                .openfyFont(.bodySmall)
                                .foregroundStyle(colors.text.opacity(0.64))
                                .padding(.top, Theme.Spacing.lg)
                        }
                    }
                    .padding(.top, anchorTop)
                    .padding(.bottom, anchorBottom)
                }
                .mask(lyricsEdgeFadeMask(colors.overlay))
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { _ in
                            onManualScrollStarted()
                        }
                )
                .onAppear {
                    scrollToActive(using: proxy, animated: false)
                }
                .onChange(of: activeIndex) { _, _ in
                    guard !autoScrollPaused else { return }
                    scrollToActive(using: proxy, animated: !reduceMotion)
                }
                .onChange(of: autoScrollPaused) { _, paused in
                    guard !paused else { return }
                    scrollToActive(using: proxy, animated: !reduceMotion)
                }
            }
        }
    }

    @ViewBuilder
    private func lineRow(index: Int, line: LyricsLine) -> some View {
        let isActive = activeIndex == index
        let isPast = activeIndex.map { index < $0 } ?? false
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            Text("···")
                .appFont(.init(size: 22, relativeTo: .title3, emphasis: .bold))
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(0.36))
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            Button {
                onSelectLine(line.time)
            } label: {
                lineText(index: index, line: line, isActive: isActive, isPast: isPast)
                    .appFont(.init(size: 26, relativeTo: .title2, emphasis: .bold))
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .shadow(
                        color: (!reduceMotion && isActive && line.words.isEmpty) ? colors.text.opacity(0.34) : .clear,
                        radius: 10,
                        x: 0,
                        y: 0
                    )
                    .scaleEffect(isActive || reduceMotion ? 1.0 : 0.96, anchor: .leading)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(reduceMotion ? nil : .smooth(duration: 0.38), value: isActive)
            .accessibilityLabel(line.text)
            .accessibilityHint("Toca dos veces para ir a este momento")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func lineText(index: Int, line: LyricsLine, isActive: Bool, isPast: Bool) -> some View {
        if isActive && !line.words.isEmpty {
            let next = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            TimedLyricsText(
                line: line, nextTime: next, clock: clock,
                ink: colors.isDark ? .white : colors.text, reduceMotion: reduceMotion
            )
        } else {
            Text(line.text)
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(isPast ? 0.64 : 0.68))
        }
    }

    private func scrollToActive(using proxy: ScrollViewProxy, animated: Bool) {
        guard let target = activeIndex else { return }
        let anchor = UnitPoint(x: 0.5, y: 0.30)
        if animated {
            let line = lines[target]
            let next = lines[(target + 1)...].first { $0.time > line.time }?.time
            withAnimation(.smooth(duration: LyricsMotion.scrollDuration(line: line, nextTime: next))) {
                proxy.scrollTo(target, anchor: anchor)
            }
        } else {
            proxy.scrollTo(target, anchor: anchor)
        }
    }
}
