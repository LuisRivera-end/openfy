import Foundation

/// Pure geometry in viewport points, shared with Openfy.Core.MixScene.
enum MixScene {
    static let minPresentSeconds: Double = 1.5
    static let maxPhaseSeconds: Double = 1
    static let phaseShare: Double = 0.3
    static let stageMargin: Double = 0.06
    static let bridgeShare: Double = 0.5
    static let bridgeMin: Double = 168
    static let maxHeightShare: Double = 0.66
    static let captionSpace: Double = 76
    static let captionGap: Double = 18
    static let depthScale: Double = 0.12
    static let depthDim: Double = 0.45
    static let pulseScale: Double = 0.02
    static let arriveShare: Double = 0.25
    static let infoLands: Double = 0.98
    static let lyricsLand: Double = 0.997
    static let veilOpacity: Double = 0.3
    static let beamAlpha: Double = 0.12
    static let portraitPairGap: Double = 18
    static let portraitCaptionSpace: Double = 50
    static let portraitCaptionGap: Double = 10
    static let portraitBridgeGap: Double = 28
    static let portraitBridgeHeight: Double = 128
    static let portraitMaxHeightShare: Double = 0.44
    static let portraitFootRoom: Double = 24
    static let diagonalSideShare: Double = 0.57
    static let diagonalOverlapShare: Double = 0.1
    static let diagonalPocketGap: Double = 14
    static let diagonalBridgeGap: Double = 22
    static let diagonalBridgeHeight: Double = 124
    static let diagonalFootRoom: Double = 24
    static let stackedMaxWidthShare: Double = 0.54
    static let stackedBridgeShare: Double = 0.56
    static let stackedBridgeMin: Double = 112
    static let stackedBridgeMinWidth: Double = 240
    static let stackedBridgeWidthShare: Double = 1.45
    static let stackedCaptionSpace: Double = 44
    static let stackedCaptionGap: Double = 8
    static let stackedVerticalPad: Double = 12
    static let landscapeDiagonalBridgeGap: Double = 40
    static let landscapeDiagonalBridgeMinWidth: Double = 280
    static let landscapeDiagonalBridgeWidthShare: Double = 1
    static let landscapeStackedBridgeMin: Double = 88
    static let landscapeStackedWidthShare: Double = 0.28
    static let landscapeStackedBridgeShare: Double = 0.45
    static let landscapeStackedBridgeMinWidth: Double = 360
    static let landscapeStackedBridgeWidthShare: Double = 1.6
    static let landscapeStackedCaptionShare: Double = 1.2
    static let landscapeStackedCaptionMin: Double = 200
    static let landscapeStackedGap: Double = 12
    static let clockPullTauSeconds: Double = 0.16

    enum Arrangement: String, CaseIterable, Codable {
        case pair, diagonal, stacked
        var key: String { rawValue }
    }

    enum CaptionAlign: String, Codable { case start, center, end }

    static func parseArrangement(_ key: String?) -> Arrangement {
        Arrangement(rawValue: key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "") ?? .pair
    }

    struct Box: Codable {
        let x, y, width, height: Double
        var right: Double { x + width }
        var bottom: Double { y + height }

        init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        func scaled(_ k: Double) -> Box {
            Box(x + width * (1 - k) / 2, y + height * (1 - k) / 2, width * k, height * k)
        }
    }

    struct Layout {
        let left, right, bridge, leftCaption, rightCaption: Box
        let leftCaptionAlign, rightCaptionAlign: CaptionAlign
        let showRoles: Bool
    }

    struct State: Decodable {
        let outgoing: Box
        let outgoingOpacity: Double
        let incoming: Box
        let incomingOpacity, beams, captions, fader, outgoingGain, incomingGain: Double
    }

    static func presents(_ duration: Double) -> Bool {
        duration.isFinite && duration >= minPresentSeconds
    }

    static func phaseSeconds(_ duration: Double) -> Double {
        duration.isFinite && duration > 0 ? min(maxPhaseSeconds, phaseShare * duration) : 0
    }

