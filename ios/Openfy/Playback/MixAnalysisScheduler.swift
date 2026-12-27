import AVFoundation
import CoreMedia
import Foundation
import Network
#if os(macOS)
import IOKit.ps
#endif

/// Observes `NWPathMonitor` for online status, `isExpensive` (cellular / personal hotspot),
/// and `isConstrained` (Low Data Mode). Defaults to `isExpensive = true` and `isConstrained = true`
/// until the first path update arrives so cellular or constrained data is never consumed before
/// the route is known.
final class MixNetworkMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.openfy.mix-network", qos: .utility)
    private let lock = NSLock()
    private var online = true
    private var expensive = true
    private var constrained = true
    private var started = false
    private var pathChangeHandler: (@Sendable () -> Void)?

    init() {}

    deinit {
        monitor.cancel()
    }

    var isOnline: Bool {
        lock.withLock { online }
    }

    var isExpensive: Bool {
        lock.withLock { expensive }
    }

    var isConstrained: Bool {
        lock.withLock { constrained }
    }

    func setPathChangeHandler(_ handler: (@Sendable () -> Void)?) {
        lock.withLock { pathChangeHandler = handler }
    }

    func close() {
        setPathChangeHandler(nil)
        monitor.cancel()
    }

    func start() {
        let shouldStart = lock.withLock { () -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard shouldStart else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let handler: (@Sendable () -> Void)? = self.lock.withLock {
                self.online = (path.status == .satisfied)
                self.expensive = path.isExpensive
                self.constrained = path.isConstrained
                return self.pathChangeHandler
            }
            handler?()
        }
        monitor.start(queue: queue)
    }
}

/// Coordinates background Mixup analysis for local/downloaded files (`AVAssetReader` + `MixScan`)
/// and in-memory streaming tracks (`StreamMixAnalyzer`, current track, then the next one, Wi-Fi and Low Data Mode
/// gated). Runs strictly one analysis at a time and propagates cancellation cleanly.
/// Never writes streaming audio to disk.
@MainActor
final class MixAnalysisScheduler {
    struct StreamTarget: Equatable, Sendable {
        let songId: String
        let videoId: String
        let transitionMode: TransitionMode
        let smartDuration: Bool
        let analyzeOnCellular: Bool
    }

    private enum AnalysisJob: Equatable, Sendable {
        case local(songId: String, fileURL: URL)
        case stream(StreamTarget)

        var isStream: Bool {
            if case .stream = self { return true }
            return false
        }
    }

    private struct LocalPcmSegment: Sendable {
        let samples: [Float]
        let startTimeSec: Double?
        let capped: Bool
    }

    private static let localWindowSeconds: Double = 45.0
    private static let maxLocalWindowSamples: Int = MixScan.sampleRate * 46 // ~4 MB
    private static let maxLocalContiguousSamples: Int = MixScan.sampleRate * 95 // ~8.4 MB

    private let store: MixStore
    private let loader: YouTubeResourceLoader
    private let networkMonitor: MixNetworkMonitor

    #if os(macOS)
    private var powerTask: Task<Void, Never>?
    private var suspended = false
    private var requested: (local: [(songId: String, fileURL: URL)], stream: [StreamTarget])?

