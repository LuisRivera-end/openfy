import SwiftUI

/// Optional trailing action displayed on an `OpenfySectionHeader`.
enum OpenfySectionAction {
    /// Text-and-chevron link navigating to a full section listing.
    case seeAll(title: String = "Ver todo", action: () -> Void)
    /// Circular icon button that refreshes the section's recommendations or data.
    case reload(accessibilityLabel: String = "Actualizar", isLoading: Bool = false, action: () -> Void)
    /// Custom labeled trailing action with an optional SF Symbol.
    case custom(title: String, systemImage: String? = nil, action: () -> Void)
}

/// Section title header with an optional trailing action («Ver todo», recargar, or custom).
struct OpenfySectionHeader: View {
    let title: String
    let action: OpenfySectionAction?

    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, action: OpenfySectionAction? = nil) {
        self.title = title
        self.action = action
    }

    private var stacksForAccessibility: Bool {
        guard dynamicTypeSize.isAccessibilitySize, let action else { return false }
        switch action {
        case .reload:
            return false
        case .seeAll, .custom:
            return true
        }
    }

    var body: some View {
        Group {
            if stacksForAccessibility {
                VStack(alignment: .leading, spacing: 4) {
                    headingText
                    if let action {
                        actionView(action)
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    headingText
                    Spacer(minLength: 8)
                    if let action {
                        actionView(action)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headingText: some View {
        Text(title)
            .openfyFont(.titleLarge)
            .foregroundStyle(colors.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func actionView(_ action: OpenfySectionAction) -> some View {
        switch action {
        case let .seeAll(label, handler):
            Button(action: handler) {
                HStack(spacing: 4) {
                    Text(label)
                        .openfyFont(.labelLarge)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(colors.accentText)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label), \(title)")

        case let .reload(accessibilityLabel, isLoading, handler):
            Button(action: handler) {
                Group {
                    if isLoading {
                        ProgressView()
                            .tint(colors.accent)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(colors.text)
                    }
                }
                .frame(
                    minWidth: OpenfyLayout.minTouchTarget,
                    minHeight: OpenfyLayout.minTouchTarget
                )
                .contentShape(Circle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .disabled(isLoading)
            .accessibilityLabel(accessibilityLabel)

        case let .custom(label, systemImage, handler):
            Button(action: handler) {
                HStack(spacing: 5) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    Text(label)
                        .openfyFont(.labelLarge)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(colors.accentText)
                .frame(minHeight: OpenfyLayout.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }
}
