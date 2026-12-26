import XCTest
@testable import Openfy

/// Loads `tests/fixtures/mix-contract.json`, the same fixture Vitest, Windows Openfy.Tests,
/// and Android MixContractTests use, and verifies every contract case within `tolerance`.
final class MixContractTests: XCTestCase {
    private enum JSONValue: Decodable {
        case string(String)
        case number(Double)
        case bool(Bool)
        case null

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let b = try? container.decode(Bool.self) {
                self = .bool(b)
            } else if let n = try? container.decode(Double.self) {
                self = .number(n)
            } else if let s = try? container.decode(String.self) {
                self = .string(s)
            } else {
                self = .null
            }
        }

        var stringValue: String? {
            if case let .string(s) = self { return s }
            return nil
        }

        var doubleValue: Double? {
            if case let .number(n) = self { return n }
            return nil
        }

        var boolValue: Bool? {
            if case let .bool(b) = self { return b }
            return nil
        }
    }

    private struct Fixture: Decodable {
        struct Constants: Decodable {
            let minBpmConfidence: Double
            let minKeyConfidence: Double
            let rateRecoverSeconds: Double
            let gaplessPreloadSeconds: Double
            let defaultTransitionMode: String
            let defaultCrossfadeSeconds: Double
            let minCrossfadeSeconds: Double
            let maxCrossfadeSeconds: Double
            let beatmatchMaxDiff: Double
            let preloadLeadSeconds: Double
            let defaultSmartDuration: Bool
            let minSmartDurationSeconds: Double
            let maxSmartOutroWindowSeconds: Double
            let minGridConfidence: Double
            let beatmatchBars: [Int]
            let fadeOutMinSeconds: Double
            let maxUnsyncedSeconds: Double
            let unanalyzedPreloadSeconds: Double
            let endingSampleMs: Int
        }

        struct CamelotCase: Decodable {
            let name: String
            let a: String?
            let b: String?
            let expectedDistance: Int?
            let expectedScore: Double
        }

        struct BpmMatchExpected: Decodable {
            let matchedToBpm: Double
            let ratio: Double
            let diffFraction: Double
        }

        struct BpmCase: Decodable {
            let name: String
            let fromBpm: Double?
            let toBpm: Double?
            let expectedMatch: BpmMatchExpected?
            let expectedScore: Double
        }

        struct TrackAnalysisDTO: Decodable {
            let bpm: Double
            let beatOffsetMs: Int
            let camelot: String
            let introEndMs: Int?
            let outroStartMs: Int?
            let introPeakMs: Int?
            let outroFadeStartMs: Int?
            let bpmConfidence: Double?
            let keyConfidence: Double?
            let analyzedAt: Int64?
            let introBpm: Double?
            let introDownbeatMs: Int?
            let introGridConfidence: Double?
            let outroBpm: Double?
            let outroDownbeatMs: Int?
            let outroGridConfidence: Double?
            let audibleEndMs: Int?

            func toModel() -> MixAnalysisResult {
                MixAnalysisResult(
                    bpm: bpm,
                    beatOffsetMs: beatOffsetMs,
                    camelot: camelot,
                    bpmConfidence: bpmConfidence,
                    keyConfidence: keyConfidence,
                    introEndMs: introEndMs,
                    outroStartMs: outroStartMs,
                    introPeakMs: introPeakMs,
                    outroFadeStartMs: outroFadeStartMs,
                    mixAnalyzedAt: analyzedAt ?? 0,
                    introBpm: introBpm,
                    introDownbeatMs: introDownbeatMs,
                    introGridConfidence: introGridConfidence,
                    outroBpm: outroBpm,
                    outroDownbeatMs: outroDownbeatMs,
                    outroGridConfidence: outroGridConfidence,
                    audibleEndMs: audibleEndMs
                )
            }
        }

        struct TrackInput: Decodable {
            let durationSec: Double
            let analysis: TrackAnalysisDTO?
            let albumId: String?
            let disc: Int?
            let trackNumber: Int?

            var metadata: TransitionTrackInput {
                TransitionTrackInput(albumId: albumId, disc: disc, trackNumber: trackNumber)
            }
        }

        struct PlanOptions: Decodable {
            let mode: String
            let crossfadeSeconds: Double
            let inOrder: Bool?
            let smartDuration: Bool?
        }

        struct PlanExpected: Decodable {
            let kind: String
            let durationSec: Double
            let outgoingStartSec: Double
            let incomingStartSec: Double
            let bassSwap: Bool
            let initialPlaybackRate: Double
            let rateHoldSec: Double
            let rateRecoverSec: Double
            let targetPlaybackRate: Double
            let preloadLeadSec: Double
            let compatibilityScore: Double
            let outCurvePower: Double
            let inCurvePower: Double
            let outHold: Double
            let watchEnding: Bool
            let reason: String
        }

        struct PlanCase: Decodable {
            let name: String
            let outgoing: TrackInput
            let incoming: TrackInput
            let options: PlanOptions
            let expected: PlanExpected
        }

        struct EqualPowerCase: Decodable {
            let progress: Double
            let outGain: Double
            let inGain: Double
        }

        struct EqualPowerCurvedCase: Decodable {
            let progress: Double
            let outCurvePower: Double
            let inCurvePower: Double
            let outGain: Double
            let inGain: Double
        }

        struct EqualPowerHoldCase: Decodable {
            let progress: Double
            let outHold: Double
            let outGain: Double
            let inGain: Double
        }

        struct EndingWatchCase: Decodable {
            let name: String
            let durationSec: Double
            let start: Double
            let levels: [[Double]]
            let firesAtSample: Int?
        }

        struct ShuffleModes: Decodable {
            struct NormalizeCase: Decodable {
                let mode: String?
                let legacyShuffle: Bool
                let expected: String
            }
            struct CycleCase: Decodable {
                let current: String
                let next: String
            }
            let normalize: [NormalizeCase]
            let cycle: [CycleCase]
        }

        struct TransitionSettings: Decodable {
            struct ModeSanitizeCase: Decodable {
                let input: JSONValue
                let expected: String
            }
            struct CrossfadeSanitizeCase: Decodable {
                let input: JSONValue
                let expected: Double
            }
            struct SmartDurationSanitizeCase: Decodable {
                let input: JSONValue
                let expected: Bool
            }
            let modeSanitize: [ModeSanitizeCase]
            let crossfadeSanitize: [CrossfadeSanitizeCase]
            let smartDurationSanitize: [SmartDurationSanitizeCase]
        }

        let tolerance: Double
        let constants: Constants
        let camelotDistance: [CamelotCase]
        let bpmCompatibility: [BpmCase]
        let transitionPlans: [PlanCase]
        let smartTransitionPlans: [PlanCase]
        let equalPower: [EqualPowerCase]
        let equalPowerCurved: [EqualPowerCurvedCase]
        let equalPowerHold: [EqualPowerHoldCase]
        let endingWatch: [EndingWatchCase]
        let shuffleModes: ShuffleModes
        let transitionSettings: TransitionSettings
    }

    private func loadFixture() throws -> Fixture {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "mix-contract", withExtension: "json", subdirectory: "fixtures")
        )
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testInvalidConfidenceDoesNotEnableBeatmatchOrAffectShuffle() {
        let old = MixAnalysisResult(bpm: 120, beatOffsetMs: 0, camelot: "8A")
        var invalid = old
        invalid.bpmConfidence = .nan
        invalid.keyConfidence = .infinity
        XCTAssertEqual(MixAnalysis.trackCompatibilityScore(old, invalid), 0.5)
        XCTAssertEqual(MixAnalysis.trackCompatibilityScore(old, old), 1)
        for smart in [true, false] {
            let plan = MixAnalysis.computeTransitionPlan(trackA: old, trackB: invalid, durationASec: 120,
                                                         durationBSec: 120, mode: .automix, smartDuration: smart)
            XCTAssertEqual(plan.kind, .crossfade)
        }
    }

    func testConstantsMatchContract() throws {
        let f = try loadFixture()
        let tol = f.tolerance
        XCTAssertEqual(MixConstants.minBpmConfidence, f.constants.minBpmConfidence, accuracy: tol)
        XCTAssertEqual(MixConstants.minKeyConfidence, f.constants.minKeyConfidence, accuracy: tol)
        XCTAssertEqual(MixConstants.rateRecoverSeconds, f.constants.rateRecoverSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.gaplessPreloadSeconds, f.constants.gaplessPreloadSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.defaultTransitionMode.wire, f.constants.defaultTransitionMode)
        XCTAssertEqual(MixConstants.defaultCrossfadeSeconds, f.constants.defaultCrossfadeSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.minCrossfadeSeconds, f.constants.minCrossfadeSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.maxCrossfadeSeconds, f.constants.maxCrossfadeSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.beatmatchMaxDiff, f.constants.beatmatchMaxDiff, accuracy: tol)
        XCTAssertEqual(MixConstants.maxBeatmatchDelta, f.constants.beatmatchMaxDiff, accuracy: tol)
        XCTAssertEqual(MixConstants.preloadLeadSeconds, f.constants.preloadLeadSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.defaultSmartDuration, f.constants.defaultSmartDuration)
        XCTAssertEqual(MixConstants.minSmartDurationSeconds, f.constants.minSmartDurationSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.maxSmartOutroWindowSeconds, f.constants.maxSmartOutroWindowSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.minGridConfidence, f.constants.minGridConfidence, accuracy: tol)
        XCTAssertEqual(MixConstants.beatmatchBars, f.constants.beatmatchBars)
        XCTAssertEqual(MixConstants.fadeOutMinSeconds, f.constants.fadeOutMinSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.maxUnsyncedSeconds, f.constants.maxUnsyncedSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.unanalyzedPreloadSeconds, f.constants.unanalyzedPreloadSeconds, accuracy: tol)
        XCTAssertEqual(MixConstants.endingSampleMs, f.constants.endingSampleMs)
    }

    func testCamelotDistanceAndScoresMatchContract() throws {
        let f = try loadFixture()
        let tol = f.tolerance
        XCTAssertFalse(f.camelotDistance.isEmpty)
        for item in f.camelotDistance {
            XCTAssertEqual(MixAnalysis.camelotDistance(item.a, item.b), item.expectedDistance, "\(item.name) distance")
            XCTAssertEqual(
                MixAnalysis.camelotCompatibilityScore(item.a, item.b),
                item.expectedScore,
                accuracy: tol,
                "\(item.name) score"
            )
        }
    }

    func testBpmCompatibilityMatchesContract() throws {
        let f = try loadFixture()
        let tol = f.tolerance
        XCTAssertFalse(f.bpmCompatibility.isEmpty)
        for item in f.bpmCompatibility {
            let actualMatch: BpmMatchResult?
            if let from = item.fromBpm, let to = item.toBpm {
                actualMatch = MixAnalysis.bpmMatch(fromBpm: from, toBpm: to)
            } else {
                actualMatch = nil
            }
            if let expected = item.expectedMatch {
                let actual = try XCTUnwrap(actualMatch, "\(item.name) expected non-null match")
                XCTAssertEqual(actual.matchedToBpm, expected.matchedToBpm, accuracy: tol, "\(item.name) matchedToBpm")
                XCTAssertEqual(actual.ratio, expected.ratio, accuracy: tol, "\(item.name) ratio")
                XCTAssertEqual(actual.diffFraction, expected.diffFraction, accuracy: tol, "\(item.name) diffFraction")
            } else {
                XCTAssertNil(actualMatch, "\(item.name) expected nil match")
            }
            XCTAssertEqual(
                MixAnalysis.bpmCompatibilityScore(item.fromBpm, item.toBpm),
                item.expectedScore,
                accuracy: tol,
                "\(item.name) score"
            )
        }
    }

    private func verifyPlans(_ cases: [Fixture.PlanCase], tol: Double) {
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let plan = MixAnalysis.computeTransitionPlan(
                trackA: item.outgoing.analysis?.toModel(),
                trackB: item.incoming.analysis?.toModel(),
                durationASec: item.outgoing.durationSec,
                durationBSec: item.incoming.durationSec,
                mode: MixAnalysis.sanitizeTransitionMode(item.options.mode),
                crossfadeSeconds: item.options.crossfadeSeconds,
                smartDuration: item.options.smartDuration ?? false,
                outgoing: item.outgoing.metadata,
                incoming: item.incoming.metadata,
                inOrder: item.options.inOrder ?? false
            )
            let exp = item.expected
            XCTAssertEqual(plan.kind.wire, exp.kind, "\(item.name) kind")
            XCTAssertEqual(plan.durationSec, exp.durationSec, accuracy: tol, "\(item.name) durationSec")
            XCTAssertEqual(plan.outgoingStartSec, exp.outgoingStartSec, accuracy: tol, "\(item.name) outgoingStartSec")
            XCTAssertEqual(plan.incomingStartSec, exp.incomingStartSec, accuracy: tol, "\(item.name) incomingStartSec")
            XCTAssertEqual(plan.bassSwap, exp.bassSwap, "\(item.name) bassSwap")
            XCTAssertEqual(plan.initialPlaybackRate, exp.initialPlaybackRate, accuracy: tol, "\(item.name) initialPlaybackRate")
            XCTAssertEqual(plan.rateHoldSec, exp.rateHoldSec, accuracy: tol, item.name)
            XCTAssertEqual(plan.rateRecoverSec, exp.rateRecoverSec, accuracy: tol, item.name)
            XCTAssertEqual(plan.targetPlaybackRate, exp.targetPlaybackRate, accuracy: tol, "\(item.name) targetPlaybackRate")
            XCTAssertEqual(plan.preloadLeadSec, exp.preloadLeadSec, accuracy: tol, "\(item.name) preloadLeadSec")
            XCTAssertEqual(plan.compatibilityScore, exp.compatibilityScore, accuracy: tol, "\(item.name) compatibilityScore")
            XCTAssertEqual(plan.outCurvePower, exp.outCurvePower, accuracy: tol, "\(item.name) outCurvePower")
            XCTAssertEqual(plan.inCurvePower, exp.inCurvePower, accuracy: tol, "\(item.name) inCurvePower")
            XCTAssertEqual(plan.outHold, exp.outHold, accuracy: tol, "\(item.name) outHold")
            XCTAssertEqual(plan.watchEnding, exp.watchEnding, "\(item.name) watchEnding")
            XCTAssertEqual(plan.reason, exp.reason, "\(item.name) reason")
        }
    }

    func testManualTransitionPlansMatchContract() throws {
        let f = try loadFixture()
        verifyPlans(f.transitionPlans, tol: f.tolerance)
    }

    func testSmartTransitionPlansMatchContract() throws {
        let f = try loadFixture()
        verifyPlans(f.smartTransitionPlans, tol: f.tolerance)
    }

    func testEqualPowerAndCurvedGainsMatchContract() throws {
        let f = try loadFixture()
        let tol = f.tolerance
        XCTAssertFalse(f.equalPower.isEmpty)
        for item in f.equalPower {
            let gains = MixAnalysis.equalPowerGains(progress: item.progress)
            XCTAssertEqual(gains.outGain, item.outGain, accuracy: tol)
            XCTAssertEqual(gains.inGain, item.inGain, accuracy: tol)
        }
        XCTAssertFalse(f.equalPowerCurved.isEmpty)
        for item in f.equalPowerCurved {
            let gains = MixAnalysis.equalPowerGains(
                progress: item.progress,
                outCurvePower: item.outCurvePower,
                inCurvePower: item.inCurvePower
            )
            XCTAssertEqual(gains.outGain, item.outGain, accuracy: tol)
            XCTAssertEqual(gains.inGain, item.inGain, accuracy: tol)
        }
    }

    func testHeldGainAndEndingWatchMatchContract() throws {
        let f = try loadFixture()
        XCTAssertFalse(f.equalPowerHold.isEmpty)
        for item in f.equalPowerHold {
            let gains = MixAnalysis.equalPowerGains(progress: item.progress, outHold: item.outHold)
            XCTAssertEqual(gains.outGain, item.outGain, accuracy: f.tolerance)
            XCTAssertEqual(gains.inGain, item.inGain, accuracy: f.tolerance)
        }
        XCTAssertFalse(f.endingWatch.isEmpty)
        for item in f.endingWatch {
            var watch = EndingWatch(durationSec: item.durationSec)
            var fired: Int?
            var i = 0
            while fired == nil {
                let t = item.start + Double(i) / 10
                if t > item.durationSec + 1e-9 { break }
                var k = 0
                while k < item.levels.count - 2 && item.levels[k + 1][0] <= t { k += 1 }
                let from = item.levels[k], to = item.levels[k + 1]
                let share = min(1, max(0, (t - from[0]) / (to[0] - from[0])))
                let db = from[1] + (to[1] - from[1]) * share
                if watch.sample(positionSec: t, level: db <= -80 ? 0 : pow(10, db / 20)) { fired = i }
                i += 1
            }
            XCTAssertEqual(fired, item.firesAtSample, item.name)
        }
    }

    func testShuffleModesAndTransitionSettingsMatchContract() throws {
        let f = try loadFixture()
        let tol = f.tolerance
        for item in f.shuffleModes.normalize {
            XCTAssertEqual(
                MixAnalysis.normalizeShuffleMode(item.mode, legacyShuffle: item.legacyShuffle).wire,
                item.expected
            )
        }
        for item in f.shuffleModes.cycle {
            let cur = MixAnalysis.normalizeShuffleMode(item.current)
            XCTAssertEqual(MixAnalysis.nextShuffleMode(cur).wire, item.next)
        }
        for item in f.transitionSettings.modeSanitize {
            XCTAssertEqual(MixAnalysis.sanitizeTransitionMode(item.input.stringValue).wire, item.expected)
        }
        for item in f.transitionSettings.crossfadeSanitize {
            XCTAssertEqual(MixAnalysis.sanitizeCrossfadeSeconds(item.input.doubleValue), item.expected, accuracy: tol)
        }
        for item in f.transitionSettings.smartDurationSanitize {
            XCTAssertEqual(MixAnalysis.sanitizeSmartDuration(item.input.boolValue), item.expected)
        }
    }

    // MARK: - SmartQueue parity tests

    private struct TestQueueItem: Equatable, Hashable {
        let queueId: String
        let songId: String
    }

    func testSmartQueueRestoresOriginalOrderIncludingDuplicates() {
        let orig = [
            TestQueueItem(queueId: "q1", songId: "a"),
            TestQueueItem(queueId: "q2", songId: "b"),
            TestQueueItem(queueId: "q3", songId: "a"),
            TestQueueItem(queueId: "q4", songId: "c"),
            TestQueueItem(queueId: "q5", songId: "d")
        ]
        let originalKeys = orig.map(\.queueId)

        let shuffled = SmartQueue.orderPending(
            entries: orig,
            index: 1,
            originalOrder: originalKeys,
            mode: .shuffle,
            entryKeyOf: \.queueId,
            random: { 0.37 }
        )
        XCTAssertEqual(Array(shuffled.prefix(2)), Array(orig.prefix(2)))
        XCTAssertEqual(Set(shuffled), Set(orig))

        let restored = SmartQueue.orderPending(
            entries: shuffled,
            index: 1,
            originalOrder: originalKeys,
            mode: .off,
            entryKeyOf: \.queueId
        )
        XCTAssertEqual(restored, orig)
    }

    func testSmartQueuePrefersCompatibleTracksAndWidensEveryFifthStep() {
        var analyses: [String: MixAnalysisResult] = [
            "s0": MixAnalysisResult(bpm: 120.0, beatOffsetMs: 0, camelot: "8A"),
            "far1": MixAnalysisResult(bpm: 175.0, beatOffsetMs: 0, camelot: "2B")
        ]
        for i in 1...10 {
            analyses["compat\(i)"] = MixAnalysisResult(bpm: 120.0 + Double(i) * 0.1, beatOffsetMs: 0, camelot: "8A")
        }
        let queue = ["s0"] + (1...10).map { "compat\($0)" } + ["far1"]

        let smart = SmartQueue.orderPending(
            entries: queue,
            index: 0,
            originalOrder: queue,
            mode: .smart,
            analysisFor: { analyses[$0] },
            random: { 0.999999 }
        )
        XCTAssertEqual(smart.count, queue.count)
        XCTAssertEqual(Set(smart), Set(queue))
        XCTAssertEqual(smart[6], "far1")

        let roundSmart = SmartQueue.mixNextRound(
            entries: queue,
            mode: .smart,
            analysisFor: { analyses[$0] },
            random: { 0.25 }
        )
        XCTAssertEqual(roundSmart.count, queue.count)
        XCTAssertEqual(Set(roundSmart), Set(queue))
        XCTAssertNotEqual(roundSmart.first, queue.last)
    }
}
