import AVFoundation
import MediaToolbox
import Darwin

/// One producer (main actor), one renderer per tap. The renderer never waits for a write.
/// The system prepares and unprepares on another thread, sometimes while a buffer is being rendered: `gate` keeps
/// them apart.
/// Slots 0...9 are bands, 10 preamp, 11 normalization, 12 limiter wetness and 13 bass shelf dB.
final class AudioEffectsTap {
    // Single-producer/single-consumer triple buffer. Bit 2 flags a pending snapshot.
    // Darwin atomics also work on iOS 17, before Synchronization.Atomic is available.
    private let slots = UnsafeMutablePointer<SIMD16<Float>>.allocate(capacity: 3)
    private let middle = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private let gate = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var writer: Int32 = 2
    private var reader: Int32 = 0
    private var firstBuffer = true
    private var target = SIMD16<Float>.zero
    private var shelfEnabled = false
    private var rate = 0.0
    private var channels = 0
    private var planar = false
    private var ramp = 1
    private var position = 0
    private var level = SIMD4<Float>(1, 1, 0, 0)
    private var start = SIMD4<Float>.zero
    private var end = SIMD4<Float>(1, 1, 0, 0)

    private struct Band {
        var current = SIMD8<Float>(1, 0, 0, 0, 0, 0, 0, 0)
        var from = SIMD8<Float>.zero
        var to = SIMD8<Float>.zero
    }

    private struct Channel {
        var samples: UnsafeMutablePointer<Float>?
        var stride = 1
        var z1 = SIMD16<Float>.zero
        var z2 = SIMD16<Float>.zero
        var history = SIMD16<Float>.zero
    }

    private let bands = UnsafeMutablePointer<Band>.allocate(capacity: 11)
    private let lanes = UnsafeMutablePointer<Channel>.allocate(capacity: 8)
    private let phases = UnsafeMutablePointer<SIMD4<Float>>.allocate(capacity: 12)
    private let reductions = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    private let wetness = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    private var envelope: Float = 1
    private var release: Float = 0
    private var attack: Float = 0
    /// What the song sounds like before its gains; see `EndingListener`.
    let levels = LevelMeter()
    let spectrum = SceneSpectrum()
    private let ceiling = Float(pow(10.0, Loudness.ceiling / 20))

    // Optional diagnostic sink. Production taps only meter the untreated input.
    private let outputLevels: LevelMeter?

    init(initial: SIMD16<Float> = .zero, outputLevels: LevelMeter? = nil) {
        self.outputLevels = outputLevels
        slots.initialize(repeating: initial, count: 3)
        middle.initialize(to: 1)
        gate.initialize(to: os_unfair_lock())
        bands.initialize(repeating: Band(), count: 11)
        lanes.initialize(repeating: Channel(), count: 8)
        reductions.initialize(repeating: 1, count: 4096)
        wetness.initialize(repeating: 1, count: 4096)
        for i in 0..<12 { phases.advanced(by: i).initialize(to: Self.peakKernel[i]) }
        _ = Equalizer.frequencies
    }

    static let peakKernel: [SIMD4<Float>] = {
        var phases = Array(repeating: SIMD4<Float>.zero, count: 12)
        // Same 4x Blackman-Harris interpolator as Android's Bs1770Meter.
        var sum = SIMD4<Float>.zero
        for i in 0..<48 {
            let t = (Double(i) - 23.5) * Double.pi / 4
            let w = 2 * Double.pi * Double(i) / 47
            let window = 0.35875 - 0.48829 * cos(w) + 0.14128 * cos(2 * w) - 0.01168 * cos(3 * w)
            let value = Float(window * sin(t) / t)
            phases[i / 4][i % 4] = value
            sum[i % 4] += value
        }
        for i in 0..<12 { phases[i] /= sum }
        return phases
    }()

    deinit {
        slots.deinitialize(count: 3)
        slots.deallocate()
        middle.deinitialize(count: 1)
        middle.deallocate()
        gate.deinitialize(count: 1)
        gate.deallocate()
        bands.deinitialize(count: 11)
        bands.deallocate()
        lanes.deinitialize(count: 8)
        lanes.deallocate()
        phases.deinitialize(count: 12)
        phases.deallocate()
        reductions.deinitialize(count: 4096)
        reductions.deallocate()
        wetness.deinitialize(count: 4096)
        wetness.deallocate()
    }

    func publish(_ values: SIMD16<Float>) {
        slots[Int(writer)] = values
        while true {
            let prior = OSAtomicAdd32Barrier(0, middle)
            if OSAtomicCompareAndSwap32Barrier(prior, writer | 4, middle) {
                writer = prior & 3
                return
            }
        }
    }

    private static func context(_ tap: MTAudioProcessingTap) -> Unmanaged<AudioEffectsTap> {
        Unmanaged<AudioEffectsTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
    }

