import AVFoundation
import XCTest
@testable import Openfy

/// Unit tests for `MixScan` DSP (BPM, beat offset, Camelot key, intro/outro, and head+tail analysis).
final class MixScanTests: XCTestCase {
    /// youtube-download.m4a: 100 s at 120 BPM, fragmented and with its length in the header, like a YouTube download.
    func testFindsTheEndingOfADownloadWhoseLengthIsReportedTooLong() async throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "youtube-download", withExtension: "m4a", subdirectory: "fixtures")
        )
        let reported = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertGreaterThan(reported, 150, "the fixture no longer reproduces the wrong length")
        XCTAssertEqual(try XCTUnwrap(MixAnalysisScheduler.indexedDurationSec(of: url)), 100, accuracy: 0.5)

        let result = try await MixAnalysisScheduler.analyzeLocalFile(at: url)
        let analysis = try XCTUnwrap(result)
        XCTAssertEqual(try XCTUnwrap(analysis.introBpm), 120, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(analysis.outroBpm), 120, accuracy: 0.5)
        XCTAssertNotNil(analysis.outroGridConfidence)
        XCTAssertEqual(Double(try XCTUnwrap(analysis.audibleEndMs)), 100_000, accuracy: 1_000)
    }

    private func synthBeatTrack(
        bpm: Double,
        durationSec: Double,
        beatOffsetSec: Double = 0.0,
        freqsHz: [Double] = [261.63, 329.63, 392.0], // C4-E4-G4 (C major -> 8B)
        leadingSilenceSec: Double = 0.0,
        trailingSilenceSec: Double = 0.0,
        fadeOutSec: Double = 0.0,
        sampleRate: Int = MixScan.sampleRate
    ) -> [Float] {
        let totalSamples = Int(durationSec * Double(sampleRate))
        var out = [Float](repeating: 0.0, count: totalSamples)
        let beatPeriod = 60.0 / bpm
        let leadSamples = Int(leadingSilenceSec * Double(sampleRate))
        let activeEndSample = totalSamples - Int(trailingSilenceSec * Double(sampleRate))
        let fadeSamples = Int(fadeOutSec * Double(sampleRate))
        let fadeStartSample = max(leadSamples, activeEndSample - fadeSamples)

        guard leadSamples < activeEndSample else { return out }
        for i in leadSamples..<activeEndSample {
            let t = Double(i) / Double(sampleRate)
            var chord = 0.0
            for f in freqsHz {
                chord += sin(2.0 * Double.pi * f * t)
            }
            chord = (chord / Double(freqsHz.count)) * 0.25

            let rawPhase = (t - beatOffsetSec).truncatingRemainder(dividingBy: beatPeriod)
            let phaseSec = rawPhase < 0.0 ? rawPhase + beatPeriod : rawPhase
            let kick: Double
            if phaseSec < 0.08 {
                let env = exp(-phaseSec * 45.0)
                kick = 0.65 * env * sin(2.0 * Double.pi * (60.0 + 140.0 * env) * phaseSec)
            } else {
                kick = 0.0
            }

            var gain = 1.0
            if fadeSamples > 0 && i > fadeStartSample {
                let u = Double(i - fadeStartSample) / Double(fadeSamples)
                gain = min(1.0, max(0.0, 1.0 - u))
            }
            out[i] = Float((chord + kick) * gain)
        }
        return out
    }

    func testReturnsNilForTooShortEmptyOrSilentPcm() {
        XCTAssertNil(MixScan.analyzePcmForMix([]))
        XCTAssertNil(MixScan.analyzePcmForMix([Float](repeating: 0.0, count: MixScan.sampleRate))) // < 2 s
        XCTAssertNil(MixScan.analyzePcmForMix([Float](repeating: 0.0, count: MixScan.sampleRate * 5))) // silence
        XCTAssertNil(MixScan.analyzePcmForMix([Float](repeating: 1e-6, count: MixScan.sampleRate * 5))) // near-silent
        XCTAssertNil(MixScan.analyzePcmForMix([Float](repeating: 0.5, count: MixScan.sampleRate * 5), sampleRate: 0))
    }

    func testInvalidTempoKeepsComputedOffset() {
        for invalid in [Double.nan, .infinity, -.infinity] {
            let (bpm, offset, confidence) = MixScan.tempoResult(bpm: invalid, beatOffsetMs: 173, confidence: 0.9)
            XCTAssertEqual(bpm, 120)
            XCTAssertEqual(offset, 173)
            XCTAssertEqual(confidence, 0)
        }
    }

    func testConfidenceOnReferenceSignals() throws {
        let rate = MixScan.sampleRate
        var click = [Float](repeating: 0, count: 20 * rate)
        var noise = click
        var seed: UInt32 = 12345
        for i in click.indices {
            let t = Double(i) / Double(rate)
            let phase = t.truncatingRemainder(dividingBy: 0.5)
            click[i] = Float(0.5 * exp(-95 * phase) * sin(2 * Double.pi * 1200 * t))
            seed = seed &* 1664525 &+ 1013904223
            noise[i] = Float((Double(seed) / Double(UInt32.max) * 2 - 1) * 0.25)
        }
        let beat = try XCTUnwrap(MixScan.analyzePcmForMix(click))
        XCTAssertEqual(try XCTUnwrap(beat.bpmConfidence), 0.962, accuracy: 0.05)
        let random = try XCTUnwrap(MixScan.analyzePcmForMix(noise))
        XCTAssertLessThan(try XCTUnwrap(random.bpmConfidence), 0.1)
        XCTAssertLessThan(try XCTUnwrap(random.keyConfidence), 0.1)

        let notes = [110.0, 130.81, 164.81, 220.0, 261.63, 329.63]
        var chord = [Float](repeating: 0, count: 8 * rate)
        for i in chord.indices {
            let t = Double(i) / Double(rate)
            var sum = 0.0
            for f in notes { sum += sin(2 * Double.pi * f * t) }
            chord[i] = Float(0.25 * sum / Double(notes.count))
        }
        let key = try XCTUnwrap(MixScan.analyzePcmForMix(chord))
        XCTAssertEqual(key.camelot, "8A")
        XCTAssertEqual(try XCTUnwrap(key.keyConfidence), 0.885, accuracy: 0.06)
    }

    func testConfidenceFallbacks() throws {
        let dc = [Float](repeating: 0.25, count: MixScan.sampleRate * 4)
        XCTAssertEqual(MixScan.analyzePcmForMix(dc)?.bpmConfidence, 0)
        let low = (0..<300).map { Float(0.25 * sin(Double.pi * Double($0) / 5)) }
        let result = try XCTUnwrap(MixScan.analyzePcmForMix(low, sampleRate: 100))
        XCTAssertEqual(result.bpmConfidence, 0)
        XCTAssertEqual(result.keyConfidence, 0)
        XCTAssertEqual(result.camelot, "8B")
    }

    func testDetects120And128BpmAndBeatOffsetAccurately() throws {
        let pcm120 = synthBeatTrack(bpm: 120.0, durationSec: 24.0, beatOffsetSec: 0.15)
        let a120 = try XCTUnwrap(MixScan.analyzePcmForMix(pcm120, sampleRate: MixScan.sampleRate, now: 1234))
        XCTAssertEqual(a120.bpm, 120.0, accuracy: 1.0)
        XCTAssertTrue((0..<500).contains(a120.beatOffsetMs), "beatOffsetMs=\(a120.beatOffsetMs)")
        XCTAssertEqual(a120.mixAnalyzedAt, 1234)

        let pcm128 = synthBeatTrack(bpm: 128.0, durationSec: 24.0, beatOffsetSec: 0.10)
        let a128 = try XCTUnwrap(MixScan.analyzePcmForMix(pcm128, sampleRate: MixScan.sampleRate))
        XCTAssertEqual(a128.bpm, 128.0, accuracy: 1.5)
        XCTAssertTrue((0..<470).contains(a128.beatOffsetMs), "beatOffsetMs=\(a128.beatOffsetMs)")
    }

    func testDetectsCamelotHarmonicKeyFromTonalChords() throws {
        // C major triad (C4, E4, G4) -> 8B
        let cMajor = synthBeatTrack(
            bpm: 120.0,
            durationSec: 12.0,
            freqsHz: [261.63, 329.63, 392.00]
        )
        XCTAssertEqual(try XCTUnwrap(MixScan.analyzePcmForMix(cMajor)).camelot, "8B")

        // A minor triad (A3, C4, E4) -> 8A
        let aMinor = synthBeatTrack(
            bpm: 120.0,
            durationSec: 12.0,
            freqsHz: [220.00, 261.63, 329.63]
        )
        XCTAssertEqual(try XCTUnwrap(MixScan.analyzePcmForMix(aMinor)).camelot, "8A")
    }

    func testDetectsIntroOutroAndGradualFadeBoundaries() throws {
        // 30 s track with 2.0 s leading silence and 3.0 s trailing silence
        let trimmed = synthBeatTrack(
            bpm: 120.0,
            durationSec: 30.0,
            leadingSilenceSec: 2.0,
            trailingSilenceSec: 3.0
        )
        let resTrimmed = try XCTUnwrap(MixScan.analyzePcmForMix(trimmed))
        let introEnd = try XCTUnwrap(resTrimmed.introEndMs)
        let introPeak = try XCTUnwrap(resTrimmed.introPeakMs)
        let outroStart = try XCTUnwrap(resTrimmed.outroStartMs)
        XCTAssertLessThanOrEqual(abs(introEnd - 2000), 250, "introEndMs=\(introEnd)")
        XCTAssertLessThanOrEqual(abs(outroStart - 27000), 300, "outroStartMs=\(outroStart)")
        XCTAssertGreaterThanOrEqual(introPeak, introEnd)

        // 120 s track with gradual 35 s fade-out (> 25 s window)
        let longFade = synthBeatTrack(
            bpm: 120.0,
            durationSec: 120.0,
            fadeOutSec: 35.0
        )
        let resLongFade = try XCTUnwrap(MixScan.analyzePcmForMix(longFade))
        let outroFade = try XCTUnwrap(resLongFade.outroFadeStartMs)
        let outroEnd = resLongFade.outroStartMs ?? 120_000
        XCTAssertTrue(
            outroFade >= 72_000 && outroFade < outroEnd,
            "Expected outroFadeStartMs (\(outroFade)) in 72000..<\(outroEnd)"
        )
    }

    func testFinalizeMixAnalysisStripsOutroWhenCapped() throws {
        let sample = MixAnalysisResult(
            bpm: 126.0,
            beatOffsetMs: 120,
            camelot: "9A",
            introEndMs: 2000,
            outroStartMs: 195_000,
            introPeakMs: 14_000,
            outroFadeStartMs: 180_000,
            mixAnalyzedAt: 9999,
            introBpm: 126.0, introDownbeatMs: 120, introGridConfidence: 0.8,
            outroBpm: 126.0, outroDownbeatMs: 180_120, outroGridConfidence: 0.8,
            audibleEndMs: 190_000
        )
        XCTAssertNil(MixScan.finalizeMixAnalysis(nil, capped: true))
        XCTAssertEqual(MixScan.finalizeMixAnalysis(sample, capped: false), sample)

        let stripped = try XCTUnwrap(MixScan.finalizeMixAnalysis(sample, capped: true))
        XCTAssertEqual(stripped.bpm, 126.0, accuracy: 0.0)
        XCTAssertEqual(stripped.beatOffsetMs, 120)
        XCTAssertEqual(stripped.camelot, "9A")
        XCTAssertEqual(stripped.introEndMs, 2000)
        XCTAssertEqual(stripped.introPeakMs, 14_000)
        XCTAssertEqual(stripped.mixAnalyzedAt, 9999)
        XCTAssertNil(stripped.outroStartMs)
        XCTAssertNil(stripped.outroFadeStartMs)
        XCTAssertEqual(stripped.introGridConfidence, 0.8)
        XCTAssertNil(stripped.outroGridConfidence)
        XCTAssertNil(stripped.audibleEndMs)
    }

    func testHeadAndTailAnalysisDetectsBpmKeyIntroAndOutroOnDisjointSlices() throws {
        // Build a 180 s synthetic track with 2 s leading silence and 3 s trailing silence,
        // then feed only the first 45 s and last 45 s to `analyzeHeadAndTailForMix`.
        let head = synthBeatTrack(
            bpm: 120.0,
            durationSec: 45.0,
            freqsHz: [261.63, 329.63, 392.00],
            leadingSilenceSec: 2.0
        )
        let tail = synthBeatTrack(
            bpm: 120.0,
            durationSec: 45.0,
            freqsHz: [261.63, 329.63, 392.00],
            trailingSilenceSec: 3.0
        )

        let result = try XCTUnwrap(
            MixScan.analyzeHeadAndTailForMix(
                head: head,
                tail: tail,
                tailStartSec: 135.0,
                totalDurationSec: 180.0,
                sampleRate: MixScan.sampleRate,
                now: 7777
            )
        )
        XCTAssertEqual(result.bpm, 120.0, accuracy: 1.0)
        XCTAssertEqual(result.camelot, "8B")
        XCTAssertEqual(result.mixAnalyzedAt, 7777)
        let introEnd = try XCTUnwrap(result.introEndMs)
        XCTAssertLessThanOrEqual(abs(introEnd - 2000), 250)
        let outroStart = try XCTUnwrap(result.outroStartMs)
        XCTAssertLessThanOrEqual(abs(outroStart - 177_000), 300)
    }
}
