import AppKit

/// Compares the size that AppKit gives a full screen window with the one that the window server draws. A window can
/// lay out its content for the whole screen while the server still cuts it to the size it had before.
@MainActor
enum FullScreenCheck {
    struct Sample: Codable, Sendable {
        let at: Int64
        let title: String
        let entry: Int
        let screen: [Int]
        let window: [Int]
        let content: [Int]
        let server: [Int]
        var fills: Bool { window == screen && server == screen }
    }

    /// Two readings: right after the transition and once it has had time to correct itself.
    static func observe(_ sink: @escaping (Sample) -> Void) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification, object: nil, queue: .main
        ) { note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                let entry = entries
                entries += 1
                Task { @MainActor [weak window] in
                    for wait in [300, 1_200] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        guard let window, window.styleMask.contains(.fullScreen), window.isVisible else { return }
                        if let sample = read(window, entry: entry) { sink(sample) }
                    }
                }
            }
        }
    }

    private static var entries = 0

    static func read(_ window: NSWindow, entry: Int = 0) -> Sample? {
        guard let screen = window.screen,
              let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(window.windowNumber)) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary,
              let server = CGRect(dictionaryRepresentation: bounds) else { return nil }
        func size(_ rect: CGRect) -> [Int] { [Int(rect.width.rounded()), Int(rect.height.rounded())] }
        return Sample(at: Int64(Date().timeIntervalSince1970 * 1_000), title: window.title, entry: entry,
                      screen: size(screen.frame), window: size(window.frame),
                      content: size(window.contentView?.frame ?? .zero), server: size(server))
    }
}
