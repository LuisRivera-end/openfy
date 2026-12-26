import SwiftUI

/// "Acerca de" Settings page: app version/build, Novedades (`ReleaseNotesList`), diagnostic logs,
/// 10-song YouTube access test (`AudioTestPage`), and third-party license notices (GPLv3).
struct AboutPage: View {
    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    @State private var showWhatsNew = false
    @State private var showAudioTest = false
    @State private var showNotices = false
    @State private var noticeText = ""
    @State private var exportingLogs = false
    @State private var logsFailed = false
    @State private var logsTask: Task<Void, Never>?
    @State private var noticeTask: Task<Void, Never>?

    private var appVersion: String {
        ReleaseNotes.displayVersion(ReleaseNotes.currentVersion, locale: locale)
    }

    private var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
    }

    private var channelLabel: String {
        UpdateChannel.current.channel == .beta ? "Beta" : "Estable"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                versionCard
                releaseAndDiagnosticsCard
                legalCard
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .sheet(isPresented: $showWhatsNew) {
            whatsNewSheet
        }
        .sheet(isPresented: $showAudioTest) {
            AudioTestPage()
        }
        .sheet(isPresented: $showNotices) {
            noticesSheet
        }
        .alert("No se pudieron exportar los logs. Reintenta.", isPresented: $logsFailed) {
            Button("Aceptar", role: .cancel) {}
        }
        .onDisappear {
            logsTask?.cancel()
            logsTask = nil
            noticeTask?.cancel()
            noticeTask = nil
        }
    }

    private var versionCard: some View {
        SettingsSectionCard {
            VStack(spacing: 0) {
                HStack(spacing: Theme.Spacing.md) {
                    OpenfyBrandMark(size: 32, isTinted: false)
                    Spacer(minLength: Theme.Spacing.sm)
                    Text(LocalizedStringKey(channelLabel))
                        .appFont(.caption.weight(.semibold))
                        .foregroundStyle(colors.accentText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(colors.raised))
                }
                .padding(Theme.Spacing.md)

                OpenfyDivider()

                infoRow(icon: "info.circle", title: "Versión", value: appVersion)
                OpenfyDivider()
                infoRow(icon: "number", title: "Compilación", value: buildNumber)
            }
        }
    }

    private var releaseAndDiagnosticsCard: some View {
        SettingsSectionCard("Novedades y diagnóstico") {
            VStack(spacing: 0) {
                actionRow(
                    icon: "sparkles",
                    title: "Novedades",
                    subtitle: "Consulta los cambios de cada versión",
                    buttonTitle: "Ver novedades",
                    disabled: false,
                    identifier: SettingsIdentifiers.aboutWhatsNew
                ) {
                    showWhatsNew = true
                }

                OpenfyDivider()

                actionRow(
                    icon: "square.and.arrow.up",
                    title: "Compartir logs",
                    subtitle: "Registros recientes de reproducción y descargas, sin enlaces privados ni tokens.",
                    buttonTitle: exportingLogs ? "Exportando…" : "Compartir",
                    disabled: exportingLogs,
                    identifier: SettingsIdentifiers.aboutShareLogs
                ) {
                    exportLogs()
                }

                OpenfyDivider()

                actionRow(
                    icon: "waveform.badge.magnifyingglass",
                    title: "Prueba de YouTube",
                    subtitle: "Medir la carga de 10 canciones",
                    buttonTitle: "Probar 10 canciones",
                    disabled: false,
                    identifier: SettingsIdentifiers.aboutAudioTest
                ) {
                    showAudioTest = true
                }
            }
        }
    }

    private var legalCard: some View {
        SettingsSectionCard("Licencia y avisos") {
            actionRow(
                icon: "doc.text",
                title: "Avisos de terceros",
                subtitle: "Openfy para macOS · GPLv3",
                buttonTitle: "Ver avisos",
                disabled: false,
                identifier: SettingsIdentifiers.aboutNotices
            ) {
                openNotices()
            }
        }
    }

    private func infoRow(icon: String, title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(colors.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
            Spacer(minLength: Theme.Spacing.sm)
            Text(verbatim: value)
                .appFont(.rowSubtitle.monospacedDigit())
                .foregroundStyle(colors.secondaryForeground)
                .textSelection(.enabled)
        }
        .padding(Theme.Spacing.md)
        .accessibilityElement(children: .combine)
    }

    private func actionRow(
        icon: String,
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        buttonTitle: LocalizedStringKey,
        disabled: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(colors.accent)
                .frame(width: 24)
                .accessibilityHidden(true)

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

            Button(buttonTitle, action: action)
                .buttonStyle(.bordered)
                .disabled(disabled)
                .accessibilityIdentifier(identifier)
        }
        .padding(Theme.Spacing.md)
        .frame(minHeight: ShellMetrics.minClickTarget)
    }

    // MARK: - Sheets

    private var whatsNewSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Novedades")
                    .appFont(.title3.weight(.bold))
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Cerrar") { showWhatsNew = false }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.sm)

            OpenfyDivider()

            ScrollView {
                if ReleaseNotes.bundled.isEmpty {
                    Text("No hay notas de versión disponibles.")
                        .appFont(.footnote)
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.Spacing.lg)
                } else {
                    ReleaseNotesList(releases: ReleaseNotes.bundled)
                        .padding(Theme.Spacing.lg)
                }
            }
        }
        .background(OpenfyScreenBackground())
        .frame(minWidth: 540, minHeight: 460)
    }

    private var noticesSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Avisos de terceros")
                    .appFont(.title3.weight(.bold))
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Cerrar") { showNotices = false }
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.sm)

            OpenfyDivider()

            ScrollView {
                Text(verbatim: noticeText.isEmpty ? "Openfy para macOS · GPLv3" : noticeText)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(colors.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.lg)
            }
        }
        .background(OpenfyScreenBackground())
        .frame(minWidth: 540, minHeight: 440)
    }

    // MARK: - Actions

    private func exportLogs() {
        exportingLogs = true
        logsTask?.cancel()
        let downloads = Array(library.downloads.values)
        logsTask = Task { @MainActor in
            defer {
                exportingLogs = false
                logsTask = nil
            }
            do {
                let url = try await DiagnosticsLog.report(downloads: downloads)
                guard !Task.isCancelled else { return }
                PlatformActions.share([url])
            } catch is CancellationError {
            } catch {
                logsFailed = true
            }
        }
    }

    private func openNotices() {
        showNotices = true
        guard noticeText.isEmpty else { return }
        let fallback = AppearancePreferences.localized("Openfy para macOS · GPLv3", locale: locale)
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            defer { noticeTask = nil }
            let loaded = await Task.detached(priority: .utility) {
                Bundle.main.url(forResource: "NOTICE", withExtension: "txt", subdirectory: "provider")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            }.value
            guard !Task.isCancelled else { return }
            noticeText = loaded ?? fallback
        }
    }
}
