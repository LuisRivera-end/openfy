import Foundation

/// Spanish localized errors for streaming AutoMix analysis.
enum StreamMixAnalyzerError: LocalizedError, Equatable, Sendable {
    case missingSegmentIndex
    case memoryLimitExceeded(Int)

    var errorDescription: String? {
        switch self {
        case .missingSegmentIndex:
            return "El flujo MP4 no contiene un índice de segmentos («sidx») para descargar rangos."
        case let .memoryLimitExceeded(limitBytes):
            let mib = Double(limitBytes) / (1024.0 * 1024.0)
            return String(format: "El análisis en memoria superó el límite de %.1f MiB de datos comprimidos.", mib)
        }
    }
}

/// Analyzes a fragmented MP4/AAC audio stream in memory for AutoMix (BPM, beat offset, Camelot key,
/// intro/outro energy cues) by fetching only the initialization segment, the first ~45 s, and the
/// last ~45 s via byte-range requests. Never writes streaming audio to disk.
actor StreamMixAnalyzer {
    typealias RangeFetcher = @Sendable (ClosedRange<Int64>) async throws -> Data

    static let defaultInitSegmentBytes: Int64 = 16_384
    static let maxInitSegmentBytes: Int64 = 262_144
    static let defaultHeadWindowSeconds: Double = 45.0
    static let defaultTailWindowSeconds: Double = 45.0
    static let defaultMaxCompressedBytes: Int = 8 * 1024 * 1024 // 8 MiB

    private let fetch: RangeFetcher
    private let initSegmentBytes: Int64
    private let headWindowSeconds: Double
    private let tailWindowSeconds: Double
    private let maxCompressedBytes: Int

    init(
        fetch: @escaping RangeFetcher,
        initSegmentBytes: Int64 = StreamMixAnalyzer.defaultInitSegmentBytes,
        headWindowSeconds: Double = StreamMixAnalyzer.defaultHeadWindowSeconds,
        tailWindowSeconds: Double = StreamMixAnalyzer.defaultTailWindowSeconds,
        maxCompressedBytes: Int = StreamMixAnalyzer.defaultMaxCompressedBytes
    ) {
        self.fetch = fetch
        self.initSegmentBytes = max(512, initSegmentBytes)
        self.headWindowSeconds = max(5.0, headWindowSeconds)
        self.tailWindowSeconds = max(5.0, tailWindowSeconds)
        self.maxCompressedBytes = max(65_536, maxCompressedBytes)
    }

    /// Downloads the init segment, selects head (~45 s) and tail (~45 s) segments from `sidx`,
    /// decodes them in memory to 22 050 Hz mono PCM, and computes `MixAnalysisResult`.
    /// Returns `nil` if the decoded audio is shorter than 2 s or near-silent.
    func analyze(now: Int64 = Int64(Date().timeIntervalSince1970 * 1000.0)) async throws -> MixAnalysisResult? {
        try Task.checkCancellation()

        let (reader, initBytes) = try await loadReader()
        var downloadedBytes = initBytes

        let allSegments = reader.segments()
        guard !allSegments.isEmpty else {
            throw StreamMixAnalyzerError.missingSegmentIndex
        }

        let totalDurationSec = max(
            allSegments.reduce(0.0) { $0 + $1.durationSec },
            reader.durationSec ?? 0.0
        )

        // Select head segments covering the first ~45 s.
        var headIndices: [Int] = []
        var headAccumSec = 0.0
        for idx in 0..<allSegments.count {
            headIndices.append(idx)
            headAccumSec += allSegments[idx].durationSec
            if headAccumSec >= headWindowSeconds {
                break
            }
        }
        let lastHeadIdx = headIndices.last ?? -1

        // Select tail segments covering the last ~45 s without overlapping head.
        var tailIndices: [Int] = []
        var tailAccumSec = 0.0
        if lastHeadIdx + 1 < allSegments.count {
            for idx in stride(from: allSegments.count - 1, through: lastHeadIdx + 1, by: -1) {
                tailIndices.append(idx)
                tailAccumSec += allSegments[idx].durationSec
                if tailAccumSec >= tailWindowSeconds {
                    break
                }
            }
            tailIndices.reverse()
        }

        var headPcm: [Float] = []
        var headCapped = false
        for idx in headIndices {
            try Task.checkCancellation()
            let seg = allSegments[idx]
            guard seg.length > 0 else { continue }
            if downloadedBytes + Int(seg.length) > maxCompressedBytes {
                headCapped = true
                break
            }
            let fragment = try await fetch(seg.closedRange)
            downloadedBytes += fragment.count
            if downloadedBytes > maxCompressedBytes {
                throw StreamMixAnalyzerError.memoryLimitExceeded(maxCompressedBytes)
            }
            let decoded = try reader.decode(fragment: fragment)
            headPcm.append(contentsOf: decoded)
        }

        var tailPcm: [Float] = []
        var tailStartSec = 0.0
        var tailCapped = headCapped
        if !tailIndices.isEmpty && !headCapped {
            tailStartSec = allSegments[tailIndices[0]].startTimeSec
            for idx in tailIndices {
                try Task.checkCancellation()
                let seg = allSegments[idx]
                guard seg.length > 0 else { continue }
                if downloadedBytes + Int(seg.length) > maxCompressedBytes {
                    tailCapped = true
                    break
                }
                let fragment = try await fetch(seg.closedRange)
                downloadedBytes += fragment.count
                if downloadedBytes > maxCompressedBytes {
                    throw StreamMixAnalyzerError.memoryLimitExceeded(maxCompressedBytes)
                }
                let decoded = try reader.decode(fragment: fragment)
                tailPcm.append(contentsOf: decoded)
            }
        }

        try Task.checkCancellation()

        // If tailIndices was empty, head covered the entire track contiguously.
        if tailIndices.isEmpty {
            let raw = MixScan.analyzePcmForMix(headPcm, sampleRate: MixScan.sampleRate, now: now)
            return MixScan.finalizeMixAnalysis(raw, capped: headCapped)
        }

        // If tail was completely skipped or truncated due to the 8 MiB budget, strip outro cues.
        if tailCapped || tailPcm.isEmpty {
            let raw = MixScan.analyzePcmForMix(headPcm, sampleRate: MixScan.sampleRate, now: now)
            return MixScan.finalizeMixAnalysis(raw, capped: true)
        }

        return MixScan.analyzeHeadAndTailForMix(
            head: headPcm,
            tail: tailPcm,
            tailStartSec: tailStartSec,
            totalDurationSec: totalDurationSec,
            sampleRate: MixScan.sampleRate,
            now: now
        )
    }

    private func loadReader() async throws -> (FragmentedAACReader, Int) {
        let initialEnd = min(initSegmentBytes, Int64(maxCompressedBytes)) - 1
        var initData = try await fetch(0...initialEnd)
        var downloadedBytes = initData.count
        if downloadedBytes > maxCompressedBytes {
            throw StreamMixAnalyzerError.memoryLimitExceeded(maxCompressedBytes)
        }

        do {
            let reader = try FragmentedAACReader(initSegment: initData)
            if !reader.segments().isEmpty {
                return (reader, downloadedBytes)
            }
            // No sidx yet; if initData filled the whole requested window, try one larger fetch for sidx.
            if Int64(initData.count) < initSegmentBytes {
                return (reader, downloadedBytes)
            }
        } catch FragmentedAACError.truncatedBox, FragmentedAACError.missingMoov {
            // Fall through to retry with a larger init window.
        }

        let expandedEnd = min(Self.maxInitSegmentBytes, Int64(maxCompressedBytes)) - 1
        guard expandedEnd > Int64(initData.count - 1) else {
            return (try FragmentedAACReader(initSegment: initData), downloadedBytes)
        }

        try Task.checkCancellation()
        let extra = try await fetch(Int64(initData.count)...expandedEnd)
        downloadedBytes += extra.count
        if downloadedBytes > maxCompressedBytes {
            throw StreamMixAnalyzerError.memoryLimitExceeded(maxCompressedBytes)
        }
        initData.append(extra)
        return (try FragmentedAACReader(initSegment: initData), downloadedBytes)
    }
}
