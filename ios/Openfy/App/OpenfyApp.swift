import SwiftUI

/// Long-lived services shared by every screen.
@MainActor
final class AppServices {
    let runtime: ProviderRuntime
    let catalog: Catalog
    let database: LibraryDatabase
    let filesRoot: URL
    let library: LibraryRepository
    let downloads: DownloadManager
    let playback: PlaybackController
    let search: SearchModel
    let libraryWarning: String?

    init() {
        runtime = ProviderRuntime()
        catalog = Catalog(runtime: runtime)

        if let diskDatabase = try? LibraryDatabase.onDisk() {
            database = diskDatabase
            libraryWarning = nil
        } else {
            database = try! LibraryDatabase.inMemory()
            libraryWarning = "No se pudo abrir la biblioteca; los cambios no se guardarán."
        }

        filesRoot = (try? LibraryDatabase.filesRoot()) ?? FileManager.default.temporaryDirectory
        library = LibraryRepository(database: database, filesRoot: filesRoot)
        downloads = DownloadManager(catalog: catalog, library: library, filesRoot: filesRoot)
        downloads.reconcile()

        playback = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: library,
            downloads: downloads
        )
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
            RootView(makeDetail: services.makeDetail, libraryWarning: services.libraryWarning)
                .environmentObject(services.playback)
                .environmentObject(services.search)
                .environmentObject(services.library)
                .environmentObject(services.downloads)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { services.playback.save(force: true) }
            if phase == .background { services.playback.flushListening() }
        }
    }
}
