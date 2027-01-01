#if os(iOS)
import SwiftUI
import UIKit

/// Device picker trigger placed next to AirPlay in `PlayerView` when a Mac is linked or active.
struct PhoneDevicePickerButton: View {
    var onOpenSettings: (() -> Void)? = nil

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @State private var showPicker = false

    var body: some View {
        if let link {
            let activePeer = link.target
            let a11yText = activePeer.map {
                PhoneDevicePickerLogic.formatted("Reproducir en… · Controlando %@", locale: locale, $0.name)
            } ?? AppearancePreferences.localized("Reproducir en…", locale: locale)

            Button {
                showPicker = true
            } label: {
                if let activePeer {
                    HStack(spacing: 6) {
                        Image(systemName: PhoneDevicePickerLogic.iconName(for: activePeer.system))
                            .font(.system(size: 14, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(verbatim: activePeer.name)
                            .openfyFont(.labelSmall)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    }
                    .foregroundStyle(colors.accentText)
                    .padding(.horizontal, 10)
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                    .background(colors.accent.opacity(0.18), in: Capsule())
                    .overlay(Capsule().strokeBorder(colors.accentText.opacity(0.45), lineWidth: 1))
                    .contentShape(Capsule())
                } else {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(colors.text)
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .contentShape(Circle())
                }
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityLabel(Text(verbatim: a11yText))
            .accessibilityAddTraits(activePeer != nil ? .isSelected : [])
            .accessibilityIdentifier(PhoneLinkIdentifiers.devicePickerButton)
            .sheet(isPresented: $showPicker) {
                PhoneDevicePickerSheet(onOpenSettings: onOpenSettings)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

/// Bottom sheet listing this iPhone, linked Openfy Link devices (handoff & remote control), and AirPlay.
struct PhoneDevicePickerSheet: View {
    var onOpenSettings: (() -> Void)? = nil

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(PlaybackIntent.self) private var intent: PlaybackIntent?
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    @State private var sortedPeers: [LinkPeer] = []
    @State private var busyPeerId: String?
    @State private var handoffError: String?
    @State private var retryAction: (() -> Void)?

    private var deviceName: String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "iPhone" : name
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    if let link {
                        thisPhoneRow(link: link)

                        if !sortedPeers.isEmpty {
                            VStack(spacing: Theme.Spacing.xs) {
                                ForEach(sortedPeers) { peer in
                                    peerRow(peer, link: link)
                                }
                            }
                        } else {
                            emptyPeersCard
                        }

                        if let handoffError {
                            errorBanner(handoffError)
                        }

                        OpenfyDivider()
                        airPlayRow
                    }
                }
                .padding(Theme.Spacing.md)
            }
            .background(OpenfyScreenBackground())
            .navigationTitle("Reproducir en…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PhoneLinkIdentifiers.devicePickerSheet)
        .onAppear {
            if let peers = link?.peers {
                sortedPeers = PhoneDevicePickerLogic.sortedPeers(peers)
            }
        }
        .onChange(of: link?.peers) { _, peers in
            sortedPeers = PhoneDevicePickerLogic.sortedPeers(peers ?? [])
        }
    }

    private func thisPhoneRow(link: LinkModel) -> some View {
        let activePeer = link.target
        let isLocalSelected = activePeer == nil
        let isBusy = busyPeerId == "local"
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        let localLabel = PhoneDevicePickerLogic.formatted("Este iPhone, %@", locale: locale, deviceName)

        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                link.select(nil)
                handoffError = nil
                dismiss()
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "iphone")
                        .font(.title3)
                        .foregroundStyle(isLocalSelected ? colors.accentText : colors.text)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Este iPhone")
                            .openfyFont(.titleSmall)
                            .foregroundStyle(isLocalSelected ? colors.accentText : colors.text)
                        Text(verbatim: deviceName)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: localLabel))
            .accessibilityAddTraits(isLocalSelected ? .isSelected : [])
            .accessibilityIdentifier(PhoneLinkIdentifiers.devicePickerLocal)

            if isLocalSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
            } else if let activePeer {
                let continueLabel = PhoneDevicePickerLogic.formatted("Continuar aquí desde %@", locale: locale, activePeer.name)
                Button {
                    runHandoff(busyId: "local", link: link) {
                        try await link.continueHere(from: activePeer)
                    }
                } label: {
                    Group {
                        if isBusy {
                            ProgressView().tint(colors.onAccent)
                        } else {
                            Text("Continuar aquí")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(colors.onAccent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .background(colors.accent, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(busyPeerId != nil)
                .accessibilityLabel(Text(verbatim: continueLabel))
                .accessibilityIdentifier(PhoneLinkIdentifiers.devicePickerContinueHere)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .openfySurface(isLocalSelected ? .raised : .surface, cornerRadius: colors.radii.card)
        .overlay(
            shape.strokeBorder(isLocalSelected ? colors.accentText.opacity(0.5) : Color.clear, lineWidth: 1.5)
        )
    }

    private func peerRow(_ peer: LinkPeer, link: LinkModel) -> some View {
        let isTarget = link.target?.id == peer.id
        let isBusy = busyPeerId == peer.id
        let remoteTitle = isTarget ? intent?.state.track?.title : nil
        let status = PhoneDevicePickerLogic.statusText(
            for: peer,
            isTarget: isTarget,
            remoteTrackTitle: remoteTitle,
            locale: locale
        )
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)

        return HStack(spacing: Theme.Spacing.sm) {
            Button {
                guard peer.canControl else { return }
                link.select(peer)
                handoffError = nil
                dismiss()
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: PhoneDevicePickerLogic.iconName(for: peer.system))
                        .font(.title3)
                        .foregroundStyle(
                            isTarget ? colors.accentText
                                : (peer.canControl ? colors.text : colors.secondaryForeground)
                        )
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: peer.name)
                            .openfyFont(.titleSmall)
                            .foregroundStyle(
                                isTarget ? colors.accentText
                                    : (peer.canControl ? colors.text : colors.secondaryForeground)
                            )
                            .lineLimit(1)
                        Text(verbatim: status)
                            .openfyFont(.bodySmall)
                            .foregroundStyle(isTarget ? colors.accentText.opacity(0.9) : colors.secondaryForeground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!peer.canControl || busyPeerId != nil)
            .accessibilityLabel(Text(verbatim: "\(peer.name), \(status)"))
            .accessibilityAddTraits(isTarget ? .isSelected : [])

            if isTarget {
                Image(systemName: "checkmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
            } else if peer.canControl && link.target == nil && playback.hasCurrent {
                let sendLabel = PhoneDevicePickerLogic.formatted("Reproducir en %@", locale: locale, peer.name)
                Button {
                    runHandoff(busyId: peer.id, link: link) {
                        try await link.play(on: peer)
                    }
                } label: {
                    Group {
                        if isBusy {
                            ProgressView().tint(colors.text)
                        } else {
                            Text("Enviar")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(colors.text)
                    .padding(.horizontal, 12)
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .background(colors.raised, in: Capsule())
                    .overlay(Capsule().strokeBorder(colors.line, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .disabled(busyPeerId != nil)
                .accessibilityLabel(Text(verbatim: sendLabel))
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .openfySurface(isTarget ? .raised : .surface, cornerRadius: colors.radii.card)
        .overlay(
            shape.strokeBorder(isTarget ? colors.accentText.opacity(0.5) : Color.clear, lineWidth: 1.5)
        )
        .opacity(peer.canControl ? 1 : 0.65)
    }

    private var emptyPeersCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Vincula tu Mac en Ajustes › Tus equipos para controlar o continuar la reproducción.")
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            if let onOpenSettings {
                Button {
                    dismiss()
                    onOpenSettings()
                } label: {
                    Text("Abrir Tus equipos")
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)
            Text(verbatim: message)
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let retryAction {
                Button("Reintentar") {
                    retryAction()
                }
                .buttonStyle(.plain)
                .openfyFont(.labelLarge)
                .foregroundStyle(colors.accentText)
                .frame(minHeight: Theme.Size.minTouchTarget)
            }
        }
        .padding(Theme.Spacing.sm)
        .openfySurface(.well, cornerRadius: colors.radii.row)
    }

    private var airPlayRow: some View {
        Button {
            AirPlayRoutePicker.present()
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                AirPlayButton()
                    .frame(width: 28, height: 28)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 2) {
                    Text("AirPlay")
                        .openfyFont(.titleSmall)
                        .foregroundStyle(colors.text)
                    Text("Elegir salida de audio del sistema")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(PhoneLinkIdentifiers.devicePickerAirPlay)
    }

    private func runHandoff(
        busyId: String,
        link: LinkModel,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        handoffError = nil
        busyPeerId = busyId
        let currentLocale = locale
        retryAction = {
            runHandoff(busyId: busyId, link: link, operation: operation)
        }
        // A started handoff belongs to LinkModel and its 8 s / 4 s timeouts; dismissing the sheet must not cancel it.
        Task { @MainActor in
            defer {
                if busyPeerId == busyId { busyPeerId = nil }
            }
            do {
                try await operation()
                retryAction = nil
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                handoffError = PhoneDevicePickerLogic.failureMessage(for: error, locale: currentLocale)
            }
        }
    }
}
#endif
