import AppKit

/// Compares the size that AppKit gives a window after entering or leaving full screen with the one that the window
/// server draws. A window can lay out its content for the whole screen while the server still cuts it.
@MainActor
enum FullScreenCheck {
    struct Sample: Codable, Sendable {
        let at: Int64
        let title: String
        let entry: Int
        let full: Bool
        let screen: [Int]
        let window: [Int]
        let server: [Int]
        let repairs: Int
    }

    private static var entries = 0

    /// Two readings: right after the transition and once the app has had time to correct it.
    static func observe(_ sink: @escaping (Sample) -> Void) -> [any NSObjectProtocol] {
        [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { follow(window, sink) }
            }
        }
    }

    private static func follow(_ window: NSWindow, _ sink: @escaping (Sample) -> Void) {
        let entry = entries
        entries += 1
        let full = window.styleMask.contains(.fullScreen)
        Task { @MainActor [weak window] in
            for wait in [50, 1_000] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let window, window.isVisible, window.styleMask.contains(.fullScreen) == full,
                      let screen = window.screen, let drawn = PlaybackWindowHost.drawnSize(window) else { return }
                func size(_ value: NSSize) -> [Int] { [Int(value.width.rounded()), Int(value.height.rounded())] }
                sink(Sample(at: Int64(Date().timeIntervalSince1970 * 1_000), title: window.title, entry: entry, full: full,
                            screen: size(screen.frame.size), window: size(window.frame.size), server: size(drawn),
                            repairs: PlaybackWindowHost.repairs))
            }
        }
    }
}