    func makeProcessor() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: 0, clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: { _, info, storage in
                storage.pointee = Unmanaged<AudioEffectsTap>.fromOpaque(info!).retain().toOpaque()
            },
            finalize: { tap in AudioEffectsTap.context(tap).release() },
            prepare: { tap, _, format in
                AudioEffectsTap.context(tap).takeUnretainedValue().prepare(format.pointee)
            },
            unprepare: { tap in AudioEffectsTap.context(tap).takeUnretainedValue().unprepare() },
            process: { tap, requested, _, buffers, count, flags in
                count.pointee = 0
                var range = CMTimeRange.invalid
                guard MTAudioProcessingTapGetSourceAudio(tap, requested, buffers, flags, &range, count) == noErr,
                      count.pointee > 0 else { return }
                let state = AudioEffectsTap.context(tap).takeUnretainedValue()
                state.process(buffers, frames: count.pointee, time: range.start.seconds,
                              starts: flags.pointee & kMTAudioProcessingTapFlag_StartOfStream != 0)
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(nil, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr
        else { return nil }
        return tap
    }

    private func clearHistory() {
        for i in 0..<8 { lanes[i] = Channel() }
        envelope = 1
        levels.clear()
        outputLevels?.clear()
    }

    private func reset() {
        firstBuffer = true
        shelfEnabled = false
        channels = 0
        clearHistory()
        for i in 0..<11 { bands[i] = Band() }
        level = SIMD4(1, 1, 0, 0)
        end = level
        target = .zero
        position = 0
    }

    /// The samples are unmapped as soon as this returns, so it waits for the buffer being rendered. Later ones see
    /// no channels and are left alone.
    func unprepare() {
        os_unfair_lock_lock(gate)
        reset()
        os_unfair_lock_unlock(gate)
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        os_unfair_lock_lock(gate)
        defer { os_unfair_lock_unlock(gate) }
        reset()
        let flags = format.mFormatFlags
        planar = flags & kAudioFormatFlagIsNonInterleaved != 0
        guard format.mFormatID == kAudioFormatLinearPCM,
              flags & kAudioFormatFlagIsFloat != 0, flags & kAudioFormatFlagIsBigEndian == 0,
              format.mBitsPerChannel == 32, (1...8).contains(format.mChannelsPerFrame),
              format.mBytesPerFrame == (planar ? 4 : 4 * format.mChannelsPerFrame),
              (8000...384000).contains(format.mSampleRate) else { return }
        rate = format.mSampleRate
        channels = Int(format.mChannelsPerFrame)
        ramp = Int((rate * Loudness.rampSeconds).rounded())
        position = ramp
        release = Float(1 - exp(-1 / (rate * 0.1)))
        attack = Float(1 / (rate * 0.005))
    }

    private func receive() {
        let pending = OSAtomicAdd32Barrier(0, middle)
        if pending & 4 != 0 && OSAtomicCompareAndSwap32Barrier(pending, reader, middle) {
            reader = pending & 3
        }
        let next = slots[Int(reader)]
        guard firstBuffer || next != target else { return }
        shelfEnabled = next[13] != 0 || target[13] != 0
        target = next
        // Protect the first transient immediately. Only fade the limiter out on bypass.
        if next[12] == 1 { level[2] = 1 }
        start = level
        end = SIMD4(powf(10, next[11] / 20), powf(10, next[10] / 20), next[12], 0)
        for i in 0..<11 {
            bands[i].from = bands[i].current
            if i == 10 {
                bands[i].to = Equalizer.coefficients(filter: .low, hz: Int(MixConstants.bassSwapFreqHz),
                                                     db: Double(next[13]), rate: rate, shelfQ: MixConstants.bassSwapQ)
            } else {
                bands[i].to = Equalizer.coefficients(band: i, db: Double(next[i]), rate: rate)
            }
        }
        if firstBuffer {
            firstBuffer = false
            level = end
            for i in 0..<11 { bands[i].current = bands[i].to }
            position = ramp
        } else {
            position = 0
        }
    }

    private func advance() {
        guard position < ramp else { return }
        position += 1
        let t = Float(position) / Float(ramp)
        level = position == ramp ? end : start + (end - start) * t
        for i in 0..<11 {
            let b = bands[i]
            bands[i].current = position == ramp ? b.to : b.from + (b.to - b.from) * t
        }
    }

    private func measure(_ meter: LevelMeter, frames: Int, time: Double) {
        guard time.isFinite else { return }
        guard meter.hasRoom else { meter.clear(); return }
        for frame in 0..<frames {
            var energy: Float = 0
            for c in 0..<channels {
                let lane = lanes.advanced(by: c)
                let sample = lane.pointee.samples![frame * lane.pointee.stride]
                energy += sample * sample
            }
            meter.add(energy: Double(energy) / Double(channels), time: time + Double(frame + 1) / rate, rate: rate)
        }
    }

    /// `time` is the media time of the first frame. A buffer that meets `prepare` passes untouched.
    func process(_ buffers: UnsafeMutablePointer<AudioBufferList>, frames: Int, time: Double = 0, starts: Bool = false) {
        guard os_unfair_lock_trylock(gate) else { return }
        defer { os_unfair_lock_unlock(gate) }
        if starts { clearHistory() }
        guard channels > 0, frames > 0 else { return }
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard list.count == (planar ? channels : 1) else { return }
        let stride = planar ? 1 : channels
        for c in 0..<channels {
            let buffer = list[planar ? c : 0]
            guard Int(buffer.mNumberChannels) == stride, frames <= Int(buffer.mDataByteSize) / 4 / stride,
                  let base = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            lanes[c].samples = base.advanced(by: planar ? 0 : c)
            lanes[c].stride = stride
        }
        measure(levels, frames: frames, time: time)
        receive()
        if !passThrough(frames: frames) {
            var offset = 0
            while offset < frames {
                let count = min(4096, frames - offset)
                render(offset: offset, count: count)
                offset += count
            }
        }
        if let outputLevels { measure(outputLevels, frames: frames, time: time) }
        if target[14] != 0 {
            spectrum.capture(frames: frames, time: time, rate: rate) { frame in
                var sum: Float = 0
                for c in 0..<channels { sum += lanes[c].samples![frame * stride] }
                return sum / Float(channels)
            }
        }
        for c in 0..<channels {
            lanes[c].samples = nil
            if shelfEnabled && target[13] == 0 && position >= ramp {
                lanes[c].z1[10] = 0
                lanes[c].z2[10] = 0
            }
        }
        if target[13] == 0 && position >= ramp { shelfEnabled = false }
    }

    /// Transitions keep a tap on every song even without effects. Once the curve is flat, the limiter is out and the
    /// filters have decayed, rendering would return the same samples, so leave the buffer alone.
    private func passThrough(frames: Int) -> Bool {
        guard position >= ramp, frames >= 12, !shelfEnabled, level == SIMD4(1, 1, 0, 0) else { return false }
        for i in 0..<14 where target[i] != 0 { return false }
        for c in 0..<channels {
            for i in 0..<10 where abs(lanes[c].z1[i]) > 1e-6 || abs(lanes[c].z2[i]) > 1e-6 { return false }
        }
        for c in 0..<channels {
            lanes[c].z1 = .zero
            lanes[c].z2 = .zero
            // The limiter looks at the last samples when it returns.
            for i in 0..<12 { lanes[c].history[i] = lanes[c].samples![(frames - 1 - i) * lanes[c].stride] }
        }
        envelope = 1
        return true
    }

    private func render(offset: Int, count: Int) {
        let bandCount = shelfEnabled ? 11 : 10
        for frame in 0..<count {
            advance()
            var peak: Float = 0
            for c in 0..<channels {
                let lane = lanes.advanced(by: c)
                let sample = lane.pointee.samples!.advanced(by: (offset + frame) * lane.pointee.stride)
                var x = sample.pointee * level[0] * level[1]
                for i in 0..<bandCount {
                    let b = bands[i].current
                    let y = b[0] * x + lane.pointee.z1[i]
                    lane.pointee.z1[i] = b[1] * x - b[3] * y + lane.pointee.z2[i]
                    lane.pointee.z2[i] = b[2] * x - b[4] * y
                    x = y
                }
                sample.pointee = x
                var history = lane.pointee.history
                var interpolated = SIMD4<Float>.zero
                for i in 0..<12 {
                    let prior = history[i]
                    history[i] = x
                    interpolated += phases[i] * x
                    x = prior
                }
                lane.pointee.history = history
                peak = max(peak, abs(sample.pointee))
                for phase in 0..<4 { peak = max(peak, abs(interpolated[phase])) }
            }
            // Soft knee over the last 5% of headroom, linked across channels.
            let knee = ceiling * 0.05
            let threshold = ceiling - knee
            var required: Float = 1
            if peak > threshold {
                required = (threshold + knee * tanhf((peak - threshold) / knee)) / peak
            }
            wetness[frame] = level[2]
            reductions[frame] = required
            // Cover the FIR's group delay and both sides of an intersample peak.
            if required < 1 {
                var prior = max(0, frame - 11)
                while prior < frame {
                    reductions[prior] = min(reductions[prior], required)
                    prior += 1
                }
            }
        }

        // Look ahead within this buffer only, so a tap never delays or drops the tail.
        var future: Float = 1
        var i = count
        while i > 0 {
            i -= 1
            future = min(reductions[i], future + attack)
            reductions[i] = future
        }
        for frame in 0..<count {
            let goal = reductions[frame]
            envelope = min(goal, envelope + (goal - envelope) * release)
            let gain = 1 + (envelope - 1) * wetness[frame]
            for c in 0..<channels {
                let lane = lanes[c]
                lane.samples![(offset + frame) * lane.stride] *= gain
            }
        }
    }
}
