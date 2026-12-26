import SwiftUI

struct PlaybackAppearanceView: View {
    @AppStorage("openfy.queuePlacement") private var queuePlacement = "end"
    @AppStorage("openfy.ambientMotion") private var ambientMotion = true
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true
    @AppStorage("openfy.animatedArtwork") private var animatedArtwork = true
    @AppStorage("openfy.bigPictureStyle") private var bigPictureStyle = "classic"
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var showQueueMenu = false
    @State private var showBigPictureMenu = false
    @State private var showStudio = false

    static let queueOptions: [(value: String, title: String)] = [
        ("end", "Al final"), ("next", "Después de la actual")
    ]
    static let bigPictureOptions: [(value: String, title: String)] = [
        ("classic", "Clásico"), ("scenes", "Escenas")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Button {
                    showQueueMenu = true
                } label: {
                    row("Añadir a la cola", detail: Self.queueOptions.first { $0.value == queuePlacement }?.title ?? "Al final")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("openfy.settings.queuePlacement")

                Toggle(isOn: $ambientMotion) {
                    toggleLabel("Movimiento ambiente", detail: "Anima el fondo durante la reproducción")
                }
                .accessibilityIdentifier("openfy.settings.ambientMotion")

                Toggle(isOn: $animatedArtwork) {
                    #if os(macOS)
                        toggleLabel("Portada animada", detail: "Muestra vídeos en las cabeceras de artistas, álbumes y en el reproductor con Wi-Fi.")
                    #else
                    if #available(iOS 26.0, macOS 26.0, *) {
                        toggleLabel("Portada animada", detail: "Descarga vídeos con Wi-Fi. En la pantalla de bloqueo, usa el movimiento ambiente si la portada es fija.")
                    } else {
                        toggleLabel("Portada animada", detail: "Muestra vídeos en las cabeceras de artistas, álbumes y en el reproductor con Wi-Fi.")
                    }
                    #endif
                }
                .accessibilityIdentifier("openfy.settings.animatedArtwork")

                Button {
                    showBigPictureMenu = true
                } label: {
                    row("Estilo de Big Picture", detail: Self.bigPictureOptions.first { $0.value == bigPictureStyle }?.title ?? "Clásico")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("openfy.settings.bigPictureStyle")

                if bigPictureStyle == "scenes" {
                    Button { showStudio = true } label: {
                        row("Personalizar escenas", detail: "Fondos, color y estilo de la letra")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("openfy.settings.editScenes")
                }

                Toggle(isOn: $interfaceAnimations) {
                    toggleLabel("Animaciones de interfaz", detail: "Anima las transiciones de la aplicación")
                }
                .accessibilityIdentifier("openfy.settings.interfaceAnimations")
            }
            .tint(colors.accent)
            .padding(Theme.Spacing.md)
        }
        .background(OpenfyScreenBackground())
        .sheet(isPresented: $showStudio) { SceneStudioSettings() }
        .navigationTitle("Reproducción y apariencia")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .platformTitleMode(.inline)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .openfySheetMenu(
            isPresented: $showQueueMenu,
            header: OpenfySheetMenuHeader(title: "Añadir a la cola"),
            items: Self.queueOptions.map { option in
                OpenfySheetMenuItem(
                    title: option.title,
                    systemImage: "text.line.first.and.arrowtriangle.forward",
                    isChecked: queuePlacement == option.value
                ) {
                    queuePlacement = option.value
                }
            }
        )
        .openfySheetMenu(
            isPresented: $showBigPictureMenu,
            header: OpenfySheetMenuHeader(
                title: "Estilo de Big Picture",
                subtitle: "Elige cómo se muestra el reproductor a pantalla completa"
            ),
            items: Self.bigPictureOptions.map { option in
                let isScenes = option.value == BigPictureStyle.scenes.rawValue
                return OpenfySheetMenuItem(
                    title: option.title,
                    subtitle: isScenes
                        ? "Letra palabra a palabra sobre escenas animadas"
                        : "Portada y letra sincronizada sobre fondo ambiente",
                    systemImage: isScenes ? "sparkles" : "rectangle.inset.filled",
                    isChecked: bigPictureStyle == option.value
                ) {
                    bigPictureStyle = option.value
                }
            }
        )
    }

    private func row(_ title: String, detail: String) -> some View {
        HStack {
            toggleLabel(title, detail: detail)
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func toggleLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(title))
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
            Text(LocalizedStringKey(detail))
                .appFont(.caption)
                .foregroundStyle(colors.secondaryForeground)
        }
        .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
    }
}
