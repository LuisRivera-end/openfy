import SwiftUI

/// Openfy page header matching Android's top bar: left-aligned large title that compacts
/// without centering on scroll, a trailing settings gear on top-level tabs, and a strictly
/// separated leading back button on subpages so the back chevron never overlaps the title.
struct OpenfyPageHeader<Trailing: View>: View {
    let tab: OpenfyTab
    let title: String
    let isCompact: Bool
    let backAction: (() -> Void)?
    let onOpenSettings: (() -> Void)?
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        tab: OpenfyTab,
        title: String,
        isCompact: Bool = false,
        backAction: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.tab = tab
        self.title = title
        self.isCompact = isCompact
        self.backAction = backAction
        self.onOpenSettings = onOpenSettings
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Theme.Spacing.xs) {
                if let backAction {
                    OpenfyBackButton(action: backAction)
                }

                Text(title)
                    .appFont(titleFont)
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(OpenfyShellIdentifiers.pageHeaderTitle(for: tab, isRoot: backAction == nil))

                trailing()

                if let onOpenSettings {
                    OpenfySettingsGearButton(tab: tab, action: onOpenSettings)
                }
            }
            .padding(.horizontal, OpenfyShellMetrics.headerHorizontalPadding)
            .padding(
                .vertical,
                isCompact
                    ? OpenfyShellMetrics.headerCompactVerticalPadding
                    : OpenfyShellMetrics.headerExpandedVerticalPadding
            )

            if isCompact || backAction != nil {
                OpenfyDivider()
            }
        }
        .background {
            headerBackground
                .ignoresSafeArea(edges: .top)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: isCompact)
    }

    private var titleFont: Theme.Typography {
        if backAction != nil {
            return .title3.weight(.bold)
        }
        return isCompact ? .title3.weight(.bold) : .largeTitle.weight(.bold)
    }

    @ViewBuilder
    private var headerBackground: some View {
        if isCompact && colors.usesSystemGlass && !reduceTransparency {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                colors.bg.opacity(colors.isDark ? 0.62 : 0.76)
            }
        } else {
            colors.bg
        }
    }
}

extension OpenfyPageHeader where Trailing == EmptyView {
    init(
        tab: OpenfyTab,
        title: String,
        isCompact: Bool = false,
        backAction: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.init(
            tab: tab,
            title: title,
            isCompact: isCompact,
            backAction: backAction,
            onOpenSettings: onOpenSettings
        ) {
            EmptyView()
        }
    }
}

/// Theme-matched settings gear button used in `OpenfyPageHeader` with a guaranteed 44 pt hit target.
struct OpenfySettingsGearButton: View {
    let tab: OpenfyTab
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    var body: some View {
        Button(action: action) {
            iconBadge
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .overlay(alignment: .topTrailing) {
                    if IOSUpdateCenter.shared.update != nil {
                        Circle().fill(colors.accent).frame(width: 10, height: 10)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ajustes")
        .accessibilityValue(IOSUpdateCenter.shared.update == nil ? Text("") : Text("Actualización disponible"))
        .accessibilityIdentifier(OpenfyShellIdentifiers.settingsButton(for: tab))
    }

    @ViewBuilder
    private var iconBadge: some View {
        let icon = Image(systemName: "gearshape.fill")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(colors.text)

        switch colors.style {
        case .classic:
            icon
                .frame(width: 40, height: 40)

        case .glass, .clay:
            icon
                .frame(width: 40, height: 40)
                .openfyShellChrome(Circle(), interactive: true)

        case .minimal:
            let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
            icon
                .frame(width: 40, height: 40)
                .background(shape.fill(colors.surface))
                .overlay(shape.strokeBorder(colors.glassBorder, lineWidth: hairline))
        }
    }
}

/// Compact settings gear button for screens that still host a system navigation toolbar
/// (Search and Library prior to phase 3b), scoped to the owning tab.
struct OpenfySettingsToolbarButton: View {
    let tab: OpenfyTab
    let action: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(colors.text)
                .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Ajustes")
        .accessibilityIdentifier(OpenfyShellIdentifiers.settingsButton(for: tab))
    }
}

/// Theme-matched leading back button for subpages using `OpenfyPageHeader`.
struct OpenfyBackButton: View {
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    var body: some View {
        Button(action: action) {
            iconBadge
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Atrás")
        .accessibilityIdentifier(OpenfyShellIdentifiers.backButton)
    }

    @ViewBuilder
    private var iconBadge: some View {
        let icon = Image(systemName: "chevron.left")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(colors.text)

        switch colors.style {
        case .classic:
            icon
                .frame(width: 38, height: 38)

        case .glass, .clay:
            icon
                .frame(width: 38, height: 38)
                .openfyShellChrome(Circle(), interactive: true)

        case .minimal:
            let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
            icon
                .frame(width: 38, height: 38)
                .background(shape.fill(colors.surface))
                .overlay(shape.strokeBorder(colors.glassBorder, lineWidth: hairline))
        }
    }
}
