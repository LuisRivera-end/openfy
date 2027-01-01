#if os(iOS)
import SwiftUI

/// Card shown above the mini player when a linked Mac is playing and this iPhone is idle.
/// Isolated in its own view so `RootView.body` never reads `link.suggestion`.
struct PhoneContinueBanner: View {
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var isTransferring = false

    var body: some View {
        if let link, link.target == nil, let suggestion = link.suggestion {
            card(for: suggestion, link: link)
                .padding(.horizontal, OpenfyShellMetrics.tabBarHorizontalPadding)
                .padding(.bottom, OpenfyShellMetrics.miniPlayerGap)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func card(for suggestion: LinkSuggestion, link: LinkModel) -> some View {
        let cornerRadius: CGFloat = colors.style == .minimal ? colors.radii.shell : colors.radii.card
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let heading = PhoneDevicePickerLogic.formatted("Sonando en %@", locale: locale, suggestion.peer.name)
        let summary = suggestion.track.artist.isEmpty
            ? suggestion.track.title
            : "\(suggestion.track.title) · \(suggestion.track.artist)"

        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack(alignment: .top, spacing: Theme.Spacing.xs) {
                        deviceIcon(for: suggestion.peer.system)
                        labels(heading: heading, summary: summary)
                        dismissButton(link: link)
                    }
                    continueButton(for: suggestion.peer, link: link)
                }
            } else {
                HStack(spacing: Theme.Spacing.xs) {
                    deviceIcon(for: suggestion.peer.system)
                    labels(heading: heading, summary: summary)
                    continueButton(for: suggestion.peer, link: link)
                    dismissButton(link: link)
                }
            }
        }
        .padding(.leading, Theme.Spacing.sm)
        .padding(.trailing, Theme.Spacing.xxs)
        .padding(.vertical, Theme.Spacing.xs)
        .openfyShellChrome(shape, interactive: true)
        .overlay(shape.strokeBorder(colors.accent.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PhoneLinkIdentifiers.continueBanner)
    }

    private func deviceIcon(for system: LinkPeer.System) -> some View {
        Image(systemName: PhoneDevicePickerLogic.iconName(for: system))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(colors.accentText)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }

    private func labels(heading: String, summary: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: heading)
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(colors.text)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            Text(verbatim: summary)
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func continueButton(for peer: LinkPeer, link: LinkModel) -> some View {
        Button {
            startHandoff(from: peer, link: link)
        } label: {
            HStack(spacing: 6) {
                if isTransferring {
                    ProgressView()
                        .controlSize(.small)
                        .tint(colors.onAccent)
                }
                Text("Continuar aquí")
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(colors.onAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(colors.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(isTransferring)
        .accessibilityIdentifier(PhoneLinkIdentifiers.continueAction)
    }

    private func dismissButton(link: LinkModel) -> some View {
        Button {
            link.dismissSuggestion()
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Descartar"))
        .accessibilityIdentifier(PhoneLinkIdentifiers.continueDismiss)
    }

    private func startHandoff(from peer: LinkPeer, link: LinkModel) {
        guard !isTransferring else { return }
        isTransferring = true
        // The suggestion hides while the handoff completes; LinkModel owns the timeout.
        Task { @MainActor in
            defer { isTransferring = false }
            do {
                try await link.continueHere(from: peer)
            } catch is CancellationError {
                return
            } catch {
                let failure = error as? LinkFailure
                NoticeCenter.shared.failLink(failure, fallbackKey: "errors.handoffFailed") {
                    startHandoff(from: peer, link: link)
                }
            }
        }
    }
}
#endif
