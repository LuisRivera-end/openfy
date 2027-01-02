import SwiftUI

/// Settings page for Lyrics preferences and sources on macOS.
struct LyricsSettingsPage: View {
    let onOpenScenes: () -> Void

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var lyrics: LyricsModel
    @Environment(\.openfyColors) private var colors
    @AppStorage(MacPreferenceKeys.compactLyrics) private var compactLyrics = true
    @AppStorage("openfy.bigPictureStyle") private var bigPictureStyle = "classic"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                displaySection
                sourcesSection
                if playback.current != nil {
                    activeTrackSection
                }
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
    }

    private var displaySection: some View {
        SettingsSectionCard("Presentación") {
            VStack(spacing: 0) {
                Toggle(isOn: $compactLyrics) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Letra en el minirreproductor")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        Text("Muestra el verso que suena cuando la canción tiene letra sincronizada.")
                            .appFont(.caption)
                            .foregroundStyle(colors.secondaryForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .tint(colors.accent)
                .padding(Theme.Spacing.md)

                OpenfyDivider()

                HStack(spacing: Theme.Spacing.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Letra cinética en Escenas")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        Text(bigPictureStyle == BigPictureStyle.scenes.rawValue
                             ? "Activa en Big Picture. Personaliza fondos, color y estilo de letra."
                             : "Activa el estilo Escenas en Reproducción para personalizar la letra palabra a palabra.")
                            .appFont(.caption)
                            .foregroundStyle(colors.secondaryForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Theme.Spacing.sm)
                    Button("Abrir Escenas", action: onOpenScenes)
                        .buttonStyle(.bordered)
                }
                .padding(Theme.Spacing.md)
            }
        }
    }

    private var sourcesSection: some View {
        SettingsSectionCard(
            "Fuentes y caché sin conexión",
            footer: "Al descargar una canción en esta Mac, Openfy guarda también su letra para mostrarla sin conexión."
        ) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                sourceRow(icon: "music.note", title: "Letra incrustada", detail: "Archivos locales con metadatos LRC o texto incrustado")
                OpenfyDivider()
                sourceRow(icon: "text.quote", title: "LRCLIB", detail: "Letras sincronizadas línea a línea y por palabra")
                OpenfyDivider()
                sourceRow(icon: "play.rectangle", title: "YouTube Music", detail: "Respaldo de texto plano cuando no hay letra sincronizada")
            }
        }
    }

    private func sourceRow(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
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
                Text(detail)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.md)
    }

    private var activeTrackSection: some View {
        SettingsSectionCard("Canción actual") {
            HStack(spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: playback.current?.title ?? "")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                    Text(LocalizedStringKey(lyricsStatusText))
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                }
                Spacer(minLength: Theme.Spacing.sm)
                Button("Reintentar") {
                    lyrics.refresh()
                }
                .buttonStyle(.bordered)
            }
            .padding(Theme.Spacing.md)
        }
    }

    private var lyricsStatusText: String {
        switch lyrics.state {
        case .idle: return "En espera"
        case .loading: return "Buscando letra…"
        case let .loaded(result):
            switch result.source {
            case .embedded: return "Fuente: Letra incrustada"
            case .lrclib: return "Fuente: LRCLIB"
            case .youtube: return "Fuente: YouTube Music"
            case .none: return "No encontramos letras para esta canción."
            }
        case let .failed(message): return message
        }
    }
}
