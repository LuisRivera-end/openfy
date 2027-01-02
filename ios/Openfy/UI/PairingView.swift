import SwiftUI
import UIKit

/// Pairing flow offering one-tap Mac pairing first, followed by QR scanning (with mandatory
/// confirmation), Bonjour + 8-character code (Mac or PC), and manual IP + code entry.
struct PairingView: View {
    @EnvironmentObject private var sync: SyncCoordinator
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showScanner = false
    @State private var discoveredMacs: [DiscoveredPC] = []
    @State private var discoveredCodeTargets: [DiscoveredPC] = []
    @State private var initialLinkIds: Set<String> = []
    @State private var selectedServiceId: String?
    @State private var discoveredCode = ""
    @State private var manualExpanded = false
    @State private var manualAddress = ""
    @State private var manualCode = ""

    private var isPairing: Bool {
        sync.status == .pairing || (link?.pairing == .waiting)
    }

    private var selectedService: DiscoveredPC? {
        guard let selectedServiceId else { return nil }
        return discoveredCodeTargets.first { $0.serviceId == selectedServiceId }
    }

    var body: some View {
        List {
            if let error = sync.lastError {
                Section {
                    errorRow(error)
                }
            }

            oneTapSection
            qrSection
            bonjourCodeSection
            manualSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle("Añadir equipo")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar") {
                    dismiss()
                }
                .disabled(isPairing)
            }
        }
        .pairingConfirmationOverlay(isActive: true, handlesFirstCopy: false, announces: false)
        .onAppear {
            initialLinkIds = Set(sync.links.map(\.serviceId))
            refreshDiscoveredLists(from: sync.discoveredPCs)
            if let link {
                link.beginPairing()
            } else {
                sync.startDiscovery()
            }
        }
        .onDisappear {
            if let link {
                link.endPairing()
            } else {
                sync.stopDiscovery()
            }
        }
        .onChange(of: sync.discoveredPCs) { _, services in
            refreshDiscoveredLists(from: services)
        }
        .onChange(of: sync.links) { _, links in
            let currentIds = Set(links.map(\.serviceId))
            if !currentIds.subtracting(initialLinkIds).isEmpty {
                dismiss()
            }
        }
        .onChange(of: link?.pairing) { _, state in
            if state == .done {
                dismiss()
            }
        }
        .onChange(of: sync.lastError) { _, message in
            if let message, !message.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerView(onInvitation: { invitation in
                showScanner = false
                PhoneServices.shared.driver.confirm(invitation)
            })
            .backSwipe { showScanner = false }
        }
    }

    // MARK: - 1. One-Tap Mac Pairing

    @ViewBuilder
    private var oneTapSection: some View {
        Section {
            if sync.localNetworkDenied {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(verbatim: sync.localNetworkPermissionMessage ?? LanDiscovery.localNetworkDeniedMessage)
                        .appFont(.rowSubtitle)
                        .foregroundStyle(colors.text)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        openAppSettings()
                    } label: {
                        Text("Abrir Ajustes")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            } else if discoveredMacs.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    if sync.isDiscovering {
                        ProgressView()
                            .tint(colors.accent)
                            .accessibilityHidden(true)
                    }
                    Text(LocalizedStringKey(
                        sync.isDiscovering
                            ? "Buscando tu Mac en la red local…"
                            : "Abre Openfy en tu Mac en la misma red local para vincular con un toque."
                    ))
                        .appFont(.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            } else {
                ForEach(discoveredMacs) { mac in
                    Button {
                        sync.clearError()
                        PhoneServices.shared.driver.pair(mac)
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: "laptopcomputer")
                                .font(.title3)
                                .foregroundStyle(colors.accent)
                                .frame(width: 28)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: mac.name)
                                    .appFont(.rowTitle)
                                    .foregroundStyle(colors.text)
                                Text("Toca para vincular con un número de 6 cifras")
                                    .appFont(.caption)
                                    .foregroundStyle(colors.textMuted)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("Vincular")
                                .openfyFont(.labelSmall)
                                .fontWeight(.semibold)
                                .foregroundStyle(colors.onAccent)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(colors.accent, in: Capsule())
                        }
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isPairing)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                    .accessibilityLabel(Text(verbatim: PhoneDevicePickerLogic.formatted("Vincular con %@", locale: locale, mac.name)))
                }
            }
        } header: {
            Text("Vincular con un toque")
        } footer: {
            Text("Compara el número de 6 cifras en tu Mac y en tu iPhone antes de aceptar.")
                .appFont(.caption)
                .foregroundStyle(colors.textMuted)
        }
    }

    // MARK: - 2. QR Path

    @ViewBuilder
    private var qrSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("En tu Mac abre Ajustes → Tus equipos. En Windows abre Ajustes → Sincronización local. Después escanea el código QR.")
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    sync.clearError()
                    showScanner = true
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "qrcode.viewfinder")
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(isPairing ? "Vinculando…" : "Escanear código QR"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .disabled(isPairing)
            }
            .padding(.vertical, Theme.Spacing.xxs)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        } header: {
            Text("Código QR")
        }
    }

    // MARK: - 3. Bonjour + 8-char Code Path (PC & Mac)

    @ViewBuilder
    private var bonjourCodeSection: some View {
        Section {
            if sync.localNetworkDenied {
                Text("Activa el acceso a la red local para descubrir equipos automáticamente.")
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
            } else if discoveredCodeTargets.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    if sync.isDiscovering {
                        ProgressView()
                            .tint(colors.accent)
                            .accessibilityHidden(true)
                    }
                    Text(LocalizedStringKey(
                        sync.isDiscovering
                            ? "Buscando tu PC en la red local…"
                            : "No se encontró ningún PC con Openfy en esta red."
                    ))
                        .appFont(.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            } else {
                ForEach(discoveredCodeTargets) { device in
                    let isSelected = selectedServiceId == device.serviceId
                    Button {
                        sync.clearError()
                        if isSelected {
                            selectedServiceId = nil
                            discoveredCode = ""
                        } else {
                            selectedServiceId = device.serviceId
                            discoveredCode = ""
                        }
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: device.kind == .mac ? "laptopcomputer" : "desktopcomputer")
                                .foregroundStyle(isSelected ? colors.accent : colors.textMuted)
                                .frame(width: 24)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: device.name)
                                    .appFont(.rowTitle)
                                    .foregroundStyle(colors.text)
                                Text(verbatim: "\(device.host):\(device.port)")
                                    .appFont(.caption)
                                    .foregroundStyle(colors.textMuted)
                            }

                            Spacer()

                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(colors.accent)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isPairing)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                    .accessibilityLabel(Text(verbatim: "\(device.name), \(device.host)"))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                if let device = selectedService {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text(verbatim: PhoneDevicePickerLogic.formatted("Código mostrado en %@", locale: locale, device.name))
                            .appFont(.caption)
                            .foregroundStyle(colors.textMuted)

                        pairingCodeField(
                            text: $discoveredCode,
                            label: AppearancePreferences.localized("Código de vinculación", locale: locale),
                            onSubmit: { submitDiscoveredPairing(device) }
                        )

                        Button {
                            submitDiscoveredPairing(device)
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                if isPairing {
                                    ProgressView()
                                        .tint(colors.onAccent)
                                }
                                Text(LocalizedStringKey(isPairing ? "Vinculando…" : "Vincular"))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AccentPillButtonStyle())
                        .disabled(isPairing || !PairingCode.isValid(discoveredCode))
                    }
                    .padding(.vertical, Theme.Spacing.xs)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                }
            }
        } header: {
            Text("Equipos con código en tu red local")
        }
    }

    // MARK: - 4. Manual IP Path

    @ViewBuilder
    private var manualSection: some View {
        Section {
            DisclosureGroup(isExpanded: $manualExpanded) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Si tu Mac o PC no aparece arriba, escribe su dirección IP y el código de 8 caracteres.")
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Dirección del equipo")
                            .appFont(.caption)
                            .foregroundStyle(colors.textMuted)

                        TextField("192.168.1.20:37421", text: $manualAddress)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                            .padding(.horizontal, Theme.Spacing.sm)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .openfySurface(.well)
                            .accessibilityLabel(Text("Dirección IP del equipo"))
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Código de vinculación")
                            .appFont(.caption)
                            .foregroundStyle(colors.textMuted)

                        pairingCodeField(
                            text: $manualCode,
                            label: AppearancePreferences.localized("Código de vinculación manual", locale: locale),
                            onSubmit: submitManualPairing
                        )
                    }

                    Button {
                        submitManualPairing()
                    } label: {
                        HStack(spacing: Theme.Spacing.xs) {
                            if isPairing {
                                ProgressView()
                                    .tint(colors.onAccent)
                            }
                            Text(LocalizedStringKey(isPairing ? "Vinculando…" : "Vincular"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AccentPillButtonStyle())
                    .disabled(isPairing || ManualSyncAddress.parse(manualAddress) == nil || !PairingCode.isValid(manualCode))
                }
                .padding(.vertical, Theme.Spacing.xs)
            } label: {
                Text("Conectar con dirección IP")
                    .appFont(.rowTitle)
                    .foregroundStyle(colors.text)
                    .frame(minHeight: Theme.Size.minTouchTarget)
            }
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        } header: {
            Text("Conexión manual")
        }
    }

    // MARK: - Helpers

    private func errorRow(_ error: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)
            Text(verbatim: error)
                .appFont(.caption)
                .foregroundStyle(colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Spacing.xxs)
        .listRowBackground(colors.surface)
        .listRowSeparatorTint(colors.line)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: PhoneDevicePickerLogic.formatted("Error: %@", locale: locale, error)))
    }

    private func refreshDiscoveredLists(from services: [DiscoveredPC]) {
        discoveredMacs = services.filter { $0.kind == .mac && $0.supportsLink }
        discoveredCodeTargets = services
        if let id = selectedServiceId, !services.contains(where: { $0.serviceId == id }) {
            selectedServiceId = nil
            discoveredCode = ""
        }
    }

    private func pairingCodeField(
        text: Binding<String>,
        label: String,
        onSubmit: @escaping () -> Void
    ) -> some View {
        let formattedBinding = Binding<String>(
            get: { text.wrappedValue },
            set: { newValue in
                text.wrappedValue = Self.formatCodeInput(newValue)
            }
        )
        return TextField("XXXX-XXXX", text: formattedBinding)
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit(onSubmit)
            .font(.body.monospaced().weight(.medium))
            .foregroundStyle(colors.text)
            .padding(.horizontal, Theme.Spacing.sm)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .openfySurface(.well)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityHint(Text("Introduce los 8 caracteres mostrados en tu Mac o PC."))
    }

    private func submitDiscoveredPairing(_ device: DiscoveredPC) {
        guard !isPairing, PairingCode.isValid(discoveredCode) else { return }
        let code = discoveredCode
        Task {
            let success = await sync.pair(service: device, code: code)
            if success {
                discoveredCode = ""
                selectedServiceId = nil
            }
        }
    }

    private func submitManualPairing() {
        guard !isPairing,
              ManualSyncAddress.parse(manualAddress) != nil,
              PairingCode.isValid(manualCode)
        else {
            return
        }
        let address = manualAddress
        let code = manualCode
        Task {
            let success = await sync.pair(address: address, code: code)
            if success {
                manualCode = ""
            }
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }

    /// Formats live user input as `XXXX-XXXX`, keeping up to 8 uppercase alphanumeric ASCII characters.
    static func formatCodeInput(_ raw: String) -> String {
        let cleaned = raw
            .uppercased()
            .unicodeScalars
            .filter { scalar in
                (scalar.value >= 0x30 && scalar.value <= 0x39) // 0-9
                    || (scalar.value >= 0x41 && scalar.value <= 0x5A) // A-Z
            }
        let limited = String(String.UnicodeScalarView(cleaned.prefix(PairingCode.length)))
        if limited.count > 4 {
            let split = limited.index(limited.startIndex, offsetBy: 4)
            return "\(limited[..<split])-\(limited[split...])"
        }
        return limited
    }
}
