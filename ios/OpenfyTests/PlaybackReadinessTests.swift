import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import XCTest
@testable import Openfy

final class PlaybackReadinessTests: XCTestCase {
    @MainActor
    func testLoadingRingNeverResizesTheTransportButton() {
        for style in ThemeStyle.allCases {
            let colors = OpenfyColors.resolve(style: style, mode: .dark, colorScheme: .dark, selection: nil)
            for size: CGFloat in [52, 54, 60, 72] {
                for (playing, loading) in [(false, false), (true, true), (true, false)] {
                    let button = PlayerTransportButton(
                        size: size, isPlaying: playing, isLoading: loading, action: {}
                    )
                    .environment(\.openfyColors, colors)
                    #if os(macOS)
                    let measured = NSHostingView(rootView: button).fittingSize
                    #else
                    let measured = UIHostingController(rootView: button)
                        .sizeThatFits(in: CGSize(width: 390, height: 844))
                    #endif
                    XCTAssertEqual(measured, CGSize(width: size, height: size),
                                   "\(style), playing=\(playing), loading=\(loading)")
                }
            }
        }
    }

    func testRapidSkipsPersistInOrderAndClearingWins() async throws {
        let suite = "PlaybackReadinessTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PlaybackSessionStore(defaults: defaults)
        let queue = (0..<50).map { i in
            Track(videoId: String(i), title: "Song", artists: ["A"], album: nil, artwork: nil, duration: 50)
        }
        for index in [0, 1, 2, 3, 2] {
            store.enqueue(PlaybackSession(queue: queue, index: index, position: 0))
        }
        let restored = await store.restore()
        XCTAssertEqual(restored?.index, 2)
        store.enqueue(nil)
        let cleared = await store.restore()
        XCTAssertNil(cleared)
    }

    @MainActor
    func testNowPlayingAndAmbientShareCachedCoverWithoutNetwork() async throws {
        let source = "https://lh3.googleusercontent.com/" + UUID().uuidString + "=s128"
        let cover = try XCTUnwrap(PlaybackCover(source))
        let size = CGSize(width: 40, height: 40)
        #if os(macOS)
        let image = try XCTUnwrap(NSImage(data: MacTestHost.png(size)))
        #else
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        #endif
        ArtworkImageCache.shared.insert(image, forKey: source)
        XCTAssertTrue(cover.thumbnail === image)
        XCTAssertNil(cover.cached)
        ArtworkImageCache.shared.insert(image, forKey: ArtworkUrls.large(source))
        let loaded = await cover.load()
        XCTAssertTrue(loaded === image)
        let pixels = await AmbientCover.load(source)
        XCTAssertEqual(pixels, AmbientCover.sample(try XCTUnwrap(image.cgImage)))
        XCTAssertNil(PlaybackCover(""))
    }

    @MainActor
    func testLocalCoverPrefetchSharesFileAndPathKeys() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        #if os(macOS)
        try MacTestHost.png(CGSize(width: 64, height: 64)).write(to: url)
        #else
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        #endif
        let cover = try XCTUnwrap(PlaybackCover(url.path))
        let loaded = await cover.load()
        XCTAssertNotNil(loaded)
        XCTAssertTrue(PlaybackCover(url.absoluteString)?.cached === loaded)
        XCTAssertNil(ArtworkImageCache.shared.image(forKey: "file:" + url.path))
    }
}
