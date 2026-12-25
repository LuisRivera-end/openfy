import SwiftUI
import UIKit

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

    init() {
        runtime = ProviderRuntime()
        catalog = Catalog(runtime: runtime)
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
        syncClient = SyncClient(store: syncStore, deviceName: UIDevice.current.name)
        lanDiscovery = LanDiscovery()
        sync = SyncCoordinator(store: syncStore, client: syncClient, discovery: lanDiscovery, library: library)
        spotifyImporter = SpotifyImporter(catalog: catalog, library: library)
    }

    func makeDetail(_ target: DetailModel.Target) -> DetailModel {
        DetailModel(target: target, catalog: catalog, storedAlbum: { [library] in library.savedAlbum(id: $0)?.detail })
    }
}

@main
struct OpenfyApp: App {
    @UIApplicationDelegateAdaptor(OrientationLock.self) private var orientationLock
    @Environment(\.scenePhase) private var scenePhase
    private let services: AppServices

    init() {
        CrashDiagnostics.shared.start()
        NetworkReachability.shared.start()
        services = .shared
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
                    .environmentObject(services.musicVideo)
                    .environmentObject(services.library)
                    .environmentObject(services.downloads)
                    .environmentObject(services.lyrics)
                    .environmentObject(services.recents)
                    .environmentObject(services.home)
                    .environmentObject(services.sync)
                    .environmentObject(services.spotifyImporter)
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

/// Resolves `OpenfyColors` from `ThemeStore` and the system `ColorScheme` and injects them into the view hierarchy.
private struct ThemeHostView<Content: View>: View {
    @ObservedObject var themeStore: ThemeStore
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.locale) private var systemLocale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true
    @AppStorage("openfy.language") private var language = "system"
    @AppStorage("openfy.font") private var font = "openfy"
    @AppStorage("openfy.logo") private var logo = "auto"
    @State private var iconError: String?
    @State private var iconChangeInProgress = false
    @State private var pendingIconUpdate = false
    let content: () -> Content

    var body: some View {
        let colors = themeStore.palette(for: systemColorScheme)
        content()
            .appFont(.body)
            .environmentObject(themeStore)
            .environment(\.openfyColors, colors)
            .environment(\.locale, AppearancePreferences.locale(language, system: systemLocale))
            .environment(\.openfyFontChoice, AppearancePreferences.FontChoice(rawValue: font) ?? .openfy)
            .transaction { transaction in
                if !interfaceAnimations || reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .tint(colors.accentText)
            .onAppear {
                themeStore.mode.applyToActiveWindows()
                updateIcon()
            }
            .onChange(of: themeStore.mode) { _, newMode in
                newMode.applyToActiveWindows()
            }
            .onChange(of: logo) { _, _ in updateIcon() }
            .onChange(of: themeStore.style) { _, _ in updateIcon() }
            .alert("No se pudo cambiar el icono", isPresented: Binding(
                get: { iconError != nil },
                set: { if !$0 { iconError = nil } }
            )) {
                Button("Aceptar", role: .cancel) { iconError = nil }
            } message: {
                Text(iconError ?? "")
            }
    }

    private func updateIcon() {
        guard !ScreenshotFixtures.active,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }
        if iconChangeInProgress {
            pendingIconUpdate = true
            return
        }
        let app = UIApplication.shared
        let target = AppearancePreferences.iconName(logo, isClassicTheme: themeStore.style == .classic)
        guard app.alternateIconName != target else { return }
        guard app.supportsAlternateIcons else {
            iconError = "Este dispositivo no permite cambiar el icono."
            return
        }
        iconChangeInProgress = true
        app.setAlternateIconName(target) { error in
            Task { @MainActor in
                iconChangeInProgress = false
                if error != nil {
                    iconError = "Inténtalo de nuevo desde los ajustes de apariencia."
                }
                if pendingIconUpdate {
                    pendingIconUpdate = false
                    updateIcon()
                }
            }
        }
    }
}
