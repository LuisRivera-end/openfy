import AppKit
import Observation
import SwiftUI

private struct RestingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var bigPictureResting: Bool {
        get { self[RestingKey.self] }
        set { self[RestingKey.self] = newValue }
    }
}

struct PictureVisibility: Equatable {
    var visible = false
    var playing = false
    var video = false
    var voiceOver = false
    var awake: Bool { visible && playing }
    var hidesControls: Bool { visible && !voiceOver && (!video || playing) }
    var delay: Duration {
        .milliseconds(video ? MusicVideoSync.hideControlsMs : ImmersiveLayout.BigPicture.idleMs)
    }
}

struct PicturePointer {
    private(set) var last: NSPoint?
    private(set) var inside = false
    private(set) var keyboard = false
    private(set) var held = false

    mutating func move(to point: NSPoint) -> Bool {
        guard !inside || last != point else { return false }
        last = point
        inside = true
        keyboard = false
        return true
    }

    mutating func press(_ down: Bool) { held = down; keyboard = false }
    mutating func navigate() { keyboard = true }
    mutating func leave() { inside = false; keyboard = false }
}

@MainActor @Observable
final class PictureSession {
    private(set) var resting = false
    private(set) var editing = false
    private(set) var closed = false
    var studioFailed = false
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored weak var studio: SceneStudio.Coordinator?
    @ObservationIgnored var escape: () -> Void = {}
    @ObservationIgnored private var state = PictureVisibility()
    @ObservationIgnored private var pointer = PicturePointer()
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var assertion: NSObjectProtocol?
    @ObservationIgnored private var hidden = false
    @ObservationIgnored private var lastActivity = ContinuousClock.now
    @ObservationIgnored private let cursor: (Bool) -> Void

    init(cursor: @escaping (Bool) -> Void = { NSCursor.setHiddenUntilMouseMoves($0) }) {
        self.cursor = cursor
    }

    func update(_ next: PictureVisibility) {
        guard !closed, next != state else { return }
        let restart = state.video != next.video || state.hidesControls != next.hidesControls
        state = next
        if next.awake && assertion == nil {
            assertion = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled],
                                                             reason: "Openfy Big Picture")
        } else if !next.awake {
            releaseAssertion()
        }
        if !state.visible {
            pointer = PicturePointer()
            editing = false
        }
        if restart || !state.visible { resetIdle() }
    }

    func menu(_ open: Bool) {
        guard !closed, editing != open else { return }
        editing = open
        resetIdle()
    }

    func moved(to location: NSPoint) {
        if pointer.move(to: location) { activity() }
    }

    func left() {
        pointer.leave()
        setCursor(false)
        schedule()
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !closed else { return false }
        switch event.type {
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            activity()
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            pointer.press(true)
            activity()
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            pointer.press(false)
            activity()
        case .scrollWheel: activity()
        case .keyDown:
            if event.keyCode == 48 { pointer.navigate() }
            activity()
            if event.keyCode == 53 && editing {
                if !event.isARepeat { menu(false) }
                return true
            }
            if editing { return false }
            if event.keyCode == 53 {
                if !event.isARepeat { escape() }
                return true
            }
            return ShortcutRouter.shared.handle(event)
        default: break
        }
        return false
    }

    func activity() {
        guard !closed else { return }
        lastActivity = .now
        resting = false
        setCursor(false)
        schedule()
    }

    private func resetIdle() {
        idle?.cancel()
        idle = nil
        activity()
    }

    private func schedule() {
        guard idle == nil, state.hidesControls, !editing, !pointer.keyboard, !resting, !closed else { return }
        // Coalesce high-frequency pointer events without allocating a task per event.
        idle = Task { @MainActor [weak self] in
            while !Task.isCancelled, let until = self?.nextDeadline() {
                do { try await Task.sleep(until: until, clock: .continuous) } catch { return }
                guard !Task.isCancelled, let self else { return }
                if self.expire(at: .now, buttonsDown: NSEvent.pressedMouseButtons != 0) { break }
            }
            if !Task.isCancelled { self?.idle = nil }
        }
    }

    private func nextDeadline() -> ContinuousClock.Instant { lastActivity.advanced(by: state.delay) }

    @discardableResult
    func expire(at time: ContinuousClock.Instant, buttonsDown: Bool) -> Bool {
        guard state.hidesControls, !closed, !editing, !pointer.keyboard else { return true }
        if window?.attachedSheet != nil { lastActivity = time; return false }
        if pointer.held {
            if buttonsDown { lastActivity = time; return false }
            pointer.press(false)
        }
        guard time >= nextDeadline() else { return false }
        resting = true
        setCursor(pointer.inside)
        return true
    }

    private func setCursor(_ value: Bool) {
        guard hidden != value else { return }
        hidden = value
        cursor(value)
    }

    private func releaseAssertion() {
        if let assertion { ProcessInfo.processInfo.endActivity(assertion) }
        assertion = nil
    }

    func close() {
        closed = true
        escape = {}
        idle?.cancel()
        idle = nil
        studio?.stop()
        studio = nil
        window = nil
        setCursor(false)
        resting = false
        pointer = PicturePointer()
        releaseAssertion()
    }

    var holdingDisplay: Bool { assertion != nil }
}

