import XCTest
@testable import Openfy

final class ImmersiveLayoutContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Layout: Decodable {
            let width, height: CGFloat
            let lyrics: Bool
            let layout: String
        }
        struct Card: Decodable {
            let viewport, bounds: [CGFloat]
            let contentRight, contentWidth, dockTop: CGFloat
            let idle: Bool
            let avoid: [CGFloat]?
        }
        struct Lyrics: Decodable {
            let status: String?
            let pending, previous, lyrics: Bool
        }
        let parameters, presentation: [String: CGFloat]
        let cases: [Layout]
        let cards: [Card]
        let lyricsCases: [Lyrics]
    }

    func testImmersiveContract() throws {
        typealias B = ImmersiveLayout.BigPicture
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "immersive-layout-contract", withExtension: "json", subdirectory: "fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertEqual(fixture.parameters, [
            "splitMinWidth": ImmersiveLayout.splitMinWidth, "splitMinAspect": ImmersiveLayout.splitMinAspect
        ])
        XCTAssertEqual(fixture.presentation, [
            "compactScale": B.compactScale, "compactMs": CGFloat(B.compactMs), "layoutMs": CGFloat(B.layoutMs),
            "lyricsTop": B.lyricsTop, "lyricsEdge": B.lyricsEdge, "sideMargin": B.sideMargin,
            "cardWidth": B.cardWidth, "cardHeight": B.cardHeight, "cornerHeight": B.cornerHeight,
            "cornerMargin": B.cornerMargin, "cornerWidth": B.cornerWidth, "cornerMaxWidth": B.cornerMaxWidth,
            "avoidGap": B.avoidGap
        ])
        for row in fixture.cases {
            let layout = ImmersiveLayout.resolve(width: row.width, height: row.height, lyrics: row.lyrics)
            XCTAssertEqual(layout.rawValue, row.layout)
        }
        for row in fixture.lyricsCases {
            XCTAssertEqual(ImmersiveLayout.bigPictureLyrics(
                status: row.status, pending: row.pending, previous: row.previous), row.lyrics)
        }
        for card in fixture.cards {
            let result = ImmersiveLayout.nextCardBounds(
                viewport: CGSize(width: card.viewport[0], height: card.viewport[1]),
                contentRight: card.contentRight, contentWidth: card.contentWidth,
                dockTop: card.dockTop, idle: card.idle,
                avoid: card.avoid.map { CGRect(x: 0, y: 0, width: $0[0], height: $0[1]) }
            )
            let values = [result.x, result.y, result.width, result.height, result.scale]
            XCTAssertEqual(values.count, card.bounds.count)
            for (actual, expected) in zip(values, card.bounds) {
                XCTAssertEqual(actual, expected, accuracy: 1e-6)
            }
        }
    }

    func testQueueAndCountdownBoundaries() {
        XCTAssertNil(ImmersiveLayout.nextAutomaticIndex(count: 0, index: 0, repeatMode: "all"))
        XCTAssertNil(ImmersiveLayout.nextAutomaticIndex(count: 3, index: 2, repeatMode: "off"))
        XCTAssertEqual(ImmersiveLayout.nextAutomaticIndex(count: 3, index: 2, repeatMode: "all"), 0)
        XCTAssertEqual(ImmersiveLayout.nextAutomaticIndex(count: 3, index: 1, repeatMode: "one"), 1)
        XCTAssertEqual(ImmersiveLayout.nextAutomaticIndex(count: 3, index: 1, repeatMode: "off"), 2)
        XCTAssertNil(ImmersiveLayout.upcomingSeconds(position: .nan, duration: 20))
        XCTAssertNil(ImmersiveLayout.upcomingSeconds(position: 9.99, duration: 20))
        XCTAssertEqual(ImmersiveLayout.upcomingSeconds(position: 10, duration: 20), 10)
        XCTAssertEqual(ImmersiveLayout.upcomingSeconds(position: 19.5, duration: 20), 1)
        XCTAssertEqual(ImmersiveLayout.upcomingSeconds(position: 20, duration: 20), 0)
        XCTAssertNil(ImmersiveLayout.upcomingSeconds(position: 20.01, duration: 20))
    }
}
