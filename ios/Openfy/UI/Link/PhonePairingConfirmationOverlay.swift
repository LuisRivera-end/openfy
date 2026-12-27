#if os(iOS)
import SwiftUI

/// Visual confirmation card for 6-digit one-tap pairing and `openfy://pair` QR invitations.
/// Nothing is ever linked until the person taps "Coincide".
struct PhonePairingConfirmationCard: View {
    let code: String
    let peerName: String
    let onAccept: () -> Void
    let onReject: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    private var formattedCode: String {
        PhoneDevicePickerLogic.formatVerificationCode(code)
    }

    private var spokenCode: String {
        PhoneDevicePickerLogic.spokenVerificationCode(code)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(colors.accentText)
                .accessibilityHidden(true)

            VStack(spacing: Theme.Spacing.xxs) {
                Text("¿Ves el mismo número en tu Mac?")
                    .openfyFont(.titleMedium)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                if !peerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(verbatim: peerName)
                        .openfyFont(.bodyMedium)
                        .foregroundStyle(colors.secondaryForeground)
                        .multilineTextAlignment(.center)
                }
            }

            Text(verbatim: formattedCode)
                .font(.system(size: typeSize.isAccessibilitySize ? 30 : 36, weight: .bold, design: .monospaced))
                .tracking(3)
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .foregroundStyle(colors.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.md)
                .padding(.horizontal, Theme.Spacing.sm)
                .openfySurface(.well, cornerRadius: colors.radii.card)
                .accessibilityLabel(
                    Text(verbatim: PhoneDevicePickerLogic.formatted("Código de verificación %@", locale: locale, spokenCode))
                )
                .accessibilityIdentifier(PhoneLinkIdentifiers.pairingCompareCode)

            VStack(spacing: Theme.Spacing.xs) {
                Button(action: onAccept) {
                    Text("Coincide")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .accessibilityIdentifier(PhoneLinkIdentifiers.pairingCompareAccept)

                Button(action: onReject) {
                    Text("No coincide")
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                        .openfySurface(.control, cornerRadius: colors.radii.control)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityIdentifier(PhoneLinkIdentifiers.pairingCompareReject)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: 380)
        .openfySurface(.raised, cornerRadius: colors.radii.shell)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PhoneLinkIdentifiers.pairingCompareOverlay)
    }
}

/// Global overlay mounted in `RootView` and `PlayerView` so pairing confirmation from `openfy://pair`
/// or QR scanning appears above any active screen, without invalidating `RootView.body`.
struct PhonePairingConfirmationOverlay: View {
    let isActive: Bool
    var handlesFirstCopy: Bool = false
    var announces: Bool = true

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var firstCopyRequest: FirstCopyRequest?

    private struct FirstCopyRequest: Identifiable, Equatable {
        let id = UUID()
        let peerName: String?
        let parts: Set<ImportPart>
    }

    var body: some View {
        if let link {
            let pairing = link.pairing
            ZStack {
                if isActive {
                    switch pairing {
                    case let .compare(code, name):
                        dimmedBackdrop {
                            PhonePairingConfirmationCard(
                                code: code,
                                peerName: name,
                                onAccept: { link.acceptPairing() },
                                onReject: { link.rejectPairing() }
                            )
                        }

                    case .waiting:
                        dimmedBackdrop {
                            waitingCard(link: link)
                        }

                    case let .failed(reason):
                        dimmedBackdrop {
                            failedCard(reason: reason, link: link)
                        }

                    case .idle, .done:
                        EmptyView()
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: pairing)
            .onChange(of: pairing) { _, next in
                guard isActive, announces else { return }
                switch next {
                case let .compare(code, name):
                    let template = AppearancePreferences.localized("Confirmar vinculación con %@: %@", locale: locale)
                    let message = String(format: template, name, PhoneDevicePickerLogic.spokenVerificationCode(code))
                    PlatformFeedback.announce(message)
                case let .failed(reason):
                    PlatformFeedback.announce(PhoneDevicePickerLogic.failureMessage(for: reason, locale: locale))
                case .done, .idle, .waiting:
                    break
                }
            }
            .task(id: isActive && pairing == .done) {
                guard isActive, handlesFirstCopy, pairing == .done else { return }
                // Wait briefly so a dismissing PairingView sheet finishes before presenting first copy.
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                guard !Task.isCancelled else { return }
                presentFirstCopyIfNeeded(link: link)
            }
            .sheet(item: $firstCopyRequest) { request in
                PhoneFirstCopySheet(
                    peerName: request.peerName,
                    initialParts: request.parts
                )
                .environment(\.openfyColors, colors)
            }
        }
    }

    private func dimmedBackdrop<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            colors.scrim.opacity(0.58)
                .ignoresSafeArea()
            ScrollView {
                content()
                    .padding(Theme.Spacing.lg)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .transition(.opacity)
    }

    private func waitingCard(link: LinkModel) -> some View {
        VStack(spacing: Theme.Spacing.md) {
            ProgressView()
                .controlSize(.large)
                .tint(colors.accent)
            Text("Esperando confirmación en tu Mac…")
                .openfyFont(.titleSmall)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)
            Button("Cancelar") {
                link.cancelPairing()
            }
            .buttonStyle(.plain)
            .openfyFont(.labelLarge)
            .foregroundStyle(colors.secondaryForeground)
            .frame(minHeight: Theme.Size.minTouchTarget)
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: 340)
        .openfySurface(.raised, cornerRadius: colors.radii.shell)
    }

    private func failedCard(reason: LinkFailure, link: LinkModel) -> some View {
        let message = PhoneDevicePickerLogic.failureMessage(for: reason, locale: locale)
        return VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text("No se pudo vincular")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Text(verbatim: message)
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)

            Button {
                link.cancelPairing()
            } label: {
                Text("Cerrar")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentPillButtonStyle())
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: 360)
        .openfySurface(.raised, cornerRadius: colors.radii.shell)
    }

    private func presentFirstCopyIfNeeded(link: LinkModel) {
        let driver = PhoneServices.shared.driver
        guard let peerId = driver.copyPeer, firstCopyRequest == nil else {
            // A PC has no first copy. Left at `.done`, a later request from the Mac would go unnoticed.
            link.cancelPairing()
            return
        }
        let peerName = link.peers.first(where: { $0.id == peerId })?.name
        let parts = driver.requestedParts ?? Set(ImportPart.allCases)
        // Reset pairing back to idle so future copy requests from the Mac can present again.
        link.cancelPairing()
        firstCopyRequest = FirstCopyRequest(peerName: peerName, parts: parts)
    }
}

/// Observes `LinkModel.failure` outside `RootView.body` and surfaces clear alerts through `NoticeCenter`.
struct LinkFailureObserver: View {
    @Environment(LinkModel.self) private var link: LinkModel?

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: link?.failureCount) { _, _ in
                guard let failure = link?.failure else { return }
                NoticeCenter.shared.failLink(failure)
            }
    }
}

extension View {
    func pairingConfirmationOverlay(
        isActive: Bool = true,
        handlesFirstCopy: Bool = false,
        announces: Bool = true
    ) -> some View {
        overlay {
            PhonePairingConfirmationOverlay(
                isActive: isActive,
                handlesFirstCopy: handlesFirstCopy,
                announces: announces
            )
        }
    }
}
#endif
