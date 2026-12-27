import SwiftUI

/// "Tus equipos" settings screen managing all linked Macs and Windows PCs,
/// each with independent sync preferences, manual sync, first copy, and unlinking.
struct SyncSettingsView: View {
    @EnvironmentObject private var sync: SyncCoordinator
    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showPairing = false
    @State private var linkToUnpair: SyncLink?
    @State private var firstCopyTarget: FirstCopyTarget?

    private struct FirstCopyTarget: Identifiable {
        let id: String
        let peerName: String
        let parts: Set<ImportPart>
    }

    /// Pairing a PC leaves history choice pending until the user decides, as on Android.
    /// Macs use the first-copy sheet instead.
    private var pendingHistoryPC: SyncLink? {
        guard !ScreenshotFixtures.active else { return nil }
        return sync.links.first { $0.kind == .pc && $0.telemetryConfirmedAt == 0 }
    }

    private var unpairDialogPresented: Binding<Bool> {
        Binding(
            get: { linkToUnpair != nil },
            set: { if !$0 { linkToUnpair = nil } }
        )
    }

    var body: some View {
        List {
            if let link, let transfer = link.transfer {
                Section("Copia a tu Mac") {
                    PhoneFirstCopyProgressCard(
                        transfer: transfer,
                        onOpenDetails: {
                            let peerName = link.peers.first(where: { $0.system == .mac })?.name ?? "Mac"
                            firstCopyTarget = FirstCopyTarget(
                                id: "active-transfer",
                                peerName: peerName,
                                parts: PhoneServices.shared.driver.copyParts ?? Set(ImportPart.allCases)
                            )
                        },
                        onResume: {
                            Task { @MainActor in
                                guard let parts = PhoneServices.shared.driver.copyParts else { return }
                                await link.startImport(parts)
                            }
                        },
                        onCancel: {
                            link.cancelImport()
                        }
                    )
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                }
            }

            if sync.links.isEmpty {
                unlinkedSection
            } else {
                ForEach(sync.links, id: \.serviceId) { item in
                    deviceSection(for: item)
                }
                addDeviceSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Tus equipos")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .accessibilityIdentifier(PhoneLinkIdentifiers.devicesRoot)
        .sheet(isPresented: $showPairing) {
            NavigationStack {
                PairingView()
            }
            .environmentObject(sync)
        }
        .sheet(item: $firstCopyTarget) { target in
            PhoneFirstCopySheet(peerName: target.peerName, initialParts: target.parts)
                .environment(\.openfyColors, colors)
        }
        // Waits for the pairing sheet: two sheets cannot be open at once.
        .sheet(isPresented: Binding(get: { pendingHistoryPC != nil && !showPairing && firstCopyTarget == nil }, set: { _ in })) {
            if let pc = pendingHistoryPC {
                historyChoice(for: pc)
                    .environment(\.openfyColors, colors)
            }
        }
        .confirmationDialog(
            "Desvincular equipo",
            isPresented: unpairDialogPresented,
            titleVisibility: .visible,
            presenting: linkToUnpair
        ) { target in
            Button("Desvincular", role: .destructive) {
                let id = target.serviceId
                let peer = link?.peers.first(where: { $0.id == id })
                Task { @MainActor in
                    if let link, let peer {
                        await link.unlink(peer)
                    } else {
                        await sync.unpair(id)
                    }
                }
            }
            Button("Cancelar", role: .cancel) { linkToUnpair = nil }
        } message: { target in
            let name = displayName(for: target)
            Text(verbatim: PhoneDevicePickerLogic.formatted(
                "Se dejará de sincronizar con %@. Tus favoritos y listas seguirán en este iPhone.",
                locale: locale,
                name
            ))
        }
        .onChange(of: sync.lastError) { _, message in
            if let message, !message.isEmpty {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }

    // MARK: - Unlinked

    @ViewBuilder
    private var unlinkedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.title2)
                        .foregroundStyle(colors.accent)
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Sincroniza en tu red local")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)

                        Text("Conecta tu Mac o tu PC con Windows por Wi-Fi para sincronizar biblioteca, continuar la reproducción y controlar Openfy sin cuentas ni nube.")
                            .appFont(.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let error = sync.lastError {
                    errorBanner(error)
                }

                Button {
                    sync.clearError()
                    showPairing = true
                } label: {
                    Text("Añadir Mac o PC")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .accessibilityHint(Text("Abre las opciones para vincular tu Mac con un toque o por código QR, red local o dirección IP."))
                .accessibilityIdentifier(PhoneLinkIdentifiers.devicesAddButton)
            }
            .padding(.vertical, Theme.Spacing.xs)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        }
    }

    // MARK: - Per-Device Card

    private func deviceSection(for item: SyncLink) -> some View {
        let id = item.serviceId
        let name = displayName(for: item)
        let peer = link?.peers.first(where: { $0.id == id })
        let isSyncing = sync.syncing.contains(id)
        let isConnected = peer?.status == .online || sync.connected.contains(id)
        let error = sync.errors[id]?.errorDescription
        let summary = statusText(for: item, peer: peer, isSyncing: isSyncing, isConnected: isConnected, error: error)
        let lastSyncText = formattedLastSync(for: id)

        let libraryBinding = Binding<Bool>(
            get: { item.syncLibrary },
            set: { enabled in
                Task { @MainActor in
                    await sync.setLibrarySyncEnabled(enabled, for: id)
                }
            }
        )

        let telemetryBinding = Binding<Bool>(
            get: { item.syncTelemetry },
            set: { enabled in
                Task { @MainActor in
                    await sync.setTelemetryEnabled(enabled, for: id)
                }
            }
        )

        return Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: item.kind == .mac ? "laptopcomputer" : "desktopcomputer")
                        .font(.title3)
                        .foregroundStyle(isConnected ? colors.accent : colors.textMuted)
                        .frame(width: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name)
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)

                        HStack(spacing: Theme.Spacing.xs) {
                            Circle()
                                .fill(indicatorColor(isConnected: isConnected, isSyncing: isSyncing, hasError: error != nil))
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)

                            Text(verbatim: summary)
                                .appFont(.caption)
                                .foregroundStyle(colors.textMuted)
                        }
                    }

                    Spacer(minLength: Theme.Spacing.xs)

                    if isSyncing {
                        ProgressView()
                            .tint(colors.accent)
                            .accessibilityLabel(Text("Sincronizando"))
                    }
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "\(name), \(summary)"))

                if let lastSyncText {
                    Text(verbatim: PhoneDevicePickerLogic.formatted("Última sincronización: %@", locale: locale, lastSyncText))
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                }

                if let error {
                    errorBanner(error)
                }
            }
            .padding(.vertical, Theme.Spacing.xxs)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)

            Button {
                Task { @MainActor in
                    if let link, let peer {
                        await link.syncNow(peer)
                    } else {
                        await sync.syncNow(for: id)
                    }
                }
            } label: {
                HStack {
                    Text(LocalizedStringKey(isSyncing ? "Sincronizando…" : "Sincronizar ahora"))
                        .appFont(.rowTitle)
                        .foregroundStyle(isSyncing ? colors.textMuted : colors.accent)
                    Spacer()
                    if isSyncing {
                        ProgressView().tint(colors.accent)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .disabled(isSyncing)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)

            if item.kind == .mac && isConnected && link?.transfer == nil {
                Button {
                    let parts = PhoneServices.shared.driver.prepareCopy(for: id)
                    firstCopyTarget = FirstCopyTarget(id: id, peerName: name, parts: parts)
                } label: {
                    HStack {
                        Text("Traer todo a tu Mac")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.accent)
                        Spacer()
                        Image(systemName: "arrow.left.arrow.right")
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
            }

            Toggle(isOn: libraryBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sincronizar biblioteca")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Mantiene tus favoritos y listas al día con este equipo.")
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                }
            }
            .tint(colors.accent)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)

            Toggle(isOn: telemetryBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compartir escuchas")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Combina tu historial de reproducción con este equipo.")
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                }
            }
            .tint(colors.accent)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)

            Button(role: .destructive) {
                linkToUnpair = item
            } label: {
                HStack {
                    Text("Desvincular")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.danger)
                    Spacer()
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        } header: {
            Text(verbatim: item.kind == .mac ? "Mac" : "PC")
        } footer: {
            Text("El permiso de historial es independiente para cada equipo. Si lo desactivas, se quitarán de este iPhone las escuchas recibidas de ese equipo.")
                .appFont(.caption)
                .foregroundStyle(colors.textMuted)
        }
    }

    private var addDeviceSection: some View {
        Section {
            Button {
                sync.clearError()
                showPairing = true
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                    Text("Añadir Mac o PC")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.accent)
                    Spacer()
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
            .accessibilityIdentifier(PhoneLinkIdentifiers.devicesAddButton)
        }
    }

    // MARK: - Mandatory PC History Choice Sheet

    private func historyChoice(for pc: SyncLink) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Text("¿Cómo quieres tu historial?")
                    .openfyFont(.titleLarge)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Tu PC quedó vinculado. Elige si el PC y el iPhone comparten el historial de escucha.")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.secondaryForeground)
                historyOption("Historial conjunto", icon: "clock.arrow.circlepath", joint: true, pc: pc,
                              description: "Combina escuchas, Más reproducidas, Escuchado recientemente y Tu resumen en todos tus dispositivos.")
                historyOption("Historial independiente", icon: "iphone", joint: false, pc: pc,
                              description: "Solo se sincronizan favoritos y playlists. Cada dispositivo conserva sus estadísticas.")
            }
            .padding(Theme.Spacing.md)
        }
        .background(OpenfyScreenBackground())
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled()
    }

    private func historyOption(_ title: LocalizedStringKey, icon: String, joint: Bool, pc: SyncLink,
                               description: LocalizedStringKey) -> some View {
        Button {
            Task { @MainActor in
                await sync.setTelemetryEnabled(joint, for: pc.serviceId)
            }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: icon)
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).openfyFont(.titleMedium).foregroundStyle(colors.text)
                    Text(description).openfyFont(.bodySmall).foregroundStyle(colors.secondaryForeground)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
            .openfySurface(.raised, cornerRadius: colors.radii.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func displayName(for item: SyncLink) -> String {
        let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return item.kind == .mac ? "Mac" : item.host
    }

    private func statusText(
        for item: SyncLink,
        peer: LinkPeer?,
        isSyncing: Bool,
        isConnected: Bool,
        error: String?
    ) -> String {
        if isSyncing {
            return AppearancePreferences.localized("Sincronizando…", locale: locale)
        }
        if let peer {
            switch peer.status {
            case .online:
                return AppearancePreferences.localized("Conectado", locale: locale)
            case .connecting:
                return AppearancePreferences.localized("Conectando…", locale: locale)
            case .suspended:
                return AppearancePreferences.localized("En pausa en segundo plano", locale: locale)
            case .offline:
                break
            }
        }
        if isConnected {
            return AppearancePreferences.localized("Conectado en vivo", locale: locale)
        }
        if error != nil {
            return AppearancePreferences.localized("Sin conexión", locale: locale)
        }
        let synced = sync.lastSync[item.serviceId] != nil
        return AppearancePreferences.localized(synced ? "Al día" : "Vinculado", locale: locale)
    }

    private func formattedLastSync(for id: String) -> String? {
        guard let date = sync.lastSync[id] else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = locale
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func indicatorColor(isConnected: Bool, isSyncing: Bool, hasError: Bool) -> Color {
        if hasError { return colors.danger }
        if isConnected || isSyncing { return colors.accent }
        return colors.statusOffline
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(verbatim: message)
                .appFont(.caption)
                .foregroundStyle(colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.well)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: PhoneDevicePickerLogic.formatted("Error de sincronización: %@", locale: locale, message)))
    }
}
