import AVFoundation
import MediaPlayer
#if os(iOS)
import UIKit
#endif
import XCTest
@testable import Openfy

final class MotionArtTests: XCTestCase {
    func testTallCatalogAndPlaylistOnlySelectPortraitArtwork() throws {
        let json = """
        {"name":"Album","editorialVideo":{"motionDetailSquare":{"video":"square"},
        "motionTallVideo3x4":{"video":"portrait"}}}
        """
        let attributes = try JSONDecoder().decode(AppleMotion.Catalog.Attributes.self, from: Data(json.utf8))
        XCTAssertEqual(attributes.albumVideo(.tall), "portrait")
        XCTAssertEqual(attributes.albumVideo(.square), "square")
        let url = try MotionPlaylist.appleURL("https://mvod.itunes.apple.com/master.m3u8")
        let master = """
        #EXT-X-STREAM-INF:BANDWIDTH=2200000,CODECS="avc1.640028",RESOLUTION=664x886
        rounded.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=9900000,CODECS="avc1.640028",RESOLUTION=1080x1440,FRAME-RATE=30.000
        portrait.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3200000,CODECS="avc1.640028",RESOLUTION=1080x1440,FRAME-RATE=120
        fast.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="avc1.640028",RESOLUTION=1080x1080
        square.m3u8
        """
        XCTAssertEqual(try MotionPlaylist.variant(master, base: url, artist: false, format: .tall).lastPathComponent, "portrait.m3u8")
        XCTAssertEqual(try MotionPlaylist.variant(master, base: url, artist: false).lastPathComponent, "square.m3u8")
        XCTAssertThrowsError(try MotionPlaylist.variant(master.replacingOccurrences(of: "1080x1440", with: "1080x1080"),
                                                         base: url, artist: false, format: .tall))
    }

    #if os(iOS)
    @MainActor
    func testLockScreenUsesSupportedArtworkAndRespectsPreference() throws {
        guard #available(iOS 26.0, macOS 26, *) else { throw XCTSkip("Requires MediaPlayer on iOS 26") }
        let track = Track(videoId: "one", title: "Song", artists: ["A", "B"], album: "Album", artwork: nil, duration: 10)
        let tall = MPNowPlayingInfoProperty3x4AnimatedArtwork
        let square = MPNowPlayingInfoProperty1x1AnimatedArtwork
        let request = try XCTUnwrap(NowPlayingMotion.selection(track: track, enabled: true, supported: [square, tall]))
        XCTAssertEqual(request, MotionRequest(artist: "A", album: "Album", format: .tall))
        XCTAssertNotEqual(request.cacheKey, MotionRequest(artist: "A", album: "Album").cacheKey)
        XCTAssertEqual(NowPlayingMotion.selection(track: track, enabled: true, supported: [square])?.format, .square)
        XCTAssertNil(NowPlayingMotion.selection(track: track, enabled: false, supported: [tall]))
        XCTAssertNil(NowPlayingMotion.selection(track: track, enabled: true, supported: []))
        let missing = Track(videoId: "two", title: "Song", artists: ["A"], album: nil, artwork: nil, duration: 10)
        XCTAssertNil(NowPlayingMotion.selection(track: missing, enabled: true, supported: [tall]))
        let local = Track(videoId: "local", title: "Local", artists: [], album: nil, artwork: "/cover.jpg", duration: 10)
        XCTAssertEqual(NowPlayingMotion.selection(track: local, enabled: true, supported: [tall])?.format, .tall)
        XCTAssertNil(NowPlayingMotion.selection(track: local, enabled: true, supported: [tall], ambient: false))
        let source = NowPlayingMotion(request: request, library: nil)
        XCTAssertNotNil(source.artwork())
    }

