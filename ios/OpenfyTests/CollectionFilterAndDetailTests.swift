import SwiftUI
import UIKit
import XCTest
@testable import Openfy

final class CollectionFilterAndDetailTests: XCTestCase {
    // MARK: - Collection Search, Sort & Filter

    func testCollectionSearchIgnoresCaseAndAccentsAcrossTitleArtistAndAlbum() {
        let records = [
            SongRecord(
                id: "youtube:abcdefghij1",
                title: "Canción del Árbol",
                artist: "ROSALÍA",
                album: "Motomami Edición",
                addedAt: 100
            ),
            SongRecord(
                id: "youtube:abcdefghij2",
                title: "Tití Me Preguntó",
                artist: "Bad Bunny",
                album: "Un Verano Sin Ti",
                addedAt: 300
            ),
            SongRecord(
                id: "local:3",
                title: "Horizonte",
                artist: "Ensamble Costero",
                album: "Marea Alta",
                source: "local",
                addedAt: 200
            ),
        ]

        // Accent-insensitive title match.
        var state = CollectionFilterState(query: "  cancion del arbol ")
        XCTAssertEqual(
            CollectionFilterEngine.apply(records: records, state: state, downloads: [:]).map(\.id),
            ["youtube:abcdefghij1"]
        )

        // Case & accent-insensitive artist match.
        state.query = "rosalia"
        XCTAssertEqual(
            CollectionFilterEngine.apply(records: records, state: state, downloads: [:]).map(\.id),
            ["youtube:abcdefghij1"]
        )

        // Accent-insensitive album match.
        state.query = "edicion"
        XCTAssertEqual(
            CollectionFilterEngine.apply(records: records, state: state, downloads: [:]).map(\.id),
            ["youtube:abcdefghij1"]
        )

        // Multi-word accent-insensitive match.
        state.query = "TITI ME PREGUNTO"
        XCTAssertEqual(
            CollectionFilterEngine.apply(records: records, state: state, downloads: [:]).map(\.id),
            ["youtube:abcdefghij2"]
        )

        // Non-matching query yields empty result.
        state.query = "inexistente"
        XCTAssertTrue(
            CollectionFilterEngine.apply(records: records, state: state, downloads: [:]).isEmpty
        )
    }

    func testCollectionSortModesAndOnlyDownloadedFilter() {
        let records = [
            SongRecord(
                id: "youtube:abcdefghij1",
                title: "Zafiro",
                artist: "Carlos",
                album: "A",
                addedAt: 100
            ),
            SongRecord(
                id: "youtube:abcdefghij2",
                title: "Águila",
                artist: "Beto",
                album: "B",
                offlineReady: true,
                addedAt: 300
            ),
            SongRecord(
                id: "local:3",
                title: "Brisa",
                artist: "Ana",
                album: "C",
                source: "local",
                addedAt: 200
            ),
        ]

        let downloads: [String: DownloadRecord] = [
            "youtube:abcdefghij1": DownloadRecord(id: "youtube:abcdefghij1", state: DownloadState.queued.rawValue),
        ]

        // Original order.
        XCTAssertEqual(
            CollectionFilterEngine.apply(
                records: records,
                state: CollectionFilterState(sort: .original),
                downloads: downloads
            ).map(\.id),
            ["youtube:abcdefghij1", "youtube:abcdefghij2", "local:3"]
        )

        // Alphabetical by title (diacritic-insensitive: Águila < Brisa < Zafiro).
        XCTAssertEqual(
            CollectionFilterEngine.apply(
                records: records,
                state: CollectionFilterState(sort: .title),
                downloads: downloads
            ).map(\.title),
            ["Águila", "Brisa", "Zafiro"]
        )

        // Alphabetical by artist (Ana < Beto < Carlos).
        XCTAssertEqual(
            CollectionFilterEngine.apply(
                records: records,
                state: CollectionFilterState(sort: .artist),
                downloads: downloads
            ).map(\.artist),
            ["Ana", "Beto", "Carlos"]
        )

        // Recently added (300 > 200 > 100).
        XCTAssertEqual(
            CollectionFilterEngine.apply(
                records: records,
                state: CollectionFilterState(sort: .recentlyAdded),
                downloads: downloads
            ).map(\.id),
            ["youtube:abcdefghij2", "local:3", "youtube:abcdefghij1"]
        )

        // Only downloaded keeps offlineReady YouTube tracks and local tracks, excludes queued.
        let downloadedOnly = CollectionFilterEngine.apply(
            records: records,
            state: CollectionFilterState(onlyDownloaded: true),
            downloads: downloads
        )
        XCTAssertEqual(downloadedOnly.map(\.id), ["youtube:abcdefghij2", "local:3"])
    }

