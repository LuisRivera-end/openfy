import SwiftUI

/// Pure selection, sorting, and display rules for `DevicePicker`, tested by `MacPlayerTests`.
enum DevicePickerLogic {
    static func sortedPeers(_ peers: [LinkPeer]) -> [LinkPeer] {
        peers.sorted { lhs, rhs in
            let lRank = statusRank(lhs.status)
            let rRank = statusRank(rhs.status)
            if lRank != rRank { return lRank < rRank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func statusRank(_ status: LinkPeer.Status) -> Int {
        switch status {
        case .online: return 0
        case .connecting: return 1
        case .suspended: return 2
        case .offline: return 3
        }
    }

    static func iconName(for system: LinkPeer.System) -> String {
        switch system {
        case .mac: return "laptopcomputer"
        case .iphone: return "iphone"
        case .pc: return "desktopcomputer"
        case .android: return "iphone"
        }
    }

    static func statusText(
        for peer: LinkPeer,
        isTarget: Bool,
        remoteTrackTitle: String?,
        locale: Locale = Locale(identifier: "es")
    ) -> String {
        switch peer.status {
        case .online:
            if isTarget, let title = remoteTrackTitle, !title.isEmpty {
                return PlayerText.format("Sonando · %@", locale: locale, title)
            }
            return PlayerText.localized(peer.canControl ? "Conectado" : "Solo sincronización", locale: locale)
        case .connecting:
            return PlayerText.localized("Conectando…", locale: locale)
        case .suspended:
            return PlayerText.localized("En pausa en segundo plano", locale: locale)
        case .offline:
            return PlayerText.localized("Sin conexión", locale: locale)
        }
    }

    static func shouldShowContinueHere(target: LinkPeer?) -> Bool {
        target != nil
    }

    static func canSelect(_ peer: LinkPeer) -> Bool {
        peer.canControl
    }

    static func failureMessage(for error: Error, locale: Locale = Locale(identifier: "es")) -> String {
        let key: String
        if let linkFailure = error as? LinkFailure {
            switch linkFailure {
            case .suspended:
                key = "Abre Openfy en el otro equipo para continuar."
            case .unavailable:
                key = "No se pudo conectar con el otro equipo."
            case .rejected:
                key = "El otro equipo rechazó la solicitud."
            case .staleQueue:
                key = "La cola cambió en el otro equipo. Inténtalo de nuevo."
            case .fileOnOtherDevice:
                key = "Ese archivo local solo está en el otro equipo."
            case .noSpace:
                key = "errors.linkNoSpace"
            case .invalid, .limit:
                key = "No se pudo completar el cambio de equipo."
            }
        } else {
            key = "No se pudo completar el cambio de equipo."
        }
        return PlayerText.localized(key, locale: locale)
    }
}

/// Popover listing this Mac, linked Openfy Link devices (with handoff and remote control), and AirPlay.
struct DevicePicker: View {
    private let link: LinkModel
    private let intent: PlaybackIntent
    private let openSettings: (@MainActor () -> Void)?
    private let onDismiss: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @State private var busyPeerId: String?
    @State private var handoffError: String?
    @State private var retryAction: (() -> Void)?
    @State private var handoffTask: Task<Void, Never>?

    init(onDismiss: @escaping () -> Void = {}) {
        let mac = MacServices.shared
        self.link = mac.link
        self.intent = mac.intent
        self.openSettings = { MacServices.shared.windows?.openSettings(.devices) }
        self.onDismiss = onDismiss
    }

    init(
        link: LinkModel,
        intent: PlaybackIntent,
        openSettings: (@MainActor () -> Void)? = nil,
        onDismiss: @escaping () -> Void = {}
    ) {
        self.link = link
        self.intent = intent
        self.openSettings = openSettings
        self.onDismiss = onDismiss
    }

    var body: some View {
        let peers = DevicePickerLogic.sortedPeers(link.peers)
        let activePeer = link.target

        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            header

            thisMacRow(activePeer: activePeer)

            if !peers.isEmpty {
                VStack(spacing: 6) {
                    ForEach(peers) { peer in
                        peerRow(peer, isTarget: activePeer?.id == peer.id)
                    }
                }
            } else {
                emptyPeersRow
            }

            if let handoffError {
                errorBanner(handoffError)
            }

            OpenfyDivider()
                .padding(.vertical, 2)

            airPlayRow
        }
        .padding(Theme.Spacing.md)
        .frame(width: 312)
        .background(colors.style == .glass ? colors.glassSolid : colors.surface)
        .foregroundStyle(colors.text)
        // Closing the popover must not abandon a handoff that the other device may already have accepted.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.devicePicker.popover")
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text("Reproducir en…")
                .openfyFont(.titleSmall)
                .fontWeight(.bold)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Text(verbatim: "Openfy Link")
                .openfyFont(.labelSmall)
                .fontWeight(.semibold)
                .foregroundStyle(colors.accentText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(colors.accent.opacity(0.16), in: Capsule())
        }
    }

    private func thisMacRow(activePeer: LinkPeer?) -> some View {
        let isLocalSelected = activePeer == nil
        let isBusy = busyPeerId == "local"
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        let macName = PlatformActions.deviceName
        let localLabel = PlayerText.format("Esta Mac, %@", locale: locale, macName)

        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                link.select(nil)
                handoffError = nil
                onDismiss()
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isLocalSelected ? colors.accentText : colors.text.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Esta Mac")
                            .openfyFont(.labelLarge)
                            .foregroundStyle(isLocalSelected ? colors.accentText : colors.text)
                            .lineLimit(1)
                        Text(verbatim: macName)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: localLabel))
            .accessibilityAddTraits(isLocalSelected ? .isSelected : [])

            if isLocalSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
            } else if let activePeer {
                let switchLabel = PlayerText.format("Cambiar aquí desde %@", locale: locale, activePeer.name)
                Button {
                    runHandoff(busyId: "local") {
                        try await link.continueHere(from: activePeer)
                    }
                } label: {
                    Group {
                        if isBusy {
                            OpenfySpinner(small: true)
                        } else {
                            Text("Cambiar aquí")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(colors.accent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(busyPeerId != nil)
                .accessibilityLabel(Text(verbatim: switchLabel))
                .accessibilityIdentifier("openfy.devicePicker.continueHere")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            shape.fill(isLocalSelected ? colors.accent.opacity(0.12) : colors.overlay.opacity(0.05))
        )
        .overlay(
            shape.strokeBorder(isLocalSelected ? colors.accentText.opacity(0.45) : colors.line.opacity(0.7), lineWidth: 1)
        )
    }

    private func peerRow(_ peer: LinkPeer, isTarget: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        let isBusy = busyPeerId == peer.id
        let remoteTitle = isTarget ? intent.state.track?.title : nil
        let status = DevicePickerLogic.statusText(
            for: peer,
            isTarget: isTarget,
            remoteTrackTitle: remoteTitle,
            locale: locale
        )

        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                guard DevicePickerLogic.canSelect(peer) else { return }
                link.select(peer)
                handoffError = nil
                onDismiss()
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: DevicePickerLogic.iconName(for: peer.system))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(
                            isTarget ? colors.accentText
                                : (peer.canControl ? colors.text.opacity(0.84) : colors.secondaryForeground.opacity(0.6))
                        )
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: peer.name)
                            .openfyFont(.labelLarge)
                            .foregroundStyle(
                                isTarget ? colors.accentText
                                    : (peer.canControl ? colors.text : colors.secondaryForeground)
                            )
                            .lineLimit(1)
                        Text(verbatim: status)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(isTarget ? colors.accentText.opacity(0.88) : colors.secondaryForeground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!peer.canControl || busyPeerId != nil)
            .accessibilityLabel(Text(verbatim: "\(peer.name), \(status)"))
            .accessibilityAddTraits(isTarget ? .isSelected : [])

            if isTarget {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
            } else if peer.canControl && link.target == nil {
                let sendLabel = PlayerText.format("Reproducir en %@", locale: locale, peer.name)
                Button {
                    runHandoff(busyId: peer.id) {
                        try await link.play(on: peer)
                    }
                } label: {
                    Group {
                        if isBusy {
                            OpenfySpinner(small: true)
                        } else {
                            Text("Enviar")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(colors.text)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(colors.overlay.opacity(0.10), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(busyPeerId != nil)
                .help(sendLabel)
                .accessibilityLabel(Text(verbatim: sendLabel))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            shape.fill(isTarget ? colors.accent.opacity(0.12) : colors.overlay.opacity(0.04))
        )
        .overlay(
            shape.strokeBorder(isTarget ? colors.accentText.opacity(0.45) : colors.line.opacity(0.5), lineWidth: 1)
        )
        .opacity(peer.canControl ? 1 : 0.65)
    }

    private var emptyPeersRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Vincula tu iPhone en Ajustes › Tus equipos para controlar o continuar la reproducción.")
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            if let openSettings {
                Button {
                    onDismiss()
                    openSettings()
                } label: {
                    Text("Abrir Tus equipos")
                        .openfyFont(.labelSmall)
                        .fontWeight(.semibold)
                        .foregroundStyle(colors.accentText)
                        .frame(minHeight: 28)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private func errorBanner(_ message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.row, style: .continuous)
        return HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let retryAction {
                Button("Reintentar") {
                    retryAction()
                }
                .buttonStyle(.plain)
                .openfyFont(.labelSmall)
                .fontWeight(.semibold)
                .foregroundStyle(colors.accentText)
            }
        }
        .padding(8)
        .background(colors.danger.opacity(0.12), in: shape)
        .overlay(shape.strokeBorder(colors.danger.opacity(0.35), lineWidth: 1))
    }

    private var airPlayRow: some View {
        HStack(spacing: Theme.Spacing.sm) {
            AirPlayPicker()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("AirPlay")
                    .openfyFont(.labelLarge)
                    .foregroundStyle(colors.text)
                Text("Elegir salida de audio del sistema")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.devicePicker.airPlay")
    }

    private func runHandoff(busyId: String, operation: @escaping @MainActor () async throws -> Void) {
        handoffTask?.cancel()
        handoffError = nil
        busyPeerId = busyId
        let currentLocale = locale
        retryAction = {
            runHandoff(busyId: busyId, operation: operation)
        }
        handoffTask = Task { @MainActor in
            defer {
                if busyPeerId == busyId { busyPeerId = nil }
                handoffTask = nil
            }
            do {
                try await operation()
                guard !Task.isCancelled else { return }
                retryAction = nil
                onDismiss()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                handoffError = DevicePickerLogic.failureMessage(for: error, locale: currentLocale)
            }
        }
    }
}
