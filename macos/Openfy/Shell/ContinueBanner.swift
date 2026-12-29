import SwiftUI

/// "Sonando en tu iPhone · Continuar aquí". Shown above the floating player and in the menu bar
/// only when another linked device is playing and this Mac is not actively controlling it.
struct ContinueBanner: View {
    private let linkOverride: LinkModel?
    private let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(link: LinkModel? = nil, compact: Bool = false) {
        self.linkOverride = link
        self.compact = compact
    }

    private var link: LinkModel {
        linkOverride ?? MacServices.shared.link
    }

    var body: some View {
        // Mutual exclusion rule: hide when this Mac already controls a remote peer.
        if link.target == nil, let suggestion = link.suggestion {
            ContinueBannerContent(link: link, suggestion: suggestion, compact: compact)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct ContinueBannerContent: View {
    let link: LinkModel
    let suggestion: LinkSuggestion
    let compact: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @State private var isTransferring = false

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: deviceSymbol(for: suggestion.peer.system))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(colors.accentText)
                .accessibilityHidden(true)

            suggestionLabels(for: suggestion)
                .frame(maxWidth: .infinity, alignment: .leading)

            continueButton(for: suggestion.peer)
            dismissButton
        }
        .padding(.horizontal, compact ? Theme.Spacing.sm : 14)
        .padding(.vertical, compact ? Theme.Spacing.xs : 7)
        .frame(maxWidth: compact ? .infinity : ShellMetrics.floatingMaxWidth)
        .background {
            ContinueBannerChrome(compact: compact)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(MacShellIdentifiers.continueBanner)
    }

    @ViewBuilder
    private func suggestionLabels(for suggestion: LinkSuggestion) -> some View {
        let heading = String(
            format: AppearancePreferences.localized("Sonando en %@", locale: locale),
            suggestion.peer.name
        )
        let trackSummary = suggestion.track.artist.isEmpty
            ? suggestion.track.title
            : "\(suggestion.track.title) · \(suggestion.track.artist)"

        if compact {
            VStack(alignment: .leading, spacing: 2) {
                Text(heading)
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                Text(trackSummary)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
        } else {
            HStack(spacing: 6) {
                Text(heading)
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                Text(verbatim: "·")
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
                Text(trackSummary)
                    .appFont(.footnote)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
        }
    }

    private func continueButton(for peer: LinkPeer) -> some View {
        let pillShape = Capsule()
        return Button {
            startHandoff(from: peer)
        } label: {
            HStack(spacing: 6) {
                if isTransferring {
                    ProgressView()
                        .controlSize(.small)
                        .tint(colors.onAccent)
                }
                Text("Continuar aquí")
                    .appFont(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(colors.onAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: ShellMetrics.minClickTarget)
            .background(pillShape.fill(colors.accent))
            .contentShape(pillShape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(isTransferring)
        .accessibilityIdentifier(MacShellIdentifiers.continueAction)
    }

    private var dismissButton: some View {
        Button {
            link.dismissSuggestion()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colors.secondaryForeground)
                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(AppearancePreferences.localized("Descartar", locale: locale))
        .accessibilityLabel(Text("Descartar"))
        .accessibilityIdentifier(MacShellIdentifiers.continueDismiss)
    }

    private func startHandoff(from peer: LinkPeer) {
        guard !isTransferring else { return }
        // The suggestion disappears during the handoff, so the banner must not cancel it.
        isTransferring = true
        let activeLink = link
        Task { @MainActor in
            defer { isTransferring = false }
            do {
                try await activeLink.continueHere(from: peer)
            } catch is CancellationError {
                return
            } catch {
                NoticeCenter.shared.fail("play", AlertFailure(cause: "unavailable")) {
                    Task { @MainActor in
                        startHandoff(from: peer)
                    }
                }
            }
        }
    }

    private func deviceSymbol(for system: LinkPeer.System) -> String {
        switch system {
        case .iphone: return "iphone"
        case .mac: return "laptopcomputer"
        case .pc: return "desktopcomputer"
        case .android: return "iphone"
        }
    }
}

private struct ContinueBannerChrome: View {
    let compact: Bool

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let cornerRadius: CGFloat = compact ? colors.radii.card : 999
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Color.clear
            .openfyShellChrome(shape, interactive: true)
            .overlay {
                shape.strokeBorder(colors.accent.opacity(0.45), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}
