import Accessibility
import SwiftUI
#if os(iOS)
import UIKit
#endif

enum PlatformTitleMode { case inline, large, automatic }
enum PlatformKeyboard { case standard, numberPad, decimalPad, emailAddress, url }

extension View {
    @ViewBuilder func platformTitleMode(_ mode: PlatformTitleMode) -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(mode == .large ? .large : mode == .inline ? .inline : .automatic)
        #endif
    }

    @ViewBuilder func platformNavigationBar(_ visibility: Visibility) -> some View {
        #if os(macOS)
        self
        #else
        toolbar(visibility, for: .navigationBar)
        #endif
    }

    @ViewBuilder func platformKeyboard(_ keyboard: PlatformKeyboard) -> some View {
        #if os(macOS)
        self
        #else
        let type: UIKeyboardType = switch keyboard {
        case .standard: .default
        case .numberPad: .numberPad
        case .decimalPad: .decimalPad
        case .emailAddress: .emailAddress
        case .url: .URL
        }
        keyboardType(type)
        #endif
    }

    func platformFullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                                @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(macOS)
        sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #else
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }
}

enum PlatformFeedback {
    @MainActor static func impact() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    @MainActor static func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }
}