    func testPlaylistRecentlyAddedLabelAndLibraryDateOrder() {
        XCTAssertEqual(CollectionTrackSort.recentlyAdded.title(forPlaylist: true), "Añadidas a la biblioteca recientemente")
        XCTAssertEqual(CollectionTrackSort.recentlyAdded.title(forPlaylist: false), "Añadidas recientemente")
        XCTAssertEqual(CollectionTrackSort.title.title(forPlaylist: true), "Título")

        let entries = [
            PlaylistEntry(index: 0, song: SongRecord(id: "old", title: "Antigua", artist: "A", addedAt: 100)),
            PlaylistEntry(index: 1, song: SongRecord(id: "new", title: "Reciente", artist: "B", addedAt: 300)),
        ]
        let sorted = CollectionFilterEngine.apply(
            items: entries,
            state: CollectionFilterState(sort: .recentlyAdded),
            title: { $0.song.title },
            artists: { [$0.song.artist] },
            album: { $0.song.album },
            isDownloaded: { _ in false },
            addedAt: { $0.song.addedAt },
            stableId: \.id
        )
        XCTAssertEqual(sorted.map { $0.song.id }, ["new", "old"])
    }

    func testRemoteAlbumYouTubeSongFilteringSupportsOnlyDownloaded() {
        let songs = [
            YouTubeSong(videoId: "video000001", title: "Álbum Uno", artists: ["Artista B"], album: "Disco"),
            YouTubeSong(videoId: "video000002", title: "Camino", artists: ["Artista A"], album: "Disco"),
        ]
        let downloads: [String: DownloadRecord] = [
            "youtube:video000002": DownloadRecord(id: "youtube:video000002", state: DownloadState.ready.rawValue),
        ]

        let filtered = CollectionFilterEngine.apply(
            songs: songs,
            state: CollectionFilterState(sort: .artist, onlyDownloaded: true),
            downloads: downloads,
            songsById: [:]
        )
        XCTAssertEqual(filtered.map(\.videoId), ["video000002"])
    }

    // MARK: - Persistent Album "Mantener descargado"

