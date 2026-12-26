import Accelerate
import Darwin
import Foundation

/// Single producer (audio tap), single consumer (scene clock). The producer
/// only copies mono PCM into preallocated storage. The FFT runs on the reader.
final class SceneSpectrum {
    private static let count = 2048
    private static let slots = 64
    private let audio = UnsafeMutablePointer<Float>.allocate(capacity: count * slots)
    private let times = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    private let rates = UnsafeMutablePointer<Double>.allocate(capacity: slots)
    private let written = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private let read = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
    private var offset = 0
    private var nextTime = -1.0
    private var last: (time: Double, sample: WordPulse)?
    private var cursor = -1.0
    private let fft = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    private let real = UnsafeMutablePointer<Float>.allocate(capacity: count / 2)
    private let imag = UnsafeMutablePointer<Float>.allocate(capacity: count / 2)
    private let hann = (0..<2048).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 2047)) }

    init() {
        written.initialize(to: 0)
        read.initialize(to: 0)
    }

    deinit {
        if let fft { vDSP_destroy_fftsetup(fft) }
        audio.deallocate()
        times.deallocate()
        rates.deallocate()
        real.deallocate()
        imag.deallocate()
        written.deallocate()
        read.deallocate()
    }

    func capture(frames: Int, time: Double, rate: Double, mono: (Int) -> Float) {
        guard time.isFinite, rate > 0 else { return }
        if abs(time - nextTime) > 0.005 { offset = 0 }
        nextTime = time + Double(frames) / rate
        var index = 0
        while index < frames {
            let at = OSAtomicAdd32Barrier(0, written)
            guard at &- OSAtomicAdd32Barrier(0, read) < Int32(Self.slots) else { offset = 0; return }
            let slot = Int(at) & (Self.slots - 1)
            let take = min(frames - index, Self.count - offset)
            let dest = audio.advanced(by: slot * Self.count + offset)
            for i in 0..<take { dest[i] = mono(index + i) }
            offset += take
            index += take
            if offset == Self.count {
                times[slot] = time + Double(index) / rate
                rates[slot] = rate
                OSAtomicIncrement32Barrier(written)
                offset = 0
            }
        }
    }

    func sample(at position: Double) -> WordPulse {
        guard position.isFinite, let fft else { return .zero }
        let rewound = position < cursor - 0.05
        if rewound || position > cursor + 0.5 { last = nil }
        cursor = position
        let end = OSAtomicAdd32Barrier(0, written)
        let start = OSAtomicAdd32Barrier(0, read)
        var at = start
        // Already decoded samples from before a backward seek can otherwise
        // block the new timeline. Keep any new run already copied by the tap.
        if rewound {
            var previous = Double.infinity
            var next = start
            while next != end {
                let time = times[Int(next) & (Self.slots - 1)]
                if time < previous { at = next }
                previous = time
                next &+= 1
            }
            if at == start && start != end && times[Int(start) & (Self.slots - 1)] > position + 0.18 {
                at = end
            }
        }
        var selected: Int?
        while at != end {
            let slot = Int(at) & (Self.slots - 1)
            if times[slot] > position && times[slot] - position < 2.5 { break }
            if abs(position - times[slot]) < 0.18 { selected = slot }
            at &+= 1
        }
        if let slot = selected {
            let window = audio.advanced(by: slot * Self.count)
            for i in 0..<1024 {
                real[i] = window[2 * i] * hann[2 * i]
                imag[i] = window[2 * i + 1] * hann[2 * i + 1]
            }
            var split = DSPSplitComplex(realp: real, imagp: imag)
            vDSP_fft_zrip(fft, &split, 1, 11, FFTDirection(kFFTDirection_Forward))
            var bands = SIMD3<Float>.zero
            for bin in 1..<1024 {
                let hz = Double(bin) * rates[slot] / 2048
                let magnitude = hypotf(real[bin], imag[bin]) / 4096
                if magnitude.isFinite { bands[hz < 250 ? 0 : hz < 2500 ? 1 : 2] += magnitude }
            }
            last = (times[slot], WordPulse(bass: min(1, 5 * bands.x), mid: min(1, 3 * bands.y), high: min(1, 2 * bands.z)))
        }
        if start != at { OSAtomicAdd32Barrier(at &- start, read) }
        guard let last, abs(position - last.time) < 0.18 else { return .zero }
        return last.sample
    }
}
