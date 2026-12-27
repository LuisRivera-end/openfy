import XCTest
@testable import Openfy

// MARK: - In-Memory Store

private actor InMemorySyncStore: SyncStore {
    var storedLink: SyncLink?
    var operations: [SyncOperation] = []
    var acknowledgedOps: [SyncAcknowledgement] = []
    var appliedChanges: [SyncChange] = []
    var isTelemetryEnabled = false
    var sessions: [ListeningSessionWire] = []
    var acknowledgedSessions: [SyncTelemetryAccepted] = []
    var remoteSessions: [ListeningSessionWire] = []
    var purgeRemoteCount = 0
    var resetSentCount = 0
    var listeningId: String?

    init(link: SyncLink? = nil) {
        self.storedLink = link
    }

    func setOperations(_ ops: [SyncOperation]) {
        operations = ops
    }

    func setSessions(_ list: [ListeningSessionWire]) {
        sessions = list
    }

    func setTelemetryEnabled(_ enabled: Bool) {
        isTelemetryEnabled = enabled
    }

    func link() async -> SyncLink? {
        storedLink
    }

    func saveLink(_ link: SyncLink?) async {
        storedLink = link
    }

    func pendingOperations(limit: Int) async -> [SyncOperation] {
        Array(operations.prefix(limit))
    }

    func acknowledge(_ acks: [SyncAcknowledgement], sentOperations: [SyncOperation]) async {
        let sentIds = Set(sentOperations.map(\.operationId))
        let validAcks = acks.filter { sentIds.contains($0.operationId) }
        acknowledgedOps.append(contentsOf: validAcks)
        let ackIds = Set(validAcks.map(\.operationId))
        operations.removeAll { ackIds.contains($0.operationId) }
    }

    func apply(_ changes: [SyncChange]) async {
        appliedChanges.append(contentsOf: changes)
    }

    func telemetryEnabled() async -> Bool {
        isTelemetryEnabled
    }

    func pendingSessions(limit: Int) async -> [ListeningSessionWire] {
        Array(sessions.prefix(limit))
    }

    func applyRemoteSessions(_ sessions: [ListeningSessionWire]) async {
        remoteSessions.append(contentsOf: sessions)
    }

    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted]) async {
        acknowledgedSessions.append(contentsOf: accepted)
        let acceptedIds = Set(accepted.map(\.id))
        sessions.removeAll { acceptedIds.contains($0.id) }
    }

    func listeningDeviceId() async -> String? {
        listeningId
    }

    func purgeRemoteSessions() async {
        purgeRemoteCount += 1
        remoteSessions.removeAll()
    }

    func resetSentSessions() async {
        resetSentCount += 1
    }
}

// MARK: - Mock URLProtocol

private final class MockSyncURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Data?, Int) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handler: Handler?
    private static var callCount = 0
    private static var recordedRequests: [(request: URLRequest, body: Data?)] = []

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

    static var requests: [(request: URLRequest, body: Data?)] {
        lock.withLock { recordedRequests }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = readBody(from: request)
        let (currentHandler, index): (Handler?, Int) = Self.lock.withLock {
            Self.callCount += 1
            Self.recordedRequests.append((request, body))
            return (Self.handler, Self.callCount)
        }
        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try currentHandler(request, body, index)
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

    private func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}

// MARK: - Tests

final class SyncClientTests: XCTestCase {
    private let validPin = "l+bikX5CVfuXi2cxnp1zlRjZMiFfxXexF18KBu7zGjk="
    private let otherValidPin = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    private let serviceId = "6f1c2b0e-5d4a-4c3b-9a8e-1f2d3c4b5a69"
    private let deviceId = "11111111-2222-4333-8444-555555555555"
    private let bearerToken = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG"

    override func tearDown() {
        MockSyncURLProtocol.reset()
        super.tearDown()
    }

