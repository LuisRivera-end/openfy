import Foundation
import XCTest
@testable import Openfy

/// Each test uses its own identity, ephemeral library, files directory and pinned client.
struct MacLinkHarness {
    let database: LibraryDatabase
    let root: URL
    let identity: LinkIdentity
    let pairing: PairingService
    let events = LinkConnections()
    let inbox: FileInbox
    let server: LinkServer
    let store: SQLiteSyncHubStore
    let client: PinnedSession

    init() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = base
        do {
            let database = try LibraryDatabase.inMemory()
            self.database = database
            let library = await MainActor.run { LibraryRepository(database: database, filesRoot: base) }
            identity = try LinkIdentity.load(root: base)
            client = PinnedSession(expectedPin: identity.pin)
            store = SQLiteSyncHubStore(database: database, library: library)
            pairing = PairingService(store: store) { _ in }
            inbox = FileInbox(root: base, database: database, library: library, free: { _ in Int64.max })
            server = LinkServer(routes: SyncRoutes(store: store, pairing: pairing, files: .init(inbox: inbox),
                events: events, update: {}, connected: { _ in }, received: { _,_,_ in }, disconnected: { _ in }))
            await pairing.configure(identity, name: "Mac")
        } catch {
            try? FileManager.default.removeItem(at: base)
            throw error
        }
    }

    func close() async {
        client.invalidate()
        await pairing.stop()
        await server.stop()
        await inbox.close()
        try? FileManager.default.removeItem(at: root)
    }

    func request(_ path: String, port: Int, body: Data? = nil, token: String? = nil,
                 method: String = "POST", headers: [String: String] = [:]) async throws -> (Int, Data) {
        let url = try XCTUnwrap(URL(string: "https://127.0.0.1:\(port)" + path))
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if let body { request.setValue(String(body.count), forHTTPHeaderField: "Content-Length") }
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await client.session.data(for: request)
        return (try XCTUnwrap(response as? HTTPURLResponse).statusCode, data)
    }

    func pair(port: Int, id: String = UUID().uuidString) async throws -> SyncPairResponse {
        let offer = try await pairing.offer(ips: ["192.168.1.1"], port: port)
        let body = SyncPairRequest(code: PairingCode.format(offer.code), deviceId: id, name: "Openfy")
        let result = try await request(SyncProtocol.pairPath, port: port, body: JSONEncoder().encode(body))
        XCTAssertEqual(result.0, 200)
        let response = try JSONDecoder().decode(SyncPairResponse.self, from: result.1)
        XCTAssertEqual(response.deviceId, id)
        XCTAssertEqual(response.protocolVersion, 1)
        XCTAssertEqual(response.serviceId, identity.serviceId)
        XCTAssertEqual(response.token.utf8.count, 43)
        return response
    }
}

func withMacLink(_ body: (MacLinkHarness) async throws -> Void) async throws {
    let fixture = try await MacLinkHarness()
    do { try await body(fixture) }
    catch { await fixture.close(); throw error }
    await fixture.close()
}

final class MacSyncServerTests: XCTestCase {
    private struct Contract: Decodable {
        struct Exchange: Decodable {
            let request: SyncExchangeRequest
            let response: SyncExchangeResponse
        }
        struct Pair: Decodable { let request: SyncPairRequest }
        let pair: Pair
        let exchanges: [Exchange]
    }

