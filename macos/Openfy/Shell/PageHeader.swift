import SwiftUI

/// Desktop page header replacing iOS's `OpenfyPageHeader`.
/// Displays an optional eyebrow, a bold left-aligned heading, an optional subtitle,
/// and trailing action controls that reflow cleanly under narrow or accessibility widths.
struct PageHeader<Trailing: View>: View {
    let eyebrow: String?
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.openfyWindowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        eyebrow: String? = nil,
        title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    private var isNarrow: Bool {
        windowWidth < ShellMetrics.narrowBreakpoint
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    PageHeaderHeadingBlock(eyebrow: eyebrow, title: title, subtitle: subtitle, isNarrow: isNarrow)
                    trailing()
                }
            } else {
                HStack(alignment: .lastTextBaseline, spacing: Theme.Spacing.md) {
                    PageHeaderHeadingBlock(eyebrow: eyebrow, title: title, subtitle: subtitle, isNarrow: isNarrow)
                    Spacer(minLength: Theme.Spacing.sm)
                    trailing()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PageHeaderHeadingBlock: View {
    let eyebrow: String?
    let title: String
    let subtitle: String?
    let isNarrow: Bool

    @Environment(\.openfyColors) private var colors

    private var titleStyle: Theme.Typography {
        Theme.Typography(
            size: isNarrow ? 23 : 28,
            relativeTo: .title,
            emphasis: colors.style == .minimal ? .semibold : .bold
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let eyebrow, !eyebrow.isEmpty {
                Text(eyebrow)
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }

            Text(title)
                .appFont(titleStyle)
                .tracking(-0.4)
                .foregroundStyle(colors.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(MacShellIdentifiers.pageHeaderTitle)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .appFont(.footnote)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(
        eyebrow: String? = nil,
        title: String,
        subtitle: String? = nil
    ) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) {
            EmptyView()
        }
    }
}
