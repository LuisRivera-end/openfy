import SwiftUI

@main
struct OpenfyApp: App {
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    @Environment(\.scenePhase) private var scenePhase
    private let services: AppServices

    init() {
        CrashDiagnostics.shared.start()
        NetworkReachability.shared.start()
        services = .shared
        PhoneServices.shared.start()
        let runtime = services.runtime
        // Evaluates the provider bundle ahead of the first search; makes no network request.
        Task.detached(priority: .utility) { try? await runtime.warm() }
    }

    var body: some Scene {
        WindowGroup {
            ThemeHostView(themeStore: services.themeStore) {
                RootView(makeDetail: services.makeDetail, libraryWarning: services.libraryWarning, social: services.social)
                    .environmentObject(services.playback)
                    .environmentObject(services.mixSettings)
                    .environmentObject(services.search)
                    .environmentObject(services.musicVideo)
                    .environmentObject(services.library)
                    .environmentObject(services.downloads)
                    .environmentObject(services.lyrics)
                    .environmentObject(services.recents)
                    .environmentObject(services.home)
                    .environmentObject(services.sync)
                    .environmentObject(services.spotifyImporter)
                    .environment(PhoneServices.shared.link)
                    .environment(PhoneServices.shared.intent)
                    .onOpenURL { PhoneServices.shared.open($0) }
                    .task(id: scenePhase) {
                        guard scenePhase == .active, !ScreenshotFixtures.active,
                              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
                        // Keep the release check out of the launch and playback paths.
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        await IOSUpdateCenter.shared.check(automatic: true)
                    }
            }
            .defaultAppStorage(services.preferencesDefaults)
        }
        .onChange(of: scenePhase) { previous, phase in
            if previous == .active { services.playback.save(force: true) }
            if phase == .background { services.playback.flushListening() }
            if !ScreenshotFixtures.active { services.sync.handleScenePhase(phase) }
            services.spotifyImporter.handleScenePhase(phase)
        }
    }
}
