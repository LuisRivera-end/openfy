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
    static let activationSlop: CGFloat = 10

    let direction: CollectionSwipeDirection
    let progress: Double
    var isArmed: Bool { progress >= 1 }
    var showsChip: Bool { progress >= 0.12 }

    static func threshold(width: CGFloat) -> CGFloat {
        width > 0 ? min(96, max(1, width * 0.30)) : 96
    }
}

/// Match Android's SwipeActionRow: lock the first dominant axis, then integrate
/// bounded deltas so a retreat still works after dragging well past the threshold.
struct CollectionSwipeDrag: Equatable {
    private var lastX: CGFloat?
    private var offset: CGFloat = 0
    private(set) var rejected = false
    private(set) var decision: CollectionSwipeDecision?

    mutating func update(_ translation: CGSize, width: CGFloat, rtl: Bool, canEnqueue: Bool) {
        guard !rejected else { return }
        let dx = translation.width
        if let lastX {
            offset += dx - lastX
        } else {
            let slop = CollectionSwipeDecision.activationSlop
            guard max(abs(dx), abs(translation.height)) > slop else { return }
            guard abs(dx) > abs(translation.height) else {
                rejected = true
                return
            }
            offset = dx - (dx > 0 ? slop : -slop)
        }
        lastX = dx
        let threshold = CollectionSwipeDecision.threshold(width: width)
        let limit = threshold * 1.35
        offset = min(limit, max(-limit, offset))
        let logical = rtl ? -offset : offset
        guard abs(logical) > 0.5, logical < 0 || canEnqueue else {
            decision = nil
            return
        }
        decision = CollectionSwipeDecision(
            direction: logical > 0 ? .leading : .trailing,
            progress: min(1, Double(abs(offset) / threshold))
        )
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
            return isFavorite ? "Quitar de favoritas" : "Añadir a favoritas"
        case .removeFromPlaylist:
            return "Quitar de esta playlist"
        }
    }

    private var trailingIcon: String {
        switch trailingAction {
        case let .favorite(isFavorite, _):
            return isFavorite ? "heart.slash.fill" : "heart.fill"
        case .removeFromPlaylist:
            return "minus.circle"
        }
    }

    var body: some View {
        let decision = isEnabled ? drag.decision : nil
        let showsChip = decision?.showsChip == true
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.swipeActive, showsChip)
            .background {
                ZStack {
                    if let decision {
                        sweep(decision)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    }
                }
                .animation(decision == nil ? .easeOut(duration: reduceMotion ? 0.08 : 0.16) : nil,
                           value: decision == nil)
                .allowsHitTesting(false)
            }
            .overlayPreferenceValue(SwipeTextBounds.self) { bounds in
                GeometryReader { proxy in
                    if showsChip, let decision {
                        let space = bounds.map {
                            layout == .rightToLeft ? proxy[$0].minX : proxy.size.width - proxy[$0].maxX
                        } ?? 58
                        chip(decision, available: space)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                            .transition(.asymmetric(insertion: .scale(scale: 0.88, anchor: .trailing), removal: .identity))
                    }
                }
                .animation(showsChip && !reduceMotion ? .spring(response: 0.28, dampingFraction: 0.75) : nil,
                           value: showsChip)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(dragGesture, including: isEnabled ? .all : .none)
            .sensoryFeedback(.impact(weight: .medium), trigger: decision?.isArmed == true ? decision?.direction : nil) {
                _, direction in direction != nil
            }
            .modifier(PlaylistRemoveAccessibilityAction(trailingAction: trailingAction))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: CollectionSwipeDecision.activationSlop, coordinateSpace: .local)
            .updating($drag) { value, state, transaction in
                transaction.animation = nil
                state.update(value.translation, width: width, rtl: layout == .rightToLeft, canEnqueue: canEnqueue)
            }
            .onEnded { value in
                var final = drag
                final.update(value.translation, width: width, rtl: layout == .rightToLeft, canEnqueue: canEnqueue)
                guard isEnabled, let action = final.decision, action.isArmed else { return }
                perform(direction: action.direction)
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

    private func sweep(_ decision: CollectionSwipeDecision) -> some View {
        RoundedRectangle(cornerRadius: colors.style == .minimal ? 0 : colors.radii.row, style: .continuous)
            .fill(colors.accent.opacity(decision.isArmed ? 0.22 : 0.12))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: decision.isArmed)
            .mask(alignment: decision.direction == .leading ? .leading : .trailing) {
                Rectangle().frame(width: width * decision.progress)
            }
    }

    private func chip(_ decision: CollectionSwipeDecision, available: CGFloat) -> some View {
        let leading = decision.direction == .leading
        let armed = decision.isArmed
        let icon = leading ? "text.badge.plus" : trailingIcon
        let shape = RoundedRectangle(cornerRadius: colors.style == .minimal ? 0 : 20, style: .continuous)
        let slot = max(0, available - 12 - 6)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(leading ? "Añadir a la cola" : trailingTitle)
                    .openfyFont(.labelMedium)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .fixedSize()
            Image(systemName: icon)
                .font(.system(size: min(20, max(12, available - 16)), weight: .semibold))
                .frame(width: min(40, max(0, available - 8)), height: 40)
        }
        .foregroundStyle(armed ? colors.onAccent : colors.text)
        .background {
            shape.fill(colors.bg)
            shape.fill(colors.surface)
            shape.fill(colors.accent.opacity(armed ? 1 : 0.18))
            shape.strokeBorder(colors.accent.opacity(armed ? (colors.style == .minimal ? 1 : 0) : 0.35), lineWidth: 1)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: armed)
        .scaleEffect(armed && !reduceMotion ? 1.04 : 1, anchor: .trailing)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: armed)
        .frame(width: max(slot, min(40, max(0, available - 8))), alignment: .trailing)
        .padding(.trailing, 6)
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
