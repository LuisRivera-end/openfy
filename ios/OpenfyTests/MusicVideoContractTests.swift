import XCTest
@testable import Openfy

final class MusicVideoContractTests: XCTestCase {
    func testVideoCardDecodesViewsAndFormatsMetadata() throws {
        let json = """
        {"videos":[{"videoId":"fixtureV001","title":"Mar","artists":[" A ","","B"],
                    "duration":3723.8,"views":" 12 M de vistas "}]}
        """
        let page = try JSONDecoder().decode(VideoPage.self, from: Data(json.utf8))
        let song = try XCTUnwrap(page.videos.first)
        let search = VideoCardMetadata(song, artistShelf: false)
        XCTAssertEqual(search.duration, "1:02:03")
        XCTAssertEqual(search.subtitle, "A, B · 12 M de vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: true).subtitle, "12 M de vistas")
    }

    func testVideoCardsHandleMissingMetadata() {
        for duration: Double? in [nil, 0, -4, .infinity, .nan, .greatestFiniteMagnitude] {
            let song = YouTubeSong(videoId: "fixtureV002", title: "Mar", artists: ["A"], duration: duration)
            let meta = VideoCardMetadata(song, artistShelf: true)
            XCTAssertNil(meta.duration)
            XCTAssertEqual(meta.subtitle, "A")
        }
        let song = YouTubeSong(videoId: "fixtureV003", title: "Mar", artists: [], duration: 210, views: "123 vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: false).subtitle, "123 vistas")
        XCTAssertEqual(VideoCardMetadata(song, artistShelf: false).duration, "3:30")
    }

    private struct Fixture: Decodable {
        struct Constants: Decodable {
            let retries: Int
            let retryDelaysMs: [Int]
            let hideControlsMs, firstFrameTimeoutMs, retryFrameTimeoutMs: Int
            let seekLeadSeconds, lateSwitchSeconds: Double
        }
        struct Mapping: Decodable {
            let name: String
            let position, expected: Double
            let from, to: Double?
        }
        struct Drift: Decodable {
            struct Expected: Decodable {
                let action: String
                let rate, to: Double?
            }
            let audio, video: Double
            let expected: Expected
        }
        struct SelfVideo: Decodable {
            enum CodingKeys: String, CodingKey { case videoType, expected = "self" }
            let videoType: String?
            let expected: Bool
        }
        struct LateSwitch: Decodable {
            enum CodingKeys: String, CodingKey { case position, expected = "switch" }
            let position: Double
            let expected: Bool
        }
        struct Controls: Decodable {
            let overlay, idle, playing, queueOpen, hidden: Bool
        }
        struct Failure: Decodable {
            let name, songVideoId, audibleVideoId: String
            let songDuration, audibleDuration: Double?
            let position: Double
            let expected: MusicVideoSync.Recovery?
        }
        struct Match: Decodable {
            let name: String
            let match, expected: MusicVideoMatch?
            let failed: Set<String>
        }
        struct Queue: Decodable {
            let name, source: String
            let videoType, songVideoId, matchVideoId: String?
            let resolved: Bool
            let failed: Set<String>
            let expected: MusicVideoSync.QueueCard
        }
        let constants: Constants
        let mapPosition: [Mapping]
        let drift: [Drift]
        let selfVideo: [SelfVideo]
        let lateSwitch: [LateSwitch]
        let controlsHidden: [Controls]
        let failureRecovery: [Failure]
        let usableMatch: [Match]
        let queueCard: [Queue]
    }

    func testSharedContract() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "music-video-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
        )
        let fixture = try decoder.decode(Fixture.self, from: Data(contentsOf: url))
        let constants = fixture.constants
        XCTAssertEqual(MusicVideoSync.retries, constants.retries)
        XCTAssertEqual(MusicVideoSync.retryDelaysMs, constants.retryDelaysMs)
        XCTAssertEqual(MusicVideoSync.hideControlsMs, constants.hideControlsMs)
        XCTAssertEqual(MusicVideoSync.seekLeadSeconds, constants.seekLeadSeconds)
        XCTAssertEqual(MusicVideoSync.firstFrameTimeoutMs, constants.firstFrameTimeoutMs)
        XCTAssertEqual(MusicVideoSync.retryFrameTimeoutMs, constants.retryFrameTimeoutMs)
        XCTAssertEqual(MusicVideoSync.lateSwitchSeconds, constants.lateSwitchSeconds)
        for item in fixture.mapPosition {
            XCTAssertEqual(MusicVideoSync.mapPosition(item.position, from: item.from, to: item.to),
                           item.expected, accuracy: 0.000001, item.name)
        }
        for item in fixture.drift {
            let drift = MusicVideoSync.drift(audio: item.audio, video: item.video)
            switch item.expected.action {
            case "none": XCTAssertEqual(drift, .none)
            case "nudge": XCTAssertEqual(drift, .nudge(try XCTUnwrap(item.expected.rate)))
            case "seek": XCTAssertEqual(drift, .seek(try XCTUnwrap(item.expected.to)))
            default: XCTFail("Unexpected drift action")
            }
        }
        for item in fixture.selfVideo {
            XCTAssertEqual(MusicVideoSync.isSelfVideo(item.videoType), item.expected)
        }
        for item in fixture.lateSwitch {
            XCTAssertEqual(MusicVideoSync.shouldLateSwitch(item.position), item.expected)
        }
        for item in fixture.controlsHidden {
            XCTAssertEqual(MusicVideoSync.controlsHidden(overlay: item.overlay, idle: item.idle,
                                                         playing: item.playing, queueOpen: item.queueOpen), item.hidden)
        }
        for item in fixture.failureRecovery {
            let recovery = MusicVideoSync.failureRecovery(
                songVideoId: item.songVideoId, songDuration: item.songDuration,
                audibleVideoId: item.audibleVideoId, audibleDuration: item.audibleDuration, position: item.position
            )
            XCTAssertEqual(recovery, item.expected, item.name)
        }
        for item in fixture.usableMatch {
            XCTAssertEqual(MusicVideoSync.usableMatch(item.match, failed: item.failed), item.expected, item.name)
        }
        for item in fixture.queueCard {
            let card = MusicVideoSync.queueCard(source: item.source, videoType: item.videoType,
                                                songVideoId: item.songVideoId, resolved: item.resolved,
                                                matchVideoId: item.matchVideoId, failed: item.failed)
            XCTAssertEqual(card, item.expected, item.name)
        }
    }

