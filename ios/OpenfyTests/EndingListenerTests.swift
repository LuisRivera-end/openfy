import AVFoundation
import XCTest
@testable import Openfy

final class EndingListenerTests: XCTestCase {
    /// Renders `level` one second ahead of a clock that moves in half-second steps, like the player's observer.
    private func fires(_ listener: inout EndingListener, duration: Double, from: Double = 0, key: String = "a",
                       level: (Double) -> Double) -> Double? {
        let meter = LevelMeter()
        var rendered = from
        var position = from
        while position < duration {
            while rendered < min(duration, position + 1) {
                rendered += 0.1
                meter.add(energy: pow(level(rendered), 2), time: rendered, rate: 10)
            }
            if listener.poll(songKey: key, durationSec: duration, positionSec: position, meter: meter) { return position }
            position += 0.5
        }
        return nil
    }

    func testAsksForTheNextSongAfterTheSoundIsGoneButNeverBefore() throws {
        var listener = EndingListener()
        let at = try XCTUnwrap(fires(&listener, duration: 180) { $0 < 170 ? 0.2 : 0.004 })
        XCTAssertGreaterThanOrEqual(at, 171)
        XCTAssertLessThanOrEqual(at, 172.5)
        var steady = EndingListener()
        XCTAssertNil(fires(&steady, duration: 180) { _ in 0.2 })
    }

    func testForgetsTheEndingAfterASeekOrAnotherSong() {
        var listener = EndingListener()
        XCTAssertNotNil(fires(&listener, duration: 180) { $0 < 170 ? 0.2 : 0.004 })
        XCTAssertFalse(listener.poll(songKey: "a", durationSec: 180, positionSec: 60, meter: nil))
        XCTAssertNotNil(fires(&listener, duration: 180, from: 60) { $0 < 170 ? 0.2 : 0.004 })
        XCTAssertFalse(listener.poll(songKey: "b", durationSec: 200, positionSec: 0, meter: nil))
        XCTAssertEqual(listener.level, 0)
    }

    func testMeterDropsWhatNobodyReads() {
        let meter = LevelMeter()
        XCTAssertTrue(meter.hasRoom)
        for i in 0..<300 { meter.add(energy: 0.25, time: Double(i), rate: 10) }
        XCTAssertFalse(meter.hasRoom)
        var count = 0
        while let next = meter.peek() {
            XCTAssertEqual(next.time, Double(count))
            XCTAssertEqual(next.value, 0.5, accuracy: 1e-9)
            meter.drop()
            count += 1
        }
        XCTAssertEqual(count, 256)
        XCTAssertTrue(meter.hasRoom)
    }

    func testTapMeasuresTheSongBeforeItsGains() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let samples = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<4800 { samples[0][i] = 0.5; samples[1][i] = -0.5 }
        var quieter = SIMD16<Float>.zero
        quieter[11] = -12
        let tap = AudioEffectsTap(initial: quieter)
        tap.prepare(format.streamDescription.pointee)
        tap.process(buffer.mutableAudioBufferList, frames: 4800, time: 30)
        let level = try XCTUnwrap(tap.levels.peek())
        XCTAssertEqual(level.value, 0.5, accuracy: 1e-6)
        XCTAssertEqual(level.time, 30.1, accuracy: 0.001)
        XCTAssertLessThan(samples[0][4799], 0.2)
    }

    func testLogLineHasNumbersAndNoSongData() {
        let plan = TransitionPlan(kind: .fade, durationSec: 3, outgoingStartSec: 170, incomingStartSec: 0,
                                  initialPlaybackRate: 1, bassSwap: false, preloadLeadSec: 0, compatibilityScore: 0.5,
                                  reason: "watcher")
        XCTAssertEqual(
            mixLogLine(plan: plan, outgoing: nil, incoming: nil, lateSec: 0.0123, outgoingLevel: 0.1),
            "mix.transition kind=fade reason=watcher durationSec=3.0 lateMs=12.3 outgoingLevelDb=-20.0 rate=1.0 "
                + "outgoingBpm=- incomingBpm=- outgoingConfidence=- incomingConfidence=-")
    }
}