    @MainActor
    func testAmbientLoopMovesOnlyBehindTheStaticCoverAndReusesItsFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let provider = Provider()
        let store = MotionArtStore(root: root, provider: provider)
        let request = MotionRequest(artist: "A", album: "Missing", format: .tall)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96)).image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 48, y: 0, width: 48, height: 96))
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 48, width: 48, height: 48))
        }
        let source = NowPlayingMotion(request: request, library: nil, store: store, coverSource: "local.jpg") { image.cgImage }
        let started = ContinuousClock.now
        let preview = await source.preview()
        let previewed = started.duration(to: .now)
        XCTAssertEqual(preview?.size, CGSize(width: 900, height: 1200))
        let beforeVideo = await provider.calls
        XCTAssertEqual(beforeVideo, 0)
        let asset = await source.asset(wifi: true)
        let process = ProcessInfo.processInfo
        let report = await store.lastReport ?? "no encode, lowPower=\(process.isLowPowerModeEnabled) thermal=\(process.thermalState.rawValue)"
        // Also kept in the result bundle when the test only runs out of time.
        print("Ambient loop: preview=\(previewed) asset=\(started.duration(to: .now)) \(report)")
        let url = try XCTUnwrap(asset?.url, report)
        XCTAssertEqual(asset?.preview.size, CGSize(width: 900, height: 1200))
        XCTAssertTrue(url.lastPathComponent.hasPrefix("ambient-v2-"))
        let movie = AVURLAsset(url: url)
        let duration = try await movie.load(.duration)
        XCTAssertEqual(duration.seconds, 8, accuracy: 0.1)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        let videos = try await movie.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: movie)
        let samples = AVAssetReaderTrackOutput(track: try XCTUnwrap(videos.first), outputSettings: nil)
        reader.add(samples)
        XCTAssertTrue(reader.startReading())
        var encodedFrames = 0
        while let sample = samples.copyNextSampleBuffer() { encodedFrames += CMSampleBufferGetNumSamples(sample) }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(encodedFrames, 120)
        let generator = AVAssetImageGenerator(asset: movie)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (first, _) = try await generator.image(at: .zero)
        let (middle, _) = try await generator.image(at: CMTime(value: 4, timescale: 1))
        func difference(in rect: CGRect) throws -> Double {
            let a = try XCTUnwrap(AmbientCover.sample(try XCTUnwrap(first.cropping(to: rect))))
            let b = try XCTUnwrap(AmbientCover.sample(try XCTUnwrap(middle.cropping(to: rect))))
            let sum = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            return Double(sum) / Double(a.count)
        }
        XCTAssertGreaterThan(try difference(in: CGRect(x: 0, y: 0, width: 900, height: 150)), 4)
        XCTAssertLessThan(try difference(in: CGRect(x: 150, y: 300, width: 600, height: 600)), 2)
        let initial = try XCTUnwrap(AmbientCover.sample(try XCTUnwrap(preview?.cgImage)))
        let encoded = try XCTUnwrap(AmbientCover.sample(first))
        let error = zip(initial, encoded).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        XCTAssertLessThan(Double(error) / Double(initial.count), 8)
        source.cancel()
        let cancelled = await source.preview()
        XCTAssertNil(cancelled)
        let before = try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        let offline = NowPlayingMotion(request: request, library: nil, store: store, coverSource: "local.jpg") { image.cgImage }
        let reused = await offline.asset(wifi: false)
        XCTAssertEqual(reused?.url, url)
        XCTAssertEqual(try url.resourceValues(forKeys: [.creationDateKey]).creationDate, before)
        let calls = await provider.calls
        XCTAssertEqual(calls, 1)
        print("Ambient loop: checked=\(started.duration(to: .now))")
    }

    @MainActor
    func testLockScreenReadsPortraitFrameOfflineAndCancelsOldAlbum() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let request = MotionRequest(artist: "A", album: "One", format: .tall)
        let url = root.appendingPathComponent(request.cacheKey + ".mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 192, AVVideoHeightKey: 256
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 192, kCVPixelBufferHeightKey as String: 256
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(frame)), 255, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        XCTAssertTrue(adaptor.append(frame, withPresentationTime: .zero))
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)

        let provider = Provider()
        let store = MotionArtStore(root: root, limit: 4, provider: provider)
        let source = NowPlayingMotion(request: request, library: nil, store: store)
        let asset = await source.asset(wifi: false)
        XCTAssertEqual(asset?.url, url)
        XCTAssertEqual(asset?.preview.size, CGSize(width: 192, height: 256))
        let calls = await provider.calls
        XCTAssertEqual(calls, 0)
        _ = await store.resolve(MotionRequest(artist: "A", album: "Two"), wifi: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        source.cancel()
        let cancelled = await source.asset(wifi: true)
        XCTAssertNil(cancelled)
    }

    #endif

    private actor Provider: MotionProvider {
        private(set) var calls = 0

        func video(for request: MotionRequest) async throws -> Data? {
            calls += 1
            if request.album == "Failure" { throw MotionFailure.unavailable }
            if request.album == "Missing" { return nil }
            return Data(repeating: 1, count: 4)
        }
    }

    func testMatchingAndArtistDisambiguationKeys() {
        let request = MotionRequest(artist: "Beyoncé", album: "Lemonade")
        XCTAssertTrue(request.matches(artist: "BEYONCE & Guest", album: "Lemonade - EP"))
        XCTAssertFalse(request.matches(artist: "Beyoncé", album: "Lemonade (Deluxe)"))
        XCTAssertFalse(request.matches(artist: "Other", album: "Lemonade"))
        XCTAssertNotEqual(MotionRequest.key("?"), MotionRequest.key("!"))
        XCTAssertFalse(MotionRequest(artist: "Name", album: nil).valid)
        let artist = MotionRequest(artist: "Name", album: nil, artistAlbums: ["One - Single", "Two"])
        XCTAssertEqual(artist.cacheKey, MotionRequest(artist: "Name", album: nil, artistAlbums: ["Two", "One"]).cacheKey)
        XCTAssertNotEqual(artist.cacheKey, MotionRequest(artist: "Name", album: nil, artistAlbums: ["Other"]).cacheKey)
    }

    func testRenditionsAndRanges() throws {
        let host = try MotionPlaylist.appleURL("https://mvod.itunes.apple.com/assets/master.m3u8")
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f",RESOLUTION=768x768
        small.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5031816,CODECS="avc1.640020",RESOLUTION=1080x1080
        medium.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=7057861,CODECS="avc1.640020",RESOLUTION=1080x1080
        high.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="avc1.640020",RESOLUTION=1920x1200
        wide.m3u8
        """
        XCTAssertEqual(try MotionPlaylist.variant(master, base: host, artist: false).lastPathComponent, "medium.m3u8")
        XCTAssertEqual(try MotionPlaylist.variant(master, base: host, artist: true).lastPathComponent, "wide.m3u8")
        let playlist = """
        #EXTM3U
        #EXT-X-MAP:URI="clip.mp4",BYTERANGE="4@0"
        #EXT-X-BYTERANGE:6@4
        clip.mp4
        #EXT-X-BYTERANGE:5
        clip.mp4
        """
        let parts = try MotionPlaylist.parts(playlist, base: host)
        XCTAssertEqual(parts, [.init(url: try MotionPlaylist.appleURL("clip.mp4", base: host), range: 0..<15)])
    }

    func testRejectsUnexpectedHostsEncryptionAndMalformedRanges() throws {
        let base = try MotionPlaylist.appleURL("https://mvod.itunes.apple.com/playlist.m3u8")
        for source in ["http://apple.com/a", "https://apple.com.evil.test/a", "https://user@apple.com/a",
                       "https://apple.com:8443/a", "//example.com/media"] {
            XCTAssertThrowsError(try MotionPlaylist.appleURL(source, base: base))
        }
        for text in ["#EXT-X-KEY:METHOD=SAMPLE-AES\nfile", "#EXT-X-BYTERANGE:4\nfile",
                     "#EXT-X-BYTERANGE:67108865@0\nfile", "#EXT-X-BYTERANGE:2@9223372036854775807\nfile"] {
            XCTAssertThrowsError(try MotionPlaylist.parts(text, base: base))
        }
        XCTAssertThrowsError(try MotionPlaylist.variant(
            "#EXT-X-STREAM-INF:BANDWIDTH=1,CODECS=\"hvc1.2\",RESOLUTION=360x360\nx", base: base, artist: false))
    }

    func testResponseRejectsOversizedBodiesAndIncorrectRanges() throws {
        let url = try XCTUnwrap(URL(string: "https://mvod.itunes.apple.com/clip.mp4"))
        func response(_ range: String?, length: String = "4") throws -> HTTPURLResponse {
            var headers = ["Content-Length": length]
            headers["Content-Range"] = range
            return try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: headers))
        }
        var partial = MotionResponse(limit: 4, range: 4..<8)
        try partial.validate(response("bytes 4-7/8"))
        XCTAssertThrowsError(try partial.validate(response("bytes 4-7/8", length: "5")))
        XCTAssertThrowsError(try partial.validate(response("bytes 0-3/8")))
        XCTAssertThrowsError(try partial.validate(response("bytes 4-7/6")))
        XCTAssertThrowsError(try partial.validate(response(nil)))
        try partial.append(Data([1, 2]))
        XCTAssertThrowsError(try partial.finish())
        try partial.append(Data([3, 4]))
        XCTAssertEqual(try partial.finish(), Data([1, 2, 3, 4]))

        var unknown = MotionResponse(limit: 3, range: nil)
        try unknown.append(Data([1, 2]))
        XCTAssertThrowsError(try unknown.append(Data([3, 4])))
        XCTAssertEqual(unknown.data.count, 2)
    }

    func testSparseAlbumReferencesPreserveOtherArtistAlbums() throws {
        let json = """
        {"data":[{"id":"42","type":"artists","attributes":{"name":"Artist"},
          "relationships":{"albums":{"data":[{"id":"1"},{"attributes":{}},{"attributes":{"name":"Album"}}]}}}]}
        """
        let catalog = try JSONDecoder().decode(AppleMotion.Catalog.self, from: Data(json.utf8))
        let albums = try XCTUnwrap(catalog.data?.first?.relationships?.albums?.data)
        XCTAssertEqual(albums.compactMap { $0.attributes?.name }, ["Album"])
    }

    func testCacheEvictsOldStreamsButKeepsDownloadsAndReusesOffline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = Provider()
        let store = MotionArtStore(root: directory, limit: 4, provider: provider)
        let download = MotionRequest(artist: "A", album: "Downloaded")
        let first = MotionRequest(artist: "A", album: "First")
        let second = MotionRequest(artist: "A", album: "Second")
        let protected = await store.resolve(download, wifi: true, isDownloaded: true)
        let saved = SongRecord(id: "local", title: "Song", artist: "A", album: "Downloaded", offlineReady: true)
        let old = await store.resolve(first, wifi: true, songs: [saved])
        let url = try XCTUnwrap(old)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -120)], ofItemAtPath: url.path)
        let latest = await store.resolve(second, wifi: true, songs: [saved])
        let offline = await store.resolve(download, wifi: false)
        let evicted = await store.resolve(first, wifi: false)
        XCTAssertNotNil(protected)
        XCTAssertNotNil(latest)
        XCTAssertEqual(offline, protected)
        XCTAssertNil(evicted)
        let calls = await provider.calls
        XCTAssertEqual(calls, 3)

        // Once removed from the library, the former download competes for space again.
        let former = try XCTUnwrap(protected)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -120)], ofItemAtPath: former.path)
        let third = await store.resolve(MotionRequest(artist: "A", album: "Third"), wifi: true)
        XCTAssertNotNil(third)
        XCTAssertFalse(FileManager.default.fileExists(atPath: former.path))
    }

    func testDisabledNetworkFailureAndMissingVideoLeaveStaticImage() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let provider = Provider()
        let store = MotionArtStore(root: directory, provider: provider)
        let offline = await store.resolve(MotionRequest(artist: "A", album: "Offline"), wifi: false)
        XCTAssertNil(offline)
        for name in ["Failure", "Missing", "Failure", "Missing"] {
            let result = await store.resolve(MotionRequest(artist: "A", album: name), wifi: true)
            XCTAssertNil(result)
        }
        let calls = await provider.calls
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
