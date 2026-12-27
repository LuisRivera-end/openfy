import Accelerate
import Foundation

/// Pure DSP analyzer computing tempo (BPM), beat grid offset, Camelot harmonic key, and intro/outro
/// energy boundaries from mono PCM float samples at 22 050 Hz.
/// Mirrors `android/app/src/main/java/app/openfy/android/playback/MixScan.kt` and `server/utils/mix-scan.ts`,
/// using Accelerate/vDSP for radix-2 FFT.
enum MixScan {
    static let sampleRate: Int = 22_050
    private static let minBpm: Double = 65.0
    private static let maxBpm: Double = 185.0
    private static let tempoPriorCenterBpm: Double = 120.0
    private static let tempoPriorSigmaOctaves: Double = 0.75

    /// Length of the first and last sections whose beat grid is measured.
    private static let gridSeconds = 45
    /// 15 dB under the song's normal level: below this 1 s average, the ending is no longer clearly heard.
    private static let audibleRatio: Double = pow(10.0, -15.0 / 20.0)
    /// 30 dB under the song's normal level: silence.
    private static let silentRatio: Double = pow(10.0, -30.0 / 20.0)

    private static let krumhanslMajor: [Double] = [
        6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88
    ]
    private static let krumhanslMinor: [Double] = [
        6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17
    ]
    private static let majorCamelot: [String] = [
        "8B", "3B", "10B", "5B", "12B", "7B", "2B", "9B", "4B", "11B", "6B", "1B"
    ]
    private static let minorCamelot: [String] = [
        "5A", "12A", "7A", "2A", "9A", "4A", "11A", "6A", "1A", "8A", "3A", "10A"
    ]

    private struct IntroOutroResult {
        let windowRms: [Double]
        let winSamples: Int
        let introEndMs: Int?
        let introPeakMs: Int
        let outroFadeStartMs: Int
        let outroStartMs: Int?
        let audibleEndMs: Int?
        let activeEndMs: Int
    }

    private struct CentralSegment {
        let segStart: Int
        let segLen: Int
        let segRms: Double
    }

    @inline(__always)
    private static func positiveMod(_ value: Double, _ modulus: Double) -> Double {
        let r = value.truncatingRemainder(dividingBy: modulus)
        return r < 0.0 ? r + modulus : r
    }

