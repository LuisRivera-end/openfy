import SwiftUI

/// Right-side panel container for Queue and Lyrics (paridad-diseno.md rows 10 & 15).
/// Always sits below the toolbar so it never covers "Importar música" or "Ajustes".
/// Narrowing vs. overlay positioning is handled by `MainWindow`; C2 supplies the inner content.
struct SidePanel<Content: View>: View {
    let panel: PlayerPanel
    let isOverlay: Bool
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale

    private var panelTitle: String {
        switch panel {
        case .queue:
            return AppearancePreferences.localized("Cola de reproducción", locale: locale)
        case .lyrics:
            return AppearancePreferences.localized("Letras", locale: locale)
        }
    }

    private var width: CGFloat {
        ShellMetrics.sidePanelWidth(isNarrow: isOverlay)
    }

    private var cornerRadius: CGFloat {
        switch colors.style {
        case .clay: return ShellMetrics.clayShellRadius
        case .minimal: return 0
        case .classic, .glass: return ShellMetrics.sidePanelRadius
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(spacing: 10) {
            header
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .modifier(SidePanelSurfaceModifier(shape: shape, hairline: 1.0 / max(displayScale, 1.0)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panelTitle)
        .accessibilityIdentifier(MacShellIdentifiers.sidePanel)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(panelTitle)
                .appFont(Theme.Typography(size: 17, relativeTo: .title3, emphasis: .bold))
                .foregroundStyle(colors.text)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(AppearancePreferences.localized("Cerrar", locale: locale))
            .accessibilityLabel(Text("Cerrar panel"))
            .accessibilityIdentifier(MacShellIdentifiers.sidePanelClose)
        }
        .padding(.horizontal, 4)
    }

    private var footer: some View {
        HStack {
            Text("Pulsa Esc para cerrar")
                .appFont(.caption2)
                .foregroundStyle(colors.secondaryForeground)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}

private struct SidePanelSurfaceModifier: ViewModifier {
    let shape: RoundedRectangle
    let hairline: CGFloat

    @Environment(\.openfyColors) private var colors

    @ViewBuilder
    func body(content: Content) -> some View {
        if colors.style == .minimal {
            content
                .background(colors.surface)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(colors.line)
                        .frame(width: hairline)
                        .accessibilityHidden(true)
                }
        } else {
            content.openfyShellChrome(shape, interactive: false)
        }
    }
}
