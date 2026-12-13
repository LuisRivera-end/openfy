import SwiftUI
import UIKit

/// Pairing flow offering QR scanning, Bonjour discovery + code, and manual IP + code entry.
struct PairingView: View {
    @EnvironmentObject private var sync: SyncCoordinator
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showScanner = false
    @State private var selectedServiceId: String?
    @State private var discoveredCode = ""
    @State private var manualExpanded = false
    @State private var manualAddress = ""
    @State private var manualCode = ""

    private var isPairing: Bool {
        sync.status == .pairing
    }

    private var selectedService: DiscoveredPC? {
        guard let selectedServiceId else { return nil }
        return sync.discoveredPCs.first { $0.serviceId == selectedServiceId }
    }

    var body: some View {
        List {
            if let error = sync.lastError {
                Section {
                    HStack(alignment: .top, spacing: Theme.Spacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(colors.danger)
                            .accessibilityHidden(true)
                        Text(error)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(colors.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, Theme.Spacing.xxs)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Error: \(error)")
                }
            }

            qrSection
            bonjourSection
            manualSection
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle("Vincular con tu PC")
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
        .onAppear {
            sync.startDiscovery()
        }
        .onDisappear {
            sync.stopDiscovery()
        }
        .onChange(of: sync.isLinked) { _, linked in
            if linked {
                dismiss()
            }
        }
        .onChange(of: sync.lastError) { _, message in
            if let message, !message.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerView { payload in
                showScanner = false
                Task {
                    await sync.pair(payload: payload)
                }
            }
        }
    }

    // MARK: - QR Path

    @ViewBuilder
    private var qrSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Abre Openfy en Windows, entra en Ajustes → Vincular dispositivo y escanea el código QR.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    sync.clearError()
                    showScanner = true
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "qrcode.viewfinder")
                            .accessibilityHidden(true)
                        Text(isPairing ? "Vinculando…" : "Escanear código QR")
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

    // MARK: - Bonjour Path

    @ViewBuilder
    private var bonjourSection: some View {
        Section {
            if sync.localNetworkDenied {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(sync.localNetworkPermissionMessage ?? LanDiscovery.localNetworkDeniedMessage)
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.text)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        openAppSettings()
                    } label: {
                        Text("Abrir Ajustes")
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            } else if sync.discoveredPCs.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    if sync.isDiscovering {
                        ProgressView()
                            .tint(colors.accent)
                            .accessibilityHidden(true)
                    }
                    Text(sync.isDiscovering
                         ? "Buscando tu PC en la red local…"
                         : "No se encontró ningún PC con Openfy en esta red.")
                        .font(Theme.Typography.rowSubtitle)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            } else {
                ForEach(sync.discoveredPCs) { pc in
                    let isSelected = selectedServiceId == pc.serviceId
                    Button {
                        sync.clearError()
                        if isSelected {
                            selectedServiceId = nil
                            discoveredCode = ""
                        } else {
                            selectedServiceId = pc.serviceId
                            discoveredCode = ""
                        }
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: "desktopcomputer")
                                .foregroundStyle(isSelected ? colors.accent : colors.textMuted)
                                .frame(width: 24)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(pc.name)
                                    .font(Theme.Typography.rowTitle)
                                    .foregroundStyle(colors.text)
                                Text("\(pc.host):\(pc.port)")
                                    .font(Theme.Typography.caption)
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
                    .accessibilityLabel("\(pc.name), \(pc.host)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                if let pc = selectedService {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("Código mostrado en \(pc.name)")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(colors.textMuted)

                        pairingCodeField(
                            text: $discoveredCode,
                            label: "Código de vinculación",
                            onSubmit: { submitDiscoveredPairing(pc) }
                        )

                        Button {
                            submitDiscoveredPairing(pc)
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                if isPairing {
                                    ProgressView()
                                        .tint(colors.onAccent)
                                }
                                Text(isPairing ? "Vinculando…" : "Vincular")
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
            Text("PCs en tu red local")
        }
    }

    // MARK: - Manual IP Path

    @ViewBuilder
    private var manualSection: some View {
        Section {
            DisclosureGroup(isExpanded: $manualExpanded) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Si tu PC no aparece arriba, escribe su dirección IP y el código de 8 caracteres.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Dirección del PC")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(colors.textMuted)

                        TextField("192.168.1.20:37421", text: $manualAddress)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.text)
                            .padding(.horizontal, Theme.Spacing.sm)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .openfySurface(.well)
                            .accessibilityLabel("Dirección IP del PC")
                    }

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Código de vinculación")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(colors.textMuted)

                        pairingCodeField(
                            text: $manualCode,
                            label: "Código de vinculación manual",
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
                            Text(isPairing ? "Vinculando…" : "Vincular")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AccentPillButtonStyle())
                    .disabled(isPairing || ManualSyncAddress.parse(manualAddress) == nil || !PairingCode.isValid(manualCode))
                }
                .padding(.vertical, Theme.Spacing.xs)
            } label: {
                Text("Conectar con dirección IP")
                    .font(Theme.Typography.rowTitle)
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
            .accessibilityLabel(label)
            .accessibilityHint("Introduce los 8 caracteres mostrados en Openfy para Windows.")
    }

    private func submitDiscoveredPairing(_ pc: DiscoveredPC) {
        guard !isPairing, PairingCode.isValid(discoveredCode) else { return }
        let code = discoveredCode
        Task {
            let success = await sync.pair(service: pc, code: code)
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
