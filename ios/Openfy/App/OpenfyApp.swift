import SwiftUI

/// Long-lived services shared by every screen.
@MainActor
final class AppServices {
    let runtime: ProviderRuntime
    let catalog: Catalog
    let playback: PlaybackController
    let search: SearchModel

    init() {
        runtime = ProviderRuntime()
        catalog = Catalog(runtime: runtime)
        playback = PlaybackController(loader: YouTubeResourceLoader(catalog: catalog))
        search = SearchModel(catalog: catalog)
    }

    func makeDetail(_ target: DetailModel.Target) -> DetailModel {
        DetailModel(target: target, catalog: catalog)
    }
}

@main
struct OpenfyApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let services: AppServices

    init() {
        services = AppServices()
        let runtime = services.runtime
        // Evaluates the provider bundle ahead of the first search; makes no network request.
        Task.detached(priority: .utility) { try? await runtime.warm() }
    }

    var body: some Scene {
        WindowGroup {
            RootView(makeDetail: services.makeDetail)
                .environmentObject(services.playback)
                .environmentObject(services.search)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { services.playback.save(force: true) }
        }
    }
}
