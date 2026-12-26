import SwiftUI

/// Top-level navigation destinations shared by the Openfy shell across all themes and iOS 17-26.
enum OpenfyTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case home
    case search
    case library
    case downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Inicio"
        case .search: return "Buscar"
        case .library: return "Biblioteca"
        case .downloads: return "Descargas"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical"
        case .downloads: return "arrow.down.circle"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical.fill"
        case .downloads: return "arrow.down.circle.fill"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .home: return OpenfyShellIdentifiers.tabHome
        case .search: return OpenfyShellIdentifiers.tabSearch
        case .library: return OpenfyShellIdentifiers.tabLibrary
        case .downloads: return OpenfyShellIdentifiers.tabDownloads
        }
    }
}

/// Physical coordinates inside the expanded capsule, including right-to-left layouts.
struct TabStripGeometry {
    let width: CGFloat
    let rtl: Bool
    private var tabs: [OpenfyTab] { OpenfyTab.allCases }
    var slot: CGFloat { max(1, width / CGFloat(tabs.count)) }

    func center(_ tab: OpenfyTab) -> CGFloat {
        let x = (CGFloat(tabs.firstIndex(of: tab) ?? 0) + 0.5) * slot
        return rtl ? width - x : x
    }

    func clamped(_ x: CGFloat) -> CGFloat { min(width - slot / 2, max(slot / 2, x)) }

    func tab(at x: CGFloat) -> OpenfyTab {
        let physical = clamped(x)
        let logical = rtl ? width - physical : physical
        return tabs[min(tabs.count - 1, max(0, Int(logical / slot)))]
    }

    func target(start: CGPoint, location: CGPoint, selected: OpenfyTab, tracking: Bool = false) -> CGFloat? {
        let dx = location.x - start.x
        let dy = location.y - start.y
        // Crossing the starting point must not reset an active drag to the selected tab.
        guard tracking || abs(dx) >= 6, abs(location.y - OpenfyShellMetrics.tabBarHeight / 2) <= 62,
              abs(dy) < max(24, abs(dx)) else { return nil }
        // Preserve the initial grab point when sliding the selected pill.
        return clamped(tab(at: start.x) == selected ? center(selected) + dx : location.x)
    }
}

/// Follow the capsule's actual width, including mid-animation reversals.
/// The four labels always lay out at full width, even during the reveal.
struct TabBarReveal {
    let stripWidth: CGFloat
    let tabsOpacity: Double
    let iconOpacity: Double

    init(width: CGFloat, expandedWidth: CGFloat) {
        let compact = OpenfyShellMetrics.tabBarHeight
        stripWidth = max(width, expandedWidth)
        let progress = Double(min(1, max(0, (width - compact) / max(1, stripWidth - compact))))
        tabsOpacity = max(0, (progress - 0.5) * 2)
        iconOpacity = max(0, 1 - progress * 2)
    }
}

/// Floating four-destination Openfy navigation capsule identical across iOS 17-26 and all themes.
/// Classic and Glass render with glass material; Clay renders an opaque molded capsule with a
/// recessed selection pill and clay shadow; Minimal renders a flat capsule with a crisp hairline.
struct OpenfyTabBar: View {
    @Binding var selectedTab: OpenfyTab
    let isCompact: Bool
    let expandedWidth: CGFloat
    let onExpand: () -> Void
    let onReselect: (OpenfyTab) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection
    @GestureState private var dragX: CGFloat?

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var showsLabels: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { proxy in
            let reveal = TabBarReveal(width: proxy.size.width, expandedWidth: expandedWidth)
            ZStack(alignment: .leading) {
                expandedTabs
                    .padding(4)
                    .frame(width: reveal.stripWidth)
                    .opacity(reveal.tabsOpacity)
                    .allowsHitTesting(!isCompact)

                expandControl
                    .opacity(reveal.iconOpacity)
                    .allowsHitTesting(isCompact)
            }
            .frame(width: proxy.size.width, alignment: .leading)
            .transaction(value: proxy.size.width) { $0.animation = nil }
        }
        .frame(height: OpenfyShellMetrics.tabBarHeight)
        .clipShape(Capsule())
        .contentShape(Capsule())
        .openfyShellChrome(Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(OpenfyShellIdentifiers.tabBar)
    }

