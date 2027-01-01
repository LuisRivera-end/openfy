import AppKit
import Observation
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

    static func sourceCredit(for source: LyricsSource, locale: Locale = Locale(identifier: "es")) -> String? {
        switch source {
        case .lrclib: return PlayerText.localized("Fuente: LRCLIB", locale: locale)
        case .youtube: return PlayerText.localized("Fuente: YouTube Music", locale: locale)
        case .embedded: return PlayerText.localized("Fuente: Letra incrustada", locale: locale)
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
    @Environment(\.locale) private var locale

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
        intent: PlaybackIntent,
        link: LinkModel,
        playback: PlaybackController,
        lyrics: LyricsModel,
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
            if link.target != nil {
                remoteLyricsContent
            } else {
                localLyricsContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.lyrics")
    }

    // MARK: - Remote Lyrics

    @ViewBuilder
    private var remoteLyricsContent: some View {
        let state = intent.state
        if state.track == nil {
            if state.status == .loading {
                loadingView
            } else {
                statusMessage(
                    systemImage: "music.note.list",
                    title: PlayerText.localized("Reproduce una canción para ver su letra.", locale: locale),
                    source: nil,
                    showRetry: false
                )
            }
        } else if let remoteLyrics = link.remoteLyrics {
            let lines = remoteLyrics.lines.map { LyricsLine(time: Double($0.startMs) / 1000.0, text: $0.text) }
            if lines.isEmpty {
                statusMessage(
                    systemImage: "quote.bubble",
                    title: PlayerText.localized("No encontramos letras para esta canción.", locale: locale),
                    source: nil,
                    showRetry: false
                )
            } else if remoteLyrics.isPlain {
                plainContent(text: lines.map(\.text).joined(separator: "\n"), source: .none)
            } else {
                LyricsSyncedViewport(
                    lines: lines,
                    source: .none,
                    intent: intent,
                    link: link,
                    playback: playback,
                    fontSize: fontSize,
                    topPaddingFraction: topPaddingFraction,
                    edgeFadeFraction: edgeFadeFraction,
                    bottomInset: bottomInset,
                    onUserActivity: onUserActivity
                )
            }
        } else {
            loadingView
        }
    }

    // MARK: - Local Lyrics

    @ViewBuilder
    private var localLyricsContent: some View {
        switch lyrics.state {
        case .idle:
            statusMessage(
                systemImage: "music.note.list",
                title: PlayerText.localized("Reproduce una canción para ver su letra.", locale: locale),
                source: nil,
                showRetry: false
            )

        case .loading:
            loadingView

        case let .failed(message):
            statusMessage(
                systemImage: "exclamationmark.triangle",
                title: PlayerText.localized(message, locale: locale),
                iconColor: colors.danger,
                source: nil,
                showRetry: true
            )

        case let .loaded(result):
            loadedContent(result)
        }
    }

    private var loadingView: some View {
        VStack(spacing: Theme.Spacing.md) {
            LyricsLoadingSpinner(tint: colors.accentText)
            Text("Buscando letra…")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text.opacity(0.76))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func loadedContent(_ result: LyricsResult) -> some View {
        switch result.status {
        case .notFound:
            statusMessage(
                systemImage: "quote.bubble",
                title: PlayerText.localized("No encontramos letras para esta canción.", locale: locale),
                source: nil,
                showRetry: true
            )

        case .instrumental:
            statusMessage(
                systemImage: "music.note",
                title: PlayerText.localized("Instrumental", locale: locale),
                source: result.source,
                showRetry: false
            )

        case .error:
            let message = result.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = message.isEmpty ? LyricsRepository.defaultErrorMessage : message
            statusMessage(
                systemImage: "exclamationmark.triangle",
                title: PlayerText.localized(key, locale: locale),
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
                playback: playback,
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

    private func plainContent(text: String, source: LyricsSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text(verbatim: text)
                    .appFont(.init(size: fontSize, relativeTo: .title2, emphasis: .bold))
                    .foregroundStyle(colors.text)
                    .lineSpacing(6)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let credit = LyricsFollowState.sourceCredit(for: source, locale: locale) {
                    Text(verbatim: credit)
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

            Text(verbatim: title)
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

            if let source, let credit = LyricsFollowState.sourceCredit(for: source, locale: locale) {
                Text(verbatim: credit)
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

/// Defers mounting `NSProgressIndicator` briefly so fast local lyrics loads during track switches
/// do not create and tear down CoreUI spinner layers on the main thread.
private struct LyricsLoadingSpinner: View {
    let tint: Color
    @State private var showSpinner = false

    var body: some View {
        ZStack {
            if showSpinner {
                OpenfySpinner(tint: tint)
            }
        }
        .frame(width: 32, height: 32)
        .task {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            showSpinner = true
        }
    }
}

// MARK: - Synchronized Viewport (isolated playhead reader)

/// Holds the smooth `LyricsClock` (updated every 0.5 s) separately from `activeIndex` so the non-lazy
/// verse list only redraws when the highlighted verse actually changes, while the active word-timed
/// line reads `clock` directly.
@MainActor
@Observable
private final class LyricsClockStore {
    var clock = LyricsClock(position: 0, playing: false)
    var activeIndex: Int?
    private var hasSynced = false

    func sync(lines: [LyricsLine], position: Double, playing: Bool, smooth: Bool) {
        let nextClock = LyricsClock(position: position, playing: playing, previous: (smooth && hasSynced) ? clock : nil)
        clock = nextClock
        hasSynced = true
        let sampleTime = smooth ? nextClock.time(at: Date()) : position
        let nextIndex = LyricsFollowState.resolvedActiveIndex(
            lines: lines,
            time: sampleTime,
            isPlaying: nextClock.playing
        )
        if activeIndex != nextIndex {
            activeIndex = nextIndex
        }
    }

    func advanceBoundary(lines: [LyricsLine], at date: Date = Date()) {
        let nextIndex = LyricsFollowState.resolvedActiveIndex(
            lines: lines,
            time: clock.time(at: date),
            isPlaying: clock.playing
        )
        if activeIndex != nextIndex {
            activeIndex = nextIndex
        }
    }

    func resolvedIndex(lines: [LyricsLine], isRemote: Bool, remotePosition: Double, remotePlaying: Bool) -> Int? {
        if isRemote {
            return LyricsFollowState.resolvedActiveIndex(lines: lines, time: remotePosition, isPlaying: remotePlaying)
        }
        return LyricsFollowState.resolvedActiveIndex(lines: lines, time: clock.time(at: Date()), isPlaying: clock.playing)
    }
}

/// Renders synchronized lyrics with a non-lazy `VStack` while isolating 0.5 s playhead ticks inside
/// `LyricsClockDriver` and `ActiveTimedLyricsLine`.
private struct LyricsSyncedViewport: View {
    let lines: [LyricsLine]
    let source: LyricsSource
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let fontSize: CGFloat
    let topPaddingFraction: CGFloat
    let edgeFadeFraction: CGFloat
    let bottomInset: CGFloat
    let onUserActivity: (() -> Void)?

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    /// Height of the viewport where the current verse rests.
    private static let verseAnchor: CGFloat = 0.30

    @State private var clockStore = LyricsClockStore()
    @State private var follow = LyricsFollowState()
    @State private var hoveredIndex: Int?
    @State private var lastViewportSize: CGSize?

    var body: some View {
        let activeIndex = clockStore.activeIndex

        ZStack(alignment: .bottom) {
            GeometryReader { viewport in
                let anchorTop = max(24, viewport.size.height * topPaddingFraction)
                let anchorBottom = max(48, viewport.size.height - anchorTop - 56) + bottomInset
                let edgeFade = max(18, min(64, viewport.size.height * edgeFadeFraction))

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        // Not lazy: a lazy stack loses its place when the window changes size and draws rebuilt lines
                        // over the ones that leave. A song has few lines and only the current one changes.
                        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                            ForEach(lines.indices, id: \.self) { index in
                                VStack(alignment: .leading, spacing: 0) {
                                    lineRow(index: index, line: lines[index], activeIndex: activeIndex)
                                }
                                .background {
                                    if activeIndex == index {
                                        LyricsVersePin(following: !follow.autoScrollPaused, anchor: Self.verseAnchor)
                                    }
                                }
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
                        syncImmediately()
                        scrollToActive(activeIndex: clockStore.activeIndex, using: proxy, animated: false)
                    }
                    // In the same update as the new size: a task runs after drawing, and a busy window would show the
                    // list at its beginning until then.
                    .onChange(of: viewport.size) {
                        guard !follow.autoScrollPaused else { return }
                        scrollToActive(activeIndex: currentIndex(), using: proxy, animated: false)
                    }
                    // Lines wrap differently in another width, and the next one can be seconds away. Skip the
                    // initial mount pass (already positioned by `.onAppear`) and only re-center on real resizes.
                    .task(id: viewport.size) {
                        guard let previous = lastViewportSize else {
                            lastViewportSize = viewport.size
                            return
                        }
                        guard previous != viewport.size else { return }
                        lastViewportSize = viewport.size
                        for wait in [0, 60] {
                            do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
                            guard !follow.autoScrollPaused else { return }
                            scrollToActive(activeIndex: currentIndex(), using: proxy, animated: false)
                        }
                    }
                    .onChange(of: activeIndex) { previous, next in
                        guard !follow.autoScrollPaused else { return }
                        // The first line is set as the list appears, already in its place.
                        scrollToActive(activeIndex: next, using: proxy, animated: !reduceMotion && previous != nil)
                    }
                    .onChange(of: follow.autoScrollPaused) { _, paused in
                        guard !paused else { return }
                        scrollToActive(activeIndex: clockStore.activeIndex, using: proxy, animated: !reduceMotion)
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
        .background {
            LyricsClockDriver(
                lines: lines,
                intent: intent,
                link: link,
                playback: playback,
                store: clockStore,
                onTrackChanged: { follow.onTrackChanged($0) }
            )
        }
    }

    @ViewBuilder
    private func lineRow(index: Int, line: LyricsLine, activeIndex: Int?) -> some View {
        let isActive = activeIndex == index
        let isPast = activeIndex.map { index < $0 } ?? false
        let isHovered = hoveredIndex == index
        let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            Text(verbatim: "···")
                .appFont(.init(size: max(18, fontSize - 4), relativeTo: .title3, emphasis: .bold))
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(0.36))
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .accessibilityHidden(true)
        } else {
            let idleOpacity: Double = follow.autoScrollPaused
                ? (isPast ? 0.78 : 0.84)
                : (isPast ? 0.56 : 0.66)

            Button {
                let playing = link.target == nil ? (playback.status == .playing) : (intent.state.status == .playing)
                intent.perform(.seek(line.time))
                clockStore.sync(lines: lines, position: line.time, playing: playing, smooth: false)
                follow.onSelectLine()
                onUserActivity?()
            } label: {
                lineText(index: index, line: line, isActive: isActive, idleOpacity: isHovered ? 0.92 : idleOpacity)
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
            .accessibilityLabel(Text(verbatim: line.text))
            .accessibilityHint("Haz clic para ir a este momento")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    @ViewBuilder
    private func lineText(
        index: Int,
        line: LyricsLine,
        isActive: Bool,
        idleOpacity: Double
    ) -> some View {
        if isActive && !line.words.isEmpty {
            let next = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            ActiveTimedLyricsLine(
                line: line,
                nextTime: next,
                store: clockStore,
                ink: colors.isDark ? .white : colors.text,
                reduceMotion: reduceMotion
            )
            // A fading copy stays where the line was, which shows it twice while the list moves or changes size.
            .transition(.identity)
        } else {
            Text(verbatim: line.text)
                .foregroundStyle(isActive ? colors.text : colors.text.opacity(idleOpacity))
                .transition(.identity)
        }
    }

    private var footerCredit: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let credit = LyricsFollowState.sourceCredit(for: source, locale: locale) {
                Text(verbatim: PlayerText.format("%@ · Haz clic en cualquier verso para saltar", locale: locale, credit))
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

    private func syncImmediately() {
        let isRemote = link.target != nil
        let trackId = isRemote ? intent.state.track?.id : playback.current?.songId
        let position = isRemote ? intent.position : playback.songPosition
        let playing = isRemote ? (intent.state.status == .playing) : (playback.status == .playing)
        follow.onTrackChanged(trackId)
        clockStore.sync(lines: lines, position: position, playing: playing, smooth: false)
    }

    /// The line for this moment. The one a pending task captured may have passed already.
    private func currentIndex() -> Int? {
        let isRemote = link.target != nil
        return clockStore.resolvedIndex(
            lines: lines,
            isRemote: isRemote,
            remotePosition: isRemote ? intent.position : 0,
            remotePlaying: isRemote ? (intent.state.status == .playing) : false
        )
    }

    private func scrollToActive(activeIndex: Int?, using proxy: ScrollViewProxy, animated: Bool) {
        guard let target = activeIndex, lines.indices.contains(target) else { return }
        let anchor = UnitPoint(x: 0.5, y: Self.verseAnchor)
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

/// Only the active word-timed verse observes `LyricsClockStore.clock` so 0.5 s resyncs never rebuild the full list.
private struct ActiveTimedLyricsLine: View {
    let line: LyricsLine
    let nextTime: Double?
    let store: LyricsClockStore
    let ink: Color
    let reduceMotion: Bool

    var body: some View {
        TimedLyricsText(
            line: line,
            nextTime: nextTime,
            clock: store.clock,
            ink: ink,
            reduceMotion: reduceMotion
        )
    }
}

/// Zero-layout background driver that absorbs 0.5 s playhead ticks and boundary wakes,
/// publishing into `LyricsClockStore` without re-evaluating `LyricsSyncedViewport`'s `VStack`.
private struct LyricsClockDriver: View {
    let lines: [LyricsLine]
    let intent: PlaybackIntent
    let link: LinkModel
    let playback: PlaybackController
    let store: LyricsClockStore
    let onTrackChanged: (String?) -> Void

    @Environment(\.scenePhase) private var scenePhase

    private struct WakeKey: Equatable {
        let clock: LyricsClock
        let active: Bool
        let lineCount: Int
    }

    var body: some View {
        let isRemote = link.target != nil
        let isPlaying = isRemote ? (intent.state.status == .playing) : (playback.status == .playing)
        let trackId = isRemote ? intent.state.track?.id : playback.current?.songId
        let isRemoteTicking = isRemote && isPlaying && scenePhase == .active
        // A seek on the paused remote player arrives only as a new position.
        let observedPosition = isRemote ? (isRemoteTicking ? 0 : intent.position) : playback.songPosition
        let wakeKey = WakeKey(
            clock: store.clock,
            active: scenePhase == .active && !isRemote,
            lineCount: lines.count
        )

        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: observedPosition) { _, updated in
                guard !isRemoteTicking else { return }
                store.sync(lines: lines, position: updated, playing: isPlaying, smooth: !isRemote)
            }
            .onChange(of: isRemote) { _, remote in
                store.sync(lines: lines, position: remote ? intent.position : playback.songPosition,
                           playing: isPlaying, smooth: false)
            }
            .onChange(of: isPlaying) { _, playing in
                let pos = isRemote ? intent.position : playback.songPosition
                store.sync(lines: lines, position: pos, playing: playing, smooth: false)
            }
            .onChange(of: trackId) { _, nextId in
                onTrackChanged(nextId)
                let pos = isRemote ? intent.position : playback.songPosition
                let playing = isRemote ? (intent.state.status == .playing) : (playback.status == .playing)
                store.sync(lines: lines, position: pos, playing: playing, smooth: false)
            }
            .onChange(of: lines) { _, updatedLines in
                let pos = isRemote ? intent.position : playback.songPosition
                let playing = isRemote ? (intent.state.status == .playing) : (playback.status == .playing)
                store.sync(lines: updatedLines, position: pos, playing: playing, smooth: false)
            }
            .task(id: wakeKey) {
                guard wakeKey.active, wakeKey.clock.playing else { return }
                var index = (store.activeIndex ?? -1) + 1
                while index < lines.count, let wake = wakeKey.clock.wakeDate(for: lines[index].time) {
                    do {
                        try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow)))
                    } catch { return }
                    guard !Task.isCancelled else { return }
                    store.advanceBoundary(lines: lines)
                    index += 1
                }
            }
            .task(id: isRemoteTicking) {
                guard isRemoteTicking else { return }
                while !Task.isCancelled {
                    store.sync(lines: lines, position: intent.position, playing: true, smooth: false)
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
            }
    }
}

/// Observes genuine user scroll gestures on the enclosing `NSScrollView` without reacting to programmatic `scrollTo`.
/// Keeps the current verse in its place while the window changes size. `scrollTo` runs after the new layout is on screen
/// when the main thread is busy, as at the end of full screen, and the list was seen at its beginning until then. AppKit
/// tells about every new frame during the layout itself, before anything is drawn.
struct LyricsVersePin: NSViewRepresentable {
    let following: Bool
    let anchor: CGFloat

    func makeNSView(context: Context) -> Pin { Pin() }
    func updateNSView(_ view: Pin, context: Context) {
        view.following = following
        view.anchor = anchor
    }
    static func dismantleNSView(_ view: Pin, coordinator: ()) { view.detach() }

    @MainActor
    final class Pin: NSView {
        var following = false
        var anchor: CGFloat = 0.30
        private weak var clip: NSClipView?
        private var clipSize = CGSize.zero
        private var resizedAt = -Double.infinity
        private var isMoving = false

        /// Between two sizes of one transition the list can be laid out again.
        private static let settling = 0.5

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            detach()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let scrollView = enclosingScrollView else { return }
            let clip = scrollView.contentView
            self.clip = clip
            clipSize = clip.bounds.size
            clip.postsFrameChangedNotifications = true
            clip.postsBoundsChangedNotifications = true
            postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: clip)
            center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
            center.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: self)
            if let document = scrollView.documentView {
                document.postsFrameChangedNotifications = true
                center.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification,
                                   object: document)
            }
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            clip = nil
        }

        @objc private func moved() {
            guard !isMoving, let clip, let document = clip.documentView else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if clip.bounds.size != clipSize {
                clipSize = clip.bounds.size
                resizedAt = now
            }
            // Out of a resize the list moves by its own animation or by the user's hand.
            guard following, now - resizedAt < Self.settling, clipSize.height > 0, bounds.height > 0 else { return }
            let verse = convert(bounds, to: document)
            let limit = max(0, document.bounds.height - clipSize.height)
            let target = min(limit, max(0, verse.minY + (verse.height - clipSize.height) * anchor))
            guard abs(clip.bounds.minY - target) > 0.5 else { return }
            isMoving = true
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
            isMoving = false
        }
    }
}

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
