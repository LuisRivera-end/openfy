import XCTest
@testable import Openfy

private final class MockLrclibURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Int) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handler: Handler?
    private static var callCount = 0
    private static var recordedRequests: [URLRequest] = []

    static func reset(handler: Handler? = nil) {
        lock.withLock {
            self.handler = handler
            self.callCount = 0
            self.recordedRequests = []
        }
    }

    static var calls: Int {
        lock.withLock { callCount }
    }

    static var requests: [URLRequest] {
        lock.withLock { recordedRequests }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let (currentHandler, index): (Handler?, Int) = Self.lock.withLock {
            Self.callCount += 1
            Self.recordedRequests.append(request)
            return (Self.handler, Self.callCount)
        }
        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try currentHandler(request, index)
            if (300..<400).contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location"),
               let redirectURL = URL(string: location) {
                var redirected = request
                redirected.url = redirectURL
                client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
                // When the delegate refuses the redirect, the task completes only once this protocol finishes;
                // when it follows it, this protocol is cancelled and the call is ignored.
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class AtomicInt64Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64

    init(_ initial: Int64) {
        self.value = initial
    }

    func get() -> Int64 {
        lock.withLock { value }
    }

    func set(_ newValue: Int64) {
        lock.withLock { value = newValue }
    }

    func add(_ delta: Int64) {
        lock.withLock { value += delta }
    }
}

private final class AtomicBoolBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ initial: Bool) {
        self.value = initial
    }

    func get() -> Bool {
        lock.withLock { value }
    }

    func set(_ newValue: Bool) {
        lock.withLock { value = newValue }
    }
}

private final class AtomicInt64ArrayBox: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64] = []

    func append(_ value: Int64) {
        lock.withLock { values.append(value) }
    }

    func snapshot() -> [Int64] {
        lock.withLock { values }
    }
}

final class LyricsRepositoryTests: XCTestCase {
    private let baseQuery = LyricsQuery(
        songId: "youtube:AutoUpgr001",
        videoId: "AutoUpgr001",
        title: "Blinding Lights",
        artists: ["The Weeknd"],
        album: "After Hours",
        durationSeconds: 200,
        localFileURL: nil,
        offlineReady: true
    )

    override func tearDown() {
        MockLrclibURLProtocol.reset()
        super.tearDown()
    }

