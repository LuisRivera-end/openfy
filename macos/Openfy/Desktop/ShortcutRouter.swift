import AppKit

/// Every window sends its keys and mouse buttons here before using them. Block C3 completes it.
@MainActor
final class ShortcutRouter {
    static let shared = ShortcutRouter()

    /// True when the event was used and must not continue.
    func handle(_ event: NSEvent) -> Bool { false }
}
