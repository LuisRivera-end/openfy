import Foundation
import XCTest
@testable import Openfy

final class PairingServiceTests: XCTestCase {
    func testIdentityPersistsAndAnInterposedCertificateFailsTLS() async throws {
        try await withMacLink { h in
            let second = try LinkIdentity.load(root: h.root)
            XCTAssertEqual(second.serviceId, h.identity.serviceId)
            XCTAssertEqual(second.pin, h.identity.pin)
            let attributes = try FileManager.default.attributesOfItem(atPath: h.root.appendingPathComponent("sync-identity.json").path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            let other = try LinkIdentity.generate()
            let port = try await h.server.listen(identity: other, preferred: 0)
            do {
                _ = try await h.request(SyncProtocol.exchangePath, port: port, body: Data("{}".utf8))
                XCTFail("Unexpected TLS acceptance")
            } catch {
                XCTAssertTrue(h.client.delegate.didDetectPinMismatch)
                XCTAssertEqual(h.client.delegate.mismatch?.actualPin, other.pin)
            }
            XCTAssertThrowsError(try LinkIdentity(serviceId: second.serviceId, pin: second.pin,
                certPem: other.certPem, keyPem: second.keyPem).context())
        }
    }

    func testQRCarriesSamePayloadOnBothPlatformsAndCodeExpires() async throws {
        try await withMacLink { h in
            let offer = try await h.pairing.offer(ips: ["192.168.1.7"], port: 37421, now: 0)
            let payload = try XCTUnwrap(PairingPayload.parse(offer.androidJSON))
            XCTAssertEqual(payload.pin, h.identity.pin)
            XCTAssertEqual(payload.code, offer.code)
            XCTAssertEqual(offer.code.count, 8)
            let encoded = Data(offer.androidJSON.utf8).base64EncodedString()
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "=", with: "")
            XCTAssertEqual(offer.iphoneURI, "openfy://pair?d=" + encoded)
            let request = SyncPairRequest(code: offer.code, deviceId: UUID().uuidString, name: "Openfy")
            do { _ = try await h.pairing.pair(request, now: 300_000); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .badCode) }
            let renewed = try await h.pairing.offer(ips: ["192.168.1.7"], port: 37421)
            let real = SyncPairRequest(code: renewed.code, deviceId: request.deviceId, name: "Openfy")
            _ = try await h.pairing.pair(real)
            do { _ = try await h.pairing.pair(real); XCTFail() }
            catch { XCTAssertEqual(error as? RouteError, .badCode) }
        }
    }

    func testStartRevealFinishOverPinnedHTTPS() async throws {
        try await withMacLink { h in
            let port = try await h.server.listen(identity: h.identity, preferred: 0)
            let root = "/api/link/v1/pair/"
            let nonce = Data(repeating: 8, count: 32)
            let start = LinkPairingGate.Start(deviceId: UUID().uuidString, name: "Test", commit: LinkPairing.commitment(nonce))
            let initial = try await h.request(root + "start", port: port, body: JSONEncoder().encode(start))
            let challenge = try JSONDecoder().decode(LinkPairingGate.Challenge.self, from: initial.1)
            let reveal = LinkPairingGate.Reveal(requestId: challenge.requestId, nonceA: nonce)
            let ok = try await h.request(root + "reveal", port: port, body: JSONEncoder().encode(reveal))
            XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: ok.1), ["ok": true])
            await h.pairing.answer(true)
            let finish = PairingService.Finish(requestId: challenge.requestId, accepted: true)
            let result = try await h.request(root + "finish", port: port, body: JSONEncoder().encode(finish))
            XCTAssertEqual(try JSONDecoder().decode(SyncPairResponse.self, from: result.1).deviceId, start.deviceId)
        }
    }

    func testTwoRequestsOneApprovalPerSideAndNoReplay() async throws {
        try await withMacLink { h in
            let nonce = Data(repeating: 19, count: 32)
            let request = LinkPairingGate.Start(deviceId: UUID().uuidString, name: "Openfy", commit: LinkPairing.commitment(nonce))
            let challenge = try await h.pairing.start(request)
            do { _ = try await h.pairing.start(request); XCTFail() }
            catch { XCTAssertEqual(error as? LinkFailure, .limit) }
            try await h.pairing.reveal(.init(requestId: challenge.requestId, nonceA: nonce))
            await h.pairing.hide()
            await h.pairing.answer(true)
            let before = try await h.store.devices()
            XCTAssertTrue(before.isEmpty)
            let finish = PairingService.Finish(requestId: challenge.requestId, accepted: true)
            let response = try await h.pairing.finish(finish)
            let matched = try await h.store.device(tokenHash: PairingService.hash(response.token))
            XCTAssertEqual(matched?.id, request.deviceId)
            do { _ = try await h.pairing.finish(finish); XCTFail() }
            catch { XCTAssertEqual(error as? LinkFailure, .rejected) }
        }
    }

    func testThreeRejectionsBlockFiveMinutesAndChallengeExpiresInSixtySeconds() async throws {
        try await withMacLink { h in
            let nonce = Data(repeating: 1, count: 32)
            let request = LinkPairingGate.Start(deviceId: UUID().uuidString, name: "Openfy", commit: LinkPairing.commitment(nonce))
            for t: Int64 in 1...3 {
                let challenge = try await h.pairing.start(request, now: t)
                try await h.pairing.reveal(.init(requestId: challenge.requestId, nonceA: nonce), now: t)
                await h.pairing.answer(false, now: t)
            }
            do { _ = try await h.pairing.start(request, now: 300_002); XCTFail() }
            catch { XCTAssertEqual(error as? LinkFailure, .limit) }
            let challenge = try await h.pairing.start(request, now: 300_003)
            do { try await h.pairing.reveal(.init(requestId: challenge.requestId, nonceA: nonce), now: 360_003); XCTFail() }
            catch { XCTAssertEqual(error as? LinkFailure, .invalid) }
            let rows = try await h.store.devices()
            XCTAssertTrue(rows.isEmpty)
        }
    }
}
