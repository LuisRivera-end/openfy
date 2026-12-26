import XCTest
@testable import Openfy

private let rate = 22_050
private let modulus = 2_147_483_647

private func hertz(_ midi: Int) -> Double { 440.0 * pow(2.0, Double(midi - 69) / 12.0) }
private func tone(_ hz: Double, _ t: Double) -> Double { sin(2.0 * Double.pi * hz * t) }

/// Mono buffer that adds sounds like a JavaScript `Float32Array`. Raw memory keeps debug builds fast enough.
private final class Track {
    let count: Int
    private let samples: UnsafeMutablePointer<Float>

    init(seconds: Int) {
        count = seconds * rate
        samples = .allocate(capacity: count)
        samples.initialize(repeating: 0, count: count)
    }

    deinit { samples.deallocate() }

    var pcm: [Float] { Array(UnsafeBufferPointer(start: samples, count: count)) }

    func add(_ i: Int, _ value: Double) { samples[i] = Float(Double(samples[i]) + value) }
    func scale(_ i: Int, _ gain: Double) { samples[i] = Float(Double(samples[i]) * gain) }

    /// Adds `sound(time)` from second `at`; samples before the start are skipped without calling it.
    func add(at: Double, length: Double, _ sound: (Double) -> Double) {
        let start = Int(mixJsRound(at * Double(rate)))
        let end = min(Int(mixJsRound(length * Double(rate))), count - start)
        var i = max(0, -start)
        while i < end {
            add(start + i, sound(Double(i) / Double(rate)))
            i += 1
        }
    }
}

/// Same synthetic songs as tests/helpers/mix-songs.ts.
private struct Song: Decodable {
    var name: String
    var bpm: Double
    var first: Double
    var style: String
    var seed: Int
    var durationSec: Int
    var mixes: Bool
    var ambiguous: Bool?
    var beatsPerBar: Int?
    var chordEvery: Int?
    var push: Double?
    var mask: Double?
    var drift: Double?
    var fadeFrom: Double?

    static func club(duration: Int, fadeFrom: Double? = nil) -> Song {
        Song(name: "club", bpm: 126, first: 0.4, style: "club", seed: 5, durationSec: duration, mixes: true, fadeFrom: fadeFrom)
    }

    func synthesize() -> (pcm: [Float], beats: [Double]) {
        let track = Track(seconds: durationSec)
        var state = seed
        func noise() -> Double {
            state = state * 16_807 % modulus
            return Double(state) / Double(modulus) * 2.0 - 1.0
        }
        if style == "noise" {
            for i in 0..<track.count { track.add(i, 0.2 * noise()) }
            return (track.pcm, [])
        }
        let perBar = beatsPerBar ?? 4
        let roots = style == "minor" ? [220, 174.61, 130.81, 196] : [130.81, 196, 220, 174.61]
        var beats: [Double] = []
        var at = first
        var b = 0
        while at < Double(durationSec) {
            beats.append(at)
            let wander = 1.0 + (drift ?? 0) * sin(Double(b) / 40.0)
            let period = 60.0 / (bpm * wander)
            if style != "pad" { drums(track, at: at, period: period, beat: b % perBar, perBar: perBar, noise: noise) }
            let every = style == "pad" ? 0 : chordEvery ?? perBar
            let start = Int(mixJsRound(at * Double(rate)))
            let length = period * Double(rate)
            var i = 0
            while Double(i) < length && start + i < track.count {
                var root = 220.0
                if every > 0 {
                    let position = Double(b) + Double(i) / length + (push ?? 0)
                    root = roots[Int(floor(position / Double(every))) % 4]
                }
                let t = Double(start + i) / Double(rate)
                track.add(start + i, 0.06 * (tone(root, t) + tone(root * 1.2, t) + tone(root * 1.5, t)))
                i += 1
            }
            at += period
            b += 1
        }
        if let mask { for i in 0..<track.count { track.add(i, mask * noise()) } }
        if let fadeFrom {
            let length = Double(durationSec) - fadeFrom
            for i in Int(mixJsRound(fadeFrom * Double(rate)))..<track.count {
                track.scale(i, max(0.0, 1.0 - (Double(i) / Double(rate) - fadeFrom) / length))
            }
        }
        return (track.pcm, beats)
    }

