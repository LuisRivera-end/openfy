#if os(iOS)
import Foundation
import XCTest
@testable import Openfy

@MainActor
final class LinkIntentsTests: XCTestCase {
    func testSearchResolvesTopSongAndRefusesEmptyResults() throws {
        let song = YouTubeSong(videoId: "abcdefghijk", title: "Horizonte", artists: ["A"],
                               album: nil, artwork: nil, duration: 90)
        XCTAssertEqual(try PhoneIntents.selection(query: "Horizonte", songs: [song], artists: [], albums: []), .song(song))
        XCTAssertThrowsError(try PhoneIntents.selection(query: "Horizonte", songs: [], artists: [], albums: []))
    }

    func testNeverChoosesPCOrAnAmbiguousMac() throws {
        let driver = SimulatedLinkDriver()
        let model = LinkModel(driver: driver)
        model.start()
        defer { model.stop() }
        XCTAssertEqual(try PhoneIntents.destination(model).id, "mac")
        driver.peers.append(.init(id: "second", name: "Mac", system: .mac, status: .online))
        driver.onEvent?(.peers(driver.peers))
        XCTAssertThrowsError(try PhoneIntents.destination(model))
        model.select(driver.peers.last)
        XCTAssertEqual(try PhoneIntents.destination(model).id, "second")
        driver.peers[2].status = .offline
        driver.onEvent?(.peers(driver.peers))
        XCTAssertThrowsError(try PhoneIntents.destination(model))
    }

    func testSystemPlayerRemainsIndependentOfAppTarget() async throws {
        let driver = SimulatedLinkDriver()
        let model = LinkModel(driver: driver)
        var local: [RemoteCommand] = []
        let intent = PlaybackIntent(link: model, localState: { RemoteState() }, localAction: { local.append($0) })
        model.start()
        defer { intent.stop(); model.stop() }
        intent.perform(.play)
        model.select(driver.peers.first)
        intent.perform(.pause)
        for _ in 0..<100 where driver.lastCommand == nil { await Task.yield() }
        XCTAssertEqual(local, [.play])
        XCTAssertEqual(driver.lastCommand, .pause)
        model.select(nil)
        intent.perform(.next)
        XCTAssertEqual(local, [.play, .next])
    }
}
#endif
