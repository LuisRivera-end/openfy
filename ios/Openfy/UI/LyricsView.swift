import SwiftUI

/// Lyrics view supporting synchronized line/word highlighting (while playing and paused),
/// plain text, instrumental, not-found, loading, and retryable error states.
struct LyricsView: View {
    var embedded = false
    @EnvironmentObject private var lyrics: LyricsModel
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var anchorPosition: Double = 0
    @State private var anchorDate: Date = Date()
    @State private var autoScrollPaused = false

    var body: some View {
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
            syncClockAnchor(position: newPosition)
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
        let isPlaying = playback.status == .playing
        let hasWordTiming = lines.contains { !$0.words.isEmpty }
        let interval: TimeInterval = hasWordTiming ? 0.05 : 0.1

        return TimelineView(.animation(minimumInterval: interval, paused: !isPlaying)) { context in
            let currentTime = livePosition(at: context.date)
            let activeIndex = resolvedActiveIndex(lines: lines, time: currentTime, isPlaying: isPlaying)

            ZStack(alignment: .bottom) {
                SyncedLyricsListView(
                    lines: lines,
                    activeIndex: activeIndex,
                    currentTime: currentTime,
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
        }
    }

    // MARK: - Plain lyrics

    private func plainContent(text: String, source: LyricsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(text)
                    .font(OpenfyType.font(size: 26, weight: .bold, relativeTo: .title2))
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
                .font(OpenfyType.font(size: 24, weight: .bold, relativeTo: .title2))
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

    private func syncClockAnchor(position: Double) {
        anchorPosition = position
        anchorDate = Date()
    }

    private func livePosition(at date: Date) -> Double {
        guard playback.status == .playing else {
            return playback.position
        }
        let elapsed = max(0, min(date.timeIntervalSince(anchorDate), 0.75))
        return anchorPosition + elapsed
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
    let currentTime: Double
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
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            lineRow(index: index, line: line)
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
                .font(OpenfyType.font(size: 22, weight: .bold, relativeTo: .title3))
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(0.36))
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            Button {
                onSelectLine(line.time)
            } label: {
                lineText(index: index, line: line, isActive: isActive, isPast: isPast)
                    .font(OpenfyType.font(size: 26, weight: .bold, relativeTo: .title2))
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: isActive)
            .accessibilityLabel(line.text)
            .accessibilityHint("Toca dos veces para ir a este momento")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func lineText(index: Int, line: LyricsLine, isActive: Bool, isPast: Bool) -> some View {
        if isActive && !line.words.isEmpty {
            let next = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            if let word = activeLyricsWord(line: line, nextLineTime: next, time: currentTime), word.index >= 0 {
                let layers = highlightedWords(line, current: word)
                Text(layers.text)
                    .background(alignment: .leading) {
                        if !reduceMotion {
                            Text(layers.glow)
                                .blur(radius: 5)
                                .accessibilityHidden(true)
                        }
                    }
            } else {
                Text(line.text).foregroundStyle(colors.text)
            }
        } else {
            Text(line.text)
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(isPast ? 0.64 : 0.68))
        }
    }

    // Keep identical line breaks in both layers. Only the sung part casts a glow.
    private func highlightedWords(_ line: LyricsLine, current: ActiveLyricsWord)
        -> (text: AttributedString, glow: AttributedString) {
        let ink = colors.isDark ? Color.white : colors.text
        var text = AttributedString()
        var glow = AttributedString()
        func append(_ string: String, light: Double, halo: Double) {
            var part = AttributedString(string)
            part.foregroundColor = ink.opacity(light)
            text.append(part)
            if !reduceMotion {
                part.foregroundColor = ink.opacity(halo)
                glow.append(part)
            }
        }
        for (index, word) in line.words.enumerated() {
            if index == current.index && !reduceMotion {
                let length = max(1, word.text.trimmingCharacters(in: .whitespaces).count)
                let cursor = current.progress * Double(length)
                for (offset, character) in word.text.enumerated() {
                    let amount = min(1, max(0, cursor - Double(offset)))
                    append(String(character), light: 0.64 + 0.36 * amount, halo: 0.72 * amount)
                }
            } else if index <= current.index {
                append(word.text, light: 1, halo: 0.24)
            } else {
                append(word.text, light: 0.60, halo: 0)
            }
        }
        return (text, glow)
    }

    private func scrollToActive(using proxy: ScrollViewProxy, animated: Bool) {
        guard let target = activeIndex else { return }
        let anchor = UnitPoint(x: 0.5, y: 0.30)
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(target, anchor: anchor)
            }
        } else {
            proxy.scrollTo(target, anchor: anchor)
        }
    }
}
