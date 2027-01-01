import AppKit
import QuartzCore
import SwiftUI

/// Keep event delivery scoped to this window, including when WebKit is first responder.
final class PlaybackWindow: NSWindow {
    var handle: ((NSEvent) -> Bool)?
    /// Since it asked for full screen and until AppKit finishes. Nothing should start to move meanwhile.
    var enteringSince: CFTimeInterval?

    /// AppKit can drop a request without telling.
    var isEntering: Bool { enteringSince.map { CACurrentMediaTime() - $0 < 4 } ?? false }

    override func sendEvent(_ event: NSEvent) {
        if attachedSheet == nil, handle?(event) == true { return }
        super.sendEvent(event)
    }
}

struct PresentationTransition {
    enum Phase { case windowed, entering, full, exiting }
    enum Action: Equatable { case wait, leaveFullScreen, close }
    var phase: Phase = .windowed
    var escapeRequested = false

    mutating func escape() -> Action {
        switch phase {
        case .entering: escapeRequested = true; return .wait
        case .exiting: return .wait
        case .full: phase = .exiting; return .leaveFullScreen
        case .windowed: return .close
        }
    }

    mutating func settled(full: Bool) -> Action {
        phase = full ? .full : .windowed
        defer { escapeRequested = false }
        return escapeRequested && full ? escape() : .wait
    }
}

/// One owner for each presentation. The hosting tree is torn down immediately even
/// if AppKit is still animating a Space and the native close must wait.
@MainActor
final class PlaybackWindowHost: NSObject, NSWindowDelegate {
    private(set) var window: PlaybackWindow?
    private var transition = PresentationTransition()
    private var screenID: NSNumber?
    private var relocate = false
    private var windowedFrame: NSRect?
    /// The size for leaving full screen while the window that opened as large as the screen has not entered yet.
    private var pendingFrame: NSRect?
    private var closing = false
    private(set) var terminating = false
    private var deadline: Task<Void, Never>?
    private var cleanup: (() -> Void)?
    private let show: Bool
    /// Windows still leaving their Space after the next presentation took over. Closing one before AppKit
    /// finishes strands its transition overlay, with a screen-sized surface, until the app quits.
    private static var retiring: [PlaybackWindowHost] = []
    private static var afterRetiring: (() -> Void)?
    private static let settling = Duration.milliseconds(250)

    init(show: Bool = true) { self.show = show }

    var isOpen: Bool { window != nil && !closing }
    var inFullScreen: Bool { transition.phase != .windowed }

    func bringForward() -> Bool {
        if closing { retire() }
        guard let window else { return false }
        if show {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func present(title: String, fullScreen: Bool, content: NSView,
                 handle: @escaping (NSEvent) -> Bool, cleanup: @escaping () -> Void) {
        guard !bringForward() else { return }
        terminating = false
        let target = NSApplication.shared.keyWindow?.screen ?? NSApplication.shared.mainWindow?.screen ?? NSScreen.main
        let frame = Self.frame(on: target?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1180, height: 760))
        let panel = PlaybackWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                   backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.title = title
        // The content is dark in every theme. The title bar is the only part that followed a light one; the window keeps
        // its appearance because the theme reads it.
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = .black
        panel.standardWindowButton(.closeButton)?.superview?.superview?.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.fullScreenPrimary]
        panel.minSize = NSSize(width: 860, height: 600)
        panel.acceptsMouseMovedEvents = true
        panel.setFrame(frame, display: false)
        panel.contentView = content
        panel.delegate = self
        panel.handle = handle
        self.cleanup = cleanup
        window = panel
        screenID = target.flatMap { Self.identifier($0) }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(terminate), name: NSApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(screensChanged),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        guard show else { return }
        // It opens as large as the screen: a small one would float over black until the Space is ready.
        if fullScreen, let target {
            pendingFrame = frame
            panel.setFrame(target.frame, display: false)
        }
        panel.makeKeyAndOrderFront(nil)
        if fullScreen, panel.screen != nil {
            panel.enteringSince = CACurrentMediaTime()
            Self.whenSpacesSettle { [weak self, weak panel] in
                guard let self, let panel, self.window === panel, !self.closing else { return }
                self.transition.phase = .entering
                panel.toggleFullScreen(nil)
            }
        }
    }

