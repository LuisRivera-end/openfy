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
                restoreIcon()
            }
            .onChange(of: themeStore.mode) { _, newMode in
                newMode.applyToActiveWindows()
            }
    }

    /// Versions with a logo picker could leave the removed lilac icon selected; go back to the original one.
    private func restoreIcon() {
        #if os(iOS)
        let app = UIApplication.shared
        guard app.alternateIconName != nil else { return }
        app.setAlternateIconName(nil)
        #endif
    }
}
