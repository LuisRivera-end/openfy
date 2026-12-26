import SwiftUI

@main
struct OpenfyMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    private let services: AppServices

    init() {
        CrashDiagnostics.shared.start()
        NetworkReachability.shared.start()
        services = .shared
        let runtime = services.runtime
        Task.detached(priority: .utility) { try? await runtime.warm() }
    }

    var body: some Scene {
        Window("Openfy", id: "main") {
            ThemeHostView(themeStore: services.themeStore) {
                Text(verbatim: "Openfy")
                    .frame(minWidth: 860, minHeight: 600)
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

    func applicationWillTerminate(_ notification: Notification) {
        MacServices.shared.close()
        let services = AppServices.shared
        services.playback.save(force: true)
        services.playback.flushListening()
        services.playback.close()
    }
}
