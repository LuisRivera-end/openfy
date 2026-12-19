import XCTest
@testable import Openfy

final class MotionArtTests: XCTestCase {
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
