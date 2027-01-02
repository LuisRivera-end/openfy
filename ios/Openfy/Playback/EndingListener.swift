import Darwin
import Foundation

/// RMS of the decoded song, before gains, every `endingSampleMs` of audio, with the media time where it ends.
/// The audio renderer writes and the main actor reads; when nobody reads, new levels are dropped.
/// No locks and no allocation while playing.
final class LevelMeter {
    private static let size: Int32 = 256
    private let times = UnsafeMutablePointer<Double>.allocate(capacity: 256)
    private let values = UnsafeMutablePointer<Double>.allocate(capacity: 256)
    // Darwin atomics also work on iOS 17, like the parameters of `AudioEffectsTap`.
    private let written = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private let read = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private var sum = 0.0
    private var frames = 0

    init() {
        times.initialize(repeating: 0, count: 256)
        values.initialize(repeating: 0, count: 256)
        written.initialize(to: 0)
        read.initialize(to: 0)
    }

    deinit {
        times.deallocate()
        values.deallocate()
        written.deallocate()
        read.deallocate()
    }

    /// False while nobody reads the pending levels, so the renderer can skip the measurement.
    var hasRoom: Bool {
        OSAtomicAdd32Barrier(0, written) &- OSAtomicAdd32Barrier(0, read) < Self.size
    }

    func clear() {
        sum = 0
        frames = 0
    }

    /// `energy` is the mean square of one frame across its channels; `time` is where that frame plays.
    func add(energy: Double, time: Double, rate: Double) {
        sum += energy
        frames += 1
        guard frames >= max(1, Int(rate) * MixConstants.endingSampleMs / 1000) else { return }
        let at = OSAtomicAdd32Barrier(0, written)
        if at &- OSAtomicAdd32Barrier(0, read) < Self.size {
            let slot = Int(at & (Self.size - 1))
            times[slot] = time
            values[slot] = sqrt(sum / Double(frames))
            OSAtomicIncrement32Barrier(written)
        }
        clear()
    }

    /// The next level, or nil when there is none.
    func peek() -> (time: Double, value: Double)? {
        let at = OSAtomicAdd32Barrier(0, read)
        guard at != OSAtomicAdd32Barrier(0, written) else { return nil }
        let slot = Int(at & (Self.size - 1))
        return (times[slot], values[slot])
    }

    func drop() { OSAtomicIncrement32Barrier(read) }
}

/// Feeds `EndingWatch` with the levels of the current song. The renderer runs ahead of what is heard, so each level
/// waits until the song reaches its time: the fade must not start over a word that has not sounded yet.
struct EndingListener {
    private var watch: EndingWatch?
    private var song = ""
    private var duration = 0.0
    private var lastPosition = 0.0
    private var heard = false
    /// Last level already heard, or 0 when unknown.
    private(set) var level = 0.0

    /// True once the current song went quiet near its end; it stays true until a seek or another song.
    mutating func poll(songKey: String, durationSec: Double, positionSec: Double, meter: LevelMeter?) -> Bool {
        if watch == nil || song != songKey || duration != durationSec {
            watch = EndingWatch(durationSec: durationSec)
            song = songKey
            duration = durationSec
            heard = false
            level = 0
        } else if positionSec < lastPosition - 0.5 || positionSec > lastPosition + 1.5 {
            heard = false
        }
        lastPosition = positionSec
        while let next = meter?.peek() {
            // Far ahead means that it was rendered before a seek.
            let stale = next.time > positionSec + 10 || next.time < positionSec - 3
            if !stale && next.time > positionSec { break }
            meter?.drop()
            if stale { continue }
            level = next.value
            if watch?.sample(positionSec: next.time, level: level) == true { heard = true }
        }
        return heard
    }
}

/// One line per mix for the diagnostics log: only numbers and reasons, never titles or addresses.
func mixLogLine(plan: TransitionPlan, outgoing: MixAnalysisResult?, incoming: MixAnalysisResult?,
                lateSec: Double, outgoingLevel: Double) -> String {
    func number(_ value: Double?, _ digits: Int) -> String {
        guard let value, value.isFinite else { return "-" }
        let scale = pow(10.0, Double(digits))
        return "\((value * scale).rounded() / scale)"
    }
    return [
        "mix.transition kind=\(plan.kind.wire)",
        "reason=\(plan.reason)",
        "durationSec=\(number(plan.durationSec, 2))",
        "lateMs=\(number(lateSec * 1000, 1))",
        "outgoingLevelDb=\(number(outgoingLevel > 0 ? 20 * log10(outgoingLevel) : nil, 1))",
        "rate=\(number(plan.initialPlaybackRate, 4))",
        "outgoingBpm=\(number(outgoing?.outroBpm ?? outgoing?.bpm, 2))",
        "incomingBpm=\(number(incoming?.introBpm ?? incoming?.bpm, 2))",
        "outgoingConfidence=\(number(outgoing?.outroGridConfidence, 2))",
        "incomingConfidence=\(number(incoming?.introGridConfidence, 2))",
    ].joined(separator: " ")
}