    private func drums(_ track: Track, at: Double, period: Double, beat: Int, perBar: Int, noise: () -> Double) {
        let kick: Bool
        if perBar == 3 || style == "sparse" { kick = beat == 0 } else { kick = style != "rock" || beat % 2 == 0 }
        let snare = perBar == 3 ? beat != 0 : beat % 2 == 1
        let human = style == "rock" ? Int(mixJsRound(noise() * 0.006 * Double(rate))) : 0
        let start = Int(mixJsRound(at * Double(rate))) + human
        var i = 0
        while Double(i) < Double(rate) * 0.25 {
            let j = start + i
            if j >= 0 && j < track.count {
                let t = Double(i) / Double(rate)
                if kick {
                    let cycles = 55.0 * t + 2.0 * (1.0 - exp(-30.0 * t))
                    track.add(j, 0.55 * exp(-18.0 * t) * tone(1.0, cycles))
                }
                if snare { track.add(j, 0.3 * exp(-25.0 * t) * noise()) }
            }
            i += 1
        }
        let hat = Int(mixJsRound((at + period / 2.0) * Double(rate)))
        i = 0
        while Double(i) < Double(rate) * 0.05 && hat + i < track.count {
            track.add(hat + i, 0.12 * exp(-80.0 * Double(i) / Double(rate)) * noise())
            i += 1
        }
    }
}

/// Same random arrangements as tests/helpers/mix-arrangements.ts; the order of the random draws matters.
private struct Arrangement {
    let bpm: Double
    let first: Double
    let pcm: [Float]

