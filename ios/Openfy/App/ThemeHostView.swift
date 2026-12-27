import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Resolves `OpenfyColors` from `ThemeStore` and the system `ColorScheme` and injects them into the view hierarchy.
struct ThemeHostView<Content: View>: View {
    @ObservedObject var themeStore: ThemeStore
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.locale) private var systemLocale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true
    @AppStorage("openfy.language") private var language = "system"
    @AppStorage("openfy.font") private var font = "openfy"
    @AppStorage("openfy.logo") private var logo = "auto"
    @State private var iconError: String?
    @State private var iconChangeInProgress = false
    @State private var pendingIconUpdate = false
    let content: () -> Content

    var body: some View {
        let colors = themeStore.palette(for: systemColorScheme)
        content()
            .appFont(.body)
            .environmentObject(themeStore)
            .environment(\.openfyColors, colors)
            .environment(\.locale, AppearancePreferences.locale(language, system: systemLocale))
            .environment(\.openfyFontChoice, AppearancePreferences.FontChoice(rawValue: font) ?? .openfy)
            .transaction { transaction in
                if !interfaceAnimations || reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .tint(colors.accentText)
            .onAppear {
                themeStore.mode.applyToActiveWindows()
                updateIcon()
            }
            .onChange(of: themeStore.mode) { _, newMode in
                newMode.applyToActiveWindows()
            }
            .onChange(of: logo) { _, _ in updateIcon() }
            .onChange(of: themeStore.style) { _, _ in updateIcon() }
            .alert("No se pudo cambiar el icono", isPresented: Binding(
                get: { iconError != nil },
                set: { if !$0 { iconError = nil } }
            )) {
                Button("Aceptar", role: .cancel) { iconError = nil }
            } message: {
                Text(iconError ?? "")
            }
    }

    private func updateIcon() {
        guard !ScreenshotFixtures.active,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }
        #if os(iOS)
        if iconChangeInProgress {
            pendingIconUpdate = true
            return
        }
        let app = UIApplication.shared
        let target = AppearancePreferences.iconName(logo, isClassicTheme: themeStore.style == .classic)
        guard app.alternateIconName != target else { return }
        guard app.supportsAlternateIcons else {
            iconError = "Este dispositivo no permite cambiar el icono."
            return
        }
        iconChangeInProgress = true
        app.setAlternateIconName(target) { error in
            Task { @MainActor in
                iconChangeInProgress = false
                if error != nil {
                    iconError = "Inténtalo de nuevo desde los ajustes de apariencia."
                }
                if pendingIconUpdate {
                    pendingIconUpdate = false
                    updateIcon()
                }
            }
        }
        #endif
    }
}
