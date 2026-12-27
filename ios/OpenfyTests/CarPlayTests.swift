import CarPlay
import XCTest
@testable import Openfy

final class CarPlayTests: XCTestCase {
    private let favorite = SongRecord(id: "youtube:abcdefghijk", title: "Sol", favorite: true)
    private let download = SongRecord(id: "youtube:12345678901", title: "Mar", offlineReady: true)
    private let local = SongRecord(id: "local:a", title: "Luna", source: "local", path: "a.m4a")

    @MainActor
    func testInstalledAppDeclaresAudioSceneAndResolvesDelegate() throws {
        let manifest = try XCTUnwrap(Bundle.main.infoDictionary?["UIApplicationSceneManifest"] as? [String: Any])
        XCTAssertEqual(manifest["UIApplicationSupportsMultipleScenes"] as? Bool, true)
        let configurations = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: Any])
        let scenes = try XCTUnwrap(configurations["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: Any]])
        XCTAssertEqual(scenes.first?["UISceneClassName"] as? String, "CPTemplateApplicationScene")
        let name = try XCTUnwrap(scenes.first?["UISceneDelegateClassName"] as? String)
        XCTAssertTrue(NSClassFromString(name) === CarPlaySceneDelegate.self)
        let delegate = CarPlaySceneDelegate()
        XCTAssertTrue(delegate.responds(to: NSSelectorFromString("templateApplicationScene:didConnectInterfaceController:")))
        XCTAssertTrue(delegate.responds(to: NSSelectorFromString("templateApplicationScene:didDisconnectInterfaceController:")))
    }

    func testCollectionsAndRepeatedPlaylistEntries() throws {
        let songs = [favorite, download, local]
        let playlist = PlaylistRecord(id: "p", name: "Viaje", entries: CollectionRules.encode(
            [local.id, "missing", download.id, local.id, favorite.id]
        ))
        func collection(_ screen: CarPlayList) -> [SongRecord] {
            screen.songs(in: songs, byID: Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) }), playlists: [playlist])
        }
        XCTAssertEqual(collection(.favorites), [favorite])
        XCTAssertEqual(collection(.offline), [download, local])
        XCTAssertEqual(collection(.songs), songs)
        XCTAssertTrue(collection(.playlist("deleted")).isEmpty)
        let ordered = collection(.playlist("p"))
        XCTAssertEqual(ordered, [local, download, local, favorite])
        let selection = try XCTUnwrap(CarPlayList.queue(ordered, selected: 2))
        XCTAssertEqual(selection.tracks.map(\.songId), ordered.map(\.id))
        XCTAssertEqual(selection.index, 2)
        XCTAssertTrue(selection.tracks[2].isLocal)
    }

    func testUnresolvableSongNeverStartsItsNeighbor() throws {
        let songs = [SongRecord(id: "invalid", title: "Sin datos"), favorite, local]
        XCTAssertNil(CarPlayList.queue(songs, selected: 0))
        XCTAssertNil(CarPlayList.queue(songs, selected: songs.count))
        let selection = try XCTUnwrap(CarPlayList.queue(songs, selected: 1))
        XCTAssertEqual(selection.index, 0)
        XCTAssertEqual(selection.tracks.first?.songId, favorite.id)
    }

    func testVehicleLimitIncludesNavigationAndHandlesShrinkingCollections() {
        for count in [0, 1, 12, 13, 111, 350] {
            var indices = [Int]()
            var offset = 0
            repeat {
                let page = CarPlayPage(count: count, offset: offset, limit: 12)
                let controls = [page.previous, page.next].compactMap { $0 }.count
                XCTAssertLessThanOrEqual(page.range.count + controls, 12)
                indices.append(contentsOf: page.range)
                guard let next = page.next else { break }
                XCTAssertEqual(CarPlayPage(count: count, offset: next, limit: 12).previous, offset)
                offset = next
            } while offset < count
            XCTAssertEqual(indices, Array(0..<count))
        }
        XCTAssertEqual(CarPlayPage(count: 2, offset: 30, limit: 12).range, 0..<2)
    }
}