    @MainActor
    func testAlbumKeepDownloadedPersistsAndSyncsNewTracks() throws {
        let suite = "openfy.tests.albumkeep.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root, defaults: defaults)
        let manager = DownloadManager(
            resolve: { _, _ in throw URLError(.notConnectedToInternet) },
            library: library,
            filesRoot: root
        )

        let song1 = YouTubeSong(videoId: "albumTrk001", title: "Pista Uno", artists: ["Ensamble"], album: "Horizonte")
        let song2 = YouTubeSong(videoId: "albumTrk002", title: "Pista Dos", artists: ["Ensamble"], album: "Horizonte")
        let song3 = YouTubeSong(videoId: "albumTrk003", title: "Pista Tres", artists: ["Ensamble"], album: "Horizonte")

        let store = AlbumKeepDownloadedStore(defaults: defaults, key: AlbumKeepDownloadedStore.storageKey)
        XCTAssertFalse(store.isKeptDownloaded(albumId: "MPRE-album-1"))

        let enqueued = store.setKeepDownloaded(
            albumId: "MPRE-album-1",
            title: "Horizonte",
            artwork: nil,
            songs: [song1, song2],
            enabled: true,
            library: library,
            downloads: manager
        )
        XCTAssertTrue(store.isKeptDownloaded(albumId: "MPRE-album-1"))
        XCTAssertEqual(Set(enqueued), Set(["youtube:albumTrk001", "youtube:albumTrk002"]))
        XCTAssertNotNil(library.songsById["youtube:albumTrk001"])
        XCTAssertNotNil(library.songsById["youtube:albumTrk002"])
        manager.pauseAll()

        // Reloading from the same UserDefaults preserves kept-downloaded status across launches.
        let reloaded = AlbumKeepDownloadedStore(defaults: defaults, key: AlbumKeepDownloadedStore.storageKey)
        XCTAssertTrue(reloaded.isKeptDownloaded(albumId: "MPRE-album-1"))

        // Mark track 1 ready and sync with a newly discovered track 3: only missing track 3 is enqueued.
        try library.setDownload(DownloadRecord(id: "youtube:albumTrk001", state: DownloadState.ready.rawValue))
        let synced = reloaded.syncIfKept(
            albumId: "MPRE-album-1",
            title: "Horizonte",
            artwork: nil,
            songs: [song1, song2, song3],
            library: library,
            downloads: manager
        )
        XCTAssertEqual(synced, ["youtube:albumTrk003"])
        manager.pauseAll()

        // Disabling stops future sync while preserving already-saved download records.
        reloaded.setKeepDownloaded(
            albumId: "MPRE-album-1",
            title: "Horizonte",
            artwork: nil,
            songs: [song1, song2, song3],
            enabled: false,
            library: library,
            downloads: manager
        )
        XCTAssertFalse(reloaded.isKeptDownloaded(albumId: "MPRE-album-1"))
        XCTAssertEqual(library.downloads["youtube:albumTrk001"]?.downloadState, .ready)

        let reloadedAfterDisable = AlbumKeepDownloadedStore(defaults: defaults, key: AlbumKeepDownloadedStore.storageKey)
        XCTAssertFalse(reloadedAfterDisable.isKeptDownloaded(albumId: "MPRE-album-1"))
    }

    // MARK: - Collection Download State & Swipe Decision

    func testCollectionDownloadProgressStates() {
        let ids = ["youtube:aaaaaaaaaa1", "youtube:aaaaaaaaaa2"]

        XCTAssertEqual(
            CollectionDownloadProgress.state(
                songIds: ids,
                downloads: [:],
                progress: [:],
                songsById: [:],
                isKeptDownloaded: false
            ),
            .idle
        )

        XCTAssertEqual(
            CollectionDownloadProgress.state(
                songIds: ids,
                downloads: ["youtube:aaaaaaaaaa1": DownloadRecord(id: ids[0], state: DownloadState.queued.rawValue)],
                progress: [:],
                songsById: [:],
                isKeptDownloaded: false
            ),
            .queued
        )

        XCTAssertEqual(
            CollectionDownloadProgress.state(
                songIds: ids,
                downloads: [
                    ids[0]: DownloadRecord(id: ids[0], state: DownloadState.ready.rawValue),
                    ids[1]: DownloadRecord(id: ids[1], state: DownloadState.downloading.rawValue),
                ],
                progress: [ids[1]: 0.5],
                songsById: [:],
                isKeptDownloaded: false
            ),
            .downloading(progress: 0.75)
        )

        XCTAssertEqual(
            CollectionDownloadProgress.state(
                songIds: ids,
                downloads: [
                    ids[0]: DownloadRecord(id: ids[0], state: DownloadState.ready.rawValue),
                    ids[1]: DownloadRecord(id: ids[1], state: DownloadState.ready.rawValue),
                ],
                progress: [:],
                songsById: [:],
                isKeptDownloaded: false
            ),
            .downloaded
        )

        XCTAssertEqual(
            CollectionDownloadProgress.state(
                songIds: ids,
                downloads: [
                    ids[0]: DownloadRecord(id: ids[0], state: DownloadState.ready.rawValue),
                    ids[1]: DownloadRecord(id: ids[1], state: DownloadState.ready.rawValue),
                ],
                progress: [:],
                songsById: [:],
                isKeptDownloaded: true
            ),
            .keptDownloaded(progress: nil)
        )
    }

