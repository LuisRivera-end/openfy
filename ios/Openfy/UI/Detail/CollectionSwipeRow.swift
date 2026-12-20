import SwiftUI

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

struct CollectionSwipeDecision: Equatable, Sendable {
    static let activationSlop: CGFloat = 14
    static let horizontalDominanceRatio: CGFloat = 1.25

    let direction: CollectionSwipeDirection
    let progress: Double
    var isArmed: Bool { progress >= 1 }

    static func threshold(width: CGFloat) -> CGFloat {
        min(96, max(54, width * 0.30))
    }

    static func evaluate(
        translation: CGSize, canLeading: Bool, canTrailing: Bool,
        width: CGFloat, rtl: Bool = false
    ) -> CollectionSwipeDecision? {
        let dx = rtl ? -translation.width : translation.width
        let distance = abs(dx)
        guard distance >= activationSlop, distance >= abs(translation.height) * horizontalDominanceRatio,
              dx > 0 ? canLeading : canTrailing else { return nil }
        return CollectionSwipeDecision(direction: dx > 0 ? .leading : .trailing,
                                       progress: min(1, Double(distance / threshold(width: width))))
    }
}

/// Once a scroll wins, moving diagonally cannot turn it into a row action.
struct CollectionSwipeDrag: Equatable {
    private(set) var rejected = false
    private(set) var decision: CollectionSwipeDecision?

    mutating func update(_ translation: CGSize, width: CGFloat, rtl: Bool, canEnqueue: Bool) {
        guard !rejected else { return }
        if abs(translation.height) >= CollectionSwipeDecision.activationSlop,
           abs(translation.width) < abs(translation.height) * CollectionSwipeDecision.horizontalDominanceRatio {
            rejected = true
            decision = nil
            return
        }
        decision = CollectionSwipeDecision.evaluate(translation: translation, canLeading: canEnqueue,
                                                    canTrailing: true, width: width, rtl: rtl)
    }
}

private struct SwipeTextBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct SwipeActive: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var swipeActive: Bool {
        get { self[SwipeActive.self] }
        set { self[SwipeActive.self] = newValue }
    }
}

private struct SwipeAccessory: ViewModifier {
    @Environment(\.swipeActive) private var active
    func body(content: Content) -> some View {
        content.opacity(active ? 0 : 1).allowsHitTesting(!active)
    }
}

extension View {
    func collectionSwipeText() -> some View {
        anchorPreference(key: SwipeTextBounds.self, value: .bounds) { $0 }
    }

    func collectionSwipeAccessory() -> some View {
        modifier(SwipeAccessory())
    }
}

/// The sweep follows the finger without shifting the song or covering its title.
struct CollectionSwipeRow<Content: View>: View {
    let isEnabled: Bool
    let canEnqueue: Bool
    let onEnqueue: () -> Void
    let trailingAction: CollectionSwipeTrailingAction
    @ViewBuilder let content: () -> Content

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.layoutDirection) private var layout
    @State private var width: CGFloat = 0
    @GestureState private var drag = CollectionSwipeDrag()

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
        let decision = isEnabled ? drag.decision : nil
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.swipeActive, decision != nil)
            .overlayPreferenceValue(SwipeTextBounds.self) { bounds in
                GeometryReader { proxy in
                    if let decision {
                        let space = bounds.map {
                            layout == .rightToLeft ? proxy[$0].minX : proxy.size.width - proxy[$0].maxX
                        } ?? 52
                        feedback(decision, width: proxy.size.width, available: space)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: reduceMotion ? 0.08 : 0.16), value: decision == nil)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(dragGesture, including: isEnabled ? .all : .none)
            .sensoryFeedback(.impact(weight: .medium), trigger: decision?.isArmed == true) { _, armed in armed }
            .modifier(PlaylistRemoveAccessibilityAction(trailingAction: trailingAction))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: CollectionSwipeDecision.activationSlop, coordinateSpace: .local)
            .updating($drag) { value, state, transaction in
                transaction.animation = nil
                state.update(value.translation, width: width, rtl: layout == .rightToLeft, canEnqueue: canEnqueue)
            }
            .onEnded { value in
                guard isEnabled, !drag.rejected, let final = CollectionSwipeDecision.evaluate(
                    translation: value.translation, canLeading: canEnqueue, canTrailing: true,
                    width: width, rtl: layout == .rightToLeft
                ), final.isArmed else { return }
                perform(direction: final.direction)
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

    private func feedback(_ decision: CollectionSwipeDecision, width: CGFloat, available: CGFloat) -> some View {
        let leading = decision.direction == .leading
        let armed = decision.isArmed
        let tint = leading ? colors.accent : trailingTint
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        let progress = decision.progress
        let slot = max(0, available - 16)

        return ZStack(alignment: .trailing) {
            shape.fill(tint.opacity(armed ? 0.22 : 0.12))
                .mask(alignment: leading ? .leading : .trailing) {
                    Rectangle().frame(width: reduceMotion ? width : width * progress)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: armed)

            if slot >= 32 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        actionIcon(leading, progress: progress)
                        Text(leading ? "A la cola" : trailingTitle)
                            .openfyFont(.labelMedium)
                            .lineLimit(1)
                    }
                    .padding(.leading, 3)
                    .padding(.trailing, 12)
                    .fixedSize()
                    actionIcon(leading, progress: progress)
                }
                .foregroundStyle(armed ? (leading ? colors.onAccent : trailingForeground) : colors.text)
                .background {
                    Capsule().fill(colors.bg)
                    Capsule().fill(tint.opacity(armed ? 1 : 0.18))
                    Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1)
                }
                .scaleEffect(reduceMotion || armed ? 1 : 0.88 + 0.10 * progress, anchor: .trailing)
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: armed)
                .frame(width: slot, alignment: .trailing)
                .padding(.trailing, 8)
            }
        }
    }

    private func actionIcon(_ leading: Bool, progress: Double) -> some View {
        Image(systemName: leading ? "text.badge.plus" : trailingIcon)
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 32, height: 32)
            .overlay {
                if progress < 1 && !reduceMotion {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(2)
                }
            }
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
