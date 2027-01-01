import ServiceManagement
import SwiftUI

/// Keys shared with block C3 for desktop integration preferences.
enum MacPreferenceKeys {
    static let menuBar = "openfy.mac.menuBar"
    static let discord = "openfy.mac.discord"
    static let miniOnTop = "openfy.mac.miniOnTop"
    static let compactLyrics = "openfy.mac.compactLyrics"
}

/// Abstracts macOS login-item registration so `MacSettingsPage` stays testable without mutating system state.
@MainActor
protocol LoginItemControlling {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

@MainActor
struct SystemLoginItemController: LoginItemControlling {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Settings page for macOS desktop integration: menu bar icon, launch at login, Discord presence,
/// and floating mini player level. Discord and mini-player always-on-top are separate controls, and
/// no internal API names appear in the UI.
struct MacSettingsPage: View {
    let windows: (any MacWindows)?
    private let loginController: any LoginItemControlling

    @AppStorage(MacPreferenceKeys.menuBar) private var showInMenuBar = true
    @AppStorage(MacPreferenceKeys.discord) private var showInDiscord = true
    @AppStorage(MacPreferenceKeys.miniOnTop) private var miniAlwaysOnTop = false

    @Environment(\.openfyColors) private var colors
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError: String?

    init(
        windows: (any MacWindows)? = nil,
        loginController: (any LoginItemControlling)? = nil
    ) {
        self.windows = windows
        self.loginController = loginController ?? SystemLoginItemController()
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { loginStatus == .enabled || loginStatus == .requiresApproval },
            set: { enabled in updateLaunchAtLogin(enabled) }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                desktopSection
                integrationsSection
                miniPlayerSection
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .task {
            await loadLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // It is approved in System Settings, outside the app.
            Task { await loadLoginStatus() }
        }
    }

    private var desktopSection: some View {
        SettingsSectionCard(
            "Barra de menús e inicio",
            footer: "Al cerrar la ventana principal, la música continúa. Puedes volver a abrir Openfy desde el Dock o desde la barra de menús."
        ) {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Mostrar en la barra de menús",
                    subtitle: "Control rápido, volumen y aviso para continuar desde la parte superior de la pantalla.",
                    isOn: $showInMenuBar,
                    identifier: SettingsIdentifiers.macMenuBarToggle
                )

                OpenfyDivider()

                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    toggleRow(
                        title: "Abrir al iniciar sesión",
                        subtitle: "Inicia Openfy automáticamente al encender tu Mac para mantener lista tu biblioteca.",
                        isOn: launchAtLoginBinding,
                        identifier: SettingsIdentifiers.macLoginToggle
                    )

                    if loginStatus == .requiresApproval {
                        loginApprovalNotice
                    }

                    if let loginError {
                        Text(LocalizedStringKey(loginError))
                            .appFont(.caption)
                            .foregroundStyle(colors.danger)
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.bottom, Theme.Spacing.sm)
                    }
                }
            }
        }
    }

    private var loginApprovalNotice: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(colors.accent)
                .accessibilityHidden(true)
            Text("Activa Openfy en Ajustes del Sistema para permitir el inicio automático.")
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.Spacing.xs)
            Button("Abrir Ajustes del Sistema") {
                loginController.openSystemSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.sm)
    }

    private var integrationsSection: some View {
        SettingsSectionCard("Discord") {
            toggleRow(
                title: "Mostrar lo que escucho en Discord",
                subtitle: "Comparte la canción actual, su portada y el progreso en Discord de escritorio.",
                isOn: $showInDiscord,
                identifier: SettingsIdentifiers.macDiscordToggle
            )
        }
    }

    private var miniPlayerSection: some View {
        SettingsSectionCard("Minirreproductor") {
            VStack(spacing: 0) {
                toggleRow(
                    title: "Minirreproductor siempre visible",
                    subtitle: "Mantiene el minirreproductor flotando sobre el resto de aplicaciones (⌥⌘M).",
                    isOn: $miniAlwaysOnTop,
                    identifier: SettingsIdentifiers.macMiniOnTopToggle
                )

                if let windows {
                    OpenfyDivider()
                    HStack(spacing: Theme.Spacing.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ventana flotante")
                                .appFont(.rowTitle)
                                .foregroundStyle(colors.text)
                            Text("Alterna entre el minirreproductor compacto y con portada.")
                                .appFont(.caption)
                                .foregroundStyle(colors.secondaryForeground)
                        }
                        Spacer(minLength: Theme.Spacing.sm)
                        Button("Abrir minirreproductor") {
                            windows.toggleMiniPlayer()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(Theme.Spacing.md)
                }
            }
        }
    }

    private func toggleRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        isOn: Binding<Bool>,
        identifier: String
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .appFont(.rowTitle)
                    .foregroundStyle(colors.text)
                Text(subtitle)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(colors.accent)
        .padding(Theme.Spacing.md)
        .frame(minHeight: ShellMetrics.minClickTarget)
        .accessibilityIdentifier(identifier)
    }

    private func loadLoginStatus() async {
        if loginController is SystemLoginItemController {
            // `SMAppService.mainApp.status` performs synchronous XPC to `smd`; keep it off the main thread.
            let status = await Task.detached(priority: .userInitiated) {
                SMAppService.mainApp.status
            }.value
            guard !Task.isCancelled else { return }
            loginStatus = status
        } else {
            loginStatus = loginController.status
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try loginController.register()
            } else {
                try loginController.unregister()
            }
            loginStatus = loginController.status
            if enabled && loginStatus == .requiresApproval {
                loginController.openSystemSettings()
            }
        } catch {
            loginStatus = loginController.status
            loginError = "No se pudo cambiar el inicio automático. Puedes ajustarlo en Ajustes del Sistema."
        }
    }
}
