import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// AirPlay routes the audible deck. The video renderer is always muted.
struct AirPlayPicker: NSViewRepresentable {
    @EnvironmentObject private var playback: PlaybackController

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.setAccessibilityLabel("AirPlay")
        picker.toolTip = "AirPlay"
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        // A transition can swap decks without changing the song's identifier.
        _ = playback.current
        _ = playback.isTransitionActive
        _ = playback.status
        if picker.player !== playback.activeDeck { picker.player = playback.activeDeck }
    }

    static func dismantleNSView(_ picker: AVRoutePickerView, coordinator: ()) {
        picker.player = nil
    }
}
