import AppKit
import SwiftUI

/// Pure following state machine for synchronized lyrics, tested by `MacPlayerTests`.
struct LyricsFollowState: Equatable, Sendable {
    var autoScrollPaused: Bool = false
    var trackId: String?

    mutating func onUserScroll() {
        autoScrollPaused = true
    }

    mutating func onSelectLine() {
        autoScrollPaused = false
    }

    mutating func onResumeFollow() {
        autoScrollPaused = false
    }

    mutating func onTrackChanged(_ newTrackId: String?) {
        guard newTrackId != trackId else { return }
        trackId = newTrackId
        autoScrollPaused = false
    }

    /// Keeps the current line highlighted while paused, including paused playback before the first timed line.
    static func resolvedActiveIndex(lines: [LyricsLine], time: Double, isPlaying: Bool) -> Int? {
        if let active = activeLyricsLine(lines: lines, time: time) {
            return active
        }
        guard !isPlaying, !lines.isEmpty else { return nil }
        return lines.firstIndex { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? 0
    }

    static func sourceCredit(for source: LyricsSource) -> String? {
        switch source {
        case .lrclib: return "Fuente: LRCLIB"
        case .youtube: return "Fuente: YouTube Music"
        case .embedded: return "Fuente: Letra incrustada"
        case .none: return nil
        }
    }
}

/// Lyrics panel content used in the shell's right side panel, the expanded player, and Big Picture Classic.
/// Only the inner synchronized viewport reads `PlaybackIntent.position`, keeping outer views free from playhead ticks.
struct LyricsPanel: View {
    private let intent: PlaybackIntent
    private let link: LinkModel
    private let playback: PlaybackController
    @ObservedObject private var lyrics: LyricsModel
    private let fontSize: CGFloat
    private let topPaddingFraction: CGFloat
    private let edgeFadeFraction: CGFloat
    private let bottomInset: CGFloat
    private let onUserActivity: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        let mac = MacServices.shared
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        _lyrics = ObservedObject(wrappedValue: mac.services.lyrics)
        self.fontSize = 22
        self.topPaddingFraction = 0.24
        self.edgeFadeFraction = ImmersiveLayout.BigPicture.lyricsEdge
        self.bottomInset = 0
        self.onUserActivity = nil
    }

    init(
        intent: PlaybackIntent = MacServices.shared.intent,
        link: LinkModel = MacServices.shared.link,
        playback: PlaybackController = MacServices.shared.services.playback,
        lyrics: LyricsModel = MacServices.shared.services.lyrics,
        fontSize: CGFloat = 22,
        topPaddingFraction: CGFloat = 0.24,
        edgeFadeFraction: CGFloat = ImmersiveLayout.BigPicture.lyricsEdge,
        bottomInset: CGFloat = 0,
        onUserActivity: (() -> Void)? = nil
    ) {
        self.intent = intent
        self.link = link
        self.playback = playback
        _lyrics = ObservedObject(wrappedValue: lyrics)
        self.fontSize = fontSize
        self.topPaddingFraction = topPaddingFraction
        self.edgeFadeFraction = edgeFadeFraction
        self.bottomInset = bottomInset
        self.onUserActivity = onUserActivity
    }

    var body: some View {
        Group {
            if let peer = link.target, intent.state.track?.id != playback.current?.songId {
                remoteLyricsPlaceholder(peer: peer)
            } else {
                localLyricsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.lyrics")
    }

    @ViewBuilder
    private var localLyricsContent: some View {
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
            LyricsSyncedViewport(
                lines: result.lines,
                source: result.source,
                intent: intent,
                link: link,
                fontSize: fontSize,
                topPaddingFraction: topPaddingFraction,
                edgeFadeFraction: edgeFadeFraction,
                bottomInset: bottomInset,
                onUserActivity: onUserActivity
            )

        case .plain, .synced:
            plainContent(text: result.plainText, source: result.source)
        }
    }

    private func remoteLyricsPlaceholder(peer: LinkPeer) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            PlayerRemoteStatusPill(peer: peer, link: link, showContinueButton: true)

            if let track = intent.state.track {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .appFont(.init(size: 20, relativeTo: .title3, emphasis: .bold))
                        .foregroundStyle(colors.text)
                    if !track.artist.isEmpty {
                        Text(track.artist)
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(colors.text.opacity(0.76))
                    }
                }
            }

            Text("Las letras sincronizadas se muestran cuando la canción suena en esta Mac.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Spacing.md)
    }

