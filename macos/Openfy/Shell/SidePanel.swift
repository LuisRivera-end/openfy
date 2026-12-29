import SwiftUI

/// Right-side panel container for Queue and Lyrics (paridad-diseno.md rows 10 & 15).
/// Always sits below the toolbar so it never covers "Importar música" or "Ajustes".
/// Narrowing vs. overlay positioning is handled by `MainWindow`; C2 supplies the inner content.
struct SidePanel<Content: View>: View {
    let panel: PlayerPanel
    let isOverlay: Bool
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.locale) private var locale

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

    var body: some View {
        VStack(spacing: 10) {
            SidePanelHeader(title: panelTitle, locale: locale, onClose: onClose)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            SidePanelFooter()
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .modifier(SidePanelSurfaceModifier())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panelTitle)
        .accessibilityIdentifier(MacShellIdentifiers.sidePanel)
    }
}

private struct SidePanelHeader: View {
    let title: String
    let locale: Locale
    let onClose: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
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
}

private struct SidePanelFooter: View {
    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack {
            Text("Pulsa Esc para cerrar")
                .appFont(.caption2)
                .foregroundStyle(colors.secondaryForeground)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}

/// Keeps panel chrome switching inside `.background`/`.overlay` so `SidePanel` content keeps its identity across styles.
private struct SidePanelSurfaceModifier: ViewModifier {
    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    private var cornerRadius: CGFloat {
        switch colors.style {
        case .clay: return ShellMetrics.clayShellRadius
        case .minimal: return 0
        case .classic, .glass: return ShellMetrics.sidePanelRadius
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let hairline = 1.0 / max(displayScale, 1.0)
        content
            .background {
                if colors.style == .minimal {
                    colors.surface
                } else {
                    Color.clear.openfyShellChrome(shape, interactive: false)
                }
            }
            .overlay(alignment: .leading) {
                if colors.style == .minimal {
                    Rectangle()
                        .fill(colors.line)
                        .frame(width: hairline)
                        .accessibilityHidden(true)
                }
            }
    }
}