    private static func clamp(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        min(max(value, low), high)
    }

    struct Pacing {
        let frames: Int
        let actualFps, medianMs, p95Ms, maxMs: Double
        let drops: Int
    }

    static func summarizePacing(_ intervals: [Double], targetFps: Double) -> Pacing {
        let count = intervals.count
        guard count > 0 else {
            return Pacing(frames: 0, actualFps: 0, medianMs: 0, p95Ms: 0, maxMs: 0, drops: 0)
        }
        let threshold = targetFps.isFinite && targetFps > 0 ? 1.5 / targetFps : 0.025
        let sorted = intervals.sorted()
        let total = intervals.reduce(0, +)
        let p95 = min(count - 1, Int(ceil(Double(count) * 0.95) - 1))
        return Pacing(frames: count, actualFps: total > 0 ? Double(count) / total : 0,
                      medianMs: sorted[count / 2] * 1000, p95Ms: sorted[p95] * 1000,
                      maxMs: sorted[count - 1] * 1000, drops: intervals.filter { $0 > threshold }.count)
    }

    static func stepClock(_ previous: Double?, _ estimate: Double, _ duration: Double, _ delta: Double) -> Double {
        guard let previous, previous.isFinite, presents(duration) else { return 0 }
        let t = clamp(previous, 0, duration)
        guard delta.isFinite, delta > 0, estimate.isFinite else { return t }
        let dt = min(delta, 0.05)
        let phase = phaseSeconds(duration), exit = duration - phase
        let target = clamp(estimate, 0, duration)
        let ceiling = clamp(target + 0.05, t, duration)
        let speed = t < phase ? 1.6 : (t < exit ? 3.0 : 1.35)
        let pull = 1 - exp(-dt / clockPullTauSeconds)
        var step = clamp(dt + pull * (target - t - dt), 0, speed * dt)
        if t < exit && t + step > exit { step = min(step, 1.35 * dt) }
        let settle = duration - 0.06 * 0.7 * phase
        let next = min(ceiling, t + step)
        return t < settle && next >= duration ? settle : next
    }

    private static func viewport(_ stage: Box, _ width: Double) -> (Double, Double) {
        let vw = width.isFinite && width > 0 ? width : stage.right
        return (vw, max(0, vw * (1 - 2 * stageMargin)))
    }

    static func pair(_ stage: Box, _ width: Double) -> Layout {
        let (vw, available) = viewport(stage, width)
        let byWidth = min(available / (2 + bridgeShare), (available - bridgeMin) / 2)
        let side = max(1, min(byWidth, min(stage.height * maxHeightShare, stage.height - captionSpace)))
        let gap = max(bridgeMin, side * bridgeShare)
        let x = (vw - 2 * side - gap) / 2, y = stage.y + (stage.height - side - captionSpace) / 2
        let cy = y + side + captionGap, ch = captionSpace - captionGap
        return Layout(left: Box(x, y, side, side), right: Box(x + side + gap, y, side, side),
                      bridge: Box(x + side, y, gap, side),
                      leftCaption: Box(x, cy, side, ch), rightCaption: Box(x + side + gap, cy, side, ch),
                      leftCaptionAlign: .center, rightCaptionAlign: .center, showRoles: false)
    }

    static func portraitPair(_ stage: Box, _ width: Double) -> Layout {
        let (vw, available) = viewport(stage, width)
        let room = stage.height - portraitCaptionSpace - portraitBridgeGap - portraitBridgeHeight - portraitFootRoom
        let side = max(1, min((available - portraitPairGap) / 2, min(stage.height * portraitMaxHeightShare, room)))
        let pairW = 2 * side + portraitPairGap
        let totalH = side + portraitCaptionSpace + portraitBridgeGap + portraitBridgeHeight
        let x = (vw - pairW) / 2, y = stage.y + (stage.height - totalH) / 2
        let cy = y + side + portraitCaptionGap, ch = portraitCaptionSpace - portraitCaptionGap
        return Layout(left: Box(x, y, side, side), right: Box(x + side + portraitPairGap, y, side, side),
                      bridge: Box(x, y + side + portraitCaptionSpace + portraitBridgeGap, pairW, portraitBridgeHeight),
                      leftCaption: Box(x, cy, side, ch), rightCaption: Box(x + side + portraitPairGap, cy, side, ch),
                      leftCaptionAlign: .center, rightCaptionAlign: .center, showRoles: false)
    }

