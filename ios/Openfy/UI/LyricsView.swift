import SwiftUI

/// Full-screen lyrics sheet supporting synchronized line/word highlighting, plain text,
/// instrumental, not-found, loading, and retryable error states.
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
    @State private var resumeScrollTask: Task<Void, Never>?

    private static let manualScrollPauseNanoseconds: UInt64 = 4_000_000_000

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                header
                Divider().overlay(colors.line)
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            resumeAutoScroll()
        }
        .onDisappear {
            resumeScrollTask?.cancel()
            resumeScrollTask = nil
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(playback.current?.title ?? "Letras")
                    .font(.headline)
                    .foregroundStyle(colors.text)
                    .lineLimit(1)

                if let artist = playback.current?.artistLine, !artist.isEmpty {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar letras")
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.sm)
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
                    .tint(colors.accent)
                Text("Buscando letra…")
                    .font(.subheadline)
                    .foregroundStyle(colors.textMuted)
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
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let currentTime = livePosition(at: context.date)
            let activeIndex = activeLyricsLine(lines: lines, time: currentTime)

            ZStack(alignment: .bottom) {
                SyncedLyricsListView(
                    lines: lines,
                    activeIndex: activeIndex,
                    currentTime: currentTime,
                    credit: sourceCredit(for: source),
                    colors: colors,
                    reduceMotion: reduceMotion,
                    autoScrollPaused: autoScrollPaused,
                    onManualScrollChanged: beginManualScroll,
                    onManualScrollEnded: endManualScroll,
                    onSelectLine: { time in
                        playback.seek(to: time)
                        syncClockAnchor(position: time)
                        resumeAutoScroll()
                    }
                )

                if autoScrollPaused {
                    Button {
                        resumeAutoScroll()
                    } label: {
                        Label("Seguir reproducción", systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.onAccent)
                            .padding(.horizontal, Theme.Spacing.md)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .background(Capsule().fill(colors.accent))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, Theme.Spacing.md)
                    .accessibilityLabel("Seguir reproducción")
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
    }

    // MARK: - Plain lyrics

    private func plainContent(text: String, source: LyricsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(text)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(colors.text)
                    .lineSpacing(6)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let credit = sourceCredit(for: source) {
                    Text(credit)
                        .font(.footnote)
                        .foregroundStyle(colors.textMuted)
                        .padding(.top, Theme.Spacing.sm)
                }
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.lg)
        }
    }

    // MARK: - Status & empty views

    private func statusMessage(
        systemImage: String,
        title: String,
        iconColor: Color? = nil,
        source: LyricsSource?,
        showRetry: Bool
    ) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(iconColor ?? colors.textMuted)
                .accessibilityHidden(true)

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            if showRetry {
                Button {
                    lyrics.refresh()
                } label: {
                    Text("Reintentar")
                        .font(.headline)
                        .foregroundStyle(colors.accentText)
                        .padding(.horizontal, Theme.Spacing.lg)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .background(Capsule().strokeBorder(colors.line, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, Theme.Spacing.xs)
            }

            if let source, let credit = sourceCredit(for: source) {
                Text(credit)
                    .font(.footnote)
                    .foregroundStyle(colors.textMuted)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func beginManualScroll() {
        if !autoScrollPaused {
            autoScrollPaused = true
        }
        if resumeScrollTask != nil {
            resumeScrollTask?.cancel()
            resumeScrollTask = nil
        }
    }

    private func endManualScroll() {
        autoScrollPaused = true
        resumeScrollTask?.cancel()
        resumeScrollTask = Task {
            try? await Task.sleep(nanoseconds: Self.manualScrollPauseNanoseconds)
            guard !Task.isCancelled else { return }
            autoScrollPaused = false
            resumeScrollTask = nil
        }
    }

    private func resumeAutoScroll() {
        resumeScrollTask?.cancel()
        resumeScrollTask = nil
        autoScrollPaused = false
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

// MARK: - Synchronized lyrics scroll list

private struct SyncedLyricsListView: View {
    let lines: [LyricsLine]
    let activeIndex: Int?
    let currentTime: Double
    let credit: String?
    let colors: OpenfyColors
    let reduceMotion: Bool
    let autoScrollPaused: Bool
    let onManualScrollChanged: () -> Void
    let onManualScrollEnded: () -> Void
    let onSelectLine: (Double) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        lineRow(index: index, line: line)
                            .id(index)
                    }

                    if let credit {
                        Text(credit)
                            .font(.footnote)
                            .foregroundStyle(colors.textMuted)
                            .padding(.top, Theme.Spacing.lg)
                            .padding(.bottom, Theme.Spacing.xl)
                    }
                }
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xl)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { _ in
                        onManualScrollChanged()
                    }
                    .onEnded { _ in
                        onManualScrollEnded()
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

    @ViewBuilder
    private func lineRow(index: Int, line: LyricsLine) -> some View {
        let isActive = activeIndex == index
        let isPast = activeIndex != nil && index < activeIndex!
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            Text("···")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isActive ? colors.text : colors.textMuted.opacity(0.6))
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            Button {
                onSelectLine(line.time)
            } label: {
                lineText(index: index, line: line, isActive: isActive, isPast: isPast)
                    .font(isActive ? .title2.weight(.bold) : .title2.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(line.text)
            .accessibilityHint("Toca dos veces para ir a este momento")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    private func lineText(index: Int, line: LyricsLine, isActive: Bool, isPast: Bool) -> Text {
        if isActive && !line.words.isEmpty {
            let nextLineTime = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            let activeWord = activeLyricsWord(line: line, nextLineTime: nextLineTime, time: currentTime)
            return wordHighlightedText(line: line, activeWord: activeWord)
        }
        let color = isActive
            ? colors.text
            : colors.textMuted.opacity(isPast ? 0.65 : 0.85)
        return Text(line.text)
            .foregroundStyle(color)
    }

    private func wordHighlightedText(line: LyricsLine, activeWord: ActiveLyricsWord?) -> Text {
        var attributed = AttributedString()
        let activeWordIndex = activeWord?.index ?? -1
        for (wordIndex, word) in line.words.enumerated() {
            var segment = AttributedString(word.text)
            if wordIndex < activeWordIndex {
                segment.foregroundColor = colors.text
            } else if wordIndex == activeWordIndex {
                segment.foregroundColor = colors.accentText
            } else {
                segment.foregroundColor = colors.textMuted
            }
            attributed.append(segment)
        }
        return Text(attributed)
    }

    private func scrollToActive(using proxy: ScrollViewProxy, animated: Bool) {
        guard let target = activeIndex else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) {
                proxy.scrollTo(target, anchor: .center)
            }
        } else {
            proxy.scrollTo(target, anchor: .center)
        }
    }
}