    init(seed: Int, perBar: Int) {
        let seconds = 45
        var s = seed * 7919 % modulus
        if s == 0 { s = 1 }
        func u() -> Double {
            s = s * 48_271 % modulus
            return Double(s) / Double(modulus)
        }
        func pick<T>(_ list: [T]) -> T { list[Int(floor(u() * Double(list.count)))] }
        for _ in 0..<5 { _ = u() }
        let bpm = 78.0 + u() * 70.0
        let beat = 60.0 / bpm
        let first = u() * 1.2
        let track = Track(seconds: seconds)
        let kick = pick(["four", "four", "rock", "sync", "one"])
        let snare = pick([0.08, 0.15, 0.25, 0.3, 0.0])
        let halfTime = u() < 0.12
        let bass = pick(["off", "eight", "root", "sync", "walk"])
        let bassAmp = 0.08 + u() * 0.2
        let chord = pick(["saw", "saw", "pluck", "sine", "none"])
        var every = pick([4, 4, 4, 2, 8, 0])
        let push = pick([0.0, 0.0, 0.0, 0.0, 0.5, 1.0])
        let hats: [Double] = pick([[0.5], [0.0, 0.5], [0.0, 0.25, 0.5, 0.75], []])
        let hatAmp = 0.03 + u() * 0.12
        let lead = u() < 0.6
        let vocal = u() < 0.5
        var noise = seed * 31 % modulus
        if noise == 0 { noise = 3 }
        func w() -> Double {
            noise = noise * 16_807 % modulus
            return Double(noise) / 1_073_741_823.5 - 1.0
        }
        let key = 55 + Int(floor(u() * 12.0))
        let minor = u() < 0.5
        let minorChords = [[0, 3, 7], [-4, 0, 3], [3, 7, 10], [-2, 2, 5], [5, 8, 12]]
        let majorChords = [[0, 4, 7], [-3, 0, 4], [-7, -3, 0], [-5, -1, 2], [2, 5, 9]]
        if perBar == 3 && every > 0 { every = 3 }
        var progression: [[Int]] = []
        for _ in 0..<4 { progression.append(pick(minor ? minorChords : majorChords)) }
        let scale = minor ? [0, 3, 5, 7, 10] : [0, 2, 4, 7, 9]
        var riff: [Int] = []
        for _ in 0..<16 { riff.append(u() < 0.55 ? Int(floor(u() * 5.0)) : -1) }
        var sync: [Bool] = []
        for i in 0..<8 { sync.append(i == 0 || u() < 0.4) }
        var kickSync: [Double] = [0.0]
        kickSync.append(pick([1.5, 2.5]))
        kickSync.append(pick([2.0, 2.5, 3.5]))

        func chordAt(_ b: Double) -> [Int] {
            guard every > 0 else { return progression[0] }
            let index = Int(floor((b + push) / Double(every))) % 4
            return progression[(index + 4) % 4]
        }
        func kickHit(_ t: Double) {
            track.add(at: t, length: 0.3) { v in
                let cycles = 48.0 * v + 2.6 * (1.0 - exp(-32.0 * v))
                return 0.5 * exp(-13.0 * v) * tone(1.0, cycles)
            }
        }
        func bassHit(_ t: Double, _ b: Double, _ length: Double) {
            let f = hertz(key + chordAt(b)[0] - 24)
            track.add(at: t, length: length) { v in
                let level = bassAmp * min(1.0, v * 200.0) * exp(-3.0 * v)
                return level * (tone(f, v) + 0.4 * tone(2.0 * f, v))
            }
        }
        var b = 0
        while first + Double(b) * beat < Double(seconds) {
            let t = first + Double(b) * beat
            let position = Double(b)
            let k = b % perBar
            switch kick {
            case "four": kickHit(t)
            case "rock": if k == 0 || (perBar != 3 && k % 2 == 0) { kickHit(t) }
            case "one": if k == 0 { kickHit(t) }
            default: for q in kickSync where Int(floor(q)) == k { kickHit(t + (q - floor(q)) * beat) }
            }
            let snareHere = perBar == 3 ? k > 0 : (halfTime ? k == 2 : k % 2 == 1)
            if snare > 0 && snareHere {
                var low = 0.0
                track.add(at: t, length: 0.22) { v in
                    let q = w()
                    low += 0.5 * (q - low)
                    let body = 0.6 * exp(-26.0 * v) * tone(190.0, v)
                    return snare * (exp(-20.0 * v) * (q - low) + body)
                }
            }
            for h in hats {
                var previous = 0.0
                track.add(at: t + h * beat, length: 0.07) { v in
                    let q = w()
                    let d = q - previous
                    previous = q
                    return hatAmp * exp(-65.0 * v) * d
                }
            }
            switch bass {
            case "off": bassHit(t + beat / 2.0, position + 0.5, beat * 0.4)
            case "eight":
                bassHit(t, position, beat * 0.4)
                bassHit(t + beat / 2.0, position + 0.5, beat * 0.4)
            case "root": if k == 0 { bassHit(t, position, beat * 3.5) }
            case "walk": bassHit(t, position, beat * 0.9)
            default:
                for h in 0..<2 where sync[k * 2 + h] {
                    bassHit(t + Double(h) * beat / 2.0, position + Double(h) / 2.0, beat * 0.45)
                }
            }
            let step = every > 0 ? every : perBar
            let pluck = chord == "pluck"
            if chord != "none" && (pluck || b % step == 0) {
                let length = pluck ? beat * 0.8 : Double(step) * beat
                let start = pluck ? t : t - push * beat
                let harmonics = chord == "saw" ? 6 : 2
                for note in chordAt((pluck ? position : position - push) + 1e-6) {
                    let f = hertz(key + note)
                    track.add(at: start, length: length) { v in
                        var q = 0.0
                        for h in 1...harmonics { q += tone(f * Double(h), v) / (Double(h * h) * 0.8) }
                        let edges = min(1.0, min(v * 40.0, (length - v) * 30.0))
                        return 0.045 * q * edges * (pluck ? exp(-4.0 * v) : 1.0)
                    }
                }
            }
            if lead {
                for q in 0..<4 where riff[k * 4 + q] >= 0 {
                    let f = hertz(key + 12 + scale[riff[k * 4 + q]])
                    track.add(at: t + Double(q) * beat / 4.0, length: 0.3) { v in
                        let level = 0.06 * exp(-9.0 * v) * min(1.0, v * 400.0)
                        return level * (tone(f, v) + 0.5 * tone(2.0 * f, v))
                    }
                }
            }
            if vocal && u() < 0.5 {
                let f = hertz(key + pick(scale) + 12)
                let delay = (u() - 0.3) * beat * 0.4
                let length = beat * (0.5 + u())
                track.add(at: t + delay, length: length) { v in
                    let level = 0.07 * min(1.0, v * 25.0) * exp(-1.5 * v)
                    let voice = sin(2.0 * Double.pi * f * v + 0.8 * tone(5.5, v))
                    return level * (voice + 0.5 * tone(2.0 * f, v) + 0.3 * tone(3.0 * f, v))
                }
            }
            b += 1
        }
        self.bpm = bpm
        self.first = first
        pcm = track.pcm
    }
}

