import SwiftUI

/// Embeds the shared `SceneStudio` WebKit editor (`ios/Openfy/UI/BigPicture/SceneStudio.swift`)
/// directly inside the macOS Settings window without modifying `SceneStudio.swift` or forcing
/// `.preferredColorScheme` on the window.
struct ScenesSettingsPage: View {
    @Environment(\.openfyColors) private var colors
    @State private var failed = false
    @State private var ready = false
    @State private var mountStudio = false
    @State private var reloadToken = 0

    var body: some View {
        ZStack {
            colors.bg

            if failed {
                VStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                    Text("No se pudo cargar el estudio de escenas.")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Button("Reintentar") {
                        ready = false
                        failed = false
                        reloadToken &+= 1
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.accent)
                }
                .padding(Theme.Spacing.lg)
            } else {
                if mountStudio {
                    SceneStudio(
                        settings: true,
                        onReady: { ready = true },
                        onFailure: { failed = true }
                    )
                    .id(reloadToken)
                }

                if !ready {
                    // WebKit paints its own white and black backgrounds while the page loads.
                    colors.bg
                    ProgressView()
                        .controlSize(.regular)
                        .tint(colors.accent)
                        .accessibilityLabel("Cargando estudio de escenas")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard !mountStudio else { return }
            // Separate previous page teardown from `WKWebView` construction by one frame.
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            mountStudio = true
        }
    }
}
