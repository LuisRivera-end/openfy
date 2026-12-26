import AppKit
import AVFoundation
import XCTest
@testable import Openfy

@MainActor
final class VideoStageTests: XCTestCase {
    func testHiddenRemoteAndDisabledVideoNeverMount() {
        for active in [false, true] {
            for local in [false, true] {
                for enabled in [false, true] {
                    XCTAssertEqual(VideoStage.draws(active: active, enabled: enabled, local: local),
                                   active && enabled && local)
                }
            }
        }
    }

    func testMovesOneLayerBetweenSurfacesAndReleasesItAfterTheLastDetach() async throws {
        let catalog = Catalog(runtime: ProviderRuntime())
        let loader = YouTubeResourceLoader(catalog: catalog)
        let key = "stage-\(UUID())"
        let playback = PlaybackController(loader: loader, store: PlaybackSessionStore(key: key))
        let video = MusicVideoPlayer(catalog: catalog, network: .offline)
        let owner = VideoStageOwner()
        defer {
            owner.stop()
            video.close()
            playback.close()
            UserDefaults.standard.removeObject(forKey: key)
        }
        let request = VideoStageOwner.Request(id: "offline", cellular: false, presentation: UUID())
        let expanded = VideoSurfaceView(frame: .zero)
        let picture = VideoSurfaceView(frame: .zero)
        expanded.wantsLayer = true
        picture.wantsLayer = true
        owner.attach(expanded, fills: false, request: request, video: video, playback: playback)
        weak var first = owner.renderer
        XCTAssertNotNil(first)
        for _ in 1...50 {
            owner.attach(picture, fills: true, request: request, video: video, playback: playback)
            XCTAssertTrue(first === owner.renderer)
            XCTAssertTrue(picture.picture === first?.layer)
            XCTAssertNil(expanded.picture)
            owner.detach(picture)
            XCTAssertTrue(first === owner.renderer)
            XCTAssertTrue(expanded.picture === first?.layer)
            XCTAssertNil(picture.picture)
        }
        // Spaces can order out the old surface before exposing the new one.
        for destination in [true, false] {
            let sourceView = destination ? expanded : picture
            let targetView = destination ? picture : expanded
            owner.prepareMove(toFullScreen: destination)
            owner.detach(sourceView)
            XCTAssertNil(sourceView.picture)
            XCTAssertNil(first?.layer.superlayer)
            await Task.yield()
            owner.attach(targetView, fills: destination, request: request, video: video, playback: playback)
            XCTAssertTrue(first === owner.renderer)
            XCTAssertTrue(targetView.picture === first?.layer)
        }
        owner.detach(expanded)
        XCTAssertNil(expanded.picture)
        await owner.waitForRetirement()
        XCTAssertNil(owner.renderer)
        XCTAssertNil(first)
    }
}
