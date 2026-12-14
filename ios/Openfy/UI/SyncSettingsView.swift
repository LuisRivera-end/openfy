import SwiftUI

/// Settings screen for linking and syncing Openfy with Openfy on Windows over LAN.
struct SyncSettingsView: View {
    @EnvironmentObject private var sync: SyncCoordinator
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var showPairing = false
    @State private var showUnpairConfirmation = false

    private var librarySyncBinding: Binding<Bool> {
        Binding(
            get: { sync.librarySyncEnabled },
            set: { enabled in
                Task {
                    await sync.setLibrarySyncEnabled(enabled)
                }
            }
        )
    }

    private var telemetryBinding: Binding<Bool> {
        Binding(
            get: { sync.telemetryEnabled },
            set: { enabled in
                Task {
                    await sync.setTelemetryEnabled(enabled)
                }
            }
        )
    }

    private var formattedLastSync: String? {
        guard let date = sync.lastSyncDate else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.locale = Locale(identifier: "es_MX")
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    var body: some View {
        List {
            if sync.isLinked {
                linkedSections
            } else {
                unlinkedSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Openfy en tu PC")
        .navigationBarTitleDisplayMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .sheet(isPresented: $showPairing) {
            NavigationStack {
                PairingView()
            }
            .environmentObject(sync)
        }
        .confirmationDialog(
            "Desvincular PC",
            isPresented: $showUnpairConfirmation,
            titleVisibility: .visible
        ) {
            Button("Desvincular", role: .destructive) {
                Task {
                    await sync.unpair()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se dejará de sincronizar con \(sync.linkedPCName). Tus favoritos y listas seguirán en este iPhone.")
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
                    Image(systemName: "desktopcomputer")
                        .font(.title2)
                        .foregroundStyle(colors.accent)
                        .frame(width: 32, height: 32)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        Text("Sincroniza en tu red local")
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.text)

                        Text("Mantén tus favoritos y listas al día entre tu iPhone y Openfy en Windows por Wi-Fi, sin cuentas ni nube.")
                            .font(Theme.Typography.rowSubtitle)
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
                    Text("Vincular con tu PC")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .accessibilityHint("Abre las opciones para vincular por código QR, red local o dirección IP.")
            }
            .padding(.vertical, Theme.Spacing.xs)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        }
    }

    // MARK: - Linked

    @ViewBuilder
    private var linkedSections: some View {
        Section("PC vinculado") {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "desktopcomputer")
                        .font(.title3)
                        .foregroundStyle(colors.accent)
                        .frame(width: 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(sync.linkedPCName)
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.text)

                        HStack(spacing: Theme.Spacing.xs) {
                            Circle()
                                .fill(statusIndicatorColor)
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)

                            Text(sync.statusSummary)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(colors.textMuted)
                        }
                    }

                    Spacer(minLength: Theme.Spacing.xs)

                    if sync.isSyncing {
                        ProgressView()
                            .tint(colors.accent)
                            .accessibilityLabel("Sincronizando")
                    }
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("PC vinculado: \(sync.linkedPCName), estado: \(sync.statusSummary)")

                if let lastSync = formattedLastSync {
                    Text("Última sincronización: \(lastSync)")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                }

                if let error = sync.lastError {
                    errorBanner(error)
                }
            }
            .padding(.vertical, Theme.Spacing.xxs)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)

            Button {
                Task {
                    await sync.syncNow()
                }
            } label: {
                HStack {
                    Text(sync.isSyncing ? "Sincronizando…" : "Sincronizar ahora")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(sync.isSyncing ? colors.textMuted : colors.accent)
                    Spacer()
                    if sync.isSyncing {
                        ProgressView()
                            .tint(colors.accent)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .disabled(sync.isSyncing)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        }

        Section {
            Toggle(isOn: librarySyncBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sincronizar biblioteca")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Mantiene tus favoritos y listas al día con tu PC.")
                        .font(Theme.Typography.caption)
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
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Combina tu historial de reproducción con tu PC.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(colors.textMuted)
                }
            }
            .tint(colors.accent)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        } header: {
            Text("Opciones")
        } footer: {
            Text("Desactivado por defecto. Si lo desactivas después, se quitarán de este iPhone las escuchas recibidas de tu PC.")
                .font(Theme.Typography.caption)
                .foregroundStyle(colors.textMuted)
        }

        Section {
            Button(role: .destructive) {
                showUnpairConfirmation = true
            } label: {
                HStack {
                    Text("Desvincular")
                        .font(Theme.Typography.rowTitle)
                        .foregroundStyle(colors.danger)
                    Spacer()
                }
                .frame(minHeight: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
            }
            .listRowBackground(colors.surface)
            .listRowSeparatorTint(colors.line)
        }
    }

    private var statusIndicatorColor: Color {
        if sync.lastError != nil {
            return colors.danger
        }
        if sync.isLiveConnected || sync.isSyncing {
            return colors.accent
        }
        return colors.statusOffline
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(message)
                .font(Theme.Typography.caption)
                .foregroundStyle(colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.well)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error de sincronización: \(message)")
    }
}