@MainActor
final class BigPictureWindow {
    private let host: PlaybackWindowHost
    init(host: PlaybackWindowHost) { self.host = host }
    private weak var services: MacServices?
    var isOpen: Bool { host.isOpen }

    init(services: MacServices) {
        host = PlaybackWindowHost()
        self.services = services
        services.local.onBigPicture = { [weak self] command in self?.perform(command) ?? false }
    }

    private func perform(_ command: RemoteCommand) -> Bool {
        guard let services else { return false }
        switch command {
        case .bigPictureOpen: open()
        case .bigPictureClose: close()
        case .bigPictureScene(let id):
            guard SceneSelection.apply(id, to: services.services.preferencesDefaults) else { return false }
            self.open()
        default: return false
        }
        return true
    }

    func open() {
        guard let services, !host.bringForward() else { return }
        VideoStageOwner.shared.prepareMove(toFullScreen: true)
        let session = PictureSession()
        let content = playbackContent(services.services) {
            PictureRoot(mac: services, session: session, onClose: { [weak self] in self?.close() })
                .environment(session)
        }
        present(session, content: content)
    }

    func present(_ session: PictureSession, content: NSView) {
        guard !host.bringForward() else { return }
        session.escape = { [weak host] in host?.escape() }
        services?.local.isBigPictureOpen = true
        host.present(title: "Big Picture", fullScreen: true, content: content,
                     handle: { session.handle($0) }) { [weak services] in
            if services?.navigation.expanded == true {
                VideoStageOwner.shared.prepareMove(toFullScreen: false)
            }
            session.close()
            services?.local.isBigPictureOpen = false
        }
        session.window = host.window
    }

    func close() { host.close() }
}

private struct PictureRoot: View {
    let mac: MacServices
    let session: PictureSession
    let onClose: () -> Void
    @EnvironmentObject private var video: MusicVideoPlayer
    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("openfy.bigPictureStyle") private var style = BigPictureStyle.classic.rawValue
    @AppStorage("openfy.interfaceAnimations") private var animations = true

    private var showsVideo: Bool {
        mac.link.target == nil && video.stage != .song && mac.services.playback.current?.source == "youtube"
    }

    private var palette: OpenfyColors {
        colors.isDark ? colors : .resolve(style: colors.style, mode: .dark, colorScheme: .dark,
                                         selection: colors.style.supportsColor ? .custom(colors.seed) : nil)
    }

    var body: some View {
        let state = mac.intent.state
        let visible = phase == .active && !session.closed
        let visibility = PictureVisibility(visible: visible, playing: state.status == .playing,
                                           video: showsVideo,
                                           voiceOver: voiceOver || state.track == nil
                                               || (ScreenshotFixtures.active
                                                   && !ProcessInfo.processInfo.arguments.contains("-openfyTour")))
        ZStack(alignment: .bottom) {
            palette.scrim.ignoresSafeArea()
            if visible {
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.track != nil {
                    BigPictureDock(visible: !session.resting && !session.editing, onClose: onClose)
                        .allowsHitTesting(!session.editing)
                        .accessibilityHidden(session.editing)
                }
            }
        }
        .environment(\.openfyColors, palette)
        .environment(\.bigPictureResting, session.resting)
        .animation(reduced || !animations ? nil : .easeInOut(duration: Double(ImmersiveLayout.BigPicture.compactMs) / 1000),
                   value: session.resting)
        .onChange(of: video.presentationID) { _, _ in session.menu(false); session.activity() }
        .onChange(of: style) { _, _ in session.menu(false); session.activity() }
        .onChange(of: visibility, initial: true) { _, next in session.update(next) }
        .onContinuousHover { hover in
            guard visible else { return }
            if case .active(let location) = hover { session.moved(to: location) }
            else { session.left() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.bigPicture.window")
    }

    @ViewBuilder private var stage: some View {
        if mac.intent.state.track != nil && !showsVideo && KineticLyrics.bigPictureStyle(style) == .scenes {
            ScenesHost()
        } else {
            BigPictureClassic(onClose: onClose)
        }
    }
}
