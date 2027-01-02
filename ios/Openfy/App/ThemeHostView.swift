import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Resolves `OpenfyColors` from `ThemeStore` and the system `ColorScheme` and injects them into the view hierarchy.
/// Isolates locale, font, and animation transaction from palette updates so theme
/// switches only touch `openfyColors` and `.tint`.
struct ThemeHostView<Content: View>: View {
    let themeStore: ThemeStore
    private let content: Content

    init(themeStore: ThemeStore, @ViewBuilder content: () -> Content) {
        self.themeStore = themeStore
        self.content = content()
    }

    var body: some View {
        ThemePaletteScope(themeStore: themeStore) {
            content
                .appFont(.body)
        }
        .environmentObject(themeStore)
        .modifier(ThemeLocaleAndFontModifier())
        .modifier(ThemeAnimationsModifier())
        .onAppear { restoreIcon() }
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

private struct ThemePaletteScope<Content: View>: View {
    @ObservedObject var themeStore: ThemeStore
    @Environment(\.colorScheme) private var systemColorScheme
    private let content: Content

    init(themeStore: ThemeStore, @ViewBuilder content: () -> Content) {
        self.themeStore = themeStore
        self.content = content()
    }

    var body: some View {
        let colors = themeStore.palette(for: systemColorScheme)
        content
            .environment(\.openfyColors, colors)
            .tint(colors.accentText)
            .onAppear {
                themeStore.mode.applyToActiveWindows()
            }
            .onChange(of: themeStore.mode) { _, newMode in
                newMode.applyToActiveWindows()
            }
    }
}

private struct ThemeLocaleAndFontModifier: ViewModifier {
    @Environment(\.locale) private var systemLocale
    @AppStorage("openfy.language") private var language = "system"
    @AppStorage("openfy.font") private var font = "openfy"

    func body(content: Content) -> some View {
        content
            .environment(\.locale, AppearancePreferences.locale(language, system: systemLocale))
            .environment(\.openfyFontChoice, AppearancePreferences.FontChoice(rawValue: font) ?? .openfy)
    }
}

private struct ThemeAnimationsModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true

    func body(content: Content) -> some View {
        content
            .transaction { transaction in
                if !interfaceAnimations || reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
}
