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

/// Floating four-destination Openfy navigation capsule identical across iOS 17-26 and all themes.
/// Classic and Glass render with glass material; Clay renders an opaque molded capsule with a
/// recessed selection pill and clay shadow; Minimal renders a flat capsule with a crisp hairline.
struct OpenfyTabBar: View {
    @Binding var selectedTab: OpenfyTab
    let isCompact: Bool
    let onExpand: () -> Void
    let onReselect: (OpenfyTab) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Namespace private var selectionNamespace

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var showsLabels: Bool { !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        // Keep both sets of controls alive across rapid direction changes. Only
        // the destination participates in accessibility and hit testing.
        ZStack {
            HStack(spacing: 2) {
                ForEach(OpenfyTab.allCases) { tab in
                    tabButton(for: tab)
                }
            }
            .padding(4)
            .frame(minWidth: 0, maxWidth: .infinity)
            .opacity(isCompact ? 0 : 1)
            .allowsHitTesting(!isCompact)
            .accessibilityHidden(isCompact)

            Button(action: onExpand) {
                Image(systemName: selectedTab.selectedIcon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selectedForeground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mostrar pestañas")
            .accessibilityValue(selectedTab.title)
            .accessibilityIdentifier(OpenfyShellIdentifiers.expandTabs)
            .opacity(isCompact ? 1 : 0)
            .allowsHitTesting(isCompact)
            .accessibilityHidden(!isCompact)
        }
        .frame(maxWidth: .infinity)
        .frame(height: OpenfyShellMetrics.tabBarHeight)
        .clipShape(Capsule())
        .openfyShellChrome(Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(OpenfyShellIdentifiers.tabBar)
    }

    private func tabButton(for tab: OpenfyTab) -> some View {
        let isSelected = selectedTab == tab
        let foreground = isSelected ? selectedForeground : colors.tabInactiveForeground

        return Button {
            if isSelected {
                onReselect(tab)
            } else {
                if reduceMotion {
                    selectedTab = tab
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selectedTab = tab
                    }
                }
            }
        } label: {
            ZStack {
                if isSelected {
                    selectionPill
                        .matchedGeometryEffect(
                            id: "openfy-tab-selection",
                            in: selectionNamespace,
                            isSource: true
                        )
                }

                VStack(spacing: showsLabels ? 3 : 0) {
                    Image(systemName: isSelected ? tab.selectedIcon : tab.icon)
                        .font(.system(size: showsLabels ? 18 : 20, weight: isSelected ? .semibold : .regular))
                        .imageScale(.medium)

                    if showsLabels {
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .foregroundStyle(foreground)
                .padding(.horizontal, Theme.Spacing.xxs)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, maxHeight: .infinity)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(tab.accessibilityIdentifier)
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
