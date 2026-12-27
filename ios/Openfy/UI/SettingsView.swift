import SwiftUI
import UniformTypeIdentifiers

private struct LibraryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Settings screen showing offline storage usage, bulk clear action, and app version info.
struct SettingsView: View {
    /// Switches to the Search tab (used by the Spotify import's "Buscar manualmente").
    var onOpenSearch: (() -> Void)? = nil

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var sync: SyncCoordinator
    @EnvironmentObject private var mixSettings: MixSettings
    @ObservedObject private var equalizer = EqualizerSettings.shared
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var document: LibraryDocument?
    @State private var exportingLibrary = false
    @State private var importingLibrary = false
    @State private var libraryStatus = ""
    @Environment(\.locale) private var locale
    @State private var showAudioTest = false
    @State private var exportingLogs = false
    @State private var sharedLogs: SharedLogs?
    @State private var usedBytes: Int64 = 0
    @State private var showClearConfirmation = false
    @State private var isClearing = false

    private var downloadedCount: Int {
        library.downloads.values.filter { $0.downloadState == .ready }.count
    }

    private var activeOrReadyCount: Int {
        library.downloads.values.filter { $0.downloadState != .removed }.count
    }

    private var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    private var syncSummary: String {
        let count = sync.links.count
        if count == 0 {
            return AppearancePreferences.localized("Sin vincular", locale: locale)
        }
        if count == 1, let single = sync.links.first {
            let trimmed = single.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = trimmed.isEmpty ? (single.kind == .mac ? "Mac" : single.host) : trimmed
            let statusKey = sync.connected.contains(single.serviceId) ? "Conectado" : "Vinculado"
            return "\(name) · \(AppearancePreferences.localized(statusKey, locale: locale))"
        }
        return String(format: AppearancePreferences.localized("%lld equipos vinculados", locale: locale), Int64(count))
    }

    private var appVersion: String {
        ReleaseNotes.displayVersion(ReleaseNotes.currentVersion, locale: locale)
    }

