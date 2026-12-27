import AVFoundation

/// Only the audio tap writes to this accumulator. The consumer keeps at most one
/// pending snapshot, so a slow request never creates a queue of old retries.
private final class SampleCollector: @unchecked Sendable {
    let converter: AVAudioConverter
    let format: AVAudioFormat
    private let lock = NSLock()
    private var samples = [Int16]()
    var next = 2 * 16_000
    init(_ converter: AVAudioConverter, format: AVAudioFormat) {
        self.converter = converter
        self.format = format
        samples.reserveCapacity(192_000)
    }
    // Synchronize the timeout with any last callback already in flight.
    func finalWindow() -> [Int16]? {
        lock.withLock {
            samples.count > 160_000 && samples.count < 192_000 ? samples : nil
        }
    }

    func append(_ buffer: AVAudioPCMBuffer, to stream: AsyncThrowingStream<[Int16], Error>.Continuation) {
        lock.lock()
        defer { lock.unlock() }
        guard samples.count < 192_000 else { return }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate)) + 128
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            stream.finish(throwing: RecognitionError.microphone)
            return
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            if supplied { flag.pointee = .noDataNow; return nil }
            supplied = true
            flag.pointee = .haveData
            return buffer
        }
        guard status != .error, let pcm = output.int16ChannelData?[0] else {
            stream.finish(throwing: RecognitionError.microphone)
            return
        }
        samples.append(contentsOf: UnsafeBufferPointer(start: pcm, count: min(Int(output.frameLength), 192_000 - samples.count)))
        if samples.count >= next {
            stream.yield(Array(samples.prefix(next)))
            next += 32_000
        }
        if samples.count == 192_000 { stream.finish() }
    }
}

@MainActor
final class RecognitionMicrophone {
    private let engine = AVAudioEngine()
    private var continuation: AsyncThrowingStream<[Int16], Error>.Continuation?
    private var deadline: Task<Void, Never>?
    private var installed = false
    private var collector: SampleCollector?

    func start() throws -> AsyncThrowingStream<[Int16], Error> {
        let input = engine.inputNode
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: output) else { throw RecognitionError.microphone }
        let collector = SampleCollector(converter, format: output)
        self.collector = collector
        let pair = AsyncThrowingStream<[Int16], Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation = pair.continuation
        let sink = pair.continuation
        input.installTap(onBus: 0, bufferSize: 2048, format: source) { buffer, _ in
            collector.append(buffer, to: sink)
        }
        installed = true
        engine.prepare()
        try engine.start()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.stop(flush: true)
        }
        return pair.stream
    }

    func stop(flush: Bool = false) {
        deadline?.cancel()
        deadline = nil
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            installed = false
        }
        // After the tap has stopped there may be slightly less than 12 s of PCM
        // due to input latency. Submit that last partial window only on timeout.
        if flush, let finalWindow = collector?.finalWindow() {
            continuation?.yield(finalWindow)
        }
        collector = nil
        continuation?.finish()
        continuation = nil
    }
}
