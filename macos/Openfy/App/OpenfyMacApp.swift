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
            .windowPhase()
        }
        .defaultSize(width: 1180, height: 760)
    }
}

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window keeps the music playing. Only an explicit quit ends the process.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows else { return true }
        MacServices.shared.windows?.showMain()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacServices.shared.close()
        let services = AppServices.shared
        services.playback.save(force: true)
        services.playback.flushListening()
        services.playback.close()
    }
}
