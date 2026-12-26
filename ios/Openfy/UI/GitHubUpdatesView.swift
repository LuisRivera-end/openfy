import SwiftUI
import UIKit

@MainActor
@Observable
final class IOSUpdateCenter {
    static let shared = IOSUpdateCenter()
    static let automaticKey = "openfy.updates.automatic"
    private let cacheKey = "openfy.updates.latest.\(UpdateChannel.current.channel.rawValue)"
    private let checkedKey = "openfy.updates.checked.\(UpdateChannel.current.channel.rawValue)"
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    private(set) var release: IOSRelease?
    private(set) var checked: Date?
    private(set) var checking = false
    private(set) var error: String?

    private init() {
        let defaults = UserDefaults.standard
        checked = defaults.object(forKey: checkedKey) as? Date
        if let data = defaults.data(forKey: cacheKey),
           let saved = try? JSONDecoder().decode(IOSRelease.self, from: data),
           saved.valid, saved.supports(ProcessInfo.processInfo.operatingSystemVersion) {
            release = saved
        }
    }

    var update: IOSRelease? {
        guard let release, release.newer(than: version, build: build) else { return nil }
        return release
    }

    var status: String {
        if checking { return "Buscando en GitHub…" }
        if let error { return error }
        if update != nil { return "Actualización disponible" }
        if checked == nil { return "Buscar actualizaciones" }
        return "Openfy está al día"
    }

    func check(automatic: Bool = false) async {
        guard !checking else { return }
        let defaults = UserDefaults.standard
        if automatic {
            guard defaults.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
            if let checked, Date().timeIntervalSince(checked) < 86400 { return }
            if let attempt = defaults.object(forKey: "openfy.updates.attempt.\(UpdateChannel.current.channel.rawValue)") as? Date,
               Date().timeIntervalSince(attempt) < 3600 { return }
        }
        checking = true
        defer { checking = false }
        defaults.set(Date(), forKey: "openfy.updates.attempt.\(UpdateChannel.current.channel.rawValue)")
        do {
            let result = try await GitHubUpdates.latest()
            try Task.checkCancellation()
            release = result
            checked = Date()
            defaults.set(checked, forKey: checkedKey)
            defaults.set(result.flatMap { try? JSONEncoder().encode($0) }, forKey: cacheKey)
            error = nil
        } catch UpdateFailure.throttled {
            error = "GitHub ha limitado las consultas. Inténtalo más tarde."
        } catch UpdateFailure.invalid {
            error = "No se pudo verificar la actualización."
        } catch {
            if !Task.isCancelled { self.error = "No se pudo consultar GitHub. Revisa tu conexión." }
        }
    }
}

struct GitHubUpdatesView: View {
    @Environment(\.locale) private var locale
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.openURL) private var openURL
    @AppStorage(IOSUpdateCenter.automaticKey) private var automatic = true
    private let center = IOSUpdateCenter.shared
    @State private var downloading = false
    @State private var file: URL?
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(verbatim: "Openfy \(ReleaseNotes.displayVersion(center.version, locale: locale)) · \(center.build)")
                        .openfyFont(.titleSmall)
                    Text(LocalizedStringKey(center.status))
                        .openfyFont(.bodyLarge)
                        .accessibilityIdentifier("openfy.updates.status")
                    if let date = center.checked {
                        HStack {
                            Text("Última comprobación")
                            Text(date, format: .dateTime.day().month().hour().minute())
                        }
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                    }
                    if center.checking {
                        ProgressView().frame(minHeight: Theme.Size.minTouchTarget)
                    } else {
                        Button {
                            Task { await center.check() }
                        } label: {
                            Label("Buscar actualizaciones", systemImage: "arrow.clockwise")
                                .frame(minHeight: Theme.Size.minTouchTarget)
                        }
                        .disabled(downloading)
                        .accessibilityIdentifier("openfy.updates.check")
                    }
                    Toggle("Comprobar a diario", isOn: $automatic)
                        .tint(colors.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Spacing.md)
                .openfySurface(.surface)

                if let update = center.update {
                    releaseCard(update)
                }
                if let failure {
                    Text(LocalizedStringKey(failure)).foregroundStyle(colors.danger)
                }
                Link(destination: center.update?.releaseURL ?? IOSRelease.releases) {
                    Label("Ver versiones en GitHub", systemImage: "arrow.up.right.square")
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }
            }
            .openfyFont(.bodyMedium)
            .foregroundStyle(colors.text)
            .tint(colors.accentText)
            .padding(Theme.Spacing.md)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Actualizaciones de GitHub")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .task {
            if center.checked == nil && automatic && !ScreenshotFixtures.active { await center.check(automatic: true) }
        }
        .task(id: downloading ? center.update?.tag : nil) {
            guard downloading, let update = center.update else { return }
            defer { downloading = false }
            do {
                let downloaded = try await GitHubUpdates.download(update)
                try Task.checkCancellation()
                file = downloaded
            } catch {
                if !Task.isCancelled { failure = "No se pudo descargar o verificar el IPA. Vuelve a intentarlo." }
            }
        }
        .onChange(of: center.update?.tag) { _, _ in
            downloading = false
            file = nil
            failure = nil
        }
    }

    private func releaseCard(_ update: IOSRelease) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(verbatim: "Openfy \(update.version) · \(update.buildVersion)")
                .openfyFont(.titleSmall)
            Text(verbatim: update.localizedDescription)
            Text("Usa el mismo instalador y la misma cuenta para conservar tus datos. La firma y la instalación se completan fuera de Openfy.")
                .foregroundStyle(colors.secondaryForeground)
            ForEach(IOSRelease.Installer.allCases, id: \.rawValue) { installer in
                if let url = update.installerURL(installer), UIApplication.shared.canOpenURL(url) {
                    Button {
                        openURL(url) { accepted in
                            failure = accepted ? nil : "No se pudo abrir el instalador. Puedes guardar el IPA."
                        }
                    } label: {
                        Label(installer == .altStore ? "AltStore Classic" : "SideStore", systemImage: "arrow.up.forward.app")
                            .frame(minHeight: Theme.Size.minTouchTarget)
                    }
                }
            }
            if let file {
                ShareLink(item: file) {
                    Label("Guardar o compartir IPA verificado", systemImage: "square.and.arrow.up")
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }
            } else if downloading {
                HStack {
                    ProgressView()
                    Button("Cancelar") { downloading = false }.frame(minHeight: Theme.Size.minTouchTarget)
                }
            } else {
                Button {
                    failure = nil
                    downloading = true
                } label: {
                    Label("Descargar y verificar IPA", systemImage: "arrow.down.circle")
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }
                .disabled(center.checking)
                Text(ByteCountFormatter.string(fromByteCount: Int64(update.size), countStyle: .file))
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }
}
