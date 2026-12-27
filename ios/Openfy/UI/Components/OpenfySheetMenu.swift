import SwiftUI

/// Header metadata shown at the top of an `OpenfySheetMenu`.
struct OpenfySheetMenuHeader: Equatable {
    let title: String
    let subtitle: String?
    let artwork: OpenfyArtworkKind?
    let isCircularArtwork: Bool

    init(
        title: String,
        subtitle: String? = nil,
        artwork: OpenfyArtworkKind? = nil,
        isCircularArtwork: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.isCircularArtwork = isCircularArtwork
    }
}

/// Visual emphasis role for a row inside `OpenfySheetMenu`.
enum OpenfySheetMenuItemRole: Equatable, Sendable {
    /// Standard menu row.
    case standard
    /// Highlighted active state (e.g. already marked as favorite).
    case accent
    /// Destructive action rendered with the theme's `danger` token.
    case destructive
}

/// Single action row rendered inside `OpenfySheetMenu`.
struct OpenfySheetMenuItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String?
    let systemImage: String
    let role: OpenfySheetMenuItemRole
    let hasSubmenu: Bool
    let isChecked: Bool
    let isDisabled: Bool
    let dismissOnTap: Bool
    let action: () -> Void

    init(
        id: String? = nil,
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        role: OpenfySheetMenuItemRole = .standard,
        hasSubmenu: Bool = false,
        isChecked: Bool = false,
        isDisabled: Bool = false,
        dismissOnTap: Bool = true,
        action: @escaping () -> Void
    ) {
        self.id = id ?? "\(title)-\(systemImage)"
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.role = role
        self.hasSubmenu = hasSubmenu
        self.isChecked = isChecked
        self.isDisabled = isDisabled
        self.dismissOnTap = dismissOnTap
        self.action = action
    }
}

/// Bottom action sheet menu replacing system context menus across songs, player controls, and collections.
/// Features a themed drag handle, compact artwork/title/subtitle header, and icon + text rows
/// supporting destructive danger styling, checkmarks, and submenu chevrons.
struct OpenfySheetMenu: View {
    let header: OpenfySheetMenuHeader
    let items: [OpenfySheetMenuItem]
    let dismissesSheet: Bool
    let scrollable: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    init(
        header: OpenfySheetMenuHeader,
        items: [OpenfySheetMenuItem],
        dismissesSheet: Bool = true,
        scrollable: Bool = true
    ) {
        self.header = header
        self.items = items
        self.dismissesSheet = dismissesSheet
        self.scrollable = scrollable
    }

    private var sheetBackground: Color {
        switch colors.style {
        case .glass:
            return colors.glassSolid
        case .classic, .clay, .minimal:
            return colors.surface
        }
    }

    private var handleColor: Color {
        switch colors.style {
        case .clay:
            return colors.clay?.boundary ?? colors.line
        case .minimal:
            return colors.glassBorder
        case .classic, .glass:
            return colors.textMuted.opacity(0.45)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            dragHandle
            headerSection
            OpenfyDivider()

            if scrollable {
                ScrollView {
                    rowsList
                        .padding(.bottom, 20)
                }
            } else {
                rowsList
                    .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(sheetBackground)
    }

    private var dragHandle: some View {
        HStack {
            Spacer()
            if colors.style == .minimal {
                Rectangle()
                    .fill(handleColor)
                    .frame(width: 36, height: 2)
            } else {
                Capsule()
                    .fill(handleColor)
                    .frame(width: 36, height: 4)
            }
            Spacer()
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .accessibilityHidden(true)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            if let artwork = header.artwork {
                OpenfyArtwork(
                    kind: artwork,
                    resolutionSize: 48,
                    cornerRadius: header.isCircularArtwork ? 0 : colors.radii.art,
                    isCircular: header.isCircularArtwork
                )
                .frame(width: 48, height: 48)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(header.title)
                    .openfyFont(.titleMedium)
                    .foregroundStyle(colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if let subtitle = header.subtitle,
                   !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(subtitle)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private var rowsList: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                menuRow(item)
                if colors.style == .minimal && index < items.count - 1 {
                    OpenfyDivider()
                }
            }
        }
    }

    private func menuRow(_ item: OpenfySheetMenuItem) -> some View {
        let iconColor: Color = {
            if item.isDisabled { return colors.textMuted.opacity(0.5) }
            switch item.role {
            case .standard: return colors.text
            case .accent: return colors.accent
            case .destructive: return colors.danger
            }
        }()

        let titleColor: Color = {
            if item.isDisabled { return colors.textMuted.opacity(0.5) }
            switch item.role {
            case .standard, .accent: return colors.text
            case .destructive: return colors.danger
            }
        }()

        return Button {
            if dismissesSheet && item.dismissOnTap {
                dismiss()
            }
            item.action()
        } label: {
            HStack(spacing: 16) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .openfyFont(.bodyLarge)
                        .foregroundStyle(titleColor)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle = item.subtitle,
                       !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(subtitle)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if item.isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                }

                if item.hasSubmenu {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, OpenfyLayout.gutter)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: OpenfyLayout.rowMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfySheetMenuRowButtonStyle())
        .disabled(item.isDisabled)
        .accessibilityLabel(rowAccessibilityLabel(item))
        .accessibilityHint(item.hasSubmenu ? "Abre más opciones" : "")
        .accessibilityValue(item.isChecked ? "Activado" : "")
    }

    private func rowAccessibilityLabel(_ item: OpenfySheetMenuItem) -> String {
        if let subtitle = item.subtitle, !subtitle.isEmpty {
            return "\(item.title), \(subtitle)"
        }
        return item.title
    }
}

private struct OpenfySheetMenuRowButtonStyle: ButtonStyle {
    @Environment(\.openfyColors) private var colors

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? colors.raised.opacity(0.75) : Color.clear)
    }
}

private struct OpenfySheetMenuPresentationModifier: ViewModifier {
    @Binding var isPresented: Bool
    let header: OpenfySheetMenuHeader
    let items: () -> [OpenfySheetMenuItem]

    @Environment(\.openfyColors) private var colors

    private var sheetBackground: Color {
        switch colors.style {
        case .glass:
            return colors.glassSolid
        case .classic, .clay, .minimal:
            return colors.surface
        }
    }

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            OpenfySheetMenu(header: header, items: items(), dismissesSheet: true, scrollable: true)
                .environment(\.openfyColors, colors)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(colors.radii.shell)
                .presentationBackground(sheetBackground)
                #endif
        }
    }
}

extension View {
    /// Presents an `OpenfySheetMenu` configured with `.medium` and `.large` detents
    /// and themed surface geometry. Avoid materializing a collection's entire
    /// playback queue until the sheet is actually requested.
    func openfySheetMenu(
        isPresented: Binding<Bool>,
        header: OpenfySheetMenuHeader,
        items: @autoclosure @escaping () -> [OpenfySheetMenuItem]
    ) -> some View {
        modifier(OpenfySheetMenuPresentationModifier(
            isPresented: isPresented,
            header: header,
            items: items
        ))
    }
}
