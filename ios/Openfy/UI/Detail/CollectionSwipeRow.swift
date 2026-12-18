import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Trailing swipe behavior for a collection row.
enum CollectionSwipeTrailingAction {
    case favorite(isFavorite: Bool, onToggle: () -> Void)
    case removeFromPlaylist(onRemove: () -> Void)
}

/// Direction and progress computed from a horizontal drag gesture without shifting row content.
enum CollectionSwipeDirection: Equatable, Sendable {
    case leading
    case trailing
}

/// Pure, unit-testable swipe recognizer state machine guaranteeing horizontal-only activation
/// (never hijacking vertical scroll) and a stable trigger threshold.
struct CollectionSwipeDecision: Equatable, Sendable {
    static let activationSlop: CGFloat = 18
    static let triggerThreshold: CGFloat = 72
    static let horizontalDominanceRatio: CGFloat = 1.4

    let direction: CollectionSwipeDirection
    let progress: Double
    let isArmed: Bool

    static func evaluate(
        translation: CGSize,
        canLeading: Bool,
        canTrailing: Bool
    ) -> CollectionSwipeDecision? {
        let dx = translation.width
        let dy = translation.height
        let absX = abs(dx)
        let absY = abs(dy)

        guard absX >= activationSlop, absX >= absY * horizontalDominanceRatio else {
            return nil
        }

        if dx > 0 {
            guard canLeading else { return nil }
            let progress = min(1.0, Double(absX / triggerThreshold))
            return CollectionSwipeDecision(
                direction: .leading,
                progress: progress,
                isArmed: absX >= triggerThreshold
            )
        } else {
            guard canTrailing else { return nil }
            let progress = min(1.0, Double(absX / triggerThreshold))
            return CollectionSwipeDecision(
                direction: .trailing,
                progress: progress,
                isArmed: absX >= triggerThreshold
            )
        }
    }
}

/// Openfy-styled non-clipping swipe wrapper for song rows inside collection screens.
/// Unlike native `List.swipeActions`, the song title and artwork stay stationary (0 pt offset)
/// while a themed color sweep and opaque action pill indicate the action, avoiding any clipping.
struct CollectionSwipeRow<Content: View>: View {
    let isEnabled: Bool
    let canEnqueue: Bool
    let onEnqueue: () -> Void
    let trailingAction: CollectionSwipeTrailingAction
    @ViewBuilder let content: () -> Content

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var activeDecision: CollectionSwipeDecision?
    @State private var didFireThresholdHaptic = false

    init(
        isEnabled: Bool = true,
        canEnqueue: Bool = true,
        onEnqueue: @escaping () -> Void,
        trailingAction: CollectionSwipeTrailingAction,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.isEnabled = isEnabled
        self.canEnqueue = canEnqueue
        self.onEnqueue = onEnqueue
        self.trailingAction = trailingAction
        self.content = content
    }

    private var trailingTitle: String {
        switch trailingAction {
        case let .favorite(isFavorite, _):
            return isFavorite ? "Quitar de favoritas" : "Favorita"
        case .removeFromPlaylist:
            return "Quitar de esta playlist"
        }
    }

    private var trailingIcon: String {
        switch trailingAction {
        case let .favorite(isFavorite, _):
            return isFavorite ? "heart.slash.fill" : "heart.fill"
        case .removeFromPlaylist:
            return "trash.fill"
        }
    }

    private var trailingTint: Color {
        switch trailingAction {
        case let .favorite(isFavorite, _):
            return isFavorite ? colors.danger : colors.accent
        case .removeFromPlaylist:
            return colors.danger
        }
    }

    private var trailingForeground: Color {
        switch trailingAction {
        case let .favorite(isFavorite, _):
            return isFavorite ? colors.overlay : colors.onAccent
        case .removeFromPlaylist:
            return colors.overlay
        }
    }