    private func plainContent(text: String, source: LyricsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(text)
                    .appFont(.init(size: fontSize, relativeTo: .title2, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineSpacing(6)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let credit = LyricsFollowState.sourceCredit(for: source) {
                    Text(credit)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.text.opacity(0.66))
                        .padding(.top, Theme.Spacing.sm)
                }
            }
            .padding(.vertical, Theme.Spacing.lg)
            .padding(.bottom, bottomInset)
        }
        .mask(lyricsEdgeMask(edgeFraction: edgeFadeFraction))
    }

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
                .appFont(.init(size: 22, relativeTo: .title2, emphasis: .bold))
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showRetry {
                Button {
                    onUserActivity?()
                    lyrics.refresh()
                } label: {
                    Label("Reintentar", systemImage: "arrow.clockwise")
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                                .fill(colors.overlay.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                                .strokeBorder(colors.text.opacity(0.24), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous))
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityIdentifier("openfy.lyrics.retry")
            }

            if let source, let credit = LyricsFollowState.sourceCredit(for: source) {
                Text(credit)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.68))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func lyricsEdgeMask(edgeFraction: CGFloat) -> some View {
        GeometryReader { proxy in
            let fade = max(16, min(64, proxy.size.height * edgeFraction))
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, colors.overlay], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
                Rectangle().fill(colors.overlay)
                LinearGradient(colors: [colors.overlay, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
            }
        }
    }
}

// MARK: - Synchronized Viewport (isolated playhead reader)

/// Leaf view that reads `PlaybackIntent.position` and drives smooth line/word progression.
private struct LyricsSyncedViewport: View {
    let lines: [LyricsLine]
    let source: LyricsSource
    let intent: PlaybackIntent
    let link: LinkModel
    let fontSize: CGFloat
    let topPaddingFraction: CGFloat
    let edgeFadeFraction: CGFloat
    let bottomInset: CGFloat
    let onUserActivity: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var clock: LyricsClock?
    @State private var lastBoundary = Date.distantPast
    @State private var follow = LyricsFollowState()
    @State private var hoveredIndex: Int?