    func testVideoRangeRequiresEveryRequestedByte() throws {
        var buffer = ProviderHTTP.BoundedBuffer(limit: 4)
        for chunk in [Data(), Data([1, 2, 3])] {
            try buffer.append(chunk)
            XCTAssertThrowsError(try buffer.completedVideoRange()) { error in
                XCTAssertEqual(error as? AudioStreamError, .truncated)
            }
        }
        try buffer.append(Data([4]))
        XCTAssertEqual(try buffer.completedVideoRange(), Data([1, 2, 3, 4]))
        XCTAssertThrowsError(try buffer.append(Data([5])))
    }

    func testConstraintsTakePrecedenceOverConsent() {
        for consent in [true, false] {
            XCTAssertEqual(MusicVideoPlayer.access(for: .checking, consent: consent), .checking)
            XCTAssertEqual(MusicVideoPlayer.access(for: .offline, consent: consent), .offline)
            XCTAssertEqual(MusicVideoPlayer.access(for: .constrained, consent: consent), .constrained)
            XCTAssertEqual(MusicVideoPlayer.access(for: .unrestricted, consent: consent), .stream(cellular: false))
        }
        XCTAssertEqual(MusicVideoPlayer.access(for: .cellular, consent: false), .consent)
        XCTAssertEqual(MusicVideoPlayer.access(for: .cellular, consent: true), .stream(cellular: true))
    }

    func testVideoProviderUsesCursorSongQualityAndRenewal() async throws {
        let runtime = ProviderRuntime(sources: {
            ProviderSources(polyfills: "", iosPolyfills: "", bundle: """
            const video = {videoId:'abcdefghijk', title:'Demo', artists:['A'], videoType:'OMV'};
            var openfy = {
              searchVideos: async p => ({videos:[video], nextCursor:p.query + p.cursor}),
              artistVideos: async p => ({videos:[video], nextCursor:p.id + p.cursor}),
              resolveMusicVideo: async p => ({videoId:p.song.videoId, duration:123, kind:'self'}),
              resolveVideo: async p => ({
                url: p.id === 'bad' ? 'https://googlevideo.com.invalid/x' : 'https://rr.googlevideo.com/x',
                mime:'video/mp4; codecs="avc1.4d401e"', bytes:12345, expires:100,
                resource:p.id + ':' + p.quality + ':' + p.renew
              })
            };
            """)
        })
        let catalog = Catalog(runtime: runtime)
        let search = try await catalog.searchVideos("demo", cursor: "-2")
        XCTAssertEqual(search.nextCursor, "demo-2")
        let shelf = try await catalog.artistVideos("artist", cursor: "-3")
        XCTAssertEqual(shelf.nextCursor, "artist-3")
        XCTAssertEqual(search.videos, shelf.videos)
        let song = try XCTUnwrap(search.videos.first)
        let match = try await catalog.resolveMusicVideo(song)
        XCTAssertEqual(match.videoId, song.videoId)
        let cellular = try await catalog.resolveVideo(song.videoId, cellular: true, renew: false)
        XCTAssertEqual(cellular.resource, "abcdefghijk:360:false")
        let wifi = try await catalog.resolveVideo(song.videoId, cellular: false, renew: true)
        XCTAssertEqual(wifi.resource, "abcdefghijk:1080:true")
        do {
            _ = try await catalog.resolveVideo("bad", cellular: false, renew: false)
            XCTFail("Unexpected host accepted")
        } catch ProviderError.invalidResponse {}
    }
}
