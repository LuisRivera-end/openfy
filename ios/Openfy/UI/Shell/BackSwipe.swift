import SwiftUI

/// Use the same exit as the visible back button on screens without a system back bar.
extension View {
    func backSwipe(enabled: Bool = true, perform: @escaping () -> Void) -> some View {
        modifier(BackSwipeModifier(enabled: enabled, perform: perform))
    }
}

enum BackSwipe {
    static func committed(_ delta: CGSize, rtl: Bool) -> Bool {
        let forward = rtl ? -delta.width : delta.width
        return forward >= 64 && forward > abs(delta.height) * 1.4
    }
}

private struct BackSwipeModifier: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    let enabled: Bool
    let perform: () -> Void

    func body(content: Content) -> some View {
        let rtl = direction == .rightToLeft
        // Limit hit testing to the outer gutter, outside the transport controls.
        // A gesture on the enclosing NavigationStack can lose to its hosted content.
        content.overlay(alignment: .leading) {
            Color.clear
                .frame(width: 16)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { value in
                    guard enabled, BackSwipe.committed(value.translation, rtl: rtl) else { return }
                    perform()
                })
                .allowsHitTesting(enabled)
                .accessibilityHidden(true)
        }
    }
}