/// Twin of tests/unit/mix-grid.test.ts. Split in parts because the workflow stops any test after 60 s.
final class MixGridTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Arrangements: Decodable {
            let firstSeed: Int
            let count: Int
            let minAccepted: Int
            let waltzes: Int
        }
        let maxBeatErrorMs: Double
        struct Ending: Decodable {
            let name: String
            let gain: [[Double]]
            let fadeStartSec: Double
            let audibleEndSec: Double
        }

        let arrangements: Arrangements
        let endings: [Ending]
        let songs: [Song]
    }

    private struct End {
        let bpm: Double?
        let downbeatMs: Int?
        let confidence: Double?
        let from: Double
        let to: Double
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "mix-grid-contract", withExtension: "json", subdirectory: "fixtures")
        )
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    /// Runs `work` for every index on all cores and returns what each one gave, in order.
    private func parallel<T>(_ count: Int, _ work: @escaping (Int) -> T) -> [T] {
        let lock = NSLock()
        var results: [Int: T] = [:]
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let value = work(i)
            lock.withLock { results[i] = value }
        }
        return (0..<count).compactMap { results[$0] }
    }

    private func problems(
        _ song: Song, _ analysis: MixAnalysisResult?, beats: [Double], maxError: Double,
        lead: Double = 0, trail: Double = 0, duration: Int? = nil
    ) -> [String] {
        guard let analysis else { return ["\(song.name): no analysis"] }
        let total = Double(duration ?? song.durationSec)
        let ends = [
            End(bpm: analysis.introBpm, downbeatMs: analysis.introDownbeatMs, confidence: analysis.introGridConfidence,
                from: max(lead, song.first), to: 20),
            End(bpm: analysis.outroBpm, downbeatMs: analysis.outroDownbeatMs, confidence: analysis.outroGridConfidence,
                from: total - 20, to: total - trail),
        ]
        var found: [String] = []
        for end in ends {
            let label = "\(song.name) \(end.from)"
            guard let bpm = end.bpm, let downbeatMs = end.downbeatMs, let confidence = end.confidence else {
                found.append("\(label): no grid")
                continue
            }
            let sure = confidence >= MixConstants.minGridConfidence
            if song.ambiguous != true && sure != song.mixes { found.append("\(label): confidence \(confidence)") }
            guard sure else { continue }
            func nearest(_ at: Double) -> Int {
                var best = 0
                for i in beats.indices where abs(beats[i] - at) < abs(beats[best] - at) { best = i }
                return best
            }
            let downbeat = Double(downbeatMs) / 1000.0
            var worst = 0.0
            for k in -80...80 {
                let at = downbeat + Double(k) * 60.0 / bpm
                if at >= end.from + 0.5 && at <= end.to - 0.5 { worst = max(worst, abs(beats[nearest(at)] - at) * 1000.0) }
            }
            if worst >= maxError { found.append("\(label): \(worst) ms away") }
            let beat = nearest(downbeat) % (song.beatsPerBar ?? 4)
            if song.push != 1 && beat != 0 { found.append("\(label): starts on beat \(beat)") }
        }
        return found
    }

    private static func bothWays(_ pcm: [Float], duration: Int) -> [MixAnalysisResult?] {
        let at = duration - 45
        return [
            MixScan.analyzePcmForMix(pcm, now: 1),
            MixScan.analyzeHeadAndTailForMix(
                head: Array(pcm[0..<(45 * rate)]), tail: Array(pcm[(at * rate)...]),
                tailStartSec: Double(at), totalDurationSec: Double(duration), now: 1
            ),
        ]
    }

    private func checkSongs(part: Int, of parts: Int) throws {
        let fixture = try fixture()
        let songs = fixture.songs.enumerated().filter { $0.offset % parts == part }.map(\.element)
        XCTAssertFalse(songs.isEmpty)
        let found = parallel(songs.count) { i -> [String] in
            let (pcm, beats) = songs[i].synthesize()
            return Self.bothWays(pcm, duration: songs[i].durationSec).flatMap {
                self.problems(songs[i], $0, beats: beats, maxError: fixture.maxBeatErrorMs)
            }
        }
        XCTAssertEqual(found.flatMap { $0 }, [])
    }

    func testGridOfBothEndsPart1() throws { try checkSongs(part: 0, of: 5) }
    func testGridOfBothEndsPart2() throws { try checkSongs(part: 1, of: 5) }
    func testGridOfBothEndsPart3() throws { try checkSongs(part: 2, of: 5) }
    func testGridOfBothEndsPart4() throws { try checkSongs(part: 3, of: 5) }
    func testGridOfBothEndsPart5() throws { try checkSongs(part: 4, of: 5) }

    func testIgnoresSilenceAroundTheMusic() throws {
        let fixture = try fixture()
        var song = fixture.songs[0]
        song.durationSec = 100
        let (pcm, beats) = song.synthesize()
        let padded = [Float](repeating: 0, count: 3 * rate) + pcm + [Float](repeating: 0, count: 4 * rate)
        let analysis = try XCTUnwrap(MixScan.analyzePcmForMix(padded, now: 1))
        XCTAssertEqual(
            problems(song, analysis, beats: beats.map { $0 + 3 }, maxError: fixture.maxBeatErrorMs, lead: 3, trail: 4, duration: 107),
            []
        )
        let end = try XCTUnwrap(analysis.audibleEndMs)
        XCTAssertEqual(Double(end), 103_000, accuracy: 150)
    }

    func testNeedsEnoughAudioAndATempo() throws {
        let silence = [Float](repeating: 0, count: 20 * rate)
        XCTAssertNil(MixGrid.fitSection(Array(silence[0..<(11 * rate)]), sampleRate: rate, approxBpm: 120, atStart: true))
        XCTAssertNil(MixGrid.fitSection(silence, sampleRate: rate, approxBpm: 0, atStart: false))
        let broken = [Float](repeating: .nan, count: 20 * rate)
        let grid = try XCTUnwrap(MixGrid.fitSection(broken, sampleRate: rate, approxBpm: 120, atStart: false))
        XCTAssertEqual(grid.confidence, 0)
    }

    /// How far, in beats, the chosen bar start is from a real one; only for the arrangements it is sure about.
    private func sureArrangements(firstSeed: Int, count: Int, perBar: Int) -> [Double] {
        parallel(count) { i -> Double? in
            let seed = firstSeed + i
            let song = Arrangement(seed: seed, perBar: perBar)
            guard let grid = MixGrid.fitSection(song.pcm, sampleRate: rate, approxBpm: song.bpm * 1.001, atStart: seed % 2 == 0),
                  grid.confidence >= MixConstants.minGridConfidence else { return nil }
            let beat = (grid.downbeatSec - song.first) * song.bpm / 60.0
            return abs(beat - mixJsRound(beat / 4.0) * 4.0)
        }.compactMap { $0 }
    }

    func testIsRightWheneverItIsSureAboutVariedArrangements() throws {
        let rules = try fixture().arrangements
        let sure = sureArrangements(firstSeed: rules.firstSeed, count: rules.count, perBar: 4)
        XCTAssertEqual(sure.filter { $0 > 0.06 }, [])
        XCTAssertGreaterThanOrEqual(sure.count, rules.minAccepted)
    }

    func testIsNotSureAboutAWaltz() throws {
        let rules = try fixture().arrangements
        XCTAssertEqual(sureArrangements(firstSeed: rules.firstSeed, count: rules.waltzes, perBar: 3), [])
    }

    func testFindsWhereAFadeStopsBeingHeard() throws {
        for seconds in [5.0, 20.0] {
            let from = 120.0 - seconds
            let (pcm, _) = Song.club(duration: 120, fadeFrom: from).synthesize()
            // A linear fade is 15 dB down when 17.8 % of the level is left.
            let real = (from + seconds * (1.0 - pow(10.0, -15.0 / 20.0))) * 1000.0
            for result in Self.bothWays(pcm, duration: 120) {
                let analysis = try XCTUnwrap(result)
                let end = try XCTUnwrap(analysis.audibleEndMs)
                XCTAssertEqual(Double(end), real, accuracy: 300)
                XCTAssertLessThanOrEqual(try XCTUnwrap(analysis.outroFadeStartMs), end)
            }
        }
    }

    func testFollowsTheEndingsOfTheSharedContract() throws {
        let (music, _) = Song.club(duration: 120).synthesize()
        for ending in try fixture().endings {
            var pcm = music
            for i in pcm.indices {
                let t = Double(i) / Double(rate)
                guard let k = ending.gain.lastIndex(where: { $0[0] <= t }) else { continue }
                let from = ending.gain[k]
                let to = k + 1 < ending.gain.count ? ending.gain[k + 1] : [from[0] + 1, from[1]]
                pcm[i] *= Float(from[1] + (to[1] - from[1]) * min(1, (t - from[0]) / (to[0] - from[0])))
            }
            for result in Self.bothWays(pcm, duration: 120) {
                let analysis = try XCTUnwrap(result)
                XCTAssertEqual(Double(try XCTUnwrap(analysis.outroFadeStartMs)), ending.fadeStartSec * 1000, accuracy: 700, ending.name)
                XCTAssertEqual(Double(try XCTUnwrap(analysis.audibleEndMs)), ending.audibleEndSec * 1000, accuracy: 700, ending.name)
            }
        }
    }

    /// 100 s of music and 20 s of silence: the mix ends with the music, keeps the tempo and never waits for the silence.
    func testSkipsALongSilenceAtTheEnd() throws {
        let (music, _) = Song.club(duration: 100).synthesize()
        let pcm = music + [Float](repeating: 0, count: 20 * rate)
        for result in Self.bothWays(pcm, duration: 120) {
            let analysis = try XCTUnwrap(result)
            XCTAssertEqual(Double(try XCTUnwrap(analysis.audibleEndMs)), 100_000, accuracy: 300)
            let plan = MixAnalysis.computeTransitionPlan(
                trackA: analysis, trackB: analysis, durationASec: 120, durationBSec: 120, mode: .automix)
            XCTAssertEqual(plan.kind, .beatmatch, plan.reason)
            XCTAssertLessThanOrEqual(plan.outgoingStartSec + plan.durationSec, 100.5)
        }
    }

    func testAudibleEndIsTheEndOfASongThatStopsAtFullLevel() throws {
        let (pcm, _) = Song.club(duration: 90).synthesize()
        let analysis = try XCTUnwrap(MixScan.analyzePcmForMix(pcm, now: 1))
        XCTAssertGreaterThan(try XCTUnwrap(analysis.audibleEndMs), 89_700)
    }
}
