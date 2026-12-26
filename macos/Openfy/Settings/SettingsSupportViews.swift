import SwiftUI

/// Shared accessibility identifiers and lightweight structural helpers for the macOS Settings window.
enum SettingsIdentifiers {
    static let window = "openfy.mac.settings.window"
    static let sidebar = "openfy.mac.settings.sidebar"
    static let content = "openfy.mac.settings.content"
    static func sidebarItem(_ page: SettingsPage) -> String { "openfy.mac.settings.sidebar.\(page.rawValue)" }

    static let macMenuBarToggle = "openfy.mac.settings.menuBar"
    static let macLoginToggle = "openfy.mac.settings.loginItem"
    static let macDiscordToggle = "openfy.mac.settings.discord"
    static let macMiniOnTopToggle = "openfy.mac.settings.miniOnTop"

    static let shortcutsList = "openfy.mac.settings.shortcuts"
    static let libraryExport = "openfy.mac.settings.library.export"
    static let libraryImport = "openfy.mac.settings.library.import"
    static let downloadsClearAll = "openfy.mac.settings.downloads.clearAll"

    static let devicesRoot = "openfy.mac.settings.devices"
    static let devicesAcceptPairing = "openfy.mac.settings.devices.acceptPairing"
    static let devicesRejectPairing = "openfy.mac.settings.devices.rejectPairing"
    static let devicesQRPlatform = "openfy.mac.settings.devices.qrPlatform"

    static let aboutWhatsNew = "openfy.mac.settings.about.whatsNew"
    static let aboutShareLogs = "openfy.mac.settings.about.shareLogs"
    static let aboutAudioTest = "openfy.mac.settings.about.audioTest"
    static let aboutNotices = "openfy.mac.settings.about.notices"

    static let audioTestRun = "openfy.mac.settings.audioTest.run"
    static let audioTestStop = "openfy.mac.settings.audioTest.stop"
    static let audioTestReverse = "openfy.mac.settings.audioTest.reverse"
}

/// Shared grouped card container used across macOS Settings pages.
struct SettingsSectionCard<Content: View>: View {
    let title: LocalizedStringKey?
    let footer: LocalizedStringKey?
    @ViewBuilder let content: () -> Content

    @Environment(\.openfyColors) private var colors

    init(
        _ title: LocalizedStringKey? = nil,
        footer: LocalizedStringKey? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            if let title {
                Text(title)
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .padding(.horizontal, Theme.Spacing.xxs)
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .openfySurface(.surface, cornerRadius: colors.radii.card)

            if let footer {
                Text(footer)
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Spacing.xxs)
            }
        }
    }
}

/// Combines `PlaybackAppearanceView` and `TransitionsSettingsView` under the `.playback` Settings tab
/// without nesting scroll views.
struct SettingsPlaybackPage: View {
    enum Tab: String, CaseIterable, Hashable {
        case appearance = "Apariencia"
        case transitions = "Transiciones"
    }

    let onOpenScenes: () -> Void
    @State private var selectedTab: Tab = .appearance
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FontAwareSegments(selection: $selectedTab, values: Tab.allCases) { $0.rawValue }
                    .frame(maxWidth: 320)
                    .accessibilityLabel("Reproducción")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xs)

            Group {
                switch selectedTab {
                case .appearance:
                    PlaybackAppearanceView(onOpenScenes: onOpenScenes)
                case .transitions:
                    TransitionsSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
    }
}

/// Hosts both iOS Contact forms (report bug and suggest improvement) in the macOS `.contact` Settings pane.
struct SettingsContactPage: View {
    enum Mode: String, CaseIterable, Hashable {
        case bug
        case idea

        var titleKey: String {
            switch self {
            case .bug: return "contact.reportTitle"
            case .idea: return "contact.ideaTitle"
            }
        }
    }

    @State private var mode: Mode = .bug
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FontAwareSegments(selection: $mode, values: Mode.allCases) { item in
                    AppearancePreferences.localized(item.titleKey, locale: locale)
                }
                .frame(maxWidth: 420)
                .accessibilityLabel(Text(verbatim: AppearancePreferences.localized("contact.title", locale: locale)))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xs)

            Group {
                switch mode {
                case .bug:
                    ContactView(bug: true)
                case .idea:
                    ContactView(bug: false)
                }
            }
            .id(mode)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OpenfyScreenBackground())
    }
}
