import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Long-lived services shared by every screen.
@MainActor
final class AppServices {
    // Either the phone or CarPlay can be the first scene to connect.
    static let shared = AppServices()

    let runtime: ProviderRuntime
    let catalog: Catalog
    let musicVideo: MusicVideoPlayer
    let database: LibraryDatabase
    let filesRoot: URL
    let library: LibraryRepository
    let downloads: DownloadManager
    let mixSettings: MixSettings
    let mixStore: MixStore
    private let mixLibraryScan: MixLibraryScan?
    let playback: PlaybackController
    let search: SearchModel
    let themeStore: ThemeStore
    let preferencesDefaults: UserDefaults
    let lyrics: LyricsModel
    let recents: RecentContextStore
    let home: HomeModel
    let syncStore: SQLiteSyncStore
    let syncClient: SyncClient
    let lanDiscovery: LanDiscovery
    let sync: SyncCoordinator
    let spotifyImporter: SpotifyImporter
    let libraryWarning: String?
    #if os(iOS)
    /// One session and one channel for the whole app, also while only CarPlay is connected.
    let social: SocialSession
    #endif

    init() {
        runtime = ProviderRuntime()
        #if os(macOS)
        // Generated libraries never reach the network.
        catalog = ScreenshotFixtures.librarySize != nil ? ScreenshotFixtures.fixtureCatalog() : Catalog(runtime: runtime)
        #else
        catalog = Catalog(runtime: runtime)
        #endif
        let fixtures = ScreenshotFixtures.active ? ScreenshotFixtures() : nil
        musicVideo = MusicVideoPlayer(
            // Clip discovery must not hold up audio resolution on the serialized provider.
            catalog: fixtures == nil ? Catalog(runtime: ProviderRuntime()) : ScreenshotFixtures.fixtureCatalog(),
            streamCatalog: catalog,
            defaults: fixtures?.defaults ?? .standard
        )
        preferencesDefaults = fixtures?.defaults ?? .standard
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
        mixLibraryScan = fixtures == nil ? MixLibraryScan(database: database, store: mixStore, root: filesRoot) : nil
        AudioEffects.shared.database = database
        playback = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: library,
            downloads: downloads,
            store: fixtures?.sessionStore ?? PlaybackSessionStore(),
            mixSettings: mixSettings,
            mixStore: mixStore,
            musicVideo: musicVideo
        )
        let useVideoFixtures = fixtures != nil && ProcessInfo.processInfo.arguments.contains("-openfyScreenshotVideos")
        search = SearchModel(catalog: useVideoFixtures ? ScreenshotFixtures.fixtureCatalog() : catalog, recentSearches: fixtures.map { RecentSearchesStore(defaults: $0.defaults) })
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
        let libraryForLyrics = library
        downloads.onReady = { [weak libraryForLyrics] songId in
            guard let song = libraryForLyrics?.song(id: songId) else { return }
            if let artwork = song.artwork { await OfflineArtwork.save(artwork) }
            _ = await lyricsRepository.resolve(LyricsQuery(
                songId: song.id, videoId: song.videoId, title: song.title, artists: song.artists, album: song.album,
                durationSeconds: song.duration > 0 ? Double(song.duration) / 1000 : nil, localFileURL: nil, offlineReady: true
            ))
        }
        recents = RecentContextStore(database: database)
        home = HomeModel(catalog: catalog, library: library, recents: recents, defaults: fixtures?.defaults ?? .standard)

        syncStore = SQLiteSyncStore(database: database, library: library)
        syncClient = SyncClient(store: syncStore, deviceName: Self.deviceName)
        lanDiscovery = LanDiscovery()
        sync = SyncCoordinator(store: syncStore, client: syncClient, discovery: lanDiscovery, library: library)
        spotifyImporter = SpotifyImporter(catalog: catalog, library: library)
        #if os(iOS)
        social = SocialSession(library: library, playback: playback, defaults: fixtures?.defaults ?? .standard)
        #endif
    }

    private static var deviceName: String {
        #if os(macOS)
        PlatformActions.deviceName
        #else
        UIDevice.current.name
        #endif
    }

    func makeDetail(_ target: DetailModel.Target) -> DetailModel {
        DetailModel(target: target, catalog: catalog, storedAlbum: { [library] in library.savedAlbum(id: $0)?.detail })
    }
}