    private func makeSessionFactory(
        simulatedPin: String? = nil
    ) -> SyncClient.SessionFactory {
        { expectedPin, requestTimeout, resourceTimeout in
            let pinned = PinnedSession(
                expectedPin: expectedPin,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout,
                protocolClasses: [MockSyncURLProtocol.self]
            )
            if let simulatedPin {
                _ = pinned.delegate.evaluatePin(simulatedPin)
            }
            return pinned
        }
    }

    private func sampleSong(videoId: String = "dQw4w9WgXcQ") -> YouTubeSong {
        YouTubeSong(
            videoId: videoId,
            title: "Never Gonna Give You Up",
            artists: ["Rick Astley"],
            album: "Whenever You Need Somebody",
            artwork: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg",
            duration: 213
        )
    }

    private static func httpResponse(url: URL, statusCode: Int = 200) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
    }

    func testExchangeLoopsWhileHasMoreAndAppliesAcksAndChanges() async throws {
        let initialLink = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken,
            cursor: 0,
            telemetryCursor: 0,
            syncLibrary: true,
            syncTelemetry: false,
            preferencesUpdatedAt: 100
        )
        let store = InMemorySyncStore(link: initialLink)
        let pendingOp = SyncOperation(
            operationId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
            sequence: 1,
            kind: .favorite,
            entityId: "youtube:dQw4w9WgXcQ",
            baseRevision: 0,
            payload: .favorite(SyncFavoritePayload(song: sampleSong(), favorite: true))
        )
        await store.setOperations([pendingOp])

        let remoteSong1 = sampleSong(videoId: "abc12345678")
        let remoteSong2 = sampleSong(videoId: "xyz98765432")
        let expectedBearer = bearerToken

        MockSyncURLProtocol.reset { request, body, callIndex in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(expectedBearer)")
            XCTAssertEqual(request.url?.path, SyncProtocol.exchangePath)
            let decodedReq = try JSONDecoder().decode(SyncExchangeRequest.self, from: try XCTUnwrap(body))

            if callIndex == 1 {
                XCTAssertEqual(decodedReq.cursor, 0)
                XCTAssertEqual(decodedReq.operations.count, 1)
                XCTAssertNil(decodedReq.sessions)

                let response = SyncExchangeResponse(
                    acknowledgements: [
                        SyncAcknowledgement(operationId: pendingOp.operationId, entityId: pendingOp.entityId, revision: 1)
                    ],
                    changes: [
                        SyncChange(
                            cursor: 1,
                            kind: .favorite,
                            entityId: "youtube:\(remoteSong1.videoId)",
                            revision: 1,
                            deleted: false,
                            payload: .favorite(SyncFavoritePayload(song: remoteSong1, favorite: true))
                        )
                    ],
                    cursor: 1,
                    hasMore: true,
                    preferences: SyncPreferences(syncLibrary: true, syncTelemetry: false, telemetryConfirmedAt: 0, preferencesUpdatedAt: 100),
                    telemetry: nil
                )
                return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(response))
            } else {
                XCTAssertEqual(decodedReq.cursor, 1)
                XCTAssertEqual(decodedReq.operations.count, 0)

                let response = SyncExchangeResponse(
                    acknowledgements: [],
                    changes: [
                        SyncChange(
                            cursor: 2,
                            kind: .favorite,
                            entityId: "youtube:\(remoteSong2.videoId)",
                            revision: 1,
                            deleted: false,
                            payload: .favorite(SyncFavoritePayload(song: remoteSong2, favorite: true))
                        )
                    ],
                    cursor: 2,
                    hasMore: false,
                    preferences: SyncPreferences(syncLibrary: true, syncTelemetry: false, telemetryConfirmedAt: 0, preferencesUpdatedAt: 100),
                    telemetry: nil
                )
                return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(response))
            }
        }

        let client = SyncClient(store: store, deviceName: "iPhone de prueba", sessionFactory: makeSessionFactory())
        let result = try await client.syncNow()

        XCTAssertEqual(result.rounds, 2)
        XCTAssertEqual(result.acknowledgedOperations, 1)
        XCTAssertEqual(result.appliedChanges, 2)
        XCTAssertEqual(result.link.cursor, 2)

        let remainingOps = await store.pendingOperations(limit: 10)
        XCTAssertTrue(remainingOps.isEmpty)
        let acked = await store.acknowledgedOps
        XCTAssertEqual(acked.map(\.operationId), [pendingOp.operationId])
        let applied = await store.appliedChanges
        XCTAssertEqual(applied.map(\.entityId), ["youtube:abc12345678", "youtube:xyz98765432"])
        let savedLink = await store.link()
        XCTAssertEqual(savedLink?.cursor, 2)
    }

    func testExchangeRejectsPinMismatch() async {
        let initialLink = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken,
            cursor: 5,
            telemetryCursor: 0,
            syncLibrary: true,
            syncTelemetry: false,
            preferencesUpdatedAt: 100
        )
        let store = InMemorySyncStore(link: initialLink)

        // Simulate the delegate rejecting a mismatched server pin during TLS handshake.
        let mismatchPin = otherValidPin
        let factory: SyncClient.SessionFactory = { expectedPin, requestTimeout, resourceTimeout in
            let pinned = PinnedSession(
                expectedPin: expectedPin,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout,
                protocolClasses: [MockSyncURLProtocol.self]
            )
            MockSyncURLProtocol.reset { _, _, _ in
                XCTAssertFalse(pinned.delegate.evaluatePin(mismatchPin))
                throw URLError(.cancelled)
            }
            return pinned
        }

        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: factory)
        do {
            _ = try await client.syncNow()
            XCTFail("Expected pinMismatch error")
        } catch let error as SyncClientError {
            XCTAssertEqual(error, .pinMismatch)
            XCTAssertEqual(error.errorDescription, "La identidad del PC cambió; vuelve a vincularlo.")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Saved link must remain intact after a rejected handshake.
        let saved = await store.link()
        XCTAssertEqual(saved?.cursor, 5)
        XCTAssertEqual(saved?.pin, validPin)
    }

    func testPairQrTriesEveryIpUntilOneResponds() async throws {
        let store = InMemorySyncStore()
        let payload = PairingPayload(
            v: 1,
            id: serviceId,
            name: "PC-SALA",
            ips: ["192.168.1.20", "10.0.0.5"],
            port: 37421,
            pin: validPin,
            code: "ABCDEFGH"
        )

        let expectedToken = bearerToken
        let expectedServiceId = serviceId

        MockSyncURLProtocol.reset { request, body, _ in
            if request.url?.host == "192.168.1.20" {
                throw URLError(.cannotConnectToHost)
            }
            let req = try JSONDecoder().decode(SyncPairRequest.self, from: try XCTUnwrap(body))
            XCTAssertEqual(req.code, "ABCDEFGH")
            XCTAssertEqual(req.name, "iPhone")
            XCTAssertTrue(LanSyncValidation.isValidUuid(req.deviceId))

            let res = SyncPairResponse(
                token: expectedToken,
                deviceId: req.deviceId,
                protocolVersion: 1,
                serviceId: expectedServiceId,
                name: "PC-SALA"
            )
            return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(res))
        }

        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())
        let link = try await client.pair(payload: payload)

        XCTAssertEqual(MockSyncURLProtocol.calls, 2)
        XCTAssertEqual(link.host, "10.0.0.5")
        XCTAssertEqual(link.port, 37421)
        XCTAssertEqual(link.pin, validPin)
        XCTAssertEqual(link.serviceId, serviceId)
        XCTAssertEqual(link.token, bearerToken)
        XCTAssertTrue(link.syncLibrary)
        XCTAssertFalse(link.syncTelemetry)
        let saved = await store.link()
        XCTAssertEqual(saved, link)
    }

    func testPairQrInvalidCodeStopsImmediately() async {
        let store = InMemorySyncStore()
        let payload = PairingPayload(
            v: 1,
            id: serviceId,
            name: "PC-SALA",
            ips: ["192.168.1.20", "10.0.0.5"],
            port: 37421,
            pin: validPin,
            code: "ABCDEFGH"
        )

        MockSyncURLProtocol.reset { request, _, _ in
            let body = Data("{\"message\":\"Código inválido\"}".utf8)
            return (Self.httpResponse(url: request.url!, statusCode: 400), body)
        }

        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())
        do {
            _ = try await client.pair(payload: payload)
            XCTFail("Expected codeInvalid")
        } catch let error as SyncClientError {
            XCTAssertEqual(error, .codeInvalid)
            XCTAssertEqual(error.errorDescription, "El código no es válido o ya caducó.")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(MockSyncURLProtocol.calls, 1)
    }

    func testPairTofuCapturesObservedPin() async throws {
        let store = InMemorySyncStore()
        let tofuPin = validPin

        let expectedToken = bearerToken
        let expectedServiceId = serviceId

        MockSyncURLProtocol.reset { request, body, _ in
            let req = try JSONDecoder().decode(SyncPairRequest.self, from: try XCTUnwrap(body))
            XCTAssertEqual(req.code, "ABCDEFGH")
            let res = SyncPairResponse(
                token: expectedToken,
                deviceId: req.deviceId,
                protocolVersion: 1,
                serviceId: expectedServiceId,
                name: "PC-OFICINA"
            )
            return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(res))
        }

        let client = SyncClient(
            store: store,
            deviceName: "iPhone",
            sessionFactory: makeSessionFactory(simulatedPin: tofuPin)
        )
        let link = try await client.pair(host: "192.168.1.44", port: 37421, code: "abcd-efgh")
        XCTAssertEqual(link.pin, tofuPin)
        XCTAssertEqual(link.host, "192.168.1.44")
        XCTAssertEqual(link.name, "PC-OFICINA")
    }

    /// Streamed requests get the server trust at task level: without this method the pin is never checked.
    func testPinIsAlsoCheckedForStreamedRequests() {
        let selector = #selector(URLSessionTaskDelegate.urlSession(_:task:didReceive:completionHandler:))
        XCTAssertTrue(PinnedSessionDelegate(expectedPin: validPin).responds(to: selector))
    }

    func testPinnedSessionDelegatePinnedAndTofuBehavior() {
        // Pinned mode
        let pinned = PinnedSessionDelegate(expectedPin: validPin)
        XCTAssertTrue(pinned.evaluatePin(validPin))
        XCTAssertEqual(pinned.observedPin, validPin)
        XCTAssertFalse(pinned.didDetectPinMismatch)

        XCTAssertFalse(pinned.evaluatePin(otherValidPin))
        XCTAssertTrue(pinned.didDetectPinMismatch)
        XCTAssertEqual(pinned.mismatch, PinMismatch(expectedPin: validPin, actualPin: otherValidPin))

        pinned.resetVerificationState()
        XCTAssertFalse(pinned.didDetectPinMismatch)

        // TOFU mode
        let tofu = PinnedSessionDelegate(expectedPin: nil)
        XCTAssertNil(tofu.observedPin)
        XCTAssertFalse(tofu.evaluatePin("not-a-pin"))
        XCTAssertTrue(tofu.evaluatePin(validPin))
        XCTAssertEqual(tofu.observedPin, validPin)
        XCTAssertTrue(tofu.evaluatePin(validPin))
        XCTAssertFalse(tofu.evaluatePin(otherValidPin))
        XCTAssertTrue(tofu.didDetectPinMismatch)
    }

    func testWireModelsAndTelemetryCapAt100Sessions() async throws {
        let link = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken,
            cursor: 0,
            telemetryCursor: 0,
            syncLibrary: true,
            syncTelemetry: true,
            preferencesUpdatedAt: 100
        )
        let store = InMemorySyncStore(link: link)
        await store.setTelemetryEnabled(true)

        let song = sampleSong()
        let pending = (0..<120).map { index in
            ListeningSessionWire(
                id: String(format: "00000000-0000-4000-8000-%012d", index),
                deviceId: deviceId,
                sequence: 1,
                entry: .youtube(song),
                startedAt: 1_700_000_000_000,
                updatedAt: 1_700_000_200_000,
                durationMs: 213_000,
                listenedMs: 200_000,
                days: ["2026-12-07": 200_000],
                qualifiedAt: 1_700_000_195_000,
                context: .song
            )
        }
        await store.setSessions(pending)

        MockSyncURLProtocol.reset { request, body, callIndex in
            let decoded = try JSONDecoder().decode(SyncExchangeRequest.self, from: try XCTUnwrap(body))
            let sentSessions = try XCTUnwrap(decoded.sessions)
            XCTAssertLessThanOrEqual(sentSessions.count, SyncProtocol.maxSessionsPerExchange)
            if callIndex == 1 {
                XCTAssertEqual(sentSessions.count, 100)
            } else {
                XCTAssertEqual(sentSessions.count, 20)
            }

            let accepted = sentSessions.map { SyncTelemetryAccepted(id: $0.id, sequence: $0.sequence) }
            let response = SyncExchangeResponse(
                acknowledgements: [],
                changes: [],
                cursor: 0,
                hasMore: false,
                preferences: nil,
                telemetry: SyncTelemetryExchange(
                    accepted: accepted,
                    sessions: [],
                    cursor: Int64(callIndex),
                    hasMore: false
                )
            )
            return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(response))
        }

        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())
        let result = try await client.syncNow()

        XCTAssertEqual(result.rounds, 2)
        XCTAssertEqual(result.acknowledgedSessions, 120)
        XCTAssertEqual(result.link.telemetryCursor, 2)

        // Verify deletePlaylist encodes empty `{}` payload and deleted SyncChange decodes null payload.
        let deleteOp = SyncOperation(
            operationId: "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff",
            sequence: 2,
            kind: .deletePlaylist,
            entityId: "cccccccc-dddd-4eee-8fff-000000000000",
            baseRevision: 1,
            payload: .deletePlaylist
        )
        let opData = try JSONEncoder().encode(deleteOp)
        let decodedOp = try JSONDecoder().decode(SyncOperation.self, from: opData)
        XCTAssertEqual(decodedOp, deleteOp)

        let deletedChangeJson = Data("""
        {"cursor":3,"kind":"playlist","entityId":"cccccccc-dddd-4eee-8fff-000000000000","revision":2,"deleted":true,"payload":null}
        """.utf8)
        let decodedChange = try JSONDecoder().decode(SyncChange.self, from: deletedChangeJson)
        XCTAssertTrue(decodedChange.deleted)
        XCTAssertNil(decodedChange.payload)
    }

    func testUnlinkClearsLinkAndPurgesRemoteSessions() async {
        let link = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken
        )
        let store = InMemorySyncStore(link: link)
        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())

        await client.unlink()

        let current = await store.link()
        XCTAssertNil(current)
        let purges = await store.purgeRemoteCount
        XCTAssertEqual(purges, 1)
    }

    func testUpdateEndpointIfPinnedRejectsWrongPinAndAcceptsMatchingPin() async {
        let link = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken
        )
        let store = InMemorySyncStore(link: link)
        let movedPC = DiscoveredPC(
            serviceName: "Openfy PC-SALA",
            serviceId: serviceId,
            name: "PC-SALA",
            host: "192.168.1.99",
            port: 40000
        )

        // Wrong pin must be rejected without changing host/port.
        let wrongPin = otherValidPin
        let rejectingFactory: SyncClient.SessionFactory = { expectedPin, requestTimeout, resourceTimeout in
            let pinned = PinnedSession(
                expectedPin: expectedPin,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout,
                protocolClasses: [MockSyncURLProtocol.self]
            )
            MockSyncURLProtocol.reset { _, _, _ in
                XCTAssertFalse(pinned.delegate.evaluatePin(wrongPin))
                throw URLError(.cancelled)
            }
            return pinned
        }
        let rejectingClient = SyncClient(store: store, deviceName: "iPhone", sessionFactory: rejectingFactory)
        let rejected = await rejectingClient.updateEndpointIfPinned(movedPC)
        XCTAssertFalse(rejected)
        let unchanged = await store.link()
        XCTAssertEqual(unchanged?.host, "192.168.1.20")
        XCTAssertEqual(unchanged?.port, 37421)

        // Matching pin must be accepted and persisted.
        MockSyncURLProtocol.reset { request, _, _ in
            (Self.httpResponse(url: request.url!, statusCode: 404), Data())
        }
        let acceptingClient = SyncClient(
            store: store,
            deviceName: "iPhone",
            sessionFactory: makeSessionFactory(simulatedPin: validPin)
        )
        let accepted = await acceptingClient.updateEndpointIfPinned(movedPC)
        XCTAssertTrue(accepted)
        let updated = await store.link()
        XCTAssertEqual(updated?.host, "192.168.1.99")
        XCTAssertEqual(updated?.port, 40000)
    }

    func testPairQrPreservesLastServerErrorInsteadOfUnreachable() async {
        let store = InMemorySyncStore()
        let payload = PairingPayload(
            v: 1,
            id: serviceId,
            name: "PC-SALA",
            ips: ["192.168.1.20", "10.0.0.5"],
            port: 37421,
            pin: validPin,
            code: "ABCDEFGH"
        )

        MockSyncURLProtocol.reset { request, _, _ in
            if request.url?.host == "192.168.1.20" {
                let body = Data("{\"error\":\"Espera un minuto antes de volver a intentarlo.\"}".utf8)
                return (Self.httpResponse(url: request.url!, statusCode: 429), body)
            }
            throw URLError(.cannotConnectToHost)
        }

        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())
        do {
            _ = try await client.pair(payload: payload)
            XCTFail("Expected 429 serverError")
        } catch let error as SyncClientError {
            XCTAssertEqual(
                error,
                .serverError(statusCode: 429, message: "Espera un minuto antes de volver a intentarlo.")
            )
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testUnlinkDuringInFlightExchangeDoesNotResurrectLink() async throws {
        let initialLink = SyncLink(
            serviceId: serviceId,
            pin: validPin,
            host: "192.168.1.20",
            port: 37421,
            name: "PC-SALA",
            deviceId: deviceId,
            token: bearerToken,
            cursor: 0,
            telemetryCursor: 0,
            syncLibrary: true,
            syncTelemetry: false,
            preferencesUpdatedAt: 100
        )
        let store = InMemorySyncStore(link: initialLink)
        let client = SyncClient(store: store, deviceName: "iPhone", sessionFactory: makeSessionFactory())

        let requestStarted = DispatchSemaphore(value: 0)
        let allowResponse = DispatchSemaphore(value: 0)

        MockSyncURLProtocol.reset { request, _, _ in
            requestStarted.signal()
            _ = allowResponse.wait(timeout: .now() + 5)
            let response = SyncExchangeResponse(
                acknowledgements: [],
                changes: [],
                cursor: 7,
                hasMore: false,
                preferences: nil,
                telemetry: nil
            )
            return (Self.httpResponse(url: request.url!), try JSONEncoder().encode(response))
        }

        let syncTask = Task {
            try? await client.syncNow()
        }
        let started = await Task.detached {
            requestStarted.wait(timeout: .now() + 5) == .success
        }.value
        XCTAssertTrue(started)
        await client.unlink()
        allowResponse.signal()
        _ = await syncTask.value

        let savedLink = await store.link()
        XCTAssertNil(savedLink)
    }
}