    static func diagonalPair(_ stage: Box, _ width: Double, _ portrait: Bool) -> Layout {
        let (vw, available) = viewport(stage, width)
        let side, groupW, bridgeW, totalW, totalH: Double
        if portrait {
            let room = max(0, stage.height - diagonalBridgeGap - diagonalBridgeHeight - diagonalFootRoom)
            side = max(1, min(available * diagonalSideShare, room / (2 - diagonalOverlapShare)))
            groupW = min(available, side / diagonalSideShare)
            bridgeW = groupW
            totalW = groupW
            totalH = 2 * side - side * diagonalOverlapShare + diagonalBridgeGap + diagonalBridgeHeight
        } else {
            let room = max(0, stage.height - diagonalFootRoom)
            let byWidth = (available - landscapeDiagonalBridgeGap - landscapeDiagonalBridgeMinWidth) * diagonalSideShare
            side = max(1, min(byWidth, room / (2 - diagonalOverlapShare)))
            groupW = side / diagonalSideShare
            let preferred = max(landscapeDiagonalBridgeMinWidth, side * landscapeDiagonalBridgeWidthShare)
            bridgeW = max(0, min(available - groupW - landscapeDiagonalBridgeGap, preferred))
            totalW = groupW + landscapeDiagonalBridgeGap + bridgeW
            totalH = 2 * side - side * diagonalOverlapShare
        }
        let overlap = side * diagonalOverlapShare, pairH = 2 * side - overlap
        let x = (vw - totalW) / 2, rightX = x + groupW - side
        let y = stage.y + (stage.height - totalH) / 2, bottomY = y + side - overlap
        let pw = max(0, groupW - side - diagonalPocketGap), ph = side - overlap
        let bridge = portrait
            ? Box(x, y + pairH + diagonalBridgeGap, groupW, diagonalBridgeHeight)
            : Box(x + groupW + landscapeDiagonalBridgeGap, y + (pairH - diagonalBridgeHeight) / 2,
                  bridgeW, diagonalBridgeHeight)
        return Layout(left: Box(x, y, side, side), right: Box(rightX, bottomY, side, side), bridge: bridge,
                      leftCaption: Box(x + side + diagonalPocketGap, y, pw, ph),
                      rightCaption: Box(x, y + side, pw, ph),
                      leftCaptionAlign: .start, rightCaptionAlign: .end, showRoles: true)
    }

    static func stackedPair(_ stage: Box, _ width: Double, _ portrait: Bool) -> Layout {
        let (vw, available) = viewport(stage, width)
        let pad = stage.height - 2 * stackedVerticalPad
        let room = max(0, portrait ? pad - 2 * stackedCaptionSpace : pad - 2 * landscapeStackedGap)
        let share = portrait ? stackedBridgeShare : landscapeStackedBridgeShare
        let minimum = portrait ? stackedBridgeMin : landscapeStackedBridgeMin
        let byWidth = available * (portrait ? stackedMaxWidthShare : landscapeStackedWidthShare)
        let side = max(1, min(byWidth, min(room / (2 + share), (room - minimum) / 2)))
        let bh = max(minimum, side * share)
        let minWidth = portrait ? stackedBridgeMinWidth : landscapeStackedBridgeMinWidth
        let bw = min(available, max(minWidth, side * (portrait ? stackedBridgeWidthShare : landscapeStackedBridgeWidthShare)))
        let totalH = portrait ? 2 * side + 2 * stackedCaptionSpace + bh : 2 * side + bh + 2 * landscapeStackedGap
        let x = (vw - side) / 2, y = stage.y + (stage.height - totalH) / 2
        let by = portrait ? y + side + stackedCaptionSpace : y + side + landscapeStackedGap
        let bottomY = portrait ? by + bh : by + bh + landscapeStackedGap
        let cx = x + side + diagonalPocketGap
        let cw = max(0, min(max(side * landscapeStackedCaptionShare, landscapeStackedCaptionMin), vw * (1 - stageMargin) - cx))
        func caption(_ top: Double) -> Box {
            portrait ? Box(x, top + side + stackedCaptionGap, side, stackedCaptionSpace - stackedCaptionGap)
                     : Box(cx, top, cw, side)
        }
        return Layout(left: Box(x, y, side, side), right: Box(x, bottomY, side, side),
                      bridge: Box((vw - bw) / 2, by, bw, bh), leftCaption: caption(y), rightCaption: caption(bottomY),
                      leftCaptionAlign: portrait ? .center : .start, rightCaptionAlign: portrait ? .center : .start,
                      showRoles: false)
    }

