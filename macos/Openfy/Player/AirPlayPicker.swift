import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// AirPlay routes the audible deck. The video renderer is always muted.
struct AirPlayPicker: NSViewRepresentable {
    /// One idle picker kept across openings so `AVRoutePickerView.init` does not block `ExpandedPlayer` each time.
    @MainActor private static var idle: AVRoutePickerView?

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    final class Coordinator {
        weak var lastDeck: AVPlayer?
        var lastColors: OpenfyColors?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVRoutePickerView {
        if let reused = Self.idle, reused.superview == nil {
            Self.idle = nil
            return reused
        }
        let picker = AVRoutePickerView(frame: .zero)
        picker.setAccessibilityLabel("AirPlay")
        picker.toolTip = "AirPlay"
        picker.isRoutePickerButtonBordered = false
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        // A transition can swap decks without changing the song's identifier.
        _ = playback.current
        _ = playback.isTransitionActive
        _ = playback.status
        let deck = playback.activeDeck
        if context.coordinator.lastDeck !== deck || picker.player !== deck {
            picker.player = deck
            context.coordinator.lastDeck = deck
        }
        // The system draws it for the window's appearance, and the player is dark in both.
        if context.coordinator.lastColors != colors {
            let normal = NSColor(colors.text), active = NSColor(colors.accentText)
            for state in [AVRoutePickerView.ButtonState.normal, .normalHighlighted] {
                picker.setRoutePickerButtonColor(normal, for: state)
            }
            for state in [AVRoutePickerView.ButtonState.active, .activeHighlighted] {
                picker.setRoutePickerButtonColor(active, for: state)
            }
            context.coordinator.lastColors = colors
        }
    }

    static func dismantleNSView(_ picker: AVRoutePickerView, coordinator: Coordinator) {
        picker.player = nil
        coordinator.lastDeck = nil
        coordinator.lastColors = nil
        if Self.idle == nil {
            Self.idle = picker
        }
    }
}
