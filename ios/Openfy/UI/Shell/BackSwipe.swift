import SwiftUI
import UIKit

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
        if #available(iOS 18, *) {
            content.gesture(EdgePan(rtl: rtl, enabled: enabled, perform: perform))
        } else {
            // Keep the iOS 17 drag off the rest of the player and settings list.
            content.overlay(alignment: .leading) {
                Color.clear.frame(width: 18).contentShape(Rectangle())
                    .ignoresSafeArea(edges: .horizontal)
                    .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { value in
                        if BackSwipe.committed(value.translation, rtl: rtl) { perform() }
                    })
                    .allowsHitTesting(enabled)
                    .accessibilityHidden(true)
            }
        }
    }
}

@available(iOS 18, *)
private struct EdgePan: UIGestureRecognizerRepresentable {
    let rtl: Bool
    let enabled: Bool
    let perform: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = rtl ? .right : .left
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        let edge: UIRectEdge = rtl ? .right : .left
        if pan.edges != edge { pan.edges = edge }
        if pan.isEnabled != enabled { pan.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        guard enabled, pan.state == .ended else { return }
        let delta = pan.translation(in: nil)
        if BackSwipe.committed(CGSize(width: delta.x, height: delta.y), rtl: rtl) { perform() }
    }
}
