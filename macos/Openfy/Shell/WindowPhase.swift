import AppKit
import SwiftUI

/// SwiftUI turns `scenePhase` inactive as soon as another Mac app takes the focus, which would freeze the scenes,
/// video, ambient background and progress wave of a window that is still in sight. Inside this modifier the phase
/// means what it means on iPhone: active while the window can be seen, inactive when it is hidden, minimised or
/// fully covered. Apply it to the root of every window.
struct WindowPhase: ViewModifier {
    @State private var visible = true

    func body(content: Content) -> some View {
        content
            .environment(\.scenePhase, visible ? .active : .inactive)
            .background(WindowVisibility { visible = $0 })
    }
}

extension View {
    func windowPhase() -> some View { modifier(WindowPhase()) }
}

private struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.onChange = onChange }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }

    @MainActor
    final class Probe: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var last: Bool?
        /// AppKit covers the window with its own animation while it changes to or from full screen. Reacting to that
        /// would take down and rebuild what the animation is showing.
        private var changing = false
        private var settle: Task<Void, Never>?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(changed),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
            for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(began), name: name, object: window)
            }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(ended), name: name, object: window)
            }
            // A window that has not been shown yet reports itself as covered; wait for its first notification.
            if window.isVisible { DispatchQueue.main.async { [weak self] in self?.changed() } }
        }

        @objc private func began() {
            changing = true
            // A transition that fails announces nothing.
            finish(after: .seconds(4))
        }

        @objc private func ended() { finish(after: .milliseconds(600)) }

        private func finish(after delay: Duration) {
            settle?.cancel()
            settle = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                self?.changing = false
                self?.changed()
            }
        }

        @objc private func changed() {
            guard let window else { return }
            let visible = window.occlusionState.contains(.visible)
            guard visible || !changing else { return }
            guard visible != last else { return }
            last = visible
            onChange(visible)
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            settle?.cancel()
            settle = nil
            onChange = { _ in }
        }
    }
}