    var body: some View {
        ZStack {
            if let decision = activeDecision {
                swipeWash(for: decision)
            }

            content()
                .frame(maxWidth: .infinity, alignment: .leading)

            if let decision = activeDecision {
                swipeChipOverlay(for: decision)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
        .simultaneousGesture(dragGesture, including: isEnabled ? .all : .none)
        .modifier(PlaylistRemoveAccessibilityAction(trailingAction: trailingAction))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: CollectionSwipeDecision.activationSlop, coordinateSpace: .local)
            .onChanged { value in
                guard isEnabled else { return }
                let decision = CollectionSwipeDecision.evaluate(
                    translation: value.translation,
                    canLeading: canEnqueue,
                    canTrailing: true
                )
                activeDecision = decision
                if let decision, decision.isArmed {
                    if !didFireThresholdHaptic {
                        didFireThresholdHaptic = true
                        triggerImpactHaptic()
                    }
                } else {
                    didFireThresholdHaptic = false
                }
            }
            .onEnded { value in
                guard isEnabled else {
                    resetState()
                    return
                }
                let finalDecision = CollectionSwipeDecision.evaluate(
                    translation: value.translation,
                    canLeading: canEnqueue,
                    canTrailing: true
                )
                if let finalDecision, finalDecision.isArmed {
                    triggerCompletionHaptic()
                    perform(direction: finalDecision.direction)
                }
                resetState()
            }
    }

    private func perform(direction: CollectionSwipeDirection) {
        switch direction {
        case .leading:
            guard canEnqueue else { return }
            onEnqueue()
        case .trailing:
            switch trailingAction {
            case let .favorite(_, onToggle):
                onToggle()
            case let .removeFromPlaylist(onRemove):
                onRemove()
            }
        }
    }

    private func resetState() {
        didFireThresholdHaptic = false
        if reduceMotion {
            activeDecision = nil
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                activeDecision = nil
            }
        }
    }

    private func swipeWash(for decision: CollectionSwipeDecision) -> some View {
        let tint: Color = decision.direction == .leading ? colors.accent : trailingTint
        let opacity = (decision.isArmed ? 0.24 : 0.14) * max(0.35, decision.progress)
        let startPoint: UnitPoint = decision.direction == .leading ? .leading : .trailing
        let endPoint: UnitPoint = decision.direction == .leading ? .trailing : .leading

        return LinearGradient(
            colors: [tint.opacity(opacity), tint.opacity(opacity * 0.15)],
            startPoint: startPoint,
            endPoint: endPoint
        )
        .accessibilityHidden(true)
    }

    private func swipeChipOverlay(for decision: CollectionSwipeDecision) -> some View {
        let isLeading = decision.direction == .leading
        let label = isLeading ? "A la cola" : trailingTitle
        let icon = isLeading ? "text.badge.plus" : trailingIcon
        let chipBackground = isLeading ? colors.accent : trailingTint
        let chipForeground = isLeading ? colors.onAccent : trailingForeground
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)

        return HStack {
            if !isLeading {
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(label)
                    .openfyFont(.labelMedium)
                    .lineLimit(1)
            }
            .foregroundStyle(chipForeground)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(shape.fill(chipBackground))
            .overlay {
                if colors.style == .minimal {
                    shape.strokeBorder(colors.glassBorder, lineWidth: 1)
                }
            }
            .shadow(
                color: colors.style == .minimal ? .clear : colors.scrim.opacity(0.28),
                radius: 6,
                x: 0,
                y: 2
            )
            .scaleEffect(decision.isArmed && !reduceMotion ? 1.03 : 0.96)
            .opacity(max(0.75, decision.progress))
            .padding(.horizontal, OpenfyLayout.gutter)

            if isLeading {
                Spacer(minLength: 0)
            }
        }
        .accessibilityHidden(true)
    }

    private func triggerImpactHaptic() {
#if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
#endif
    }

    private func triggerCompletionHaptic() {
#if canImport(UIKit)
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
#endif
    }
}

private struct PlaylistRemoveAccessibilityAction: ViewModifier {
    let trailingAction: CollectionSwipeTrailingAction

    @ViewBuilder
    func body(content: Content) -> some View {
        switch trailingAction {
        case .favorite:
            content
        case let .removeFromPlaylist(onRemove):
            content.accessibilityAction(named: "Quitar de esta playlist", onRemove)
        }
    }
}
