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

    func testMostRelevantSongWinsOverFirstResult() throws {
        let first = YouTubeSong(videoId: "abcdefghijk", title: "Otra", artists: ["Sol"], album: nil, artwork: nil, duration: 30)
        let best = YouTubeSong(videoId: "abcdefghijl", title: "Luna", artists: ["Sol"], album: nil, artwork: nil, duration: 30)
        XCTAssertEqual(try MacIntentActions.selection(query: "luna", songs: [first, best], artists: [], albums: []), .song(best))
        XCTAssertThrowsError(try MacIntentActions.selection(query: "luna", songs: [], artists: [], albums: []))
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
            try await MacIntentActions.send(action, link: link)
            XCTAssertEqual(driver.lastCommand, action)
        }
        driver.result = .failed
        do {
            try await MacIntentActions.send(.play, link: link)
            XCTFail("The remote rejected the command")
        } catch { XCTAssertEqual(error as? MacIntentFailure, .unavailable) }
        driver.result = .accepted
        link.select(nil)
        try await link.play(on: peer)
        XCTAssertEqual(driver.lastHandoff?.1, peer.id)
    }
}