    @MainActor
    func testRowRecognizerYieldsBeforeVerticalScrollBegins() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("UIKit gesture bridge requires iOS 18") }
        final class Pan: UIPanGestureRecognizer {
            var delta: CGPoint = .zero
            var speed: CGPoint = .zero
            override func translation(in view: UIView?) -> CGPoint { delta }
            override func velocity(in view: UIView?) -> CGPoint { speed }
        }
        let delegate = CollectionSwipePan.Coordinator()
        let pan = Pan()
        func shouldBegin(_ x: CGFloat, _ y: CGFloat) -> Bool {
            pan.delta = CGPoint(x: x, y: y)
            return delegate.gestureRecognizerShouldBegin(pan)
        }
        XCTAssertFalse(shouldBegin(0, 0))
        pan.speed = CGPoint(x: -180, y: 10)
        XCTAssertTrue(shouldBegin(0, 0))
        let scroll = UIScrollView()
        XCTAssertTrue(delegate.gestureRecognizer(pan, shouldBeRequiredToFailBy: scroll.panGestureRecognizer))
        XCTAssertFalse(delegate.gestureRecognizer(pan, shouldBeRequiredToFailBy: UITapGestureRecognizer()))
        XCTAssertFalse(shouldBegin(0, 12))
        XCTAssertFalse(shouldBegin(-2, -14))
        XCTAssertFalse(shouldBegin(11, -11))
        XCTAssertTrue(shouldBegin(14, 3))
        XCTAssertTrue(shouldBegin(-14, 3))
        XCTAssertFalse(shouldBegin(1, -14))
    }

    func testSwipeDecisionRejectsVerticalScrollAndArmsHorizontally() {
        func evaluate(_ x: CGFloat, _ y: CGFloat, canEnqueue: Bool = true) -> CollectionSwipeDecision? {
            var drag = CollectionSwipeDrag()
            drag.update(CGSize(width: x, height: y), width: 260, rtl: false, canEnqueue: canEnqueue)
            return drag.decision
        }
        XCTAssertNil(evaluate(24, 50))
        XCTAssertNil(evaluate(11, 11))
        XCTAssertNil(evaluate(10, 0))
        XCTAssertNil(evaluate(90, 0, canEnqueue: false))
        XCTAssertEqual(evaluate(19, 0)?.showsChip, false)
        XCTAssertEqual(evaluate(20, 0)?.showsChip, true)
        XCTAssertEqual(evaluate(87, 6)?.isArmed, false)
        XCTAssertEqual(evaluate(88, 6)?.direction, .leading)
        XCTAssertEqual(evaluate(88, 6)?.isArmed, true)
        XCTAssertEqual(evaluate(-88, 4)?.direction, .trailing)
        XCTAssertEqual(evaluate(-88, 4)?.isArmed, true)
    }

    func testOverdragRetreatAndReversalKeepTheOriginalAxis() {
        var drag = CollectionSwipeDrag()
        func move(_ x: CGFloat, _ y: CGFloat) {
            drag.update(CGSize(width: x, height: y), width: 390, rtl: false, canEnqueue: true)
        }
        move(14, 13)
        move(120, 145)
        XCTAssertEqual(drag.decision?.direction, .leading)
        XCTAssertEqual(drag.decision?.isArmed, true)
        move(310, 150)
        move(270, 160)
        XCTAssertEqual(drag.decision?.isArmed, false)
        move(80, 170)
        XCTAssertEqual(drag.decision?.direction, .trailing)
        XCTAssertEqual(drag.decision?.isArmed, true)
    }

    func testSwipeProgressTracksWidthAndDisarmsOnRetreat() {
        XCTAssertEqual(CollectionSwipeDecision.threshold(width: 200), 60)
        XCTAssertEqual(CollectionSwipeDecision.threshold(width: 430), 96)
        var gesture = CollectionSwipeDrag()
        gesture.update(CGSize(width: 58, height: 2), width: 375, rtl: false, canEnqueue: true)
        XCTAssertEqual(gesture.decision?.progress, 0.5)
        gesture.update(CGSize(width: 106, height: 4), width: 375, rtl: false, canEnqueue: true)
        XCTAssertEqual(gesture.decision?.isArmed, true)
        gesture.update(CGSize(width: 55, height: 2), width: 375, rtl: false, canEnqueue: true)
        XCTAssertEqual(gesture.decision?.isArmed, false)
        gesture.update(CGSize(width: 10, height: 0), width: 375, rtl: false, canEnqueue: true)
        XCTAssertNil(gesture.decision)
        gesture = CollectionSwipeDrag()
        gesture.update(CGSize(width: -110, height: 0), width: 375, rtl: true, canEnqueue: true)
        XCTAssertEqual(gesture.decision?.direction, .leading)
    }

    func testVerticalScrollCannotTurnIntoRemoval() {
        var gesture = CollectionSwipeDrag()
        gesture.update(CGSize(width: -5, height: 22), width: 375, rtl: false, canEnqueue: true)
        gesture.update(CGSize(width: -120, height: 28), width: 375, rtl: false, canEnqueue: true)
        XCTAssertTrue(gesture.rejected)
        XCTAssertNil(gesture.decision)
    }

    // MARK: - Layout Bounds Test (Wide Artist Photo & Long Name Never Overflow Screen Width)

    @MainActor
    func testArtistAndAlbumDetailNeverOverflowViewportWidth() async throws {
        let suite = "openfy.tests.layout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root, defaults: defaults)
        let recents = RecentContextStore(database: db)
        let downloads = DownloadManager(
            resolve: { _, _ in throw URLError(.notConnectedToInternet) },
            library: library,
            filesRoot: root
        )

        let longArtistName = "Orquesta Sinfónica Intercontinental del Pacífico Norte y Ensamble Filarmónico Extendido"
        let wideBannerData = makeSyntheticWidePNG(width: 1600, height: 480)
        let bannerFile = root.appendingPathComponent("wide-banner.png")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try wideBannerData.write(to: bannerFile)

        let artistProfile = YouTubeArtistProfile(
            id: "UC-wide-layout-test",
            name: longArtistName,
            artwork: bannerFile.path,
            banner: bannerFile.path,
            description: "Biografía sintética de prueba para verificar el ajuste horizontal.",
            topSongs: [
                YouTubeSong(
                    videoId: "layoutSng01",
                    title: "Sinfonía del Pacífico con un título extremadamente largo que debe truncarse sin ensanchar",
                    artists: [longArtistName],
                    album: "Horizonte Extendido",
                    duration: 245
                ),
            ],
            albums: [
                YouTubeAlbum(
                    id: "MPRE-layout-1",
                    title: "Álbum con Nombre Extenso",
                    artists: [YouTubeArtistRef(id: "UC-wide-layout-test", name: longArtistName)],
                    artwork: bannerFile.path,
                    year: 2026
                ),
            ],
            singles: [],
            similar: [
                YouTubeArtist(id: "UC-sim-1", name: "Agrupación Relacionada Muy Larga", artwork: bannerFile.path),
            ]
        )

        let albumDetail = YouTubeAlbumDetail(
            id: "MPRE-layout-1",
            title: "Álbum de Prueba con Título Muy Largo para Comprobar el Encuadre",
            artists: [
                YouTubeArtistRef(id: "UC-a1", name: "Primer Artista de Nombre Muy Extenso"),
                YouTubeArtistRef(id: "UC-a2", name: "Segundo Artista Colaborador Internacional"),
                YouTubeArtistRef(id: "UC-a3", name: "Tercer Artista Invitado Especial"),
            ],
            artwork: bannerFile.path,
            year: 2026,
            songs: artistProfile.topSongs,
            description: "Descripción sintética de prueba."
        )

        let profileJSON = String(decoding: try JSONEncoder().encode(artistProfile), as: UTF8.self)
        let albumJSON = String(decoding: try JSONEncoder().encode(albumDetail), as: UTF8.self)
        let runtime = ProviderRuntime(sources: {
            ProviderSources(
                polyfills: "",
                iosPolyfills: "",
                bundle: """
                globalThis.openfy = {
                  artist: async () => (\(profileJSON)),
                  album: async () => (\(albumJSON)),
                  artistVideos: async () => ({ videos: [], nextCursor: null }),
                  artistSongs: async () => ({ songs: [], nextCursor: null })
                };
                """
            )
        })
        let catalog = Catalog(runtime: runtime)
        let playback = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: library,
            downloads: downloads,
            store: PlaybackSessionStore(defaults: defaults)
        )

        let viewportWidth: CGFloat = 375
        let viewportHeight: CGFloat = 812

        // 1. Artist page layout bounds with wide 1600x480 photo and very long artist name.
        let artistModel = DetailModel(
            target: .artist(id: artistProfile.id, name: longArtistName),
            catalog: catalog
        )
        await artistModel.load()
        XCTAssertTrue(artistModel.hasLoaded)

        let artistView = NavigationStack {
            DetailView(model: artistModel)
        }
        .environmentObject(MusicVideoPlayer(catalog: catalog, defaults: defaults))
        .environmentObject(playback)
        .environmentObject(recents)
        .environmentObject(library)
        .environmentObject(downloads)
        .environment(\.openfyColors, .classicDark)

        assertVerticalScrollContentFitsViewport(
            view: artistView,
            width: viewportWidth,
            height: viewportHeight,
            label: "ArtistDetailPage"
        )

        // 2. Album page layout bounds with multiple long wrapped artist links.
        let albumModel = DetailModel(
            target: .album(id: albumDetail.id, title: albumDetail.title),
            catalog: catalog
        )
        await albumModel.load()
        XCTAssertTrue(albumModel.hasLoaded)

        let albumView = NavigationStack {
            DetailView(model: albumModel)
        }
        .environmentObject(playback)
        .environmentObject(recents)
        .environmentObject(library)
        .environmentObject(downloads)
        .environment(\.openfyColors, .classicDark)

        assertVerticalScrollContentFitsViewport(
            view: albumView,
            width: viewportWidth,
            height: viewportHeight,
            label: "AlbumDetailPage"
        )
    }

    @MainActor
    private func assertVerticalScrollContentFitsViewport<V: View>(
        view: V,
        width: CGFloat,
        height: CGFloat,
        label: String
    ) {
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = controller
        window.makeKeyAndVisible()

        controller.view.frame = window.bounds
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.view.layoutIfNeeded()

        XCTAssertLessThanOrEqual(controller.view.bounds.width, width + 0.5, "\(label) root bounds")

        let scrollViews = collectScrollViews(in: controller.view)
        let verticalScrollViews = scrollViews.filter { $0.bounds.height >= height * 0.5 }
        for scrollView in verticalScrollViews {
            XCTAssertLessThanOrEqual(
                scrollView.contentSize.width,
                width + 1.0,
                "\(label) vertical scroll contentSize.width (\(scrollView.contentSize.width)) exceeded viewport (\(width))"
            )
        }

        window.isHidden = true
    }

    private func collectScrollViews(in view: UIView) -> [UIScrollView] {
        var result: [UIScrollView] = []
        if let scrollView = view as? UIScrollView {
            result.append(scrollView)
        }
        for subview in view.subviews {
            result.append(contentsOf: collectScrollViews(in: subview))
        }
        return result
    }

    private func makeSyntheticWidePNG(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { context in
            UIColor(red: 0.20, green: 0.35, blue: 0.52, alpha: 1.0).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return image.pngData() ?? Data()
    }
}
