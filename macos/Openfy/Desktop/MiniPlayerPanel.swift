import AppKit
import SwiftUI

private final class MiniWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MiniPlayerPanel: NSObject, NSWindowDelegate {
    private let services: MacServices
    private var panel: NSPanel?
    private var monitor: Any?
    private let frameName = "OpenfyMiniPlayer"
    var isVisible: Bool { panel?.isVisible == true }

    init(services: MacServices) { self.services = services }

    func toggle() { if isVisible { close() } else { open() } }

    func open() {
        if let panel { panel.orderFront(nil); return }
        let window = MiniWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 96),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel = window
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.title = DesktopText.localized("Minirreproductor")
        if !window.setFrameUsingName(frameName) { window.center() }
        let services = self.services
        let root = ThemeHostView(themeStore: services.services.themeStore) {
            MiniRoot(mac: services, configure: { [weak self] in self?.configure($0) },
                     close: { [weak self] in self?.close() })
        }.defaultAppStorage(services.services.preferencesDefaults).windowPhase()
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        window.contentView = host
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseUp]) { [weak window] event in
            guard let window, event.window === window else { return event }
            if event.type == .keyDown && event.keyCode == 53 { window.close(); return nil }
            return ShortcutRouter.shared.handle(event) ? nil : event
        }
        window.orderFront(nil)
    }

    fileprivate func configure(_ layout: MiniLayout) {
        guard let panel else { return }
        panel.level = layout.pinned ? .floating : .normal
        panel.collectionBehavior = layout.pinned ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.moveToActiveSpace]
        var frame = panel.frame
        frame.size = NSSize(width: 320, height: layout.height)
        if let bounds = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
            frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        }
        panel.setFrame(frame, display: true)
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let panel else { return }
        panel.saveFrame(usingName: frameName)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        panel.delegate = nil
        panel.contentView = nil
        self.panel = nil
    }
}

struct MiniLayout: Equatable {
    let pinned: Bool
    let artwork: Bool
    let banner: Bool
    var height: CGFloat { (artwork ? 320 : 96) + (banner ? 60 : 0) }
}

private struct MiniRoot: View {
    let mac: MacServices
    let configure: (MiniLayout) -> Void
    let close: () -> Void
    @AppStorage(MacPreferenceKeys.miniOnTop) private var pinned = false
    @AppStorage("openfy.mac.miniArtwork") private var artwork = false

    var body: some View {
        let layout = MiniLayout(pinned: pinned, artwork: artwork,
                                banner: mac.link.target == nil && mac.link.suggestion != nil)
        DesktopPlayer(mac: mac, mode: artwork ? .artwork : .compact, resize: { artwork.toggle() }, close: close)
            .onChange(of: layout, initial: true) { _, value in configure(value) }
    }
}