    private func watchPower() {
        guard powerTask == nil else { return }
        powerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let low = await Self.batteryWarning()
                guard !Task.isCancelled, self?.applyPowerState(low) == true else { return }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func applyPowerState(_ low: Bool) -> Bool {
        guard let requested else { return false }
        if low != suspended {
            suspended = low
            if low {
                cancelJobs()
            } else {
                scheduleUpcoming(localTargets: requested.local, streamTargets: requested.stream)
            }
        }
        if low || activeJob != nil { return true }
        powerTask = nil
        return false
    }

    private nonisolated static func batteryWarning() async -> Bool {
        IOPSGetBatteryWarningLevel() != kIOPSLowBatteryWarningNone || ProcessInfo.processInfo.isLowPowerModeEnabled
    }
    #endif

    private var activeJob: AnalysisJob?
    private var pendingJob: AnalysisJob?
    nonisolated(unsafe) private var activeTask: Task<Void, Never>?

    var onAnalysisReady: ((String, MixAnalysisResult) -> Void)?

    init(
        store: MixStore,
        loader: YouTubeResourceLoader,
        networkMonitor: MixNetworkMonitor = MixNetworkMonitor()
    ) {
        self.store = store
        self.loader = loader
        self.networkMonitor = networkMonitor
        self.networkMonitor.setPathChangeHandler { [weak self] in
            Task { @MainActor in
                self?.handleNetworkPathChange()
            }
        }
        self.networkMonitor.start()
    }

    deinit {
        #if os(macOS)
        powerTask?.cancel()
        #endif
        activeTask?.cancel()
        networkMonitor.setPathChangeHandler(nil)
    }

    func close() {
        cancelAll()
        onAnalysisReady = nil
        networkMonitor.close()
    }

    /// Cancels all in-flight and pending analyses.
    func cancelAll() {
        #if os(macOS)
        powerTask?.cancel()
        powerTask = nil
        requested = nil
        suspended = false
        #endif
        cancelJobs()
    }

    private func cancelJobs() {
        activeTask?.cancel()
        activeTask = nil
        activeJob = nil
        pendingJob = nil
    }

    /// Cancels any in-flight or pending streaming analysis (e.g. when transitions are turned off,
    /// switched to manual Crossfade, or the network becomes cellular / Low Data Mode).
    func cancelStreamingAnalysis() {
        #if os(macOS)
        requested?.stream.removeAll()
        #endif
        if pendingJob?.isStream == true {
            pendingJob = nil
        }
        if activeJob?.isStream == true {
            activeTask?.cancel()
            activeTask = nil
            activeJob = nil
            startPendingIfNeeded()
        }
    }

    /// Schedules background analysis for the current/next local files and streaming tracks,
    /// keeping strictly one analysis active at a time.
    func scheduleUpcoming(
        localTargets: [(songId: String, fileURL: URL)],
        streamTargets: [StreamTarget]
    ) {
        #if os(macOS)
        requested = (localTargets, streamTargets)
        watchPower()
        guard !suspended else { return }
        #endif
        var jobs: [AnalysisJob] = []

        for target in localTargets {
            guard !target.songId.isEmpty else { continue }
            if !store.needsAnalysis(songId: target.songId)
                || store.isMarkedFailedInMemory(songId: target.songId) {
                continue
            }
            let job = AnalysisJob.local(songId: target.songId, fileURL: target.fileURL)
            if !jobs.contains(job) {
                jobs.append(job)
            }
        }

        for target in streamTargets where !target.videoId.isEmpty {
            guard MixNetworkPolicy.shouldAnalyzeStream(
                isOnline: networkMonitor.isOnline,
                isExpensive: networkMonitor.isExpensive,
                isConstrained: networkMonitor.isConstrained,
                analyzeOnCellular: target.analyzeOnCellular,
                transitionMode: target.transitionMode,
                smartDuration: target.smartDuration
            ),
                store.needsAnalysis(songId: target.songId, videoId: target.videoId),
                !store.isMarkedFailedInMemory(songId: target.songId, videoId: target.videoId),
                !jobs.contains(.stream(target)) else { continue }
            jobs.append(.stream(target))
        }

        guard let primary = jobs.first else {
            cancelAll()
            return
        }
        let secondary: AnalysisJob? = jobs.count > 1 ? jobs[1] : nil

        if activeJob == primary, activeTask != nil {
            pendingJob = secondary
            return
        }

        activeTask?.cancel()
        activeTask = nil
        activeJob = nil
        pendingJob = secondary
        start(job: primary)
    }

    private func handleNetworkPathChange() {
        if case let .stream(target) = pendingJob,
           !MixNetworkPolicy.shouldAnalyzeStream(
               isOnline: networkMonitor.isOnline,
               isExpensive: networkMonitor.isExpensive,
               isConstrained: networkMonitor.isConstrained,
               analyzeOnCellular: target.analyzeOnCellular,
               transitionMode: target.transitionMode,
               smartDuration: target.smartDuration
           ) {
            pendingJob = nil
        }

        if case let .stream(target) = activeJob,
           !MixNetworkPolicy.shouldAnalyzeStream(
               isOnline: networkMonitor.isOnline,
               isExpensive: networkMonitor.isExpensive,
               isConstrained: networkMonitor.isConstrained,
               analyzeOnCellular: target.analyzeOnCellular,
               transitionMode: target.transitionMode,
               smartDuration: target.smartDuration
           ) {
            cancelStreamingAnalysis()
        }
    }

    private func startPendingIfNeeded() {
        guard activeTask == nil, let next = pendingJob else { return }
        pendingJob = nil
        start(job: next)
    }

    private func start(job: AnalysisJob) {
        activeJob = job
        let store = self.store
        let networkMonitor = self.networkMonitor

        switch job {
        case let .local(songId, fileURL):
            activeTask = Task(priority: .background) { [weak self] in
                defer {
                    if let self, !Task.isCancelled, self.activeJob == job {
                        self.activeJob = nil
                        self.activeTask = nil
                        if !Task.isCancelled {
                            self.startPendingIfNeeded()
                        }
                    }
                }

                guard !Task.isCancelled else { return }
                if let existing = try? await store.load(songId: songId) {
                    guard !Task.isCancelled else { return }
                    if let analysis = existing.analysis {
                        self?.onAnalysisReady?(songId, analysis)
                        if !existing.needsReanalysis { return }
                    }
                    if existing.state == .failed {
                        return
                    }
                }

                do {
                    let analysis = try await Self.analyzeLocalFile(at: fileURL)
                    guard !Task.isCancelled else { return }
                    if let analysis {
                        _ = try? await store.save(songId: songId, analysis: analysis)
                        guard !Task.isCancelled else { return }
                        self?.onAnalysisReady?(songId, analysis)
                    } else {
                        _ = try? await store.markFailed(songId: songId)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    _ = try? await store.markFailed(songId: songId)
                }
            }

        case let .stream(target):
            let stream = loader.stream(for: target.videoId)
            activeTask = Task(priority: .background) { [weak self] in
                defer {
                    if let self, !Task.isCancelled, self.activeJob == job {
                        self.activeJob = nil
                        self.activeTask = nil
                        if !Task.isCancelled {
                            self.startPendingIfNeeded()
                        }
                    }
                }

                guard !Task.isCancelled else { return }
                if let existing = try? await store.load(songId: target.songId) {
                    guard !Task.isCancelled else { return }
                    if let analysis = existing.analysis {
                        store.cacheInMemory(songId: target.songId, videoId: target.videoId, analysis: analysis,
                                            needsReanalysis: existing.needsReanalysis)
                        self?.onAnalysisReady?(target.songId, analysis)
                        if !existing.needsReanalysis { return }
                    }
                    if existing.state == .failed {
                        return
                    }
                }

                do {
                    let analysis = try await Self.analyzeStream(
                        stream: stream,
                        networkMonitor: networkMonitor,
                        target: target
                    )
                    guard !Task.isCancelled else { return }
                    if let analysis {
                        _ = try? await store.save(
                            songId: target.songId,
                            videoId: target.videoId,
                            analysis: analysis
                        )
                        guard !Task.isCancelled else { return }
                        self?.onAnalysisReady?(target.songId, analysis)
                    } else {
                        // Only mark failed in memory for streaming so a transient network hiccup doesn't
                        // permanently poison a library row, while avoiding immediate re-downloads.
                        _ = try? await store.markFailed(songId: "", videoId: target.videoId)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    _ = try? await store.markFailed(songId: "", videoId: target.videoId)
                }
            }
        }
    }

    // MARK: - Streaming analysis (cooperative pool, inherits cancellation)

    private nonisolated static func analyzeStream(
        stream: YouTubeAudioStream,
        networkMonitor: MixNetworkMonitor,
        target: StreamTarget
    ) async throws -> MixAnalysisResult? {
        try Task.checkCancellation()
        let analyzer = StreamMixAnalyzer { range in
            try Task.checkCancellation()
            guard MixNetworkPolicy.shouldAnalyzeStream(
                isOnline: networkMonitor.isOnline,
                isExpensive: networkMonitor.isExpensive,
                isConstrained: networkMonitor.isConstrained,
                analyzeOnCellular: target.analyzeOnCellular,
                transitionMode: target.transitionMode,
                smartDuration: target.smartDuration
            ) else {
                throw CancellationError()
            }
            let length = range.upperBound - range.lowerBound + 1
            var buffer = Data()
            buffer.reserveCapacity(Int(min(length, 2 * 1024 * 1024)))
            try await stream.read(from: range.lowerBound, length: length) { chunk in
                try Task.checkCancellation()
                guard MixNetworkPolicy.shouldAnalyzeStream(
                    isOnline: networkMonitor.isOnline,
                    isExpensive: networkMonitor.isExpensive,
                    isConstrained: networkMonitor.isConstrained,
                    analyzeOnCellular: target.analyzeOnCellular,
                    transitionMode: target.transitionMode,
                    smartDuration: target.smartDuration
                ) else {
                    throw CancellationError()
                }
                buffer.append(chunk)
            }
            return buffer
        }
        return try await analyzer.analyze()
    }

    // MARK: - Local file head/tail PCM decoding via AVAssetReader

    /// Real length of a downloaded song. AVFoundation can report about twice the length of YouTube's fragmented MP4,
    /// and then the ending was looked for past the end of the file. `nil` for files without a segment index.
    nonisolated static func indexedDurationSec(of url: URL) -> Double? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: Int(StreamMixAnalyzer.maxInitSegmentBytes)) else { return nil }
        return indexedDurationSec(start: start)
    }

    /// The same from the first bytes of a file or stream.
    nonisolated static func indexedDurationSec(start: Data) -> Double? {
        guard let reader = try? FragmentedAACReader(initSegment: start) else { return nil }
        let seconds = reader.segments().reduce(0.0) { $0 + $1.durationSec }
        return seconds > 0 ? seconds : nil
    }

    nonisolated static func analyzeLocalFile(at url: URL) async throws -> MixAnalysisResult? {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        let cmDuration = try? await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = tracks.first else { return nil }

        try Task.checkCancellation()

        let totalDurationSec = indexedDurationSec(of: url) ?? cmDuration?.seconds ?? .nan
        let windowSec = localWindowSeconds

        if totalDurationSec.isFinite && totalDurationSec > windowSec * 2.0 {
            let headRange = CMTimeRange(
                start: .zero,
                duration: CMTime(seconds: windowSec, preferredTimescale: 600)
            )
            let headSegment = try readLocalPcmSegment(
                asset: asset,
                audioTrack: audioTrack,
                timeRange: headRange,
                maxSamples: maxLocalWindowSamples
            )
            try Task.checkCancellation()

            let requestedTailStart = max(windowSec, totalDurationSec - windowSec)
            let tailRange = CMTimeRange(
                start: CMTime(seconds: requestedTailStart, preferredTimescale: 600),
                duration: CMTime(seconds: windowSec + 2.0, preferredTimescale: 600)
            )
            let tailSegment = try readLocalPcmSegment(
                asset: asset,
                audioTrack: audioTrack,
                timeRange: tailRange,
                maxSamples: maxLocalWindowSamples
            )
            try Task.checkCancellation()

            if tailSegment.samples.isEmpty {
                let raw = MixScan.analyzePcmForMix(headSegment.samples, sampleRate: MixScan.sampleRate)
                return MixScan.finalizeMixAnalysis(raw, capped: true)
            }

            return MixScan.analyzeHeadAndTailForMix(
                head: headSegment.samples,
                tail: tailSegment.samples,
                tailStartSec: tailSegment.startTimeSec ?? requestedTailStart,
                totalDurationSec: totalDurationSec,
                sampleRate: MixScan.sampleRate
            )
        }

        let fullSegment = try readLocalPcmSegment(
            asset: asset,
            audioTrack: audioTrack,
            timeRange: nil,
            maxSamples: maxLocalContiguousSamples
        )
        try Task.checkCancellation()
        let raw = MixScan.analyzePcmForMix(fullSegment.samples, sampleRate: MixScan.sampleRate)
        return MixScan.finalizeMixAnalysis(raw, capped: fullSegment.capped)
    }

    private nonisolated static func readLocalPcmSegment(
        asset: AVURLAsset,
        audioTrack: AVAssetTrack,
        timeRange: CMTimeRange?,
        maxSamples: Int
    ) throws -> LocalPcmSegment {
        guard let reader = try? AVAssetReader(asset: asset) else {
            return LocalPcmSegment(samples: [], startTimeSec: nil, capped: false)
        }
        if let timeRange {
            reader.timeRange = timeRange
        }

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(MixScan.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            return LocalPcmSegment(samples: [], startTimeSec: nil, capped: false)
        }
        reader.add(output)
        guard reader.startReading() else {
            return LocalPcmSegment(samples: [], startTimeSec: nil, capped: false)
        }

        var samples: [Float] = []
        samples.reserveCapacity(min(maxSamples, MixScan.sampleRate * 46))
        var firstTimestampSec: Double?
        var capped = false

        while reader.status == .reading {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            if firstTimestampSec == nil {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
                if pts.isFinite && pts >= 0.0 {
                    firstTimestampSec = pts
                }
            }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let byteLength = CMBlockBufferGetDataLength(blockBuffer)
            let floatSize = MemoryLayout<Float>.size
            guard byteLength >= floatSize else { continue }

            let floatCount = byteLength / floatSize
            let remaining = maxSamples - samples.count
            if remaining <= 0 {
                capped = true
                reader.cancelReading()
                break
            }

            let toRead = min(floatCount, remaining)
            let bytesToCopy = toRead * floatSize
            var chunk = [Float](repeating: 0, count: toRead)
            let status = chunk.withUnsafeMutableBytes { rawBuffer -> OSStatus in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(
                    blockBuffer,
                    atOffset: 0,
                    dataLength: bytesToCopy,
                    destination: base
                )
            }
            if status == kCMBlockBufferNoErr {
                samples.append(contentsOf: chunk)
            }
            if toRead < floatCount {
                capped = true
                reader.cancelReading()
                break
            }
        }

        if Task.isCancelled {
            reader.cancelReading()
            throw CancellationError()
        }

        return LocalPcmSegment(
            samples: samples,
            startTimeSec: firstTimestampSec,
            capped: capped
        )
    }
}
