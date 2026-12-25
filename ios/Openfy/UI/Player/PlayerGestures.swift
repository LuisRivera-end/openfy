import SwiftUI

/// Decisions behind the player drags, with the same thresholds as Android.
enum PlayerGesture {
    enum Axis: Equatable { case horizontal, vertical }
    enum Skip: Equatable { case next, previous }

    static let slop: CGFloat = 10
    static let dismissThreshold: CGFloat = 60
    static let skipThreshold: CGFloat = 72
    static let openThreshold: CGFloat = 60
    static let damping: CGFloat = 0.35

    static func axis(for translation: CGSize, allowsSkip: Bool) -> Axis? {
        guard max(abs(translation.width), abs(translation.height)) >= slop else { return nil }
        let horizontal = abs(translation.width) > abs(translation.height)
        if horizontal { return allowsSkip ? .horizontal : nil }
        return .vertical
    }

    /// The cover follows a downward drag one to one and barely gives way upwards.
    static func dismissOffset(_ dy: CGFloat) -> CGFloat {
        dy >= 0 ? dy : max(dy * 0.15, -14)
    }

    static func dismisses(_ dy: CGFloat, predicted: CGFloat) -> Bool {
        dy >= dismissThreshold || (dy >= 24 && predicted >= 240)
    }

    /// Follows the finger up to the threshold and resists beyond it.
    /// Without a next song the artwork only gives way a little.
    static func skipOffset(_ dx: CGFloat, hasNext: Bool) -> CGFloat {
        if dx < 0, !hasNext { return max(dx * 0.15, -14) }
        return damped(dx, threshold: skipThreshold)
    }

    static func skip(for dx: CGFloat, hasNext: Bool) -> Skip? {
        if dx >= skipThreshold { return .previous }
        if dx <= -skipThreshold, hasNext { return .next }
        return nil
    }

    /// Upward travel of the mini player as a negative offset.
    static func openOffset(_ translation: CGSize) -> CGFloat {
        guard translation.height < 0, abs(translation.height) > abs(translation.width) else { return 0 }
        return max(damped(translation.height, threshold: 24), -48)
    }

    static func opens(_ translation: CGSize) -> Bool {
        translation.height <= -openThreshold && abs(translation.height) > abs(translation.width)
    }

    private static func damped(_ value: CGFloat, threshold: CGFloat) -> CGFloat {
        let distance = abs(value)
        let travel = min(distance, threshold) + max(0, distance - threshold) * damping
        return value < 0 ? -travel : travel
    }
}

/// Holds the live drag outside PlayerView so a finger movement does not rebuild its body.
@MainActor
@Observable
final class PlayerDrag {
    var offset: CGFloat = 0
    var isClosing = false
}

/// Moves the whole player with the finger and shows the app behind it.
struct PlayerDismissMotion: ViewModifier {
    let drag: PlayerDrag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: CGFloat { min(max(drag.offset / 280, 0), 1) }

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion ? 1 : 1 - progress * 0.12)
            .offset(y: drag.offset)
            .background {
                Color.black
                    .opacity(progress > 0 && !drag.isClosing ? 0.55 * (1 - progress * 0.65) : 0)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            .presentationBackground(.clear)
    }
}

/// Down closes the player. On the artwork, left and right also change the song.
struct PlayerDragGesture: ViewModifier {
    let drag: PlayerDrag
    let isEnabled: Bool
    var allowsSkip = false
    var hasNext = false
    let onDismiss: () -> Void
    var onSkip: (PlayerGesture.Skip) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isTouching = false
    @State private var axis: PlayerGesture.Axis?
    @State private var crossed = false
    @State private var skipOffset: CGFloat = 0

    private var tilt: Double { reduceMotion ? 0 : Double(skipOffset / 90) }
    private var fade: Double { max(0.45, 1 - Double(abs(skipOffset) / 360)) }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(tilt))
            .offset(x: skipOffset)
            .opacity(fade)
            .contentShape(Rectangle())
            .gesture(gesture, including: isEnabled ? .all : .subviews)
            // A scroll view or a system gesture can cancel the drag without calling onEnded.
            .onChange(of: isTouching) { _, touching in
                if !touching, axis != nil { settle() }
            }
    }

    private var gesture: some Gesture {
        // The view moves with the finger, so its local space cannot measure the drag.
        DragGesture(minimumDistance: PlayerGesture.slop, coordinateSpace: .global)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in update(value.translation) }
            .onEnded { value in
                finish(value.translation, predicted: value.predictedEndTranslation)
            }
    }

    private func update(_ translation: CGSize) {
        if axis == nil {
            axis = PlayerGesture.axis(for: translation, allowsSkip: allowsSkip)
        }
        guard let axis else { return }
        let reached: Bool
        switch axis {
        case .vertical:
            drag.offset = PlayerGesture.dismissOffset(translation.height)
            reached = translation.height >= PlayerGesture.dismissThreshold
        case .horizontal:
            skipOffset = PlayerGesture.skipOffset(translation.width, hasNext: hasNext)
            reached = PlayerGesture.skip(for: translation.width, hasNext: hasNext) != nil
        }
        if reached, !crossed { Haptics.light() }
        crossed = reached
    }

    private func finish(_ translation: CGSize, predicted: CGSize) {
        let locked = axis
        if locked == .vertical, PlayerGesture.dismisses(translation.height, predicted: predicted.height) {
            if !crossed { Haptics.light() }
            axis = nil
            crossed = false
            withAnimation(.easeOut(duration: 0.2)) { drag.isClosing = true }
            onDismiss()
            return
        }
        settle()
        if locked == .horizontal,
           let skip = PlayerGesture.skip(for: translation.width, hasNext: hasNext) {
            onSkip(skip)
        }
    }

    private func settle() {
        axis = nil
        crossed = false
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
            drag.offset = 0
            skipOffset = 0
        }
    }
}

/// Swiping up on the mini player opens the full player. Taps keep working.
struct MiniPlayerOpenGesture: ViewModifier {
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var translation: CGSize = .zero
    @State private var crossed = false

    func body(content: Content) -> some View {
        content
            .offset(y: reduceMotion ? 0 : PlayerGesture.openOffset(translation))
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84), value: translation)
            // Priority over the buttons underneath, which only receive taps.
            .highPriorityGesture(gesture)
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($translation) { value, state, _ in state = value.translation }
            .onChanged { value in
                let reached = PlayerGesture.opens(value.translation)
                if reached, !crossed { Haptics.light() }
                crossed = reached
            }
            .onEnded { value in
                crossed = false
                if PlayerGesture.opens(value.translation) { onOpen() }
            }
    }
}
