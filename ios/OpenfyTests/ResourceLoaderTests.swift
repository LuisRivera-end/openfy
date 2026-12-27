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

    private actor VideoServer {
        var ranges: [Range<Int64>] = []
        var renewals = 0
        var requests = 0
        let failure: AudioStreamError?
        let changed: Bool

        init(failure: AudioStreamError? = nil, changed: Bool = false) {
            self.failure = failure
            self.changed = changed
        }

        func resolve(_ renew: Bool) -> ResolvedAudio {
            if renew { renewals += 1 }
            return ResolvedAudio(url: "https://fixture.googlevideo.com/video", mime: "video/mp4",
                                 bytes: 65536, expires: 0, resource: renew && changed ? "different" : "same")
        }

        func fetch(_ range: Range<Int64>) throws -> Data {
            ranges.append(range)
            requests += 1
            if let failure { throw failure }
            let n = requests <= 2 ? 7 : range.count
            return Data((0..<n).map { UInt8(truncatingIfNeeded: Int(range.lowerBound) + $0) })
        }
    }

    private func videoStream(_ server: VideoServer) -> YouTubeAudioStream {
        YouTubeAudioStream(videoId: "abcdefghijk", resolve: { _, renew in await server.resolve(renew) },
                           fetch: { _, range in try await server.fetch(range) })
    }

    func testVideoResumesAfterTwoShortBodiesWithoutReplayingBytes() async throws {
        let server = VideoServer()
        var received = Data()
        try await videoStream(server).read(from: 10, length: 32, playback: true) { received.append($0) }
        XCTAssertEqual(received, Data((10..<42).map { UInt8($0) }))
        let ranges = await server.ranges
        let renewals = await server.renewals
        XCTAssertEqual(ranges, [10..<42, 17..<42, 24..<42])
        XCTAssertEqual(renewals, 1)
    }

    func testProgressiveVideoDeliversEachChunkAndResumesFromTheMissingByte() async throws {
        let server = VideoServer()
        let stream = YouTubeAudioStream(videoId: "abcdefghijk", resolve: { _, renew in await server.resolve(renew) },
            videoChunks: { _, range in
                AsyncThrowingStream { continuation in
                    if range == 10..<18 {
                        continuation.yield(Data([10, 11]))
                        continuation.yield(Data([12]))
                        continuation.finish(throwing: URLError(.networkConnectionLost))
                    } else {
                        XCTAssertEqual(range, 13..<18)
                        continuation.yield(Data([13, 14, 15, 16, 17]))
                        continuation.finish()
                    }
                }
            })
        var chunks: [Data] = []
        try await stream.read(from: 10, length: 8, playback: true) { chunks.append($0) }
        XCTAssertEqual(chunks, [Data([10, 11]), Data([12]), Data([13, 14, 15, 16, 17])])
    }

    func testProgressiveVideoRejectsAnOversizedPacket() async throws {
        let server = VideoServer()
        let stream = YouTubeAudioStream(videoId: "abcdefghijk", resolve: { _, renew in await server.resolve(renew) },
            videoChunks: { _, _ in
                AsyncThrowingStream { continuation in
                    continuation.yield(Data([1, 2, 3, 4]))
                    continuation.finish()
                }
            })
        do {
            try await stream.read(from: 1, length: 3) { _ in XCTFail("Oversized packet reached the player") }
            XCTFail("Unexpected success")
        } catch ProviderHTTPError.tooLarge {}
    }

    func testVideoHeaderProbeReusesValidatedPrefix() async throws {
        let server = VideoServer()
        let stream = videoStream(server)
        var received = Data()
        try await stream.read(from: 0, length: 2, playback: true) { received.append($0) }
        try await stream.read(from: 0, length: 4, playback: true) { received.append($0) }
        let ranges = await server.ranges
        XCTAssertEqual(ranges, [0..<32768, 7..<32768, 14..<32768])
        XCTAssertEqual(received, Data([0, 1, 0, 1, 2, 3]))
    }

    func testVideoBoundsRetriesAndRejectsChangedOrDeniedResources() async throws {
        for (status, changed, count) in [(503, false, 5), (403, false, 2), (403, true, 1), (429, false, 1)] {
            let server = VideoServer(failure: .badStatus(status), changed: changed)
            do {
                try await videoStream(server).read(from: 0, length: 100) { _ in XCTFail("Unexpected data") }
                XCTFail("Invalid video accepted")
            } catch let error as AudioStreamError {
                XCTAssertEqual(error, changed ? .formatChanged : (status == 429 ? .rateLimited : .badStatus(status)))
            }
            let requests = await server.requests
            let renewals = await server.renewals
            XCTAssertEqual(requests, count)
            XCTAssertEqual(renewals, status == 429 ? 0 : 1)
        }
    }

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

    func testConcurrentForbiddenRangesShareOneRenewalAndKeepTheirOffsets() async throws {
        let server = FakeServer(bytes: 128)
        let audio = YouTubeAudioStream(videoId: "abcdefghijk", resolve: { id, renew in
            if renew { try await Task.sleep(for: .milliseconds(40)) }
            return server.resolve(id, renew)
        }, fetch: { url, range in
            let data = try server.fetch(url, range)
            if url.absoluteString == server.audio.url {
                for _ in 0..<200 {
                    if server.lock.withLock({ server.ranges.count >= 2 }) { break }
                    try await Task.sleep(for: .milliseconds(1))
                }
                throw AudioStreamError.badStatus(403)
            }
            return data
        })
        async let first: Void = audio.read(from: 0, length: 64) { _ in }
        async let second: Void = audio.read(from: 64, length: 64) { _ in }
        _ = try await (first, second)
        XCTAssertEqual(server.resolves, [false, true])
        XCTAssertEqual(server.ranges.map(\.lowerBound).sorted(), [0, 0, 64, 64])
        XCTAssertEqual(server.ranges.map(\.count), [64, 64, 64, 64])
    }

    func testDenialStopsAutomaticRequestsButNewPlaybackCanRecover() async throws {
        let id = "abcdefghijk"
        for (code, expected) in [("HUMAN_CHECK", AudioStreamError.verificationRequired),
                                 ("LOGIN_REQUIRED", .loginRequired)] {
            let server = FakeServer(bytes: 128)
            let loader = YouTubeResourceLoader { key in
                YouTubeAudioStream(videoId: key, resolve: { key, renew in
                    let result = server.resolve(key, renew)
                    if server.lock.withLock({ server.resolves.count == 1 }) {
                        throw ProviderError.provider(code: code, message: "redacted", statusCode: 422)
                    }
                    return result
                }, fetch: { url, range in try server.fetch(url, range) })
            }
            let old = loader.stream(for: id)
            for _ in 0..<2 {
                do {
                    _ = try await old.open()
                    XCTFail("Denied stream opened")
                } catch { XCTAssertEqual(error as? AudioStreamError, expected) }
            }
            XCTAssertEqual(server.resolves, [false])
            XCTAssertEqual(loader.accessFailure(for: id), expected)
            loader.beginPlayback(for: id)
            let fresh = loader.stream(for: id)
            _ = try await fresh.open()
            XCTAssertNil(loader.accessFailure(for: id))
            XCTAssertEqual(old.accessFailure, expected)
            XCTAssertEqual(server.resolves, [false, false])
            loader.beginPlayback(for: id)
            XCTAssertTrue(loader.stream(for: id) === fresh)
        }
    }

    func testAudioRateLimitNeverRenewsTheURL() async throws {
        let server = FakeServer(bytes: 128)
        let audio = YouTubeAudioStream(videoId: "abcdefghijk",
            resolve: { id, renew in server.resolve(id, renew) },
            fetch: { _, _ in throw AudioStreamError.badStatus(429) })
        do {
            try await audio.read(from: 0, length: 64) { _ in XCTFail("Unexpected data") }
            XCTFail("Expected a rate limit")
        } catch { XCTAssertEqual(error as? AudioStreamError, .rateLimited) }
        XCTAssertEqual(server.resolves, [false])
        XCTAssertEqual(audio.accessFailure, .rateLimited)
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

    func testPlaybackReusesProbeWithoutChangingBytesOrReadingPastTheEnd() async throws {
        let server = FakeServer(bytes: 40000)
        let trace = AudioStartupTrace()
        let audio = YouTubeAudioStream(videoId: "abcdefghijk", trace: trace,
            resolve: { id, renew in server.resolve(id, renew) },
            fetch: { url, range in
                _ = try server.fetch(url, range)
                return Data(range.map { UInt8(truncatingIfNeeded: $0) })
            })
        var probe = Data()
        var song = Data()
        try await audio.read(from: 0, length: 2, playback: true) { probe.append($0) }
        try await audio.read(from: 2, length: 50000, playback: true) { song.append($0) }
        XCTAssertEqual(probe, Data([0, 1]))
        XCTAssertEqual(song, Data((2..<40000).map { UInt8(truncatingIfNeeded: $0) }))
        XCTAssertEqual(server.ranges, [0..<32768, 32768..<40000])
        XCTAssertTrue(trace.summary().contains("2+32766B"))
        XCTAssertTrue(trace.summary().contains("memoria"))
        XCTAssertFalse(trace.summary().contains("googlevideo"))
    }

    func testPlaybackOverlapsRequestedPartsButDeliversInOrder() async throws {
        let unit = mib
        let server = FakeServer(bytes: 5 * unit)
        let trace = AudioStartupTrace()
        let audio = YouTubeAudioStream(videoId: "abcdefghijk", trace: trace,
            resolve: { id, renew in server.resolve(id, renew) },
            fetch: { url, range in
                if range.lowerBound == unit {
                    // Let the following request finish first, even on a serial executor.
                    for _ in 0..<200 {
                        if server.lock.withLock({ server.ranges.contains { $0.lowerBound == 2 * unit } }) { break }
                        try await Task.sleep(nanoseconds: 1_000_000)
                    }
                }
                return try server.fetch(url, range)
            })
        var order: [UInt8] = []
        try await audio.read(from: 0, length: 3 * unit + 10, playback: true) { order.append($0.first!) }
        XCTAssertEqual(order, [0, 1, 2, 3])
        XCTAssertEqual(server.ranges.map(\.lowerBound), [0, 2 * unit, unit, 3 * unit])
        XCTAssertEqual(server.ranges.last?.upperBound, 3 * unit + 10)
        XCTAssertEqual(trace.summary().components(separatedBy: "entrega=").count, 5)
    }

    func testOverlapped403RetriesOnlyMissingBytesAndReportsRecovery() async throws {
        let unit = mib
        let server = FakeServer(bytes: 3 * unit)
        let trace = AudioStartupTrace()
        let audio = YouTubeAudioStream(videoId: "abcdefghijk", trace: trace,
            resolve: { id, renew in server.resolve(id, renew) },
            fetch: { url, range in
                let part = try server.fetch(url, range)
                if range.lowerBound == 2 * unit && url.absoluteString == server.audio.url {
                    throw AudioStreamError.badStatus(403)
                }
                return part
            })
        var order: [UInt8] = []
        try await audio.read(from: 0, length: 3 * unit, playback: true) { order.append($0.first!) }
        XCTAssertEqual(order, [0, 1, 2])
        XCTAssertEqual(server.resolves, [false, true])
        XCTAssertEqual(server.ranges.count, 4)
        XCTAssertEqual(server.ranges.last, (2 * unit)..<(3 * unit))
        let report = trace.summary()
        XCTAssertTrue(report.contains("renovaciones=1 HTTP=403"))
        XCTAssertTrue(report.contains("OK recuperación="))
        XCTAssertFalse(report.contains("recuperación=—"))
    }

    func testCancellationDuringDeliveryDoesNotRenewOrDeliverNextPart() async throws {
        let server = FakeServer(bytes: mib * 3)
        let audio = stream(server)
        var received = 0
        do {
            try await audio.read(from: 0, length: mib * 3, playback: true) { _ in
                received += 1
                if received == 2 { throw CancellationError() }
            }
            XCTFail("expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(server.resolves, [false])
        XCTAssertEqual(received, 2)
    }

    func testCustomSchemeURLCarriesTheVideoID() throws {
        XCTAssertNil(YouTubeResourceLoader.checkedURL(for: "invalid/path"))
        XCTAssertNil(YouTubeResourceLoader.checkedURL(for: ""))
        let url = try XCTUnwrap(YouTubeResourceLoader.checkedURL(for: "abc_DEF-123"))
        XCTAssertEqual(url, YouTubeResourceLoader.url(for: "abc_DEF-123"))
        XCTAssertEqual(url.scheme, "openfy-yt")
        XCTAssertEqual(url.host, "abc_DEF-123")
    }
}
