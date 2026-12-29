import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsSelection {
    var page: SettingsPage?
}

/// The only owner of the app's windows. It exists from launch so remote commands can open Big Picture
/// before the user has opened anything.
@MainActor
final class MacWindowCoordinator: NSObject, MacWindows, NSWindowDelegate {
    /// Opens the SwiftUI main window again after it was closed.
    var openMain: () -> Void = {}
    /// Set when macOS opened the app at login: the main window closes as soon as it can be reopened.
    var launchesSilently = false

    private let services: MacServices
    private let bigPicture: BigPictureWindow
    private let recap: RecapWindow
    private let mini: MiniPlayerPanel
    private let selection = SettingsSelection()
    private var settings: NSWindow?

    init(services: MacServices) {
        self.services = services
        bigPicture = BigPictureWindow(services: services)
        recap = RecapWindow(services: services)
        mini = MiniPlayerPanel(services: services)
        super.init()
    }

    func showMain() {
        launchesSilently = false
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = mainWindow,
           window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMain()
        }
    }

    private var mainWindow: NSWindow? {
        NSApplication.shared.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    /// `openMain` exists from the first appearance, so the window can be closed without losing the way back.
    func mainAppeared(open: @escaping () -> Void) {
        openMain = open
        guard launchesSilently else { return }
        launchesSilently = false
        DispatchQueue.main.async { [weak self] in self?.mainWindow?.close() }
    }

    /// macOS opens no window when the app is launched to open a file.
    func ensureMain() {
        guard !launchesSilently, mainWindow == nil else { return }
        openMain()
    }

    func toggleMiniPlayer() { mini.toggle() }
    func openBigPicture() { bigPicture.open() }
    func closeBigPicture() { bigPicture.close() }
    func openRecap(_ periodId: String) { recap.open(periodId) }

    func openSettings(_ page: SettingsPage?) {
        if let page { selection.page = page }
        if settings == nil { settings = makeSettings() }
        if !NSApplication.shared.isActive {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        if settings?.isMiniaturized == true { settings?.deminiaturize(nil) }
        if settings?.isKeyWindow != true || settings?.isVisible != true {
            settings?.makeKeyAndOrderFront(nil)
        }
    }

    private func makeSettings() -> NSWindow {
        let app = services.services
        let root = ThemeHostView(themeStore: app.themeStore) { [selection] in
            SettingsHost(selection: selection)
        }
        .defaultAppStorage(app.preferencesDefaults)
        let window = SettingsPanelWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = String(localized: "Ajustes")
        let hosting = NSHostingView(rootView: root)
        // Minimum size is enforced by `window.contentMinSize`; skip recursive SwiftUI size-constraint passes.
        hosting.sizingOptions = []
        window.contentView = hosting
        window.contentMinSize = NSSize(width: 780, height: 560)
        window.center()
        window.setFrameAutosaveName("openfy.settings")
        window.delegate = self
        return window
    }

    // The page tree goes away with the window, so nothing keeps running behind it.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settings else { return }
        window.delegate = nil
        window.contentView = nil
        settings = nil
    }

    func close() {
        bigPicture.close()
        recap.close()
        mini.close()
        settings?.close()
    }
}

/// The pages shared with iPhone declare a title, which SwiftUI writes and shows here, and those without one would keep
/// the previous page's. The page already shows its own.
private final class SettingsPanelWindow: NSWindow {
    override var title: String {
        get { super.title }
        set { super.title = String(localized: "Ajustes") }
    }
    override var titleVisibility: NSWindow.TitleVisibility {
        get { super.titleVisibility }
        set { super.titleVisibility = .hidden }
    }
}

private struct SettingsHost: View {
    @Bindable var selection: SettingsSelection
    var body: some View { SettingsWindow(page: $selection.page) }
}

/// Root of the main window: gives the coordinator a way to reopen it and keeps the Dock icon on the chosen logo.
struct MainWindowRoot: View {
    let coordinator: MacWindowCoordinator
    let themeStore: ThemeStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindow { panel in
            switch panel {
            case .queue: QueuePanel()
            case .lyrics: LyricsPanel()
            }
        }
        .onAppear { coordinator.mainAppeared { openWindow(id: "main") } }
        .background {
            MacAppIconObserver(themeStore: themeStore)
        }
    }
}

/// Observes theme and logo preferences outside `MainWindowRoot.body` so theme changes never
/// rebuild `MainWindow` or its `sidePanelContent` closure.
private struct MacAppIconObserver: View {
    let themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("openfy.logo") private var logo = "auto"
    @AppStorage(AppearancePreferences.customLogoPathKey) private var customLogoPath = ""

    private struct Icon: Equatable {
        let logo: String
        let path: String
        let style: ThemeStyle
        let seed: String
        let dark: Bool
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: Icon(logo: logo, path: customLogoPath, style: colors.style, seed: colors.seed,
                               dark: colors.isDark), initial: true) { _, _ in
                AppearancePreferences.applyMacAppIcon(logo: logo, customPath: customLogoPath, colors: colors,
                                                      themeStore: themeStore, colorScheme: colorScheme)
            }
    }
}
