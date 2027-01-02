import SwiftUI

@main
struct OpenfyMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    private let services: AppServices
    private let coordinator: MacWindowCoordinator

    init() {
        CrashDiagnostics.shared.start()
        NetworkReachability.shared.start()
        services = .shared
        services.themeStore.appliesAppearanceOnModeChange = true
        coordinator = MacWindowCoordinator(services: .shared)
        MacServices.shared.windows = coordinator
        let runtime = services.runtime
        Task.detached(priority: .utility) { try? await runtime.warm() }
    }

    var body: some Scene {
        Window("Openfy", id: "main") {
            ThemeHostView(themeStore: services.themeStore) {
                MainWindowRoot(coordinator: coordinator, themeStore: services.themeStore)
            }
            .defaultAppStorage(services.preferencesDefaults)
            .scopedWindowPhase()
        }
        .defaultSize(width: 1180, height: 760)
        .commands { MacCommands(coordinator: coordinator) }
    }
}

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    private var terminating = false
    private lazy var menuBar = MenuBarController(services: .shared)
    private var coordinator: MacWindowCoordinator? { MacServices.shared.windows as? MacWindowCoordinator }

    // The login event is only readable before launch finishes.
    func applicationWillFinishLaunching(_ notification: Notification) {
        coordinator?.launchesSilently = LoginItem.silentLaunch(defaults: AppServices.shared.preferencesDefaults)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MacServices.shared.start()
        if NSClassFromString("XCTestCase") == nil {
            menuBar.start()
            AmbientBackground.prepare()
            DispatchQueue.main.async { [weak self] in self?.coordinator?.ensureMain() }
        }
        DiscordPresence.shared.start(services: .shared)
        MacUpdates.shared.start(services: .shared)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.shared.menu() }

    // Audio dropped on the Dock icon or opened from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        coordinator?.launchesSilently = false
        MacAudioImport.open(urls.filter(\.isFileURL))
        if let link = urls.map(\.absoluteString).first(where: SocialWire.socialLink) {
            MacServices.shared.windows?.showMain()
            MacServices.shared.navigation.expanded = false
            MacServices.shared.social.open(source: link)
        }
    }

    // Closing the window keeps the music playing. Only an explicit quit ends the process.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        MacServices.shared.windows?.showMain()
        return false
    }

    // The Link server gets at most two seconds to say goodbye; playback is saved first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        AppServices.shared.playback.save(force: true)
        Task { @MainActor in
            await MacServices.shared.finishShutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar.stop()
        DiscordPresence.shared.stop()
        MacUpdates.shared.stop()
        coordinator?.close()
        MacServices.shared.close()
        let services = AppServices.shared
        services.playback.save(force: true)
        services.playback.flushListening()
        services.playback.close()
    }
}