    static func arrange(_ arrangement: Arrangement, _ portrait: Bool, _ stage: Box, _ width: Double) -> Layout {
        switch arrangement {
        case .pair: return portrait ? portraitPair(stage, width) : pair(stage, width)
        case .diagonal: return diagonalPair(stage, width, portrait)
        case .stacked: return stackedPair(stage, width, portrait)
        }
    }

    static func incomingInFront(_ arrangement: Arrangement, _ outgoingGain: Double, _ incomingGain: Double) -> Bool {
        arrangement == .diagonal && incomingGain >= outgoingGain
    }

    static func frame(_ elapsed: Double, _ duration: Double, _ slot: Box, _ stage: Box, _ width: Double) -> State {
        frameFor(.pair, false, elapsed, duration, slot, stage, width)
    }

    static func portraitFrame(_ elapsed: Double, _ duration: Double, _ slot: Box, _ stage: Box, _ width: Double) -> State {
        frameFor(.pair, true, elapsed, duration, slot, stage, width)
    }

    static func beamIntensity(_ elapsed: Double, _ duration: Double) -> Double {
        let phase = phaseSeconds(duration)
        guard phase > 0, elapsed.isFinite else { return 0 }
        return smoothStep(clamp(min(elapsed, duration - elapsed) / phase))
    }

    static func frameFor(_ arrangement: Arrangement, _ portrait: Bool, _ elapsed: Double, _ d: Double,
                         _ slot: Box, _ stage: Box, _ width: Double) -> State {
        guard d.isFinite, d > 0 else {
            return State(outgoing: slot, outgoingOpacity: 0, incoming: slot, incomingOpacity: 1,
                         beams: 0, captions: 0, fader: 1, outgoingGain: 0, incomingGain: 1)
        }
        let layout = arrange(arrangement, portrait, stage, width)
        let t = elapsed.isFinite ? clamp(elapsed, 0, d) : 0
        let e = phaseSeconds(d)
        let angle = t / d * Double.pi / 2, outGain = cos(angle), inGain = sin(angle)
        let restOut = layout.left.scaled(depth(outGain)), restIn = layout.right.scaled(depth(inGain))
        let outDim = dim(outGain), inDim = dim(inGain)
        let outgoing, incoming: Box
        let outgoingOpacity, incomingOpacity: Double
        let exitStart = d - e, outEnd = d - 0.3 * e
        if t <= 0.7 * e {
            let u = easeOut(unit(t, 0, 0.7 * e))
            outgoing = lerp(slot, restOut, u)
            outgoingOpacity = mix(1, outDim, u)
        } else if t < exitStart {
            outgoing = restOut
            outgoingOpacity = outDim
        } else {
            let drift = unit(t, exitStart, outEnd), u = drift * drift * drift
            let shrunk = restOut.scaled(1 - 0.08 * u)
            outgoing = Box(shrunk.x - 0.35 * restOut.width * u, shrunk.y, shrunk.width, shrunk.height)
            outgoingOpacity = outDim * (1 - smoothStep(drift))
        }

        let growStart = d - 0.7 * e
        if t < growStart {
            let offRight = Box(max(width, restIn.right), restIn.y, restIn.width, restIn.height)
            incoming = lerp(offRight, restIn, easeOut(unit(t, arriveShare * e, e)))
            incomingOpacity = inDim * smoothStep(unit(t, arriveShare * e, 0.8 * e))
        } else {
            let u = grow(t, d)
            incoming = lerp(restIn, slot, u)
            incomingOpacity = mix(inDim, 1, u)
        }

        let captions = e > 0 ? clamp(min((t - 0.4 * e) / (0.6 * e), (growStart - t) / (0.3 * e))) : 0
        return State(outgoing: outgoing, outgoingOpacity: outgoingOpacity, incoming: incoming,
                     incomingOpacity: incomingOpacity, beams: beamIntensity(t, d), captions: captions,
                     fader: unit(t, 0, exitStart), outgoingGain: outGain, incomingGain: inGain)
    }