    // Both layers stay on screen to cross-fade with the width, but only the active one
    // may be a control: `accessibilityHidden` does not remove these buttons from the tree.
    @ViewBuilder
    private var expandControl: some View {
        let icon = Image(systemName: selectedTab.selectedIcon)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(selectedForeground)
            .frame(width: OpenfyShellMetrics.tabBarHeight, height: OpenfyShellMetrics.tabBarHeight)
            .contentShape(Capsule())
        if isCompact {
            Button(action: onExpand) { icon }
                .buttonStyle(.plain)
                .accessibilityLabel("Mostrar pestañas")
                .accessibilityValue(Text(LocalizedStringKey(selectedTab.title)))
                .accessibilityIdentifier(OpenfyShellIdentifiers.expandTabs)
                .transition(.identity)
        } else {
            icon
                .accessibilityRepresentation { EmptyView() }
                .transition(.identity)
        }
    }

    private var expandedTabs: some View {
        GeometryReader { proxy in
            let strip = TabStripGeometry(width: proxy.size.width, rtl: layoutDirection == .rightToLeft)
            let preview = dragX.map { strip.tab(at: $0) } ?? selectedTab
            let x = reduceMotion ? strip.center(preview) : (dragX ?? strip.center(selectedTab))
            ZStack {
                selectionPill
                    .frame(width: max(1, strip.slot - 2), height: proxy.size.height)
                    .scaleEffect(x: dragX == nil || reduceMotion ? 1 : 1.07, y: 1)
                    .position(x: x, y: proxy.size.height / 2)
                    .animation(dragX == nil && !reduceMotion ? .spring(response: 0.28, dampingFraction: 0.84) : nil, value: x)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    ForEach(OpenfyTab.allCases) { tab in
                        tabButton(for: tab, highlighted: preview == tab)
                            .frame(width: strip.slot)
                    }
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local)
                    .updating($dragX) { value, x, transaction in
                        transaction.animation = nil
                        x = strip.target(start: value.startLocation, location: value.location,
                                         selected: selectedTab, tracking: x != nil)
                    }
                    .onEnded { value in
                        guard let x = strip.target(start: value.startLocation, location: value.location,
                                                   selected: selectedTab, tracking: dragX != nil) else { return }
                        let target = strip.tab(at: x)
                        if target != selectedTab { select(target) }
                    }
            )
            .sensoryFeedback(.selection, trigger: preview) { _, _ in dragX != nil }
        }
    }

    private func select(_ tab: OpenfyTab) {
        if selectedTab == tab {
            onReselect(tab)
        } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                selectedTab = tab
            }
        }
    }

    @ViewBuilder
    private func tabButton(for tab: OpenfyTab, highlighted: Bool) -> some View {
        let isSelected = selectedTab == tab
        let foreground = highlighted ? selectedForeground : colors.tabInactiveForeground
        let label = VStack(spacing: showsLabels ? 3 : 0) {
                Image(systemName: highlighted ? tab.selectedIcon : tab.icon)
                    .font(.system(size: showsLabels ? 18 : 20, weight: highlighted ? .semibold : .regular))
                    .imageScale(.medium)

                if showsLabels {
                    Text(LocalizedStringKey(tab.title))
                        .appFont(.caption2.weight(highlighted ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, maxHeight: .infinity)
            .contentShape(Capsule())

        if isCompact {
            label
                .accessibilityRepresentation { EmptyView() }
                .transition(.identity)
        } else {
            Button {
                select(tab)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LocalizedStringKey(tab.title)))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier(tab.accessibilityIdentifier)
            .transition(.identity)
        }
    }

    private var selectedForeground: Color {
        switch colors.style {
        case .classic:
            return colors.text
        case .glass, .clay, .minimal:
            return colors.accentText
        }
    }

    @ViewBuilder
    private var selectionPill: some View {
        switch colors.style {
        case .classic:
            Capsule()
                .fill(colors.text.opacity(colors.isDark ? 0.14 : 0.09))

        case .glass:
            Capsule()
                .fill(colors.accent.opacity(colors.isDark ? 0.24 : 0.15))
                .overlay(
                    Capsule()
                        .strokeBorder(colors.glassBorder.opacity(0.45), lineWidth: 0.75)
                )

        case .clay:
            let clayWell = colors.clay?.well ?? colors.raised
            let boundary = colors.clay?.boundary ?? colors.line
            Capsule()
                .fill(clayWell)
                .overlay(
                    Capsule()
                        .strokeBorder(boundary.opacity(0.65), lineWidth: 1)
                )

        case .minimal:
            Capsule()
                .fill(colors.raised)
                .overlay(
                    Capsule()
                        .strokeBorder(colors.line, lineWidth: hairline)
                )
        }
    }
}
