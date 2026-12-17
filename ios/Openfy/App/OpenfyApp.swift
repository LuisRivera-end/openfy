import SwiftUI
import UIKit

/// Long-lived services shared by every screen.
@MainActor
final class AppServices {
    let runtime: ProviderRuntime
    let catalog: Catalog
    let database: LibraryDatabase
    let filesRoot: URL
    let library: LibraryRepository
    let downloads: DownloadManager
    let mixSettings: MixSettings
    let mixStore: MixStore
    let playback: PlaybackController
    let search: SearchModel
    let themeStore: ThemeStore
    let lyrics: LyricsModel
    let recents: RecentContextStore
    let home: HomeModel
    let syncStore: SQLiteSyncStore
    let syncClient: SyncClient
    let lanDiscovery: LanDiscovery
    let sync: SyncCoordinator
    let spotifyImporter: SpotifyImporter
    let libraryWarning: String?

    init() {
        runtime = ProviderRuntime()
        catalog = Catalog(runtime: runtime)

        let fixtures = ScreenshotFixtures.active ? ScreenshotFixtures() : nil
        if fixtures != nil {
            database = try! LibraryDatabase.inMemory()
            libraryWarning = nil
        } else if let diskDatabase = try? LibraryDatabase.onDisk() {
            database = diskDatabase
            libraryWarning = nil
        } else {
            database = try! LibraryDatabase.inMemory()
            libraryWarning = "No se pudo abrir la biblioteca; los cambios no se guardarán."
        }

        filesRoot = fixtures?.filesRoot ?? ((try? LibraryDatabase.filesRoot()) ?? FileManager.default.temporaryDirectory)
        library = LibraryRepository(database: database, filesRoot: filesRoot, defaults: fixtures?.defaults ?? .standard)
        downloads = DownloadManager(catalog: catalog, library: library, filesRoot: filesRoot)
        downloads.reconcile()
        let downloadManager = downloads
        library.keepDownloadedEnqueuer = { [weak downloadManager] songIds in
            downloadManager?.enqueue(songIds: songIds)
        }

        downloadManager.enqueue(songIds: library.pendingKeepDownloadedSongIds())

        fixtures?.seed(library: library, database: database)
        mixSettings = MixSettings(defaults: fixtures?.defaults ?? .standard)
        mixStore = MixStore(database: database)
        AudioEffects.shared.database = database
        playback = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: library,
            downloads: downloads,
            store: fixtures?.sessionStore ?? PlaybackSessionStore(),
            mixSettings: mixSettings,
            mixStore: mixStore
        )
        search = SearchModel(catalog: catalog, recentSearches: fixtures.map { RecentSearchesStore(defaults: $0.defaults) })
        themeStore = ThemeStore(defaults: fixtures?.defaults ?? .standard)

        let providerRuntime = runtime
        let lyricsRepository = LyricsRepository(
            cache: SQLiteLyricsCache(database: database),
            youtubeLyrics: { videoId in
                struct YouTubeLyricsResponse: Decodable { let plainText: String? }
                let response = try await providerRuntime.call("lyrics", params: ["id": videoId], as: YouTubeLyricsResponse.self)
                return response.plainText
            },
            isOnline: { NetworkReachability.shared.isOnline }
        )
        lyrics = LyricsModel(repository: lyricsRepository, playback: playback, library: library)
        recents = RecentContextStore(database: database)
        home = HomeModel(catalog: catalog, library: library, recents: recents, defaults: fixtures?.defaults ?? .standard)

        syncStore = SQLiteSyncStore(database: database, library: library)
        syncClient = SyncClient(store: syncStore, deviceName: UIDevice.current.name)
        lanDiscovery = LanDiscovery()
        sync = SyncCoordinator(store: syncStore, client: syncClient, discovery: lanDiscovery, library: library)
        spotifyImporter = SpotifyImporter(catalog: catalog, library: library)
    }

    func makeDetail(_ target: DetailModel.Target) -> DetailModel {
        DetailModel(target: target, catalog: catalog)
    }
}

@main
struct OpenfyApp: App {
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    @Environment(\.scenePhase) private var scenePhase
    private let services: AppServices

    init() {
        NetworkReachability.shared.start()
        services = AppServices()
        let runtime = services.runtime
        // Evaluates the provider bundle ahead of the first search; makes no network request.
        Task.detached(priority: .utility) { try? await runtime.warm() }
    }

    var body: some Scene {
        WindowGroup {
            ThemeHostView(themeStore: services.themeStore) {
                RootView(makeDetail: services.makeDetail, libraryWarning: services.libraryWarning)
                    .environmentObject(services.playback)
                    .environmentObject(services.mixSettings)
                    .environmentObject(services.search)
                    .environmentObject(services.library)
                    .environmentObject(services.downloads)
                    .environmentObject(services.lyrics)
                    .environmentObject(services.recents)
                    .environmentObject(services.home)
                    .environmentObject(services.sync)
                    .environmentObject(services.spotifyImporter)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { services.playback.save(force: true) }
            if phase == .background { services.playback.flushListening() }
            if !ScreenshotFixtures.active { services.sync.handleScenePhase(phase) }
            services.spotifyImporter.handleScenePhase(phase)
        }
    }
}

/// Resolves `OpenfyColors` from `ThemeStore` and the system `ColorScheme` and injects them into the view hierarchy.
private struct ThemeHostView<Content: View>: View {
    @ObservedObject var themeStore: ThemeStore
    @Environment(\.colorScheme) private var systemColorScheme
    let content: () -> Content

    var body: some View {
        let colors = themeStore.palette(for: systemColorScheme)
        content()
            .environmentObject(themeStore)
            .environment(\.openfyColors, colors)
            .preferredColorScheme(themeStore.preferredColorScheme)
            .tint(colors.accentText)
            .onAppear {
                themeStore.mode.applyToActiveWindows()
            }
            .onChange(of: themeStore.mode) { _, newMode in
                newMode.applyToActiveWindows()
            }
    }
}