    static func grow(_ elapsed: Double, _ duration: Double) -> Double {
        guard duration.isFinite, duration > 0, elapsed.isFinite else { return 0 }
        let u = unit(elapsed, duration - 0.7 * phaseSeconds(duration), duration)
        return u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
    }

    static func depth(_ gain: Double) -> Double { 1 - depthScale * (1 - clamp(gain)) }
    static func dim(_ gain: Double) -> Double { 1 - depthDim * (1 - clamp(gain)) }

    private static func unit(_ t: Double, _ from: Double, _ to: Double) -> Double {
        to <= from ? (t >= to ? 1 : 0) : clamp((t - from) / (to - from))
    }

    private static func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
    private static func lerp(_ a: Box, _ b: Box, _ u: Double) -> Box {
        Box(mix(a.x, b.x, u), mix(a.y, b.y, u), mix(a.width, b.width, u), mix(a.height, b.height, u))
    }
    private static func smoothStep(_ u: Double) -> Double { u * u * (3 - 2 * u) }
    private static func easeOut(_ u: Double) -> Double { 1 - pow(1 - u, 3) }

    struct Analysis: Decodable {
        let bpm: Double?
        let camelot: String?
    }

    struct DescribeInput: Decodable {
        let mode: String
        let durationSec: Double
        let planKind: String?
        let outgoing, incoming: Analysis?
    }

    struct Figure: Codable, Equatable {
        let kind: String
        var from: Double?
        var to: Double?
    }

    struct Note: Codable, Equatable {
        let kind: String
        var key: String?
        var from: String?
        var to: String?
    }

    struct Description: Codable, Equatable {
        let label: String
        let figure: Figure
        let note: Note
        let countdown: Bool
    }

    static func mixDescribe(_ input: DescribeInput) -> Description {
        let auto = input.mode == "automix"
        let label = auto ? "automix" : "crossfade"
        var figure = Figure(kind: "seconds")
        var note = Note(kind: label)
        if auto {
            if let a = input.outgoing?.bpm, a.isFinite, a > 0,
               let b = input.incoming?.bpm, b.isFinite, b > 0 {
                figure = Figure(kind: "bpm", from: a.rounded(), to: b.rounded())
                if input.planKind == "beatmatch" { note = Note(kind: "tempoSync") }
            }
            if let a = input.outgoing?.camelot, !a.isEmpty, let b = input.incoming?.camelot, !b.isEmpty {
                note = a == b ? Note(kind: "key", key: b) : Note(kind: "keyChange", from: a, to: b)
            }
        }
        return Description(label: label, figure: figure, note: note, countdown: figure.kind == "seconds")
    }

    static func mixSeconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0.0" }
        // JS toFixed rounds exact halfway values up, unlike printf's ties-to-even.
        if seconds >= 1e21 { return String(seconds) }
        let quarters = seconds * 4
        if quarters < 0x1p52, quarters.rounded() == quarters, quarters.truncatingRemainder(dividingBy: 2) == 1 {
            return String(format: "%.1f", seconds.nextUp)
        }
        return String(format: "%.1f", seconds)
    }
}
