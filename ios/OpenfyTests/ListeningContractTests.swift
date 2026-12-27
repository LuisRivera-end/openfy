import XCTest
@testable import Openfy

/// Loads tests/fixtures/listening-contract.json, the same fixture Vitest, xUnit and Android tests use.
final class ListeningContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Entry: Decodable {
            struct Song: Decodable {
                let duration: Double
            }
            let song: Song
        }

        struct Sample: Decodable {
            let positionSeconds: Double
            let elapsedMs: Int64
            let playing: Bool
            let wallElapsedMs: Int64

            init(from decoder: Decoder) throws {
                var container = try decoder.unkeyedContainer()
                positionSeconds = try container.decode(Double.self)
                elapsedMs = try container.decode(Int64.self)
                playing = try container.decode(Bool.self)
                if container.isAtEnd { wallElapsedMs = elapsedMs }
                else { wallElapsedMs = try container.decode(Int64.self) }
            }
        }

        struct Case: Decodable {
            let name: String
            let samples: [Sample]
            let listenedMs: Int64
            let qualified: Bool
            let carriedMs: Int64?
            let carriedQualified: Bool?
        }

        let startedAt: Int64
        let entry: Entry
        let cases: [Case]
        let handoffCases: [Case]
    }

    func testListeningMatchesSharedContractFixture() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "listening-contract",
                withExtension: "json",
                subdirectory: "fixtures"
            )
        )
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        XCTAssertFalse(fixture.cases.isEmpty)

        let durationMs = Int64((fixture.entry.song.duration * 1000.0).rounded())
        for item in fixture.cases + fixture.handoffCases {
            var clock = ListeningClock()
            clock.reset(carriedMs: item.carriedMs ?? 0, carriedQualified: item.carriedQualified ?? false)
            var countedTriggers = 0

            for sample in item.samples {
                let positionMs = Int64((sample.positionSeconds * 1000.0).rounded())
                let at = Date(timeIntervalSince1970: Double(fixture.startedAt + sample.wallElapsedMs) / 1000.0)
                if clock.sample(
                    positionMs: positionMs,
                    durationMs: durationMs,
                    monotonicMs: sample.elapsedMs,
                    at: at,
                    playing: sample.playing
                ) {
                    countedTriggers += 1
                }
            }

            XCTAssertEqual(clock.days.values.reduce(0, +), item.listenedMs)
            XCTAssertEqual(clock.qualified, item.qualified || item.carriedQualified == true)
            XCTAssertEqual(clock.listenedMs, item.listenedMs, item.name)
            XCTAssertEqual(countedTriggers == 1, item.qualified, item.name)
            XCTAssertLessThanOrEqual(countedTriggers, 1, item.name)
        }
    }

    func testMidnightSplitInMexicoCityAndReset() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ListeningClock.timeZone
        let beforeMidnight = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 23, minute: 59, second: 50))
        )
        let afterMidnight = beforeMidnight.addingTimeInterval(20)

        var clock = ListeningClock()
        XCTAssertFalse(clock.sample(positionMs: 0, durationMs: 100_000, monotonicMs: 0, at: beforeMidnight, playing: true))
        XCTAssertFalse(clock.sample(positionMs: 20_000, durationMs: 100_000, monotonicMs: 20_000, at: afterMidnight, playing: true))
        XCTAssertEqual(clock.listenedMs, 20_000)
        XCTAssertEqual(clock.days["2026-11-12"], 10_000)
        XCTAssertEqual(clock.days["2026-11-13"], 10_000)

        clock.reset()
        XCTAssertEqual(clock.listenedMs, 0)
        XCTAssertTrue(clock.days.isEmpty)
        XCTAssertFalse(clock.qualified)
    }

    func testRebasePreservesAccumulatedListeningAndPreventsDoubleCount() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ListeningClock.timeZone
        let start = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 14, minute: 0, second: 0))
        )

        var clock = ListeningClock()
        let durationMs: Int64 = 100_000

        // Listen for 50 s before seeking.
        XCTAssertFalse(clock.sample(positionMs: 0, durationMs: durationMs, monotonicMs: 0, at: start, playing: true))
        XCTAssertFalse(clock.sample(positionMs: 50_000, durationMs: durationMs, monotonicMs: 50_000, at: start.addingTimeInterval(50), playing: true))
        XCTAssertEqual(clock.listenedMs, 50_000)
        XCTAssertEqual(clock.days["2026-11-12"], 50_000)
        XCTAssertFalse(clock.qualified)

        // Seek back to 10 s: rebase drops only the anchor, preserving accumulated listening.
        clock.rebase()
        XCTAssertEqual(clock.listenedMs, 50_000)
        XCTAssertEqual(clock.days["2026-11-12"], 50_000)
        XCTAssertFalse(clock.qualified)

        // Re-anchor after seek; discontinuity does not add listening time.
        XCTAssertFalse(clock.sample(positionMs: 10_000, durationMs: durationMs, monotonicMs: 51_000, at: start.addingTimeInterval(51), playing: true))
        XCTAssertEqual(clock.listenedMs, 50_000)

        // 40 s more reaches 90 % (90_000 ms) and qualifies once.
        XCTAssertTrue(clock.sample(positionMs: 50_000, durationMs: durationMs, monotonicMs: 91_000, at: start.addingTimeInterval(91), playing: true))
        XCTAssertEqual(clock.listenedMs, 90_000)
        XCTAssertEqual(clock.days["2026-11-12"], 90_000)
        XCTAssertTrue(clock.qualified)

        // Seek again after qualifying: must keep accumulated time and never count the same play twice.
        clock.rebase()
        XCTAssertEqual(clock.listenedMs, 90_000)
        XCTAssertTrue(clock.qualified)

        XCTAssertFalse(clock.sample(positionMs: 0, durationMs: durationMs, monotonicMs: 92_000, at: start.addingTimeInterval(92), playing: true))
        XCTAssertFalse(clock.sample(positionMs: 20_000, durationMs: durationMs, monotonicMs: 112_000, at: start.addingTimeInterval(112), playing: true))
        XCTAssertEqual(clock.listenedMs, 110_000)
        XCTAssertEqual(clock.days["2026-11-12"], 110_000)
        XCTAssertTrue(clock.qualified)
    }
}
