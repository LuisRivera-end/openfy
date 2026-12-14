import AVKit
import MediaPlayer
import SwiftUI

struct AirPlayButton: UIViewRepresentable {
    @Environment(\.openfyColors) private var colors

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.accessibilityLabel = "AirPlay"
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        picker.tintColor = UIColor(colors.text)
        picker.activeTintColor = UIColor(colors.accentText)
    }
}

struct SystemVolumeView: UIViewRepresentable {
    @Environment(\.openfyColors) private var colors

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.accessibilityLabel = "Volumen"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        view.tintColor = UIColor(colors.text)
    }
}