    var body: some View {
        let state = intent.state
        let playing = state.status == .playing
        let position = intent.position
        let activeClock = clock ?? LyricsClock(position: position, playing: playing)
        let nowTime = activeClock.time(at: lastBoundary)
        let activeIndex = LyricsFollowState.resolvedActiveIndex(lines: lines, time: nowTime, isPlaying: activeClock.playing)

        ZStack(alignment: .bottom) {
            GeometryReader { viewport in
                let anchorTop = max(24, viewport.size.height * topPaddingFraction)
                let anchorBottom = max(48, viewport.size.height - anchorTop - 56) + bottomInset
                let edgeFade = max(18, min(64, viewport.size.height * edgeFadeFraction))

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                            ForEach(lines.indices, id: \.self) { index in
                                lineRow(index: index, line: lines[index], activeIndex: activeIndex, clock: activeClock)
                                    .id(index)
                            }

                            footerCredit
                        }
                        .padding(.top, anchorTop)
                        .padding(.bottom, anchorBottom)
                        .background(
                            LyricsScrollWheelObserver {
                                if !follow.autoScrollPaused {
                                    follow.onUserScroll()
                                }
                                onUserActivity?()
                            }
                        )
                    }
                    .mask(
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, colors.overlay], startPoint: .top, endPoint: .bottom)
                                .frame(height: edgeFade)
                            Rectangle().fill(colors.overlay)
                            LinearGradient(colors: [colors.overlay, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: edgeFade)
                        }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 10)
                            .onChanged { _ in
                                if !follow.autoScrollPaused {
                                    follow.onUserScroll()
                                }
                                onUserActivity?()
                            }
                    )
                    .onAppear {
                        scrollToActive(activeIndex: activeIndex, using: proxy, animated: false)
                    }
                    .onChange(of: activeIndex) { _, next in
                        guard !follow.autoScrollPaused else { return }
                        scrollToActive(activeIndex: next, using: proxy, animated: !reduceMotion)
                    }
                    .onChange(of: follow.autoScrollPaused) { _, paused in
                        guard !paused else { return }
                        scrollToActive(activeIndex: activeIndex, using: proxy, animated: !reduceMotion)
                    }
                }
            }

            if follow.autoScrollPaused {
                Button {
                    follow.onResumeFollow()
                    onUserActivity?()
                } label: {
                    Label("Seguir reproducción", systemImage: "arrow.down.circle.fill")
                        .openfyFont(.labelMedium)
                        .fontWeight(.semibold)
                        .foregroundStyle(colors.onAccent)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: 34)
                        .background(colors.accent, in: Capsule())
                        .shadow(color: colors.scrim.opacity(0.32), radius: 8, y: 3)
                        .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .padding(.bottom, Theme.Spacing.md + bottomInset)
                .accessibilityLabel("Seguir reproducción")
                .accessibilityIdentifier("openfy.lyrics.follow")
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: follow.autoScrollPaused)
        .onAppear {
            follow.onTrackChanged(state.track?.id)
            syncClock(position: position, playing: playing, smooth: false)
        }
        .onChange(of: position) { _, updated in
            syncClock(position: updated, playing: playing, smooth: true)
        }
        .onChange(of: state.status) { _, _ in
            syncClock(position: intent.position, playing: intent.state.status == .playing, smooth: false)
        }
        .onChange(of: state.track?.id) { _, nextId in
            follow.onTrackChanged(nextId)
            syncClock(position: intent.position, playing: intent.state.status == .playing, smooth: false)
        }
        .task(id: LyricsWakeKey(clock: activeClock, active: scenePhase == .active)) {
            guard scenePhase == .active, activeClock.playing else { return }
            var index = (activeIndex ?? -1) + 1
            while index < lines.count, let wake = activeClock.wakeDate(for: lines[index].time) {
                do {
                    try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow)))
                } catch { return }
                guard !Task.isCancelled else { return }
                lastBoundary = Date()
                index += 1
            }
        }
    }

    private struct LyricsWakeKey: Equatable {
        let clock: LyricsClock
        let active: Bool
    }

    @ViewBuilder
    private func lineRow(index: Int, line: LyricsLine, activeIndex: Int?, clock: LyricsClock) -> some View {
        let isActive = activeIndex == index
        let isPast = activeIndex.map { index < $0 } ?? false
        let isHovered = hoveredIndex == index
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            Text("···")
                .appFont(.init(size: max(18, fontSize - 4), relativeTo: .title3, emphasis: .bold))
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(0.36))
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            let idleOpacity: Double = follow.autoScrollPaused
                ? (isPast ? 0.78 : 0.84)
                : (isPast ? 0.56 : 0.66)

            Button {
                intent.perform(.seek(line.time))
                syncClock(position: line.time, playing: intent.state.status == .playing, smooth: false)
                follow.onSelectLine()
                onUserActivity?()
            } label: {
                lineText(index: index, line: line, isActive: isActive, idleOpacity: isHovered ? 0.92 : idleOpacity, clock: clock)
                    .appFont(.init(size: fontSize, relativeTo: .title2, emphasis: .bold))
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .shadow(
                        color: (!reduceMotion && isActive && line.words.isEmpty) ? colors.text.opacity(0.32) : .clear,
                        radius: 10
                    )
                    .scaleEffect(isActive || reduceMotion ? 1.0 : 0.96, anchor: .leading)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                if hovering {
                    hoveredIndex = index
                } else if hoveredIndex == index {
                    hoveredIndex = nil
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: isActive)
            .accessibilityLabel(line.text)
            .accessibilityHint("Haz clic para ir a este momento")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func lineText(
        index: Int,
        line: LyricsLine,
        isActive: Bool,
        idleOpacity: Double,
        clock: LyricsClock
    ) -> some View {
        if isActive && !line.words.isEmpty {
            let next = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            TimedLyricsText(
                line: line,
                nextTime: next,
                clock: clock,
                ink: colors.isDark ? .white : colors.text,
                reduceMotion: reduceMotion
            )
        } else {
            Text(line.text)
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(idleOpacity))
        }
    }

    private var footerCredit: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let credit = LyricsFollowState.sourceCredit(for: source) {
                Text("\(credit) · Haz clic en cualquier verso para saltar")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.62))
            } else {
                Text("Haz clic en cualquier verso para saltar")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.text.opacity(0.62))
            }
        }
        .padding(.top, Theme.Spacing.lg)
    }

    private func syncClock(position: Double, playing: Bool, smooth: Bool) {
        clock = LyricsClock(position: position, playing: playing, previous: smooth ? clock : nil)
    }

    private func scrollToActive(activeIndex: Int?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let target = activeIndex, lines.indices.contains(target) else { return }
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

/// Observes genuine user scroll gestures on the enclosing `NSScrollView` without reacting to programmatic `scrollTo`.
private struct LyricsScrollWheelObserver: NSViewRepresentable {
    let onUserScroll: () -> Void

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.onUserScroll = onUserScroll }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }

    @MainActor
    final class Probe: NSView {
        var onUserScroll: () -> Void = {}
        private weak var observedScrollView: NSScrollView?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            detach()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        private func attach() {
            detach()
            guard let scrollView = enclosingScrollView else { return }
            observedScrollView = scrollView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(liveScrollStarted),
                name: NSScrollView.willStartLiveScrollNotification,
                object: scrollView
            )
        }

        private func detach() {
            if let observedScrollView {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSScrollView.willStartLiveScrollNotification,
                    object: observedScrollView
                )
            }
            observedScrollView = nil
        }

        @objc private func liveScrollStarted() {
            onUserScroll()
        }

        func stop() {
            detach()
            onUserScroll = {}
        }
    }
}