    /// AppKit refuses a full screen request while another window is still leaving.
    private static func whenSpacesSettle(_ enter: @escaping () -> Void) {
        if retiring.isEmpty { enter() } else { afterRetiring = enter }
    }

    private func retire() {
        guard show, transition.phase != .windowed, let panel = window else { return finishClose() }
        let phase = transition.phase
        reset()
        let old = PlaybackWindowHost()
        old.window = panel
        old.transition.phase = phase
        old.closing = true
        panel.delegate = old
        Self.retiring.append(old)
        old.finishLater()
    }

    static func frame(on screen: NSRect) -> NSRect {
        let size = NSSize(width: min(1180, screen.width), height: min(760, screen.height))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func lostDisplay(_ id: NSNumber?, available: [NSNumber]) -> Bool {
        guard let id else { return false }
        return !available.contains(id)
    }

    private static func identifier(_ screen: NSScreen) -> NSNumber? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    func windowDidChangeScreen(_ notification: Notification) {
        screensChanged(notification)
        if !relocate, let screen = window?.screen { screenID = Self.identifier(screen) }
    }

    @objc private func screensChanged(_ notification: Notification) {
        guard !closing else { return }
        if relocate { moveIfNeeded(); return }
        guard Self.lostDisplay(screenID, available: NSScreen.screens.compactMap({ Self.identifier($0) })) else { return }
        relocate = true
        moveIfNeeded()
    }

    private func moveIfNeeded() {
        guard relocate, let window else { return }
        guard let main = NSScreen.screens.first else { return }
        switch transition.phase {
        case .entering, .exiting: return
        case .full:
            if window.screen != main {
                transition.phase = .exiting
                leaveFullScreen(settling: true)
                return
            }
        case .windowed:
            screenID = Self.identifier(main)
            relocate = false
            window.setFrame(Self.frame(on: main.visibleFrame), display: true)
        }
        screenID = Self.identifier(main)
        relocate = false
    }

    func escape() {
        guard isOpen else { return }
        let action = transition.escape()
        perform(action)
    }

    private func perform(_ action: PresentationTransition.Action, settling: Bool = false) {
        switch action {
        case .close: close()
        case .leaveFullScreen: leaveFullScreen(settling: settling)
        case .wait: break
        }
    }

    /// AppKit's own exit keeps a screen-sized window until the app quits whenever another window is behind; the
    /// control group of the stability runs shows it with a plain NSWindow. Animating the exit here avoids it.
    func customWindowsToExitFullScreen(for window: NSWindow) -> [NSWindow]? { [window] }

    func window(_ window: NSWindow, startCustomAnimationToExitFullScreenWithDuration duration: TimeInterval) {
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let frame = windowedFrame ?? Self.frame(on: screen)
        window.styleMask.remove(.fullScreen)
        guard !closing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: !closing)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            window.animator().setFrame(frame, display: true)
        }
    }

    /// AppKit's own entry hides this window for a moment and shows the library behind it. The size changes in one step:
    /// when it was animated, the window server sometimes stayed on an intermediate size and cut the picture.
    func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? { [window] }

    func window(_ window: NSWindow, startCustomAnimationToEnterFullScreenWithDuration duration: TimeInterval) {
        guard let frame = (window.screen ?? NSScreen.main)?.frame else { return }
        window.styleMask.insert(.fullScreen)
        window.setFrame(frame, display: !closing)
    }

    /// The size that the window server draws, which can differ from `window.frame`.
    static func drawnSize(_ window: NSWindow) -> NSSize? {
        guard window.windowNumber > 0,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window.windowNumber)) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)?.size
    }

    static func isCut(_ frame: NSSize, drawn: NSSize?) -> Bool {
        guard let drawn else { return false }
        return abs(frame.width - drawn.width) > 1 || abs(frame.height - drawn.height) > 1
    }

    private(set) static var repairs = 0

    /// Setting the same frame again does nothing: the server only takes a size that changes.
    private func repairIfCut() {
        guard show else { return }
        Task { @MainActor [weak self, weak window] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, let window, self.window === window, !self.closing, window.isVisible, !window.inLiveResize,
                  self.transition.phase == .full || self.transition.phase == .windowed,
                  Self.isCut(window.frame.size, drawn: Self.drawnSize(window)) else { return }
            Self.repairs += 1
            let frame = window.frame
            window.setFrame(frame.insetBy(dx: 0.5, dy: 0.5), display: true)
            window.setFrame(frame, display: true)
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        windowedFrame = pendingFrame ?? window?.frame
        transition.phase = .entering
    }
    func windowWillExitFullScreen(_ notification: Notification) { transition.phase = .exiting }
    func windowDidEnterFullScreen(_ notification: Notification) { settle(full: true) }
    func windowDidExitFullScreen(_ notification: Notification) { settle(full: false) }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { settle(full: false) }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        relocate = false
        settle(full: window.styleMask.contains(.fullScreen))
    }

    private func settle(full: Bool) {
        window?.enteringSince = nil
        let action = transition.settled(full: full)
        if !full, !closing, let pendingFrame { window?.setFrame(pendingFrame, display: true) }
        pendingFrame = nil
        if !closing { repairIfCut() }
        if closing {
            if full, show {
                leaveBeforeClosing(settling: true)
            } else if show {
                finishLater(after: Self.settling)
            } else {
                finishClose()
            }
            return
        }
        perform(action, settling: true)
        moveIfNeeded()
    }

    /// AppKit announces the end of a transition before it removes the windows it animated with. Leaving from
    /// inside that call strands them, so the request waits for them to go. It belongs to the window and not to
    /// this host, which may already be presenting another one.
    private func leaveFullScreen(settling: Bool) {
        guard settling, show else {
            window?.toggleFullScreen(nil)
            return
        }
        Task { @MainActor [weak window] in
            try? await Task.sleep(for: Self.settling)
            guard let window, window.isVisible, window.styleMask.contains(.fullScreen) else { return }
            window.toggleFullScreen(nil)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === window else { return }
        releaseContent()
        reset()
    }

    private func releaseContent() {
        closing = true
        window?.handle = nil
        let stop = cleanup
        cleanup = nil
        stop?()
        if let window, let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
        window?.contentView = nil
    }

    func close() {
        guard isOpen else { return }
        releaseContent()
        switch transition.phase {
        case .windowed: finishClose()
        case .full where show: leaveBeforeClosing()
        case .full: finishClose()
        case .entering, .exiting:
            window?.alphaValue = 0
            finishLater()
        }
    }

    /// AppKit keeps a window that is closed while it still owns a full screen Space.
    private func leaveBeforeClosing(settling: Bool = false) {
        transition.phase = .exiting
        window?.alphaValue = 0
        leaveFullScreen(settling: settling)
        finishLater()
    }

    /// A display disconnection can interrupt a transition without a completion.
    private func finishLater(after delay: Duration = .seconds(10)) {
        deadline?.cancel()
        deadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.finishClose()
        }
    }

    @objc func terminate(_ notification: Notification) {
        terminating = true
        releaseContent()
        finishClose()
    }

    private func finishClose() {
        let panel = window
        reset()
        panel?.orderOut(nil)
        panel?.close()
        guard let index = Self.retiring.firstIndex(where: { $0 === self }) else { return }
        Self.retiring.remove(at: index)
        if Self.retiring.isEmpty {
            let enter = Self.afterRetiring
            Self.afterRetiring = nil
            enter?()
        }
    }

    private func reset() {
        deadline?.cancel()
        deadline = nil
        NotificationCenter.default.removeObserver(self)
        window?.delegate = nil
        window = nil
        transition = PresentationTransition()
        screenID = nil
        windowedFrame = nil
        pendingFrame = nil
        relocate = false
        closing = false
    }
}

@MainActor
func playbackContent<Content: View>(_ services: AppServices, @ViewBuilder content: () -> Content) -> NSView {
    let body = content()
    let root = ThemeHostView(themeStore: services.themeStore) {
        body.environmentObject(services.playback)
            .environmentObject(services.musicVideo)
            .environmentObject(services.library)
            .environmentObject(services.lyrics)
            .environmentObject(services.downloads)
            .environmentObject(services.search)
            .environmentObject(services.mixSettings)
    }
    .defaultAppStorage(services.preferencesDefaults)
    .windowPhase()
    return NSHostingView(rootView: root)
}