    func testAndroidPairAndFourExchangesThroughPinnedTLS() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "lan-sync-contract",
                                                          withExtension: "json", subdirectory: "fixtures"))
        let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: url))
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let device = try await h.pair(port: port, id: contract.pair.request.deviceId)
            XCTAssertEqual(contract.exchanges.count, 4)
            for exchange in contract.exchanges {
                let (status, data) = try await h.request(SyncProtocol.exchangePath, port: port,
                    body: JSONEncoder().encode(exchange.request), token: device.token)
                XCTAssertEqual(status, 200)
                XCTAssertEqual(try JSONDecoder().decode(SyncExchangeResponse.self, from: data), exchange.response)
            }
            XCTAssertEqual(h.client.delegate.observedPin, h.identity.pin)
            await h.store.revoke(device.deviceId)
            let denied = try await h.request(SyncProtocol.exchangePath, port: port, body: Data("{}".utf8), token: device.token)
            XCTAssertEqual(denied.0, 401)
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: denied.1)["message"], RouteError.unauthorized.message)
        }
    }

    func testAdmissionBeforeBodyAndMacRejection() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            for (path, body, expected) in [("/other", Data(), 404), (SyncProtocol.exchangePath, Data("malformed".utf8), 401),
                                           (SyncProtocol.pairPath, Data(count: LinkLimits.headers + 1), 413)] {
                let response = try await h.request(path, port: port, body: body)
                XCTAssertEqual(response.0, expected)
            }
            let offer = try await h.pairing.offer(ips: ["192.168.1.1"], port: port)
            let body = SyncPairRequest(code: offer.code, deviceId: UUID().uuidString, name: "Mac")
            let response = try await h.request(SyncProtocol.pairPath, port: port, body: JSONEncoder().encode(body),
                                               headers: ["X-Openfy-OS": "mac"])
            XCTAssertEqual(response.0, 400)
            let devices = try await h.store.devices()
            XCTAssertTrue(devices.isEmpty)
        }
        XCTAssertThrowsError(try LinkRoute(method: "GET", path: SyncProtocol.exchangePath))
        XCTAssertThrowsError(try LinkRoute(method: "PUT", path: "/api/link/v1/files/../sync-identity.json"))
        XCTAssertEqual(SyncRoutes.event(4), "event: syncAvailable\ndata: {\"type\":\"syncAvailable\",\"revision\":4}\n\n")
    }

    func testNewSocketReplacesPreviousConnectionForSameToken() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let device = try await h.pair(port: port)
            let url = try XCTUnwrap(URL(string: "wss://127.0.0.1:\(port)/api/link/v1/channel"))
            var request = URLRequest(url: url)
            request.setValue("Bearer " + device.token, forHTTPHeaderField: "Authorization")
            let first = h.client.session.webSocketTask(with: request)
            let second = h.client.session.webSocketTask(with: request)
            defer { first.cancel(); second.cancel() }
            first.resume()
            _ = try await first.receive()
            second.resume()
            _ = try await second.receive()
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while (h.events.count != 1 || h.events.taskCount != 1) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(h.events.count, 1)
            XCTAssertEqual(h.events.taskCount, 1)
            let ping = LinkEnvelope(type: .ping, body: .init(sentAtMs: LinkTime.now))
            try await second.send(.string(String(decoding: try ping.encoded(), as: UTF8.self)))
            let result = try await second.receive()
            guard case .string(let text) = result else { throw LinkFailure.invalid }
            let reply = try XCTUnwrap(LinkEnvelope.decode(Data(text.utf8)))
            XCTAssertEqual(reply.type, .pong)
            XCTAssertEqual(reply.body.sentAtMs, ping.body.sentAtMs)
        }
    }

    func testFiftyTLSWebSocketConnectionsDrainTasksAndChannels() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let device = try await h.pair(port: port)
            let url = try XCTUnwrap(URL(string: "wss://127.0.0.1:\(port)/api/link/v1/channel"))
            var request = URLRequest(url: url)
            request.setValue("Bearer " + device.token, forHTTPHeaderField: "Authorization")
            for _ in 0..<50 {
                let socket = h.client.session.webSocketTask(with: request)
                socket.resume()
                do {
                    let message = try await socket.receive()
                    guard case .string(let text) = message else { throw LinkFailure.invalid }
                    XCTAssertEqual(try LinkEnvelope.decode(Data(text.utf8))?.type, .ping)
                } catch { socket.cancel(); throw error }
                socket.cancel(with: .normalClosure, reason: nil)
                let deadline = ContinuousClock.now.advanced(by: .seconds(2))
                while (h.events.count > 0 || h.events.taskCount > 0) && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                XCTAssertEqual(h.events.count, 0)
                XCTAssertEqual(h.events.taskCount, 0)
            }
        }
    }

    func testListenerIsDormantWithoutAnOfferOrLinkedDevices() {
        XCTAssertFalse(MacLinkDriver.needsListener(active: true, visible: false, pairing: false, devices: 0))
        XCTAssertTrue(MacLinkDriver.needsListener(active: true, visible: true, pairing: false, devices: 0))
        XCTAssertTrue(MacLinkDriver.needsListener(active: true, visible: false, pairing: true, devices: 0))
        XCTAssertTrue(MacLinkDriver.needsListener(active: true, visible: false, pairing: false, devices: 1))
        XCTAssertFalse(MacLinkDriver.needsListener(active: false, visible: true, pairing: true, devices: 1))
    }

    func testFourEventStreamsFifthDeniedAndNoEchoToOrigin() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let device = try await h.pair(port: port)
            let url = try XCTUnwrap(URL(string: "https://127.0.0.1:\(port)" + SyncProtocol.eventsPath))
            var request = URLRequest(url: url)
            request.setValue("Bearer " + device.token, forHTTPHeaderField: "Authorization")
            var clients = [PinnedSession]()
            var streams = [URLSession.AsyncBytes]()
            defer { clients.forEach { $0.invalidate() } }
            for _ in 0..<LinkLimits.perDevice {
                let client = PinnedSession(expectedPin: h.identity.pin, requestTimeout: 5)
                clients.append(client)
                let (stream, response) = try await client.session.bytes(for: request)
                let head = try XCTUnwrap(response as? HTTPURLResponse)
                XCTAssertEqual(head.statusCode, 200)
                XCTAssertEqual(head.value(forHTTPHeaderField: "X-Accel-Buffering"), "no")
                streams.append(stream)
            }
            let denied = try await h.request(SyncProtocol.eventsPath, port: port, token: device.token, method: "GET")
            XCTAssertEqual(denied.0, 429)
            h.events.changed(except: device.deviceId)
            h.events.changed(only: device.deviceId)
            for stream in streams {
                var iterator = stream.lines.makeAsyncIterator()
                let ping = try await iterator.next()
                let event = try await iterator.next()
                XCTAssertEqual(ping, ": ping")
                let payload = try await iterator.next()
                XCTAssertEqual(event, "event: syncAvailable")
                XCTAssertEqual(payload, "data: {\"type\":\"syncAvailable\",\"revision\":2}")
            }
        }
    }

    func testStreamedRequestRejectsWrongPin() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let url = try XCTUnwrap(URL(string: "https://127.0.0.1:\(port)" + SyncProtocol.eventsPath))
            let client = PinnedSession(expectedPin: SpkiPin.compute(spkiDer: Data([1])), requestTimeout: 5)
            defer { client.invalidate() }
            do {
                _ = try await client.session.bytes(for: URLRequest(url: url))
                XCTFail("A streamed request accepted another certificate")
            } catch { XCTAssertTrue(client.delegate.didDetectPinMismatch) }
        }
    }

    func testTheAnnouncementTellsWhenNobodyCanSeeTheMac() {
        var told: [Bool] = []
        let start = Date()
        let announcement = BonjourAnnouncement(now: start) { told.append($0) }
        XCTAssertFalse(announcement.tick(now: start + 2))
        XCTAssertEqual(told, [])
        XCTAssertFalse(announcement.tick(now: start + 3))
        XCTAssertFalse(announcement.tick(now: start + 4))
        XCTAssertEqual(told, [false])
        announcement.accepted()
        XCTAssertEqual(told, [false, true])
        announcement.rejected(now: start + 10)
        XCTAssertFalse(announcement.tick(now: start + 14))
        XCTAssertTrue(announcement.tick(now: start + 15))
        XCTAssertFalse(announcement.tick(now: start + 16))
        XCTAssertEqual(told, [false, true, false])
    }

    func testMacAdvertisementHasNoSecret() {
        XCTAssertEqual(BonjourAdvertiser.txt(id: "id", name: "Mac"),
                       ["v": "1", "id": "id", "name": "Mac", "os": "mac", "link": "1"])
        for ip in ["127.0.0.1", "172.32.0.1", "192.168.01.1", "8.8.8.8"] { XCTAssertFalse(BonjourAdvertiser.isPrivate(ip)) }
        for ip in ["172.16.0.1", "10.0.0.1", "192.168.1.1"] { XCTAssertTrue(BonjourAdvertiser.isPrivate(ip)) }
    }
}
