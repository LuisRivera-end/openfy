import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// AirPlay routes the audible deck. The video renderer is always muted.
struct AirPlayPicker: NSViewRepresentable {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors

    func makeNSView(context: Context) -> AVRoutePickerView {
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
        if picker.player !== playback.activeDeck { picker.player = playback.activeDeck }
        // The system draws it for the window's appearance, and the player is dark in both.
        let normal = NSColor(colors.text), active = NSColor(colors.accentText)
        if picker.routePickerButtonColor(for: .normal) != normal {
            for state in [AVRoutePickerView.ButtonState.normal, .normalHighlighted] {
                picker.setRoutePickerButtonColor(normal, for: state)
            }
        }
        if picker.routePickerButtonColor(for: .active) != active {
            for state in [AVRoutePickerView.ButtonState.active, .activeHighlighted] {
                picker.setRoutePickerButtonColor(active, for: state)
            }
        }
    }

    static func dismantleNSView(_ picker: AVRoutePickerView, coordinator: ()) {
        picker.player = nil
    }
}
