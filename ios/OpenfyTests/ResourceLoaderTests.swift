import XCTest
@testable import Openfy

/// YouTubeAudioStream against a fake resolver and a fake GoogleVideo server.
final class ResourceLoaderTests: XCTestCase {
    private final class FakeServer: @unchecked Sendable {
        let lock = NSLock()
        var ranges: [Range<Int64>] = []
        var urls: [String] = []
        var resolves: [Bool] = []
        var failures: Int
        var replacement: ResolvedAudio?
        let audio: ResolvedAudio

        init(bytes: Int64, failures: Int = 0) {
            audio = ResolvedAudio(url: "https://rr1.googlevideo.com/videoplayback?v=1", mime: "audio/mp4; codecs=\"mp4a.40.2\"",
                                  bytes: bytes, expires: 0, resource: "abcdefghijk:140:1:\(bytes):audio/mp4")
            self.failures = failures
        }

        func resolve(_ id: String, _ renew: Bool) -> ResolvedAudio {
            lock.withLock {
                resolves.append(renew)
                if renew {
                    return replacement ?? ResolvedAudio(url: "https://rr2.googlevideo.com/videoplayback?v=2", mime: audio.mime,
                                                        bytes: audio.bytes, expires: 0, resource: audio.resource)
                }
                return audio
            }
        }

        func fetch(_ url: URL, _ range: Range<Int64>) throws -> Data {
            try lock.withLock {
                ranges.append(range)
                urls.append(url.absoluteString)
                if failures > 0 {
                    failures -= 1
                    throw URLError(.timedOut)
                }
                return Data(repeating: UInt8(truncatingIfNeeded: range.lowerBound >> 20), count: range.count)
            }
        }
    }

    private func stream(_ server: FakeServer) -> YouTubeAudioStream {
        YouTubeAudioStream(videoId: "abcdefghijk",
                           resolve: { id, renew in server.resolve(id, renew) },
                           fetch: { url, range in try server.fetch(url, range) })
    }

    private let mib: Int64 = 1 << 20

    func testReadsInPartsOfAtMostOneMiB() async throws {
        let total = mib * 5 / 2
        let server = FakeServer(bytes: total)
        var delivered = 0
        try await stream(server).read(from: 0, length: total) { delivered += $0.count }
        XCTAssertEqual(delivered, Int(total))
        XCTAssertEqual(server.ranges, [0..<mib, mib..<(2 * mib), (2 * mib)..<total])
        XCTAssertEqual(server.resolves, [false])
    }

    func testSeekStartsAtTheRequestedByteAndStopsAtTheEnd() async throws {
        let total = mib * 3
        let server = FakeServer(bytes: total)
        let audio = stream(server)
        try await audio.read(from: mib * 3 / 2, length: mib) { _ in }
        try await audio.read(from: total - 10, length: 100) { _ in }
        XCTAssertEqual(server.ranges, [(mib * 3 / 2)..<(mib * 5 / 2), (total - 10)..<total])
        XCTAssertEqual(server.resolves, [false], "the stream is resolved once and reused")
    }

    func testPositionsOutsideTheAudioFail() async {
        let audio = stream(FakeServer(bytes: 100))
        do {
            try await audio.read(from: 100, length: 1) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AudioStreamError, .positionOutside)
        }
    }

    func testAFailedPartRenewsOnceAndRetriesTheSameByte() async throws {
        let server = FakeServer(bytes: mib * 2, failures: 1)
        try await stream(server).read(from: mib, length: mib) { _ in }
        XCTAssertEqual(server.resolves, [false, true])
        XCTAssertEqual(server.ranges, [mib..<(2 * mib), mib..<(2 * mib)])
        XCTAssertEqual(server.urls.last, "https://rr2.googlevideo.com/videoplayback?v=2")
    }

    func testASecondFailureAfterRenewalIsFinal() async {
        let server = FakeServer(bytes: mib, failures: 5)
        do {
            try await stream(server).read(from: 0, length: mib) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
        XCTAssertEqual(server.resolves, [false, true], "only one renewal")
    }

    func testRenewalRejectsAChangedFormat() async {
        let server = FakeServer(bytes: mib, failures: 1)
        server.replacement = ResolvedAudio(url: "https://rr2.googlevideo.com/x", mime: server.audio.mime, bytes: mib + 1, expires: 0, resource: server.audio.resource)
        await assertFormatChanged(server)
    }

    func testRenewalRejectsAChangedResource() async {
        let server = FakeServer(bytes: mib, failures: 1)
        server.replacement = ResolvedAudio(url: "https://rr2.googlevideo.com/x", mime: server.audio.mime, bytes: mib, expires: 0, resource: "abcdefghijk:140:2:\(mib):audio/mp4")
        await assertFormatChanged(server)
    }

    func testRenewalRejectsAnUnidentifiedResource() async {
        let server = FakeServer(bytes: mib, failures: 1)
        server.replacement = ResolvedAudio(url: "https://rr2.googlevideo.com/x", mime: server.audio.mime, bytes: mib, expires: 0, resource: nil)
        await assertFormatChanged(server)
    }

    private func assertFormatChanged(_ server: FakeServer, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await stream(server).read(from: 0, length: mib) { _ in }
            XCTFail("expected an error", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? AudioStreamError, .formatChanged, file: file, line: line)
            XCTAssertEqual(error.localizedDescription, "Audio format changed; restart playback", file: file, line: line)
        }
    }

    func testTruncatedPartsCountAsFailures() async throws {
        let server = FakeServer(bytes: mib)
        let audio = YouTubeAudioStream(videoId: "abcdefghijk",
                                       resolve: { id, renew in server.resolve(id, renew) },
                                       fetch: { url, range in
                                           let data = try server.fetch(url, range)
                                           return server.lock.withLock { server.ranges.count } == 1 ? data.prefix(10) : data
                                       })
        try await audio.read(from: 0, length: mib) { _ in }
        XCTAssertEqual(server.resolves, [false, true])
    }

    func testCustomSchemeURLCarriesTheVideoID() {
        let url = YouTubeResourceLoader.url(for: "abc_DEF-123")
        XCTAssertEqual(url.scheme, "openfy-yt")
        XCTAssertEqual(url.host, "abc_DEF-123")
    }
}