    private var buildNumber: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
    }

    private var equalizerSummary: String {
        equalizer.enabled ? equalizer.presetName : "Desactivado"
    }

    private var clearConfirmationMessage: String {
        let count = max(downloadedCount, activeOrReadyCount)
        if count == 1 {
            return "Se borrará 1 canción descargada del iPhone. Las favoritas y las de tus listas seguirán en tu biblioteca."
        }
        return "Se borrarán \(count) canciones descargadas del iPhone. Las favoritas y las de tus listas seguirán en tu biblioteca."
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Spacing.md) {
                settingsSection("Personalización") {
                    NavigationLink {
                        PersonalizationView()
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Tema y colores", description: "\(themeStore.style.displayName) · \(themeStore.mode.displayName)", icon: "paintpalette.fill")
                    }
                    .accessibilityIdentifier("openfy.settings.personalization")
                    .accessibilityLabel("Tema y colores, \(themeStore.style.displayName), \(themeStore.mode.displayName)")

                    NavigationLink {
                        PlaybackAppearanceView()
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Reproducción y apariencia", description: "Cola, movimiento y animaciones", icon: "play.rectangle")
                    }
                    .accessibilityIdentifier("openfy.settings.playbackAppearance")

                    NavigationLink {
                        EqualizerView()
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Ecualizador", description: equalizerSummary, icon: "slider.vertical.3")
                    }
                    .accessibilityIdentifier("openfy.settings.equalizer")
                    .accessibilityLabel("Ecualizador, \(equalizerSummary)")

                    NavigationLink {
                        TransitionsSettingsView()
                            .aboveOpenfyDock()
                    } label: {
                        settingsRow("Transiciones", description: mixSettings.summaryText, icon: "waveform.path")
                    }
                    .accessibilityLabel("Transiciones, \(mixSettings.summaryText)")
                }

                settingsSection("Tu música") {
                    Button {
                        do {
                            document = LibraryDocument(data: try library.exportLibrary())
                            exportingLibrary = true
                        } catch { libraryStatus = "No se pudo preparar la biblioteca." }
                    } label: {
                        settingsRow("Exportar biblioteca", description: "Favoritas y playlists sin archivos de audio", icon: "square.and.arrow.up")
                    }
                    .fileExporter(isPresented: $exportingLibrary, document: document, contentType: .json,
                                  defaultFilename: "openfy-biblioteca") { result in
                        switch result {
                        case .success: libraryStatus = "Biblioteca exportada."
                        case .failure: libraryStatus = "No se guardó la biblioteca."
                        }
                    }
                    Button { importingLibrary = true } label: {
                        settingsRow("Importar biblioteca", description: "Combina tus favoritas y playlists", icon: "square.and.arrow.down")
                    }
                    .fileImporter(isPresented: $importingLibrary, allowedContentTypes: [.json]) { result in
                        do {
                            let url = try result.get()
                            let access = url.startAccessingSecurityScopedResource()
                            defer { if access { url.stopAccessingSecurityScopedResource() } }
                            try library.importLibrary(Data(contentsOf: url))
                            libraryStatus = "Biblioteca importada."
                        } catch { libraryStatus = "No se pudo importar la biblioteca. Revisa el archivo." }
                    }
                    if !libraryStatus.isEmpty { Text(libraryStatus).appFont(.footnote) }
                    NavigationLink {
                        SpotifyImportView(onOpenSearch: onOpenSearch)
                            .aboveOpenfyDock()
                    } label: {
                        settingsRow("Importar desde Spotify", description: "Trae tus canciones guardadas y playlists", icon: "arrow.down.doc")
                    }
                    .accessibilityLabel("Importar desde Spotify, trae tus canciones guardadas y playlists")
                }

                settingsSection("Sincronización") {
                    NavigationLink {
                        SyncSettingsView()
                            .aboveOpenfyDock()
                    } label: {
                        settingsRow("Tus equipos", description: syncSummary, icon: "laptopcomputer.and.iphone", localizeDescription: false)
                    }
                    .accessibilityLabel(Text(verbatim: "\(AppearancePreferences.localized("Tus equipos", locale: locale)), \(syncSummary)"))
                }

                settingsSection("Almacenamiento") {
                    settingsRow("Descargas", description: formattedSize, icon: "arrow.down.circle", showsChevron: false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Descargas: \(formattedSize)")

                    Button(role: .destructive) {
                        showClearConfirmation = true
                    } label: {
                        HStack {
                            Image(systemName: "trash")
                                .frame(width: 28)
                                .accessibilityHidden(true)
                            Text(LocalizedStringKey(isClearing ? "Borrando descargas…" : "Borrar todas las descargas"))
                                .openfyFont(.titleSmall)
                            Spacer(minLength: Theme.Spacing.xs)
                            if isClearing {
                                ProgressView()
                                    .tint(colors.danger)
                            }
                        }
                        .foregroundStyle(colors.danger)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .padding(.vertical, Theme.Spacing.xs)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isClearing || (activeOrReadyCount == 0 && usedBytes == 0))
                }

                settingsSection("Descubre") {
                    NavigationLink {
                        whatsNew
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Novedades", description: "Consulta los cambios de cada versión", icon: "sparkles")
                    }
                }

                settingsSection("contact.title") {
                    NavigationLink {
                        ContactView(bug: true)
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("contact.reportTitle", description: "contact.reportDescription", icon: "envelope")
                    }
                    .accessibilityIdentifier("openfy.settings.bugReport")
                    NavigationLink {
                        ContactView(bug: false)
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("contact.ideaTitle", description: "contact.ideaDescription", icon: "lightbulb")
                    }
                    .accessibilityIdentifier("openfy.settings.suggestIdea")
                }

                settingsSection("Acerca de") {
                    NavigationLink {
                        GitHubUpdatesView()
                            .aboveOpenfyDock()
                            .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Actualizaciones de GitHub", description: IOSUpdateCenter.shared.status,
                                    icon: "arrow.down.circle")
                    }
                    .accessibilityIdentifier("openfy.settings.updates")
                    Button {
                        exportLogs()
                    } label: {
                        settingsRow("Compartir logs", description: "Registros recientes de reproducción y descargas, sin enlaces privados ni tokens.",
                                    icon: "square.and.arrow.up", showsChevron: false)
                    }
                    .disabled(exportingLogs)
                    .accessibilityIdentifier("openfy.settings.logs")
                    .sheet(item: $sharedLogs) { ActivitySheet(items: [$0.url]) }
                    Button { showAudioTest = true } label: {
                        settingsRow("Prueba de YouTube", description: "Medir la carga de 10 canciones", icon: "waveform.badge.magnifyingglass")
                    }
                    .sheet(isPresented: $showAudioTest) { AccessSeriesView() }
                    NavigationLink {
                        ScrollView {
                            Text(verbatim: (Bundle.main.url(forResource: "NOTICE", withExtension: "txt", subdirectory: "provider")
                                .flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? String(localized: "Openfy para iOS · GPLv3", locale: locale))
                                .font(.footnote).textSelection(.enabled).padding()
                        }
                        .navigationTitle("Avisos de terceros")
                        .aboveOpenfyDock()
                        .toolbar(.visible, for: .navigationBar)
                    } label: {
                        settingsRow("Avisos de terceros", description: "Openfy para iOS · GPLv3", icon: "doc.text")
                    }
                    settingsRow("Reconocer canción", description: "Se envía a Shazam una huella y un identificador de instalación. El audio se descarta.", icon: "mic", showsChevron: false)
                    settingsRow("Versión", description: appVersion, icon: "info.circle", showsChevron: false)
                        .accessibilityElement(children: .combine)
                    settingsRow("Compilación", description: buildNumber, icon: "number", showsChevron: false)
                        .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.xs)
        }
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Ajustes")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .modifier(DownloadStorageUsage(bytes: $usedBytes))
        .confirmationDialog(
            "Borrar todas las descargas",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("Borrar todas", role: .destructive) {
                Task {
                    isClearing = true
                    await downloads.removeAll()
                    usedBytes = await downloads.usedBytes()
                    isClearing = false
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(clearConfirmationMessage)
        }
    }

    private func settingsSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(LocalizedStringKey(title))
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .padding(.horizontal, Theme.Spacing.xs)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                content()
            }
            .openfySurface(.surface)
        }
    }

    private func settingsRow(
        _ title: String,
        description: String,
        icon: String,
        showsChevron: Bool = true,
        localizeDescription: Bool = true
    ) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(colors.accent)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title))
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)
                if localizeDescription {
                    Text(LocalizedStringKey(description))
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                } else {
                    Text(verbatim: description)
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: Theme.Size.minTouchTarget)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func exportLogs() {
        guard !exportingLogs else { return }
        exportingLogs = true
        Task {
            defer { exportingLogs = false }
            do {
                sharedLogs = SharedLogs(url: try await DiagnosticsLog.report(downloads: Array(library.downloads.values)))
            } catch {
                NoticeCenter.shared.fail("action", Alerts.failure(error)) {
                    exportLogs()
                }
            }
        }
    }

    private var whatsNew: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                ReleaseNotesList(releases: ReleaseNotes.bundled)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
        }
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Novedades")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
    }

}

private struct SharedLogs: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