    private func mockConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLrclibURLProtocol.self]
        return config
    }

    private static func httpResponse(
        for request: URLRequest,
        status: Int,
        body: String = "",
        headers: [String: String] = [:]
    ) -> (HTTPURLResponse, Data) {
        var allHeaders = ["Content-Type": "application/json"]
        for (k, v) in headers { allHeaders[k] = v }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: allHeaders
        )!
        return (response, Data(body.utf8))
    }

    private func contractYaml() throws -> String {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "lyrics-contract", withExtension: "json", subdirectory: "fixtures")
        )
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try XCTUnwrap(root["lyricsfile"] as? [[String: Any]])
        return try XCTUnwrap(items.first?["yaml"] as? String)
    }

    private func jsonStringLiteral(_ value: String) throws -> String {
        let encoded = try JSONEncoder().encode(value)
        return String(decoding: encoded, as: UTF8.self)
    }

    func testValidCacheServesWithoutNetworkCalls() async {
        let clock = AtomicInt64Box(1_000_000)
        let cached = LyricsResult(
            status: .synced,
            source: .lrclib,
            plainText: "Cached line",
            lines: [LyricsLine(time: 1.0, text: "Cached line")],
            fetchedAt: 900_000,
            expiresAt: 900_000 + LyricsRepository.positiveTTLMs,
            format: LyricsResult.format
        )
        let cache = InMemoryLyricsCache(initial: [baseQuery.songId: cached])
        let client = LrclibClient(
            configuration: mockConfiguration(),
            now: { clock.get() },
            sleep: { _ in },
            jitter: { 0.0 }
        )
        let repo = LyricsRepository(
            cache: cache,
            lrclib: client,
            youtubeLyrics: { _ in
                XCTFail("YouTube fallback must not run on valid cache")
                return nil
            },
            isOnline: { false },
            now: { clock.get() }
        )

        let result = await repo.resolve(baseQuery, refresh: false)
        XCTAssertEqual(result, cached)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 0)
    }

    func testResolutionOrderPrefersEmbeddedSyncedThenLrclibThenYouTube() async throws {
        let clock = AtomicInt64Box(1_000_000)
        let yaml = try contractYaml()
        let encodedYaml = try jsonStringLiteral(yaml)

        // 1. Embedded synced lyrics win without calling LRCLIB or YouTube.
        let localURL = URL(fileURLWithPath: "/tmp/test-song.mp3")
        let embeddedQuery = LyricsQuery(
            songId: "local:embedded-1",
            videoId: "vid1",
            title: "Blinding Lights",
            artists: ["The Weeknd"],
            album: "After Hours",
            durationSeconds: 200,
            localFileURL: localURL
        )
        let cache1 = InMemoryLyricsCache()
        let client1 = LrclibClient(configuration: mockConfiguration(), now: { clock.get() }, sleep: { _ in }, jitter: { 0.0 })
        let repo1 = LyricsRepository(
            cache: cache1,
            lrclib: client1,
            youtubeLyrics: { _ in "YouTube text" },
            isOnline: { true },
            embeddedReader: { _ in "[00:02.00]Verso incrustado" },
            now: { clock.get() }
        )
        let embeddedResult = await repo1.resolve(embeddedQuery)
        XCTAssertEqual(embeddedResult.status, .synced)
        XCTAssertEqual(embeddedResult.source, .embedded)
        XCTAssertEqual(embeddedResult.lines.count, 1)
        XCTAssertEqual(embeddedResult.lines[0].text, "Verso incrustado")
        XCTAssertEqual(MockLrclibURLProtocol.calls, 0)

        // 2. LRCLIB word-synced YAML wins and caches at format 4.
        MockLrclibURLProtocol.reset { request, _ in
            if request.url?.path == "/api/get" {
                let body = """
                {"id":390,"trackName":"Blinding Lights","artistName":"The Weeknd","albumName":"After Hours","duration":200,"instrumental":false,"hasWordSync":true,"syncedLyrics":"[00:10.00]Fallback","lyricsfile":\(encodedYaml)}
                """
                return Self.httpResponse(for: request, status: 200, body: body)
            }
            return Self.httpResponse(for: request, status: 200, body: "[]")
        }
        let cache2 = InMemoryLyricsCache()
        let client2 = LrclibClient(configuration: mockConfiguration(), now: { clock.get() }, sleep: { _ in }, jitter: { 0.0 })
        let repo2 = LyricsRepository(
            cache: cache2,
            lrclib: client2,
            youtubeLyrics: { _ in "YouTube text" },
            isOnline: { true },
            now: { clock.get() }
        )
        let lrclibResult = await repo2.resolve(baseQuery, refresh: true)
        XCTAssertEqual(lrclibResult.status, .synced)
        XCTAssertEqual(lrclibResult.source, .lrclib)
        XCTAssertEqual(lrclibResult.format, LyricsResult.format)
        XCTAssertEqual(lrclibResult.lines.first?.words.count, 4)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 1)
        // Verify required headers.
        let sentRequest = try XCTUnwrap(MockLrclibURLProtocol.requests.first)
        XCTAssertEqual(sentRequest.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertTrue(sentRequest.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Openfy/") == true)

        // 3. YouTube is used only as last resort when LRCLIB returns 404 / empty search.
        MockLrclibURLProtocol.reset { request, _ in
            if request.url?.path == "/api/search" {
                return Self.httpResponse(for: request, status: 200, body: "[]")
            }
            return Self.httpResponse(for: request, status: 404, body: "{}")
        }
        let ytCalled = AtomicBoolBox(false)
        let cache3 = InMemoryLyricsCache()
        let client3 = LrclibClient(configuration: mockConfiguration(), now: { clock.get() }, sleep: { _ in }, jitter: { 0.0 })
        let repo3 = LyricsRepository(
            cache: cache3,
            lrclib: client3,
            youtubeLyrics: { videoId in
                XCTAssertEqual(videoId, "AutoUpgr001")
                ytCalled.set(true)
                return "Texto de YouTube"
            },
            isOnline: { true },
            now: { clock.get() }
        )
        let ytResult = await repo3.resolve(baseQuery)
        XCTAssertTrue(ytCalled.get())
        XCTAssertEqual(ytResult.status, .plain)
        XCTAssertEqual(ytResult.source, .youtube)
        XCTAssertEqual(ytResult.plainText, "Texto de YouTube")
        XCTAssertTrue(ytResult.lines.isEmpty)
        let saved = await cache3.load(baseQuery.songId)
        XCTAssertEqual(saved, ytResult)
    }

    func testAbortsWithoutNetworkWhenArtistIsMissingOrUnknown() async {
        let clock = AtomicInt64Box(10_000)
        MockLrclibURLProtocol.reset { request, _ in
            XCTFail("Network should not be contacted for unknown artist")
            return Self.httpResponse(for: request, status: 500)
        }
        let client = LrclibClient(configuration: mockConfiguration(), now: { clock.get() }, sleep: { _ in }, jitter: { 0.0 })
        let repo = LyricsRepository(
            cache: InMemoryLyricsCache(),
            lrclib: client,
            youtubeLyrics: nil,
            isOnline: { true },
            now: { clock.get() }
        )

        let unknownArtistQuery = LyricsQuery(songId: "local:1", title: "Track", artists: ["Artista desconocido"])
        let result1 = await repo.resolve(unknownArtistQuery)
        XCTAssertEqual(result1.status, .notFound)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 0)

        let emptyTitleQuery = LyricsQuery(songId: "local:2", title: "   ", artists: ["Artist"])
        let result2 = await repo.resolve(emptyTitleQuery)
        XCTAssertEqual(result2.status, .notFound)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 0)
    }

    func testOfflinePlainEmbeddedIsEphemeralAndErrorIsNotCached() async {
        let clock = AtomicInt64Box(20_000)
        let cache = InMemoryLyricsCache()
        let client = LrclibClient(configuration: mockConfiguration(), now: { clock.get() }, sleep: { _ in }, jitter: { 0.0 })
        let repo = LyricsRepository(
            cache: cache,
            lrclib: client,
            youtubeLyrics: nil,
            isOnline: { false },
            embeddedReader: { _ in "Letra plana incrustada" },
            now: { clock.get() }
        )

        let localQuery = LyricsQuery(
            songId: "local:plain-offline",
            title: "Song",
            artists: ["Artist"],
            localFileURL: URL(fileURLWithPath: "/tmp/song.mp3")
        )
        let ephemeralResult = await repo.resolve(localQuery)
        XCTAssertEqual(ephemeralResult.status, .plain)
        XCTAssertEqual(ephemeralResult.source, .embedded)
        XCTAssertEqual(ephemeralResult.format, 2)
        let storedLocal = await cache.load(localQuery.songId)
        XCTAssertNil(storedLocal)

        let remoteQuery = LyricsQuery(songId: "youtube:offline-1", videoId: "offline-1", title: "Song", artists: ["Artist"])
        let errorResult = await repo.resolve(remoteQuery)
        XCTAssertEqual(errorResult.status, .error)
        let storedRemote = await cache.load(remoteQuery.songId)
        XCTAssertNil(storedRemote)
    }

    func testRejectsForeignHostAndForeignRedirect() async {
        // Static allowlist checks.
        XCTAssertTrue(LrclibClient.isAllowed(URL(string: "https://lrclib.net/api/get?track_name=a")))
        XCTAssertTrue(LrclibClient.isAllowed(URL(string: "https://lrclib.net/api/search?q=a")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "http://lrclib.net/api/get")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "https://lrclib.net:8443/api/get")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "https://user:pass@lrclib.net/api/get")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "https://lrclib.net/other")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "https://evil.example/api/get")))
        XCTAssertFalse(LrclibClient.isAllowed(URL(string: "https://lrclib.net.evil.example/api/get")))

        // Direct request to a foreign host fails before any network call.
        let foreignClient = LrclibClient(
            configuration: mockConfiguration(),
            getBaseURL: URL(string: "https://evil.example/api/get")!,
            searchBaseURL: URL(string: "https://evil.example/api/search")!,
            sleep: { _ in },
            jitter: { 0.0 }
        )
        do {
            _ = try await foreignClient.get(trackName: "Song", artistName: "Artist")
            XCTFail("Foreign host must be rejected")
        } catch {
            XCTAssertEqual(error as? LrclibError, .hostRejected)
        }
        XCTAssertEqual(MockLrclibURLProtocol.calls, 0)

        // Redirect from lrclib.net to a foreign host is rejected.
        MockLrclibURLProtocol.reset { request, _ in
            Self.httpResponse(
                for: request,
                status: 302,
                body: "",
                headers: ["Location": "https://evil.example/api/get"]
            )
        }
        let redirectClient = LrclibClient(
            configuration: mockConfiguration(),
            sleep: { _ in },
            jitter: { 0.0 }
        )
        do {
            _ = try await redirectClient.get(trackName: "Song", artistName: "Artist")
            XCTFail("Redirect to foreign host must be rejected")
        } catch {
            XCTAssertEqual(error as? LrclibError, .hostRejected)
        }
    }

    func testHonors429CooldownAndCoalescesConcurrentRequests() async {
        let clock = AtomicInt64Box(100_000)
        MockLrclibURLProtocol.reset { request, index in
            if index == 1 {
                return Self.httpResponse(for: request, status: 429, body: "busy", headers: ["Retry-After": "10"])
            }
            if request.url?.path == "/api/search" {
                return Self.httpResponse(for: request, status: 200, body: "[]")
            }
            let body = """
            {"id":390,"trackName":"Blinding Lights","artistName":"The Weeknd","albumName":"After Hours","duration":200,"instrumental":true,"plainLyrics":null,"syncedLyrics":null}
            """
            return Self.httpResponse(for: request, status: 200, body: body)
        }
        let client = LrclibClient(
            configuration: mockConfiguration(),
            now: { clock.get() },
            sleep: { ms in clock.add(ms) },
            jitter: { 0.0 }
        )
        let repo = LyricsRepository(
            cache: InMemoryLyricsCache(),
            lrclib: client,
            youtubeLyrics: nil,
            isOnline: { true },
            now: { clock.get() }
        )

        let failed = await repo.resolve(baseQuery)
        XCTAssertEqual(failed.status, .error)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 1)

        // Inside cooldown window: no second network call.
        clock.add(5_000)
        let blocked = await repo.resolve(baseQuery)
        XCTAssertEqual(blocked.status, .error)
        XCTAssertEqual(MockLrclibURLProtocol.calls, 1)

        // After cooldown: concurrent resolves coalesce.
        clock.add(6_000)
        async let first = repo.resolve(baseQuery)
        async let second = repo.resolve(baseQuery)
        let (r1, r2) = await (first, second)
        XCTAssertEqual(r1.status, .instrumental)
        XCTAssertEqual(r2, r1)
    }

    func testFlacVorbisCommentReaderExtractsLyrics() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-lyrics-test-\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        func le32(_ value: UInt32) -> [UInt8] {
            [
                UInt8(value & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 24) & 0xFF),
            ]
        }

        let vendor = Array("Openfy".utf8)
        let comment = Array("LYRICS=[00:01.00]Hola FLAC".utf8)
        var block = Data()
        block.append(contentsOf: le32(UInt32(vendor.count)))
        block.append(contentsOf: vendor)
        block.append(contentsOf: le32(1))
        block.append(contentsOf: le32(UInt32(comment.count)))
        block.append(contentsOf: comment)

        var fileData = Data("fLaC".utf8)
        // Last metadata block flag (0x80) | VORBIS_COMMENT type (4) = 0x84.
        fileData.append(0x84)
        fileData.append(UInt8((block.count >> 16) & 0xFF))
        fileData.append(UInt8((block.count >> 8) & 0xFF))
        fileData.append(UInt8(block.count & 0xFF))
        fileData.append(block)
        try fileData.write(to: tempURL)

        let extracted = EmbeddedLyrics.readFlac(from: tempURL)
        XCTAssertEqual(extracted, "[00:01.00]Hola FLAC")
        let lines = LrcParser.parse(try XCTUnwrap(extracted))
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "Hola FLAC")
    }

    func testRequestGateReservesSpacingAcrossConcurrentCalls() async throws {
        let clock = AtomicInt64Box(50_000)
        let sleeps = AtomicInt64ArrayBox()
        let firstEntered = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)

        MockLrclibURLProtocol.reset { request, index in
            if index == 1 {
                firstEntered.signal()
                _ = releaseFirst.wait(timeout: .now() + 2)
            }
            let body = """
            {"id":\(index),"trackName":"Track","artistName":"Artist","albumName":"","duration":180,"instrumental":true,"plainLyrics":null,"syncedLyrics":null}
            """
            return Self.httpResponse(for: request, status: 200, body: body)
        }

        let client = LrclibClient(
            configuration: mockConfiguration(),
            now: { clock.get() },
            sleep: { ms in
                sleeps.append(ms)
                await Task.yield()
            },
            jitter: { 0.0 }
        )

        let firstTask = Task {
            try await client.get(trackName: "Track 1", artistName: "Artist")
        }
        defer { releaseFirst.signal() }

        let entered = await Task.detached {
            firstEntered.wait(timeout: .now() + 2) == .success
        }.value
        XCTAssertTrue(entered)

        async let second = client.get(trackName: "Track 2", artistName: "Artist")
        async let third = client.get(trackName: "Track 3", artistName: "Artist")
        let (r2, r3) = try await (second, third)
        releaseFirst.signal()
        let r1 = try await firstTask.value

        XCTAssertNotNil(r1)
        XCTAssertNotNil(r2)
        XCTAssertNotNil(r3)
        XCTAssertEqual(sleeps.snapshot().sorted(), [LrclibClient.minSpacingMs, LrclibClient.minSpacingMs * 2])
    }

    func testCancellingSoleWaiterCancelsInFlightTaskWithoutCachingOrError() async {
        let clock = AtomicInt64Box(100_000)
        let cache = InMemoryLyricsCache()
        let started = DispatchSemaphore(value: 0)

        MockLrclibURLProtocol.reset { request, _ in
            Self.httpResponse(for: request, status: 404, body: "{}")
        }
        let client = LrclibClient(
            configuration: mockConfiguration(),
            now: { clock.get() },
            sleep: { _ in },
            jitter: { 0.0 }
        )
        let repo = LyricsRepository(
            cache: cache,
            lrclib: client,
            youtubeLyrics: { _ in
                started.signal()
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return "Should not complete"
            },
            isOnline: { true },
            now: { clock.get() }
        )

        let query = LyricsQuery(songId: "youtube:cancel-1", videoId: "cancel-1", title: "Song", artists: ["Artist"])
        let task = Task {
            await repo.resolve(query)
        }
        let didStart = await Task.detached {
            started.wait(timeout: .now() + 2) == .success
        }.value
        XCTAssertTrue(didStart)

        task.cancel()
        let result = await task.value
        XCTAssertNotEqual(result.status, .error)
        let cached = await cache.load(query.songId)
        XCTAssertNil(cached)
    }

    func testRefreshCoalescesConcurrentRequestsForSameSongId() async {
        let clock = AtomicInt64Box(100_000)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let ytCalls = AtomicInt64Box(0)

        MockLrclibURLProtocol.reset { request, _ in
            Self.httpResponse(for: request, status: 404, body: "{}")
        }
        let client = LrclibClient(
            configuration: mockConfiguration(),
            now: { clock.get() },
            sleep: { _ in },
            jitter: { 0.0 }
        )
        let repo = LyricsRepository(
            cache: InMemoryLyricsCache(),
            lrclib: client,
            youtubeLyrics: { _ in
                ytCalls.add(1)
                if ytCalls.get() == 1 {
                    started.signal()
                    _ = await Task.detached {
                        release.wait(timeout: .now() + 2)
                    }.value
                }
                return "Letra compartida"
            },
            isOnline: { true },
            now: { clock.get() }
        )

        let query = LyricsQuery(songId: "youtube:dedup-refresh", videoId: "dedup-refresh", title: "Song", artists: ["Artist"])
        let firstTask = Task { await repo.resolve(query, refresh: true) }
        defer { release.signal() }

        let didStart = await Task.detached {
            started.wait(timeout: .now() + 2) == .success
        }.value
        XCTAssertTrue(didStart)

        let secondTask = Task { await repo.resolve(query, refresh: true) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        release.signal()

        let r1 = await firstTask.value
        let r2 = await secondTask.value
        XCTAssertEqual(r1.plainText, "Letra compartida")
        XCTAssertEqual(r2, r1)
        XCTAssertEqual(ytCalls.get(), 1)
    }

    func testNetworkReachabilityPostsOnOfflineToOnlineTransition() {
        let center = NotificationCenter()
        let reachability = NetworkReachability(notificationCenter: center)
        XCTAssertTrue(reachability.isOnline)

        let expectation = expectation(description: "openfyNetworkBecameOnline posted on main")
        let token = center.addObserver(
            forName: .openfyNetworkBecameOnline,
            object: reachability,
            queue: nil
        ) { _ in
            XCTAssertTrue(Thread.isMainThread)
            expectation.fulfill()
        }
        defer { center.removeObserver(token) }

        reachability.handleStatusUpdate(isOnline: true)
        reachability.handleStatusUpdate(isOnline: false)
        XCTAssertFalse(reachability.isOnline)

        reachability.handleStatusUpdate(isOnline: true)
        XCTAssertTrue(reachability.isOnline)

        wait(for: [expectation], timeout: 2.0)
    }
}