extension SyncClientTests {
    @MainActor
    func testTwoServicesMakeIndependentRequestsAndDoNotShareCursors() async throws {
        let db = try LibraryDatabase.inMemory()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LibraryRepository(database: db, filesRoot: root)
        let pc = LinkTestTokens(), mac = LinkTestTokens()
        let store = SQLiteSyncStore(database: db, library: library, tokenFactory: { $0 == "pc" ? pc : mac })
        let client = SyncClient(store: store, deviceName: "Phone", sessionFactory: makeSessionFactory())
        for id in ["pc", "mac"] {
            await store.saveLink(SyncLink(serviceId: id, kind: id == "pc" ? .pc : .mac, pin: validPin,
                                          host: id == "pc" ? "192.168.1.2" : "192.168.1.3", port: 37421,
                                          name: id, deviceId: UUID().uuidString, token: bearerToken))
        }
        MockSyncURLProtocol.reset { request, _, _ in
            let url = try XCTUnwrap(request.url)
            if url.host == "192.168.1.2" { throw URLError(.notConnectedToInternet) }
            let response = SyncExchangeResponse(acknowledgements: [], changes: [], cursor: 12,
                                                hasMore: false, preferences: nil, telemetry: nil)
            return (Self.httpResponse(url: url), try JSONEncoder().encode(response))
        }
        async let offline = client.syncNow(for: "pc")
        async let online = client.syncNow(for: "mac")
        let completed = try await online
        XCTAssertEqual(completed.link.cursor, 12)
        do { _ = try await offline; XCTFail("Offline peer succeeded") } catch {}
        let saved = await store.link("pc")
        XCTAssertEqual(saved?.cursor, 0)
        XCTAssertEqual(MockSyncURLProtocol.calls, 2)
    }

