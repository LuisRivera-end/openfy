import XCTest
@testable import Openfy

final class LyricsMotionTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func testClockSmoothsPlayerJitterWithoutReversingOrSkippingLineBoundaries() throws {
        let initial = LyricsClock(position: 2, date: start, playing: true)
        let sample = start.addingTimeInterval(0.5)
        for position in [2.44, 2.56] {
            let clock = LyricsClock(position: position, date: sample, playing: true, previous: initial)
            XCTAssertEqual(clock.time(at: sample), 2.5, accuracy: 0.00001)
            var last = 2.5
            for frame in 1...30 {
                let value = clock.time(at: sample.addingTimeInterval(Double(frame) / 120))
                XCTAssertGreaterThan(value, last)
                XCTAssertLessThan(value - last, 0.011)
                last = value
            }
            XCTAssertEqual(last, position + 0.25, accuracy: 0.00001)
            for boundary in [2.52, 2.65, 2.90] {
                let wake = try XCTUnwrap(clock.wakeDate(for: boundary))
                XCTAssertEqual(clock.time(at: wake), boundary, accuracy: 0.00001)
            }
        }
    }

    func testClockStopsOnPauseAndStaleSamplesAndRebasesOnSeek() {
        let initial = LyricsClock(position: 10, date: start, playing: true)
        let later = start.addingTimeInterval(1)
        XCTAssertEqual(initial.time(at: later), 10.75)
        XCTAssertNil(initial.wakeDate(for: 11))
        XCTAssertNil(initial.wakeDate(for: 10))
        let paused = LyricsClock(position: 10.48, date: start, playing: false, previous: initial)
        XCTAssertEqual(paused.time(at: later), 10.48)
        XCTAssertNil(paused.wakeDate(for: 10.5))
        for target in [2.0, 15.0] {
            let seek = LyricsClock(position: target, date: later, playing: true, previous: initial)
            XCTAssertEqual(seek.time(at: later), target)
        }
    }

    func testSweepTravelsAcrossTheFullWordWithoutQuantizingToLetters() {
        for width: CGFloat in [0, 8, 105, 320] {
            let start = LyricsMotion.sweep(width: width, progress: 0)
            let middle = LyricsMotion.sweep(width: width, progress: 0.5)
            let end = LyricsMotion.sweep(width: width, progress: 1)
            XCTAssertEqual(start.upperBound, 0)
            XCTAssertEqual(end.lowerBound, width, accuracy: 0.00001)
            XCTAssertEqual(middle.upperBound + middle.lowerBound, width, accuracy: 0.00001)
            if width > 0 {
                let next = LyricsMotion.sweep(width: width, progress: 0.501)
                XCTAssertGreaterThan(next.lowerBound, middle.lowerBound)
                XCTAssertLessThan(next.lowerBound - middle.lowerBound, 1)
            }
        }
    }

    func testScrollSettlesBeforeNextShortVerse() {
        let line = LyricsLine(time: 5, text: "Hola")
        XCTAssertEqual(LyricsMotion.scrollDuration(line: line, nextTime: nil), 0.56)
        XCTAssertEqual(LyricsMotion.scrollDuration(line: line, nextTime: 8), 0.56)
        XCTAssertEqual(LyricsMotion.scrollDuration(line: line, nextTime: 5.4), 0.32, accuracy: 0.00001)
    }
}
