import AVKit
import SwiftUI
import UIKit

/// Compact AirPlay route picker icon matching the quiet icon row of the expanded player.
struct AirPlayButton: UIViewRepresentable {
    @Environment(\.openfyColors) private var colors

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.backgroundColor = .clear
        picker.accessibilityLabel = "AirPlay"
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        picker.tintColor = UIColor(colors.text)
        picker.activeTintColor = UIColor(colors.accentText)
    }
}

/// Programmatic trigger for the system AirPlay route picker sheet (used by the player `⋯` sheet menu).
@MainActor
enum AirPlayRoutePicker {
    private static var activePicker: AVRoutePickerView?

    static func present() {
#if canImport(UIKit)
        guard let window = activeKeyWindow() else { return }

        let picker = AVRoutePickerView(frame: CGRect(x: -100, y: -100, width: 44, height: 44))
        picker.prioritizesVideoDevices = false
        picker.alpha = 0.01
        picker.isUserInteractionEnabled = false
        window.addSubview(picker)
        activePicker?.removeFromSuperview()
        activePicker = picker

        if let button = findButton(in: picker) {
            button.sendActions(for: .touchUpInside)
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if activePicker === picker {
                picker.removeFromSuperview()
                activePicker = nil
            }
        }
#endif
    }

#if canImport(UIKit)
    private static func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScenes = scenes.filter { $0.activationState == .foregroundActive }
        let candidates = activeScenes.isEmpty ? scenes : activeScenes
        for scene in candidates {
            if let key = scene.windows.first(where: \.isKeyWindow) {
                return key
            }
        }
        return candidates.first?.windows.first
    }

    private static func findButton(in view: UIView) -> UIButton? {
        if let button = view as? UIButton {
            return button
        }
        for subview in view.subviews {
            if let found = findButton(in: subview) {
                return found
            }
        }
        return nil
    }
#endif
}
