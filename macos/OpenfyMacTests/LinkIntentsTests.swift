import XCTest
@testable import Openfy

@MainActor final class LinkIntentsTests: XCTestCase {
    func testOnlyReachableUnambiguousPeers() throws {
        let phone = LinkPeer(id: "one", name: "Luna", system: .iphone, status: .online)
        let other = LinkPeer(id: "two", name: "Sol", system: .mac, status: .online)
        let pc = LinkPeer(id: "three", name: "PC", system: .pc, status: .online)
        var offline = phone
        offline.status = .suspended
        XCTAssertThrowsError(try MacIntentActions.destination(nil, peers: [pc, offline]))
        XCTAssertThrowsError(try MacIntentActions.destination(nil, peers: [phone, other]))
        XCTAssertEqual(try MacIntentActions.destination(" luna ", peers: [phone, other]), phone)
        XCTAssertEqual(try MacIntentActions.destination(nil, peers: [phone, pc]), phone)
    }

    func testRemoteCommandsAndHandoff() async throws {
        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }
        let peer = try MacIntentActions.destination(nil, peers: link.peers)
        XCTAssertNotNil(link.suggestion)
        link.select(peer)
        XCTAssertNil(link.suggestion)
        for action in [RemoteCommand.pause, .play, .next, .previous] {
            _ = await link.send(action)
            XCTAssertEqual(driver.lastCommand, action)
        }
        link.select(nil)
        try await link.play(on: peer)
        XCTAssertEqual(driver.lastHandoff?.1, peer.id)
    }
}
