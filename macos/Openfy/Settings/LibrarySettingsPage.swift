import SwiftUI
import UniformTypeIdentifiers

private struct MacLibraryJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Settings page for "Tu música": JSON library export/import, local audio import, and Spotify import
/// (`.zip`, `.json`, and folders).
struct LibrarySettingsPage: View {
    enum Tab: String, CaseIterable, Hashable {
        case library = "Biblioteca JSON"
        case spotify = "Importar desde Spotify"
    }

    var onOpenSearch: (() -> Void)? = nil

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    @State private var selectedTab: Tab = .library
    @State private var exportDocument: MacLibraryJSONDocument?
    @State private var isExportingJSON = false
    @State private var isImportingJSON = false
    @State private var isBusyJSON = false
    @State private var jsonStatus = ""
    @State private var isAudioImporterPresented = false
    @State private var isImportingAudio = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FontAwareSegments(selection: $selectedTab, values: Tab.allCases) { $0.rawValue }
                    .frame(maxWidth: 420)
                    .accessibilityLabel("Tu música")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xs)

            Group {
                switch selectedTab {
                case .library:
                    libraryBackupContent
                case .spotify:
                    SpotifyImportView(onOpenSearch: onOpenSearch)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
        // On its own view: of two importers on the same one, only the last opens.
        .background {
            Color.clear.importsAudioFiles(isPresented: $isAudioImporterPresented, isImporting: $isImportingAudio)
        }
        .fileExporter(
            isPresented: $isExportingJSON,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "openfy-biblioteca"
        ) { result in
            switch result {
            case .success:
                jsonStatus = "Biblioteca exportada."
                PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
            case .failure:
                jsonStatus = "No se guardó la biblioteca."
                PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
            }
        }
        .fileImporter(
            isPresented: $isImportingJSON,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleJSONImport(result)
        }
    }

    private var libraryBackupContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                SettingsSectionCard(
                    "Copia de seguridad JSON",
                    footer: "El archivo JSON guarda tus favoritas y playlists sin incluir los archivos de audio."
                ) {
                    VStack(spacing: 0) {
                        actionRow(
                            icon: "square.and.arrow.up",
                            title: "Exportar biblioteca",
                            subtitle: "Favoritas y playlists sin archivos de audio",
                            buttonTitle: "Exportar",
                            disabled: isBusyJSON,
                            identifier: SettingsIdentifiers.libraryExport
                        ) {
                            prepareJSONExport()
                        }

                        OpenfyDivider()

                        actionRow(
                            icon: "square.and.arrow.down",
                            title: "Importar biblioteca",
                            subtitle: "Combina tus favoritas y playlists desde un archivo JSON",
                            buttonTitle: "Importar",
                            disabled: isBusyJSON,
                            identifier: SettingsIdentifiers.libraryImport
                        ) {
                            jsonStatus = ""
                            isImportingJSON = true
                        }
                    }
                }

                if !jsonStatus.isEmpty {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)
                        Text(LocalizedStringKey(jsonStatus))
                            .appFont(.footnote)
                            .foregroundStyle(colors.text)
                    }
                    .padding(Theme.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                }

                SettingsSectionCard(
                    "Archivos de audio locales",
                    footer: "También puedes arrastrar archivos MP3, M4A, AAC o FLAC a la ventana principal o al icono del Dock."
                ) {
                    actionRow(
                        icon: "plus.circle",
                        title: "Importar archivos",
                        subtitle: "Añade archivos MP3, M4A, AAC y FLAC a tu biblioteca local",
                        buttonTitle: isImportingAudio ? "Importando…" : "Elegir archivos",
                        disabled: isImportingAudio,
                        identifier: "openfy.mac.settings.library.importAudio"
                    ) {
                        isAudioImporterPresented = true
                    }
                }
            }
            .padding(Theme.Spacing.lg)
        }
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

    private func prepareJSONExport() {
        jsonStatus = ""
        do {
            exportDocument = MacLibraryJSONDocument(data: try library.exportLibrary())
            isExportingJSON = true
        } catch {
            jsonStatus = "No se pudo preparar la biblioteca."
            PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
        }
    }

    private func handleJSONImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            isBusyJSON = true
            jsonStatus = ""
            Task { @MainActor in
                defer { isBusyJSON = false }
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url)
                    }.value
                    try library.importLibrary(data)
                    jsonStatus = "Biblioteca importada."
                    PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
                } catch {
                    jsonStatus = "No se pudo importar la biblioteca. Revisa el archivo."
                    PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
                }
            }
        case let .failure(error):
            if (error as NSError).code != NSUserCancelledError {
                jsonStatus = "No se pudo importar la biblioteca. Revisa el archivo."
                PlatformFeedback.announce(AppearancePreferences.localized(jsonStatus, locale: locale))
            }
        }
    }
}