    func testStalledCursorAndUnsolicitedAcknowledgementAreRejected() async throws {
        let link = SyncLink(serviceId: serviceId, pin: validPin, host: "192.168.1.5", port: 37421,
                            name: "PC", deviceId: deviceId, token: bearerToken)
        let store = InMemorySyncStore(link: link)
        let client = SyncClient(store: store, deviceName: "Phone", sessionFactory: makeSessionFactory())
        for stalled in [true, false] {
            MockSyncURLProtocol.reset { request, _, _ in
                let ack = SyncAcknowledgement(operationId: UUID().uuidString, entityId: "other", revision: 1)
                let result = SyncExchangeResponse(acknowledgements: stalled ? [] : [ack], changes: [],
                                                  cursor: stalled ? 0 : 1, hasMore: stalled, preferences: nil, telemetry: nil)
                return (Self.httpResponse(url: try XCTUnwrap(request.url)), try JSONEncoder().encode(result))
            }
            do { _ = try await client.syncNow(); XCTFail("Invalid batch was applied") }
            catch { XCTAssertEqual(error as? SyncClientError, .conflict) }
            XCTAssertEqual(MockSyncURLProtocol.calls, 1)
            let saved = await store.link()
            XCTAssertEqual(saved, link)
        }
    }

    func testOverlappingRequestsShareOneExchange() async throws {
        let link = SyncLink(serviceId: serviceId, pin: validPin, host: "192.168.1.5", port: 37421,
                            name: "PC", deviceId: deviceId, token: bearerToken)
        let client = SyncClient(store: InMemorySyncStore(link: link), deviceName: "Phone",
                                sessionFactory: makeSessionFactory())
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        MockSyncURLProtocol.reset { request, _, _ in
            started.signal()
            _ = release.wait(timeout: .now() + 5)
            let result = SyncExchangeResponse(acknowledgements: [], changes: [], cursor: 1,
                                              hasMore: false, preferences: nil, telemetry: nil)
            return (Self.httpResponse(url: try XCTUnwrap(request.url)), try JSONEncoder().encode(result))
        }
        let id = serviceId
        let first = Task { try await client.syncNow(for: id) }
        let ready = await Task.detached { started.wait(timeout: .now() + 5) == .success }.value
        XCTAssertTrue(ready)
        let unblock = Task {
            try? await Task.sleep(for: .milliseconds(100))
            release.signal()
        }
        let second = try await client.syncNow(for: id)
        await unblock.value
        let result = try await first.value
        XCTAssertEqual(result.link, second.link)
        XCTAssertEqual(MockSyncURLProtocol.calls, 1)
    }
}