    @inline(__always)
    private static func clampDouble(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, value))
    }

    @inline(__always)
    private static func clampInt(_ value: Int, _ low: Int, _ high: Int) -> Int {
        min(high, max(low, value))
    }

    /// Strips outro boundaries when PCM decoding hit a cap and the true tail was not analyzed.
    static func finalizeMixAnalysis(_ analysis: MixAnalysisResult?, capped: Bool) -> MixAnalysisResult? {
        guard var result = analysis else { return nil }
        if capped {
            result.outroStartMs = nil
            result.outroFadeStartMs = nil
            result.audibleEndMs = nil
            result.outroBpm = nil
            result.outroDownbeatMs = nil
            result.outroGridConfidence = nil
        }
        return result
    }

    /// Follows the ending from the last moment at full level. A dip that comes back is not a fade: the fade starts after
    /// the music rises 6 dB for the last time to at least half its level. A quiet remainder after 3 s of silence is not
    /// part of the ending. `from` is where to start looking and `fadeWin` the fade found so far (-1 when there is none).
    private static func followEnding(
        _ smooth: [Double], from: Int, fadeWin: Int, audibleWin: Int, bodyRms: Double
    ) -> (fadeWin: Int, audibleWin: Int) {
        var fade = fadeWin
        var audible = audibleWin
        var low = Double.infinity
        var peak = Double.infinity
        var silent = 0
        var gapWin = -1
        for w in stride(from: max(0, from), through: audibleWin, by: 1) {
            let value = smooth[w]
            if value >= low * 2.0 && value >= bodyRms * 0.5 {
                fade = w
                peak = value
                low = value
                gapWin = -1
            } else if value >= peak * 0.72 {
                fade = w
                peak = max(peak, value)
            }
            low = min(low, value)
            silent = value < bodyRms * silentRatio ? silent + 1 : 0
            if silent == 60 && gapWin < 0 { gapWin = w - 60 }
        }
        if gapWin >= 0 {
            audible = gapWin
            while audible >= 0 && smooth[audible] < bodyRms * audibleRatio { audible -= 1 }
        }
        return (fade, audible)
    }

    /// Keeps the audible end between the start of the fade and the end of the sound; none when it is implausibly early.
    private static func audibleEnd(rawMs: Int, fadeStartMs: Int, outroEndMs: Int, durationMs: Double) -> Int? {
        let endMs = clampInt(rawMs, min(fadeStartMs, outroEndMs), outroEndMs)
        return Double(endMs) >= durationMs * 0.6 ? endMs : nil
    }

    /// Adds the beat grids of the first and last sections. `lead` and `end` are the sounding limits, in samples of each buffer.
    private static func addGrids(
        to result: inout MixAnalysisResult,
        head: ArraySlice<Float>, lead: Double, tail: ArraySlice<Float>, end: Double, tailStartSec: Double, sampleRate: Int
    ) {
        let length = gridSeconds * sampleRate
        func measure(_ source: ArraySlice<Float>, from: Int, to: Int, offsetSec: Double, atStart: Bool) -> (SectionGrid, Int)? {
            let section = Array(source[(source.startIndex + from)..<(source.startIndex + to)])
            // Its own tempo: a song may start and end at different ones.
            let (bpm, _, _) = detectTempoAndOffset(
                samples: section, segStart: 0, segLen: section.count,
                segRms: computeBufferRms(section, count: section.count), sampleRate: sampleRate, baseTimeOffsetMs: 0.0
            )
            guard let grid = MixGrid.fitSection(section, sampleRate: sampleRate, approxBpm: bpm, atStart: atStart) else { return nil }
            let seconds = offsetSec + Double(from) / Double(sampleRate) + grid.downbeatSec
            return (grid, Int(mixJsRound(seconds * 1000.0)))
        }
        let introFrom = clampInt(Int(mixJsRound(lead)), 0, head.count)
        let outroTo = clampInt(Int(mixJsRound(end)), 0, tail.count)
        if let (grid, downbeatMs) = measure(head, from: introFrom, to: min(head.count, introFrom + length), offsetSec: 0.0, atStart: true) {
            result.introBpm = grid.bpm
            result.introDownbeatMs = downbeatMs
            result.introGridConfidence = grid.confidence
        }
        if let (grid, downbeatMs) = measure(tail, from: max(0, outroTo - length), to: outroTo, offsetSec: tailStartSec, atStart: false) {
            result.outroBpm = grid.bpm
            result.outroDownbeatMs = downbeatMs
            result.outroGridConfidence = grid.confidence
        }
    }

    /// Analyzes a full mono PCM Float32 buffer and returns `MixAnalysisResult`,
    /// or `nil` for empty, < 2 s, or near-silent audio.
    static func analyzePcmForMix(
        _ mono22k: [Float],
        sampleRate: Int = MixScan.sampleRate,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0),
        sampleCount: Int? = nil
    ) -> MixAnalysisResult? {
        let count = sampleCount ?? mono22k.count
        guard sampleRate > 0, count > 0, count <= mono22k.count else { return nil }
        guard count >= sampleRate * 2 else { return nil }

        var sumSq = 0.0
        for i in 0..<count {
            let s = mono22k[i]
            let safe = s.isFinite ? Double(s) : 0.0
            sumSq += safe * safe
        }
        let rms = sqrt(sumSq / Double(count))
        guard rms.isFinite, rms >= 1e-4 else { return nil }

        let io = analyzeIntroOutro(samples: mono22k, sampleCount: count, sampleRate: sampleRate)
        let seg = selectCentralSegment(
            samples: mono22k,
            sampleCount: count,
            sampleRate: sampleRate,
            windowRms: io.windowRms,
            winSamples: io.winSamples
        )
        let (bpm, beatOffsetMs, bpmConfidence) = detectTempoAndOffset(
            samples: mono22k,
            segStart: seg.segStart,
            segLen: seg.segLen,
            segRms: seg.segRms,
            sampleRate: sampleRate,
            baseTimeOffsetMs: 0.0
        )
        let (camelot, keyConfidence) = detectCamelotKey(
            samples: mono22k,
            segStart: seg.segStart,
            segLen: seg.segLen,
            sampleRate: sampleRate
        )

        var result = MixAnalysisResult(
            bpm: bpm,
            beatOffsetMs: beatOffsetMs,
            camelot: camelot,
            bpmConfidence: bpmConfidence,
            keyConfidence: keyConfidence,
            introEndMs: io.introEndMs,
            outroStartMs: io.outroStartMs,
            introPeakMs: io.introPeakMs,
            outroFadeStartMs: io.outroFadeStartMs,
            mixAnalyzedAt: now,
            audibleEndMs: io.audibleEndMs
        )
        let perMs = Double(sampleRate) / 1000.0
        addGrids(
            to: &result,
            head: mono22k[0..<count], lead: Double(io.introEndMs ?? 0) * perMs,
            tail: mono22k[0..<count], end: Double(io.activeEndMs) * perMs,
            tailStartSec: 0.0, sampleRate: sampleRate
        )
        return result
    }

    /// Analyzes disjoint head (~45 s from start) and tail (~45 s from `tailStartSec`) mono PCM buffers
    /// for in-memory streaming tracks without downloading the middle of the file.
    static func analyzeHeadAndTailForMix(
        head: [Float],
        tail: [Float],
        tailStartSec: Double,
        totalDurationSec: Double,
        sampleRate: Int = MixScan.sampleRate,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)
    ) -> MixAnalysisResult? {
        guard sampleRate > 0 else { return nil }
        if tail.isEmpty || tailStartSec <= 0.0 {
            let raw = analyzePcmForMix(head, sampleRate: sampleRate, now: now)
            let headDurSec = Double(head.count) / Double(sampleRate)
            let missingTail = totalDurationSec > headDurSec + 1.0
            return finalizeMixAnalysis(raw, capped: missingTail)
        }

        let headDurSec = Double(head.count) / Double(sampleRate)
        if tailStartSec <= headDurSec {
            // Overlapping head/tail: stitch without duplicating the overlap and run full analysis.
            let skipTailSamples = min(tail.count, max(0, Int(mixJsRound((headDurSec - tailStartSec) * Double(sampleRate)))))
            var stitched = head
            if skipTailSamples < tail.count {
                stitched.append(contentsOf: tail[skipTailSamples..<tail.count])
            }
            return analyzePcmForMix(stitched, sampleRate: sampleRate, now: now)
        }

        guard head.count + tail.count >= sampleRate * 2 else { return nil }

        let headRmsScalar = computeBufferRms(head, count: head.count)
        let tailRmsScalar = computeBufferRms(tail, count: tail.count)
        let combinedRms = sqrt(
            (headRmsScalar * headRmsScalar * Double(head.count) +
             tailRmsScalar * tailRmsScalar * Double(tail.count)) /
            Double(head.count + tail.count)
        )
        guard combinedRms.isFinite, combinedRms >= 1e-4 else { return nil }

        let effectiveTotalSec = max(totalDurationSec, tailStartSec + Double(tail.count) / Double(sampleRate))
        let durationMs = effectiveTotalSec * 1000.0
        let totalMs = max(0, Int(mixJsRound(durationMs)))
        let winSamples = max(1, Int(mixJsRound(Double(sampleRate) * 0.05)))

        let headWindows = computeWindowRms(samples: head, sampleCount: head.count, winSamples: winSamples)
        let tailWindows = computeWindowRms(samples: tail, sampleCount: tail.count, winSamples: winSamples)
        let headSmooth = computeSmoothedRms(headWindows)
        let tailSmooth = computeSmoothedRms(tailWindows)

        // Combined median & 70th-percentile body RMS across head and tail.
        var active: [Double] = []
        active.reserveCapacity(headWindows.count + tailWindows.count)
        for v in headWindows where v > 1e-4 { active.append(v) }
        for v in tailWindows where v > 1e-4 { active.append(v) }
        if active.isEmpty {
            for v in headWindows where v > 0.0 { active.append(v) }
            for v in tailWindows where v > 0.0 { active.append(v) }
        }
        active.sort()
        let medianRms: Double
        if active.isEmpty {
            medianRms = 0.0
        } else if active.count % 2 == 1 {
            medianRms = active[active.count >> 1]
        } else {
            medianRms = 0.5 * (active[(active.count >> 1) - 1] + active[active.count >> 1])
        }

        var bodyActive: [Double] = []
        let headBodyStart = Int(floor(Double(headSmooth.count) * 0.2))
        if headBodyStart < headSmooth.count {
            for w in headBodyStart..<headSmooth.count where headSmooth[w] > 1e-4 {
                bodyActive.append(headSmooth[w])
            }
        }
        let tailBodyEnd = Int(ceil(Double(tailSmooth.count) * 0.8))
        if tailBodyEnd > 0 {
            for w in 0..<min(tailSmooth.count, tailBodyEnd) where tailSmooth[w] > 1e-4 {
                bodyActive.append(tailSmooth[w])
            }
        }
        var bodyRms = medianRms
        if !bodyActive.isEmpty {
            bodyActive.sort()
            let idx = min(bodyActive.count - 1, Int(floor(Double(bodyActive.count) * 0.7)))
            bodyRms = bodyActive[idx]
        }

        let threshold = max(1e-3, medianRms * 0.15)
        let energyThreshold = bodyRms * 0.72

        // Intro boundaries from head.
        var firstActive = -1
        for w in 0..<headWindows.count {
            if headWindows[w] >= threshold {
                firstActive = w
                break
            }
        }
        var introEndMs: Int? = nil
        if firstActive > 0 {
            let startMs = mixJsRound(((Double(firstActive) * Double(winSamples)) / Double(sampleRate)) * 1000.0)
            let capped = Int(mixJsRound(min(startMs, durationMs * 0.25)))
            if capped > 0 { introEndMs = capped }
        }

        let introFloorMs = introEndMs ?? 0
        let introMaxMs = min(durationMs * 0.3, Double(introFloorMs) + 25_000.0)
        let introStartWin = max(0, firstActive)
        let introEndWin = min(
            headSmooth.count - 1,
            Int(floor(((introMaxMs / 1000.0) * Double(sampleRate)) / Double(winSamples)))
        )
        var introPeakWin = -1
        var bestIntroWin = introStartWin
        var bestIntroRms = -1.0
        var streak = 0
        if introStartWin <= introEndWin && !headSmooth.isEmpty {
            for w in introStartWin...introEndWin {
                let valRms = headSmooth[w]
                if valRms > bestIntroRms {
                    bestIntroRms = valRms
                    bestIntroWin = w
                }
                if valRms >= energyThreshold {
                    streak += 1
                    if streak >= 3 {
                        introPeakWin = w - 2
                        break
                    }
                } else {
                    streak = 0
                }
            }
        }
        if introPeakWin < 0 { introPeakWin = bestIntroWin }
        let rawIntroPeakMs = Int(mixJsRound(((Double(introPeakWin) * Double(winSamples)) / Double(sampleRate)) * 1000.0))
        let introPeakMs = clampInt(rawIntroPeakMs, introFloorMs, max(introFloorMs, totalMs))

        // Outro boundaries from tail (shifted by tailStartMs).
        let tailStartMs = tailStartSec * 1000.0
        var lastActive = -1
        if !tailWindows.isEmpty {
            for w in stride(from: tailWindows.count - 1, through: 0, by: -1) {
                if tailWindows[w] >= threshold {
                    lastActive = w
                    break
                }
            }
        }
        var outroStartMs: Int? = nil
        if lastActive >= 0 {
            let endSample = min(tail.count, (lastActive + 1) * winSamples)
            let endMs = Int(mixJsRound(tailStartMs + (Double(endSample) / Double(sampleRate)) * 1000.0))
            if Double(endMs) < durationMs - 1000.0 && Double(endMs) >= durationMs * 0.65 {
                outroStartMs = endMs
            }
        }

        let outroEndMs = outroStartMs ?? totalMs
        let outroMinMs = max(durationMs * 0.6, Double(outroEndMs) - 25_000.0)
        let outroRelEndSec = max(0.0, (Double(outroEndMs) - tailStartMs) / 1000.0)
        let outroRelMinSec = max(0.0, (outroMinMs - tailStartMs) / 1000.0)
        let outroScanEndWin: Int
        if lastActive >= 0 {
            outroScanEndWin = min(
                lastActive,
                min(tailSmooth.count - 1, Int(floor((outroRelEndSec * Double(sampleRate)) / Double(winSamples))))
            )
        } else {
            outroScanEndWin = -1
        }
        let outroScanStartWin = max(0, Int(ceil((outroRelMinSec * Double(sampleRate)) / Double(winSamples))))

        var outroFadeWin = -1
        streak = 0
        if outroScanEndWin >= outroScanStartWin && !tailSmooth.isEmpty {
            for w in stride(from: outroScanEndWin, through: outroScanStartWin, by: -1) {
                if tailSmooth[w] >= energyThreshold {
                    streak += 1
                    if streak >= 3 {
                        outroFadeWin = w + 2
                        break
                    }
                } else {
                    streak = 0
                }
            }
        }
        var audibleWin = lastActive
        while audibleWin >= 0 && tailSmooth[audibleWin] < bodyRms * audibleRatio { audibleWin -= 1 }
        (outroFadeWin, audibleWin) = followEnding(
            tailSmooth, from: outroFadeWin >= 0 ? outroFadeWin + 1 : outroScanStartWin,
            fadeWin: outroFadeWin, audibleWin: audibleWin, bodyRms: bodyRms)
        let rawOutroFadeMs: Int
        if outroFadeWin >= 0 {
            let relEndSample = min(tail.count, (outroFadeWin + 1) * winSamples)
            rawOutroFadeMs = Int(mixJsRound(tailStartMs + (Double(relEndSample) / Double(sampleRate)) * 1000.0))
        } else if outroScanEndWin >= outroScanStartWin && outroScanStartWin < tailSmooth.count && tailSmooth[outroScanStartWin] < energyThreshold {
            rawOutroFadeMs = Int(mixJsRound(max(tailStartMs, outroMinMs)))
        } else {
            rawOutroFadeMs = outroEndMs
        }
        let outroFadeStartMs = clampInt(rawOutroFadeMs, 0, outroEndMs)
        let audibleSample = min(tail.count, (audibleWin + 1) * winSamples)
        let audibleMs = Int(mixJsRound(tailStartMs + (Double(audibleSample) / Double(sampleRate)) * 1000.0))
        let audibleEndMs = audibleEnd(rawMs: audibleMs, fadeStartMs: outroFadeStartMs, outroEndMs: outroEndMs, durationMs: durationMs)

        // Tempo, beat offset, and Camelot key from the primary active segment (prefer head).
        let useHead = head.count >= sampleRate * 2 && headRmsScalar >= 1e-4
        let primarySamples = useHead ? head : tail
        let primaryWindows = useHead ? headWindows : tailWindows
        let primaryBaseOffsetMs = useHead ? 0.0 : tailStartMs
        let seg = selectCentralSegment(
            samples: primarySamples,
            sampleCount: primarySamples.count,
            sampleRate: sampleRate,
            windowRms: primaryWindows,
            winSamples: winSamples
        )
        let (bpm, beatOffsetMs, bpmConfidence) = detectTempoAndOffset(
            samples: primarySamples,
            segStart: seg.segStart,
            segLen: seg.segLen,
            segRms: seg.segRms,
            sampleRate: sampleRate,
            baseTimeOffsetMs: primaryBaseOffsetMs
        )
        let (camelot, keyConfidence) = detectCamelotKey(
            samples: primarySamples,
            segStart: seg.segStart,
            segLen: seg.segLen,
            sampleRate: sampleRate
        )

        var result = MixAnalysisResult(
            bpm: bpm,
            beatOffsetMs: beatOffsetMs,
            camelot: camelot,
            bpmConfidence: bpmConfidence,
            keyConfidence: keyConfidence,
            introEndMs: introEndMs,
            outroStartMs: outroStartMs,
            introPeakMs: introPeakMs,
            outroFadeStartMs: outroFadeStartMs,
            mixAnalyzedAt: now,
            audibleEndMs: audibleEndMs
        )
        let perMs = Double(sampleRate) / 1000.0
        addGrids(
            to: &result,
            head: head[...], lead: Double(introFloorMs) * perMs,
            tail: tail[...], end: (Double(outroEndMs) - tailStartMs) * perMs,
            tailStartSec: tailStartSec, sampleRate: sampleRate
        )
        return result
    }

    // MARK: - Internal DSP stages

    private static func computeBufferRms(_ samples: [Float], count: Int) -> Double {
        guard count > 0 else { return 0.0 }
        var sumSq = 0.0
        for i in 0..<count {
            let s = samples[i]
            let safe = s.isFinite ? Double(s) : 0.0
            sumSq += safe * safe
        }
        return sqrt(sumSq / Double(count))
    }

    private static func computeWindowRms(samples: [Float], sampleCount: Int, winSamples: Int) -> [Double] {
        let numWindows = Int(ceil(Double(sampleCount) / Double(winSamples)))
        var windowRms = [Double](repeating: 0.0, count: numWindows)
        for w in 0..<numWindows {
            let start = w * winSamples
            let end = min(sampleCount, start + winSamples)
            var sumSq = 0.0
            for i in start..<end {
                let s = samples[i]
                let safe = s.isFinite ? Double(s) : 0.0
                sumSq += safe * safe
            }
            windowRms[w] = sqrt(sumSq / Double(max(1, end - start)))
        }
        return windowRms
    }

    private static func computeSmoothedRms(_ windowRms: [Double]) -> [Double] {
        let numWindows = windowRms.count
        var smoothRms = [Double](repeating: 0.0, count: numWindows)
        guard numWindows > 0 else { return smoothRms }
        var prefix = [Double](repeating: 0.0, count: numWindows + 1)
        for w in 0..<numWindows {
            prefix[w + 1] = prefix[w] + windowRms[w]
        }
        for w in 0..<numWindows {
            let lo = max(0, w - 9)
            let hi = min(numWindows - 1, w + 10)
            smoothRms[w] = (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
        }
        return smoothRms
    }

    private static func analyzeIntroOutro(
        samples: [Float],
        sampleCount: Int,
        sampleRate: Int
    ) -> IntroOutroResult {
        let durationMs = (Double(sampleCount) / Double(sampleRate)) * 1000.0
        let winSamples = max(1, Int(mixJsRound(Double(sampleRate) * 0.05)))
        let windowRms = computeWindowRms(samples: samples, sampleCount: sampleCount, winSamples: winSamples)
        let numWindows = windowRms.count

        var active: [Double] = []
        active.reserveCapacity(numWindows)
        for w in 0..<numWindows where windowRms[w] > 1e-4 {
            active.append(windowRms[w])
        }
        if active.isEmpty {
            for w in 0..<numWindows where windowRms[w] > 0.0 {
                active.append(windowRms[w])
            }
        }
        active.sort()
        let medianRms: Double
        if active.isEmpty {
            medianRms = 0.0
        } else if active.count % 2 == 1 {
            medianRms = active[active.count >> 1]
        } else {
            medianRms = 0.5 * (active[(active.count >> 1) - 1] + active[active.count >> 1])
        }

        let threshold = max(1e-3, medianRms * 0.15)
        var firstActive = -1
        for w in 0..<numWindows {
            if windowRms[w] >= threshold {
                firstActive = w
                break
            }
        }
        var lastActive = -1
        if numWindows > 0 {
            for w in stride(from: numWindows - 1, through: 0, by: -1) {
                if windowRms[w] >= threshold {
                    lastActive = w
                    break
                }
            }
        }

        var introEndMs: Int? = nil
        if firstActive > 0 {
            let startMs = mixJsRound(((Double(firstActive) * Double(winSamples)) / Double(sampleRate)) * 1000.0)
            let capped = Int(mixJsRound(min(startMs, durationMs * 0.25)))
            if capped > 0 { introEndMs = capped }
        }

        var outroStartMs: Int? = nil
        if lastActive >= 0 {
            let endSample = min(sampleCount, (lastActive + 1) * winSamples)
            let endMs = Int(mixJsRound((Double(endSample) / Double(sampleRate)) * 1000.0))
            if Double(endMs) < durationMs - 1000.0 && Double(endMs) >= durationMs * 0.65 {
                outroStartMs = endMs
            }
        }

        let smoothRms = computeSmoothedRms(windowRms)

        let bodyStartWin = Int(floor(Double(numWindows) * 0.15))
        let bodyEndWin = Int(ceil(Double(numWindows) * 0.85))
        var bodyActive: [Double] = []
        if bodyStartWin < bodyEndWin {
            bodyActive.reserveCapacity(bodyEndWin - bodyStartWin)
            for w in bodyStartWin..<min(numWindows, bodyEndWin) {
                let v = smoothRms[w]
                if v > 1e-4 { bodyActive.append(v) }
            }
        }
        var bodyRms = medianRms
        if !bodyActive.isEmpty {
            bodyActive.sort()
            let idx = min(bodyActive.count - 1, Int(floor(Double(bodyActive.count) * 0.7)))
            bodyRms = bodyActive[idx]
        }

        let energyThreshold = bodyRms * 0.72
        let totalMs = max(0, Int(mixJsRound(durationMs)))
        let introFloorMs = introEndMs ?? 0
        let introMaxMs = min(durationMs * 0.3, Double(introFloorMs) + 25_000.0)
        let introStartWin = max(0, firstActive)
        let introEndWin = min(
            numWindows - 1,
            Int(floor(((introMaxMs / 1000.0) * Double(sampleRate)) / Double(winSamples)))
        )

        var introPeakWin = -1
        var bestIntroWin = introStartWin
        var bestIntroRms = -1.0
        var streak = 0
        if introStartWin <= introEndWin && numWindows > 0 {
            for w in introStartWin...introEndWin {
                let valRms = smoothRms[w]
                if valRms > bestIntroRms {
                    bestIntroRms = valRms
                    bestIntroWin = w
                }
                if valRms >= energyThreshold {
                    streak += 1
                    if streak >= 3 {
                        introPeakWin = w - 2
                        break
                    }
                } else {
                    streak = 0
                }
            }
        }
        if introPeakWin < 0 { introPeakWin = bestIntroWin }
        let rawIntroPeakMs = Int(mixJsRound(((Double(introPeakWin) * Double(winSamples)) / Double(sampleRate)) * 1000.0))
        let introPeakMs = clampInt(rawIntroPeakMs, introFloorMs, max(introFloorMs, totalMs))

        let outroEndMs = outroStartMs ?? totalMs
        let outroMinMs = max(durationMs * 0.6, Double(outroEndMs) - 25_000.0)
        let outroScanEndWin: Int
        if lastActive >= 0 {
            outroScanEndWin = min(
                lastActive,
                min(numWindows - 1, Int(floor(((Double(outroEndMs) / 1000.0) * Double(sampleRate)) / Double(winSamples))))
            )
        } else {
            outroScanEndWin = -1
        }
        let outroScanStartWin = max(0, Int(ceil(((outroMinMs / 1000.0) * Double(sampleRate)) / Double(winSamples))))

        var outroFadeWin = -1
        streak = 0
        if outroScanEndWin >= outroScanStartWin && numWindows > 0 {
            for w in stride(from: outroScanEndWin, through: outroScanStartWin, by: -1) {
                if smoothRms[w] >= energyThreshold {
                    streak += 1
                    if streak >= 3 {
                        outroFadeWin = w + 2
                        break
                    }
                } else {
                    streak = 0
                }
            }
        }
        var audibleWin = min(lastActive, numWindows - 1)
        while audibleWin >= 0 && smoothRms[audibleWin] < bodyRms * audibleRatio { audibleWin -= 1 }
        (outroFadeWin, audibleWin) = followEnding(
            smoothRms, from: outroFadeWin >= 0 ? outroFadeWin + 1 : outroScanStartWin,
            fadeWin: outroFadeWin, audibleWin: audibleWin, bodyRms: bodyRms)
        let rawOutroFadeMs: Int
        if outroFadeWin >= 0 {
            rawOutroFadeMs = Int(mixJsRound((Double(min(sampleCount, (outroFadeWin + 1) * winSamples)) / Double(sampleRate)) * 1000.0))
        } else if outroScanEndWin >= outroScanStartWin && outroScanStartWin < numWindows && smoothRms[outroScanStartWin] < energyThreshold {
            rawOutroFadeMs = Int(mixJsRound(outroMinMs))
        } else {
            rawOutroFadeMs = outroEndMs
        }
        let outroFadeStartMs = clampInt(rawOutroFadeMs, 0, outroEndMs)

        let audibleSample = min(sampleCount, (audibleWin + 1) * winSamples)
        let audibleMs = Int(mixJsRound((Double(audibleSample) / Double(sampleRate)) * 1000.0))

        return IntroOutroResult(
            windowRms: windowRms,
            winSamples: winSamples,
            introEndMs: introEndMs,
            introPeakMs: introPeakMs,
            outroFadeStartMs: outroFadeStartMs,
            outroStartMs: outroStartMs,
            audibleEndMs: audibleEnd(rawMs: audibleMs, fadeStartMs: outroFadeStartMs, outroEndMs: outroEndMs, durationMs: durationMs),
            activeEndMs: outroEndMs
        )
    }

    private static func selectCentralSegment(
        samples: [Float],
        sampleCount: Int,
        sampleRate: Int,
        windowRms: [Double],
        winSamples: Int
    ) -> CentralSegment {
        let maxSegSamples = Int(mixJsRound(Double(sampleRate) * 120.0))
        var segStart = sampleCount > maxSegSamples ? (sampleCount - maxSegSamples) / 2 : 0
        let segLen = min(sampleCount, maxSegSamples)

        func computeSegRms(start: Int) -> Double {
            var sumSq = 0.0
            for i in start..<(start + segLen) {
                let s = samples[i]
                let safe = s.isFinite ? Double(s) : 0.0
                sumSq += safe * safe
            }
            return sqrt(sumSq / Double(max(1, segLen)))
        }

        var segRms = computeSegRms(start: segStart)
        if segRms < 1e-4 && sampleCount > segLen {
            var firstWin = -1
            var lastWin = -1
            for w in 0..<windowRms.count {
                if windowRms[w] >= 1e-4 {
                    if firstWin < 0 { firstWin = w }
                    lastWin = w
                }
            }
            if firstWin >= 0 {
                let midSample = Int(mixJsRound((Double(firstWin + lastWin + 1) * 0.5) * Double(winSamples)))
                segStart = clampInt(midSample - (segLen >> 1), 0, sampleCount - segLen)
                segRms = computeSegRms(start: segStart)
            }
        }

        return CentralSegment(segStart: segStart, segLen: segLen, segRms: max(segRms, 1e-12))
    }

    private static func detectTempoAndOffset(
        samples: [Float],
        segStart: Int,
        segLen: Int,
        segRms: Double,
        sampleRate: Int,
        baseTimeOffsetMs: Double
    ) -> (Double, Int, Double) {
        let powShift = max(0, Int(mixJsRound(log2(max(1.0, Double(sampleRate) / Double(MixScan.sampleRate))))))
        let fftSize = 1024 << max(0, powShift)
        let hopSize = fftSize >> 2
        guard segLen >= fftSize + hopSize * 4 else { return (120.0, 0, 0) }

        let fps = Double(sampleRate) / Double(hopSize)
        let numFrames = (segLen - fftSize) / hopSize + 1
        guard numFrames >= 16 else { return (120.0, 0, 0) }

        let log2n = vDSP_Length(Int(mixJsRound(log2(Double(fftSize)))))
        guard let fftSetup = vDSP_create_fftsetupD(log2n, FFTRadix(kFFTRadix2)) else {
            return (120.0, 0, 0)
        }
        defer { vDSP_destroy_fftsetupD(fftSetup) }

        var hann = [Double](repeating: 0.0, count: fftSize)
        let denomHann = Double(fftSize - 1)
        for i in 0..<fftSize {
            hann[i] = 0.5 * (1.0 - cos((2.0 * Double.pi * Double(i)) / denomHann))
        }

        let bandEdgesHz: [Double] = [30.0, 120.0, 280.0, 650.0, 1600.0, 4000.0, 10000.0]
        let nyquistBin = fftSize >> 1
        var bandLo: [Int] = []
        var bandHi: [Int] = []
        bandLo.reserveCapacity(6)
        bandHi.reserveCapacity(6)
        for b in 0..<(bandEdgesHz.count - 1) {
            let lo = clampInt(Int(floor((bandEdgesHz[b] * Double(fftSize)) / Double(sampleRate))), 1, nyquistBin)
            let hi = clampInt(Int(ceil((bandEdgesHz[b + 1] * Double(fftSize)) / Double(sampleRate))), lo, nyquistBin)
            if lo <= hi && bandEdgesHz[b] < Double(sampleRate) * 0.49 {
                bandLo.append(lo)
                bandHi.append(hi)
            }
        }
        if bandLo.isEmpty {
            bandLo.append(1)
            bandHi.append(nyquistBin)
        }

        let numBands = bandLo.count
        let halfFft = fftSize >> 1
        var prevLog = [Double](repeating: 0.0, count: numBands)
        var rawFlux = [Double](repeating: 0.0, count: numFrames)
        var realBuf = [Double](repeating: 0.0, count: halfFft)
        var imagBuf = [Double](repeating: 0.0, count: halfFft)
        let invRms = 1.0 / segRms

        realBuf.withUnsafeMutableBufferPointer { realBP in
            imagBuf.withUnsafeMutableBufferPointer { imagBP in
                guard let realBase = realBP.baseAddress, let imagBase = imagBP.baseAddress else { return }
                var splitComplex = DSPDoubleSplitComplex(realp: realBase, imagp: imagBase)

                for frame in 0..<numFrames {
                    let offset = segStart + frame * hopSize
                    for i in 0..<halfFft {
                        let idx0 = i << 1
                        let s0 = samples[offset + idx0]
                        let s1 = samples[offset + idx0 + 1]
                        realBase[i] = (s0.isFinite ? Double(s0) : 0.0) * invRms * hann[idx0]
                        imagBase[i] = (s1.isFinite ? Double(s1) : 0.0) * invRms * hann[idx0 + 1]
                    }

                    // vDSP_fft_zripD scales forward real FFT outputs by 2x relative to standard DFT,
                    // so power |X[k]|^2 is 0.25 * (re^2 + im^2), with Nyquist packed in imagBase[0].
                    vDSP_fft_zripD(fftSetup, &splitComplex, 1, log2n, FFTDirection(kFFTDirection_Forward))

                    var flux = 0.0
                    for b in 0..<numBands {
                        let lo = bandLo[b]
                        let hi = bandHi[b]
                        var energy = 0.0
                        for k in lo...hi {
                            if k == nyquistBin {
                                let nyq = imagBase[0]
                                energy += 0.25 * nyq * nyq
                            } else {
                                let rk = realBase[k]
                                let ik = imagBase[k]
                                energy += 0.25 * (rk * rk + ik * ik)
                            }
                        }
                        let binCount = hi - lo + 1
                        let avgPower = energy / (Double(binCount) * Double(fftSize))
                        let logVal = log1p(1000.0 * sqrt(avgPower))
                        if frame > 0 {
                            let diff = logVal - prevLog[b]
                            if diff > 0.0 { flux += diff }
                        }
                        prevLog[b] = logVal
                    }
                    rawFlux[frame] = flux
                }
            }
        }

        // Subtract local moving average (~0.5 s window) to isolate rhythmic onsets above steady floor.
        let halfWin = max(2, Int(mixJsRound(0.25 * fps)))
        var prefix = [Double](repeating: 0.0, count: numFrames + 1)
        for t in 0..<numFrames {
            prefix[t + 1] = prefix[t] + rawFlux[t]
        }
        var acf0Sum = 0.0
        var onset = [Double](repeating: 0.0, count: numFrames)
        for t in 0..<numFrames {
            let lo = max(0, t - halfWin)
            let hi = min(numFrames - 1, t + halfWin)
            let mean = (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
            let value = rawFlux[t] - mean
            onset[t] = value > 0.0 ? value : 0.0
            acf0Sum += onset[t] * onset[t]
        }

        let lagMin = max(2, Int(floor((60.0 * fps) / maxBpm)))
        let lagMax = min((numFrames / 2) - 1, Int(ceil((60.0 * fps) / minBpm)))
        guard lagMax > lagMin + 2 else { return (120.0, 0, 0) }

        var acf = [Double](repeating: 0.0, count: lagMax + 2)
        let acf0 = acf0Sum / Double(numFrames)
        var sumAcf = 0.0
        var countAcf = 0
        var maxAcf = 0.0
        let acfLo = max(1, lagMin - 1)
        let acfHi = lagMax + 1
        for l in acfLo...acfHi {
            let count = numFrames - l
            if count <= 0 { continue }
            var sum = 0.0
            for t in l..<numFrames {
                sum += onset[t] * onset[t - l]
            }
            let value = sum / Double(count)
            acf[l] = value
            if l >= lagMin && l <= lagMax {
                if value > maxAcf { maxAcf = value }
                sumAcf += value
                countAcf += 1
            }
        }
        guard maxAcf.isFinite, maxAcf > 1e-12 else { return (120.0, 0, 0) }

        var bestLag = lagMin
        var bestScore = -1.0
        for l in lagMin...lagMax {
            let candidateBpm = (60.0 * fps) / Double(l)
            let logDist = log2(candidateBpm / tempoPriorCenterBpm) / tempoPriorSigmaOctaves
            let prior = exp(-0.5 * logDist * logDist)
            let score = acf[l] * prior
            if score > bestScore {
                bestScore = score
                bestLag = l
            }
        }

        // Nudge to nearest raw ACF local maximum within +-1 before parabolic interpolation.
        var peakLag = bestLag
        if peakLag > lagMin && acf[peakLag - 1] > acf[peakLag] && acf[peakLag - 1] >= acf[peakLag + 1] {
            peakLag -= 1
        } else if peakLag < lagMax && acf[peakLag + 1] > acf[peakLag] && acf[peakLag + 1] >= acf[peakLag - 1] {
            peakLag += 1
        }

        let meanAcf = countAcf > 0 ? sumAcf / Double(countAcf) : 0
        let periodicity = clampDouble((acf[peakLag] - meanAcf) / (acf0 + 1e-12), 0, 1)
        let energyFactor = clampDouble(acf0 / 0.25, 0, 1)
        let confidence = mixJsRound(clampDouble(periodicity * energyFactor, 0, 1) * 1000) / 1000

        var refinedLag = Double(peakLag)
        if peakLag > 1 && peakLag <= lagMax {
            let y0 = acf[peakLag - 1]
            let y1 = acf[peakLag]
            let y2 = acf[peakLag + 1]
            let denom = y0 - 2.0 * y1 + y2
            if denom < -1e-12 {
                refinedLag += clampDouble((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
            }
        }

        // Refine sub-frame tempo resolution via 4-beat autocorrelation when the peak is strong.
        let target4 = Int(mixJsRound(refinedLag * 4.0))
        if target4 >= 8 && target4 + 5 < numFrames && numFrames > target4 * 2 {
            let lo4 = max(2, target4 - 4)
            let hi4 = min(numFrames - 2, target4 + 4)
            if lo4 <= hi4 {
                var acf4 = [Double](repeating: 0.0, count: hi4 - lo4 + 3)
                var bestIdx4 = -1
                var bestVal4 = -1.0
                for l4 in (lo4 - 1)...(hi4 + 1) {
                    let count = numFrames - l4
                    var sum = 0.0
                    if count > 0 {
                        for t in l4..<numFrames {
                            sum += onset[t] * onset[t - l4]
                        }
                    }
                    let value = count > 0 ? (sum / Double(count)) : 0.0
                    acf4[l4 - (lo4 - 1)] = value
                    if l4 >= lo4 && l4 <= hi4 && value > bestVal4 {
                        bestVal4 = value
                        bestIdx4 = l4
                    }
                }
                if bestIdx4 > 0 && bestVal4 >= acf[peakLag] * 0.35 {
                    let i = bestIdx4 - (lo4 - 1)
                    let y0 = acf4[i - 1]
                    let y1 = acf4[i]
                    let y2 = acf4[i + 1]
                    let denom = y0 - 2.0 * y1 + y2
                    var refined4 = Double(bestIdx4)
                    if denom < -1e-12 {
                        refined4 += clampDouble((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
                    }
                    let candLag = refined4 / 4.0
                    if abs(candLag - refinedLag) <= 1.0 {
                        refinedLag = candLag
                    }
                }
            }
        }

        let rawBpm = clampDouble((60.0 * fps) / refinedLag, minBpm, maxBpm)
        let bpm = mixJsRound(rawBpm * 10.0) / 10.0
        let phaseBpm = rawBpm.isFinite && rawBpm > 0 ? rawBpm : 120
        let beatPeriodMs = 60_000.0 / (bpm.isFinite && bpm > 0 ? bpm : 120)

        // Beat-comb phase alignment across up to 24 s of the onset envelope.
        let exactPeriodFrames = (60.0 * fps) / phaseBpm
        let numBins = max(16, Int(mixJsRound(exactPeriodFrames * 4.0)))
        var phaseHist = [Double](repeating: 0.0, count: numBins)
        let limitFrames = min(numFrames, Int(mixJsRound(24.0 * fps)))
        for t in 0..<limitFrames {
            let value = onset[t]
            if value <= 0.0 { continue }
            let phase = (Double(t).truncatingRemainder(dividingBy: exactPeriodFrames) / exactPeriodFrames) * Double(numBins)
            let b0 = Int(floor(phase)) % numBins
            let b1 = (b0 + 1) % numBins
            let frac = phase - floor(phase)
            phaseHist[b0] += value * (1.0 - frac)
            phaseHist[b1] += value * frac
        }

        let smoothRadius = max(1, Int(mixJsRound(Double(numBins) * 0.03)))
        var smoothed = [Double](repeating: 0.0, count: numBins)
        var bestBin = 0
        var bestBinVal = -1.0
        for b in 0..<numBins {
            var acc = 0.0
            for d in (-smoothRadius)...smoothRadius {
                let idx = ((b + d) % numBins + numBins) % numBins
                let weight = 1.0 - Double(abs(d)) / Double(smoothRadius + 1)
                acc += phaseHist[idx] * weight
            }
            smoothed[b] = acc
            if acc > bestBinVal {
                bestBinVal = acc
                bestBin = b
            }
        }

        var refinedBin = Double(bestBin)
        if bestBinVal > 0.0 {
            let y0 = smoothed[(bestBin - 1 + numBins) % numBins]
            let y1 = smoothed[bestBin]
            let y2 = smoothed[(bestBin + 1) % numBins]
            let denom = y0 - 2.0 * y1 + y2
            if denom < -1e-12 {
                refinedBin += clampDouble((0.5 * (y0 - y2)) / denom, -0.5, 0.5)
            }
        }

        let localPhaseFrames = positiveMod(refinedBin, Double(numBins)) * (exactPeriodFrames / Double(numBins))
        let localOffsetMs = ((localPhaseFrames * Double(hopSize) + Double(fftSize) * 0.4) / Double(sampleRate)) * 1000.0
        let segStartMs = baseTimeOffsetMs + (Double(segStart) / Double(sampleRate)) * 1000.0
        var beatOffsetMs = Int(mixJsRound(positiveMod(segStartMs + localOffsetMs, beatPeriodMs)))
        if Double(beatOffsetMs) >= beatPeriodMs {
            beatOffsetMs = 0
        }

        return tempoResult(bpm: bpm, beatOffsetMs: beatOffsetMs, confidence: confidence)
    }

    static func tempoResult(bpm: Double, beatOffsetMs: Int, confidence: Double) -> (Double, Int, Double) {
        guard bpm.isFinite else { return (120, beatOffsetMs, 0) }
        return (bpm, beatOffsetMs, confidence.isFinite ? confidence : 0)
    }

    private static func pearsonCorrelation(chroma: [Double], tonic: Int, profile: [Double]) -> Double {
        var meanX = 0.0
        var meanY = 0.0
        for i in 0..<12 {
            meanX += chroma[(tonic + i) % 12]
            meanY += profile[i]
        }
        meanX /= 12.0
        meanY /= 12.0

        var num = 0.0
        var denX = 0.0
        var denY = 0.0
        for i in 0..<12 {
            let dx = chroma[(tonic + i) % 12] - meanX
            let dy = profile[i] - meanY
            num += dx * dy
            denX += dx * dx
            denY += dy * dy
        }
        let den = sqrt(denX * denY)
        return den > 1e-12 ? (num / den) : 0.0
    }

    private static func detectCamelotKey(
        samples: [Float],
        segStart: Int,
        segLen: Int,
        sampleRate: Int
    ) -> (String, Double) {
        let chromaWin = min(segLen, max(1024, Int(mixJsRound(Double(sampleRate) * 0.25))))
        guard chromaWin > 1 else { return ("8B", 0) }
        let maxFrames = 140
        let maxStartOffset = max(0, segLen - chromaWin)
        let frameCount = maxStartOffset == 0 ? 1 : min(maxFrames, maxStartOffset / max(1, chromaWin >> 1) + 1)

        var hann = [Double](repeating: 0.0, count: chromaWin)
        let denomHann = Double(chromaWin - 1)
        for i in 0..<chromaWin {
            hann[i] = 0.5 * (1.0 - cos((2.0 * Double.pi * Double(i)) / denomHann))
        }

        var noteCoeffs: [Double] = []
        var notePitchClasses: [Int] = []
        noteCoeffs.reserveCapacity(48)
        notePitchClasses.reserveCapacity(48)
        for midi in 36...83 {
            let freq = 440.0 * pow(2.0, Double(midi - 69) / 12.0)
            if freq >= Double(sampleRate) * 0.45 { continue }
            let omega = (2.0 * Double.pi * freq) / Double(sampleRate)
            noteCoeffs.append(2.0 * cos(omega))
            notePitchClasses.append(midi % 12)
        }

        var frameBuf = [Double](repeating: 0.0, count: chromaWin)
        var frameChroma = [Double](repeating: 0.0, count: 12)
        var totalChroma = [Double](repeating: 0.0, count: 12)

        for f in 0..<frameCount {
            let relOffset = frameCount <= 1 ? 0 : Int(mixJsRound((Double(f) * Double(maxStartOffset)) / Double(frameCount - 1)))
            let absOffset = segStart + relOffset

            var sumSq = 0.0
            for i in 0..<chromaWin {
                let s = samples[absOffset + i]
                let safe = s.isFinite ? Double(s) : 0.0
                sumSq += safe * safe
                frameBuf[i] = safe * hann[i]
            }
            if sqrt(sumSq / Double(chromaWin)) < 1e-4 { continue }

            for c in 0..<12 { frameChroma[c] = 0.0 }
            for n in 0..<noteCoeffs.count {
                let coeff = noteCoeffs[n]
                let pitchClass = notePitchClasses[n]
                var s1 = 0.0
                var s2 = 0.0
                for i in 0..<chromaWin {
                    let s0 = frameBuf[i] + coeff * s1 - s2
                    s2 = s1
                    s1 = s0
                }
                let power = s1 * s1 + s2 * s2 - coeff * s1 * s2
                frameChroma[pitchClass] += sqrt(power > 0.0 ? power : 0.0)
            }

            var normSq = 0.0
            for c in 0..<12 { normSq += frameChroma[c] * frameChroma[c] }
            let norm = sqrt(normSq)
            if norm > 1e-12 {
                for c in 0..<12 { totalChroma[c] += frameChroma[c] / norm }
            }
        }

        var totalNormSq = 0.0
        for c in 0..<12 { totalNormSq += totalChroma[c] * totalChroma[c] }
        if totalNormSq <= 1e-12 { return ("8B", 0) }

        let mean = totalChroma.reduce(0, +) / 12
        var variance = 0.0
        for value in totalChroma { variance += (value - mean) * (value - mean) }
        let cv = sqrt(variance / 12) / (mean + 1e-12)
        var secondCorr = -Double.infinity
        var bestTonic = 0
        var bestMajor = true
        var bestCorr = -Double.infinity
        for tonic in 0..<12 {
            let majorCorr = pearsonCorrelation(chroma: totalChroma, tonic: tonic, profile: krumhanslMajor)
            if majorCorr > bestCorr {
                secondCorr = bestCorr
                bestCorr = majorCorr
                bestTonic = tonic
                bestMajor = true
            } else if majorCorr > secondCorr {
                secondCorr = majorCorr
            }
            let minorCorr = pearsonCorrelation(chroma: totalChroma, tonic: tonic, profile: krumhanslMinor)
            if minorCorr > bestCorr {
                secondCorr = bestCorr
                bestCorr = minorCorr
                bestTonic = tonic
                bestMajor = false
            } else if minorCorr > secondCorr {
                secondCorr = minorCorr
            }
        }

        let contrast = clampDouble((cv - 0.05) / 0.35, 0, 1)
        let margin = bestCorr.isFinite && secondCorr.isFinite
            ? clampDouble((bestCorr - secondCorr) / 0.15, 0, 1) : 0
        let raw = bestCorr.isFinite ? clampDouble(max(0, bestCorr) * contrast * (0.4 + 0.6 * margin), 0, 1) : 0
        let confidence = mixJsRound(raw * 1000) / 1000
        return (bestMajor ? majorCamelot[bestTonic] : minorCamelot[bestTonic], confidence.isFinite ? confidence : 0)
    }
}
