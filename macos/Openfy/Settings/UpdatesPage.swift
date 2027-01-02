import SwiftUI

struct UpdatesPage: View {
    @AppStorage(MacUpdates.automaticKey) private var automatic = true
    @Environment(\.openfyColors) private var colors
    private let center = MacUpdates.shared

    init() {}

    var body: some View {
        ScrollView { content.padding(Theme.Spacing.lg) }.background(OpenfyScreenBackground())
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            SettingsSectionCard("Actualizaciones de GitHub · Canal beta") {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(verbatim: "Openfy \(center.installed.version) beta · \(center.installed.build)").appFont(.headline)
                    HStack {
                        Text(LocalizedStringKey(status)).accessibilityIdentifier("openfy.updates.status")
                        Spacer()
                        Button("Buscar actualizaciones") { center.check() }
                            .disabled(center.checking || center.progress != nil)
                            .accessibilityIdentifier("openfy.updates.check")
                    }
                    if let date = center.checked {
                        HStack {
                            Text("Última comprobación")
                            Text(date, format: .dateTime.day().month().hour().minute())
                        }.foregroundStyle(colors.secondaryForeground)
                    }
                    Toggle(isOn: $automatic) {
                        Text("Comprobar a diario").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    if let error = center.error {
                        Text(LocalizedStringKey(error)).foregroundStyle(colors.danger)
                    }
                }.padding(Theme.Spacing.md)
            }
            if let release = center.release { download(release) }
            Link("Ver versiones en GitHub", destination: IOSRelease.releases)
        }.tint(colors.accentText).accessibilityIdentifier(SettingsIdentifiers.content + ".updates")
    }

    private var status: String {
        if center.checking { return "Buscando en GitHub…" }
        if center.release != nil { return "Actualización disponible" }
        if center.checked == nil || center.error != nil { return "Actualizaciones de GitHub" }
        return "Openfy está al día"
    }

    private func download(_ release: MacRelease) -> some View {
        SettingsSectionCard("Actualización disponible", footer: "Openfy verifica el tamaño y la huella SHA-256 antes de abrir el DMG en Descargas.") {
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: "Openfy \(release.version) beta · \(release.buildVersion)").appFont(.headline)
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file))
                }
                Spacer()
                if let value = center.progress {
                    ProgressView(value: value).frame(maxWidth: 180).accessibilityLabel("Descargar DMG")
                    Button("Pausar") { center.pause() }
                } else {
                    Button("Descargar DMG") { center.download() }.buttonStyle(.borderedProminent)
                        .disabled(center.checking)
                }
            }.padding(Theme.Spacing.md)
        }
    }
}
