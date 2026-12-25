import AVFoundation
import UIKit

/// MediaPlayer needs a file, and a locked device can't run Big Picture's MTKView.
/// Sample its two blurred texture levels on a small CPU grid, then composite the
/// original cover at full resolution. Only the background moves.
struct LockScreenAmbient {
    /// Why an encode stopped. Holds only codes and timings: it is written to the shareable log.
    struct Failure: Error {
        let summary: String
    }

    private typealias Point = SIMD2<Double>
    private typealias RGB = SIMD3<Double>
    private let detail: [UInt8]
    private let blur: [UInt8]
    private let gain: Double
    private let cover: CGImage
    private static let width = 900, height = 1200, fps = 15, seconds = 8
    /// Frames drawn but not yet encoded, about 4.3 MB each.
    private static let maxBuffers = 12

    init(cover: CGImage) throws {
        guard let detail = AmbientCover.sample(cover, size: 16),
              let blur = AmbientCover.sample(cover, size: 8) else { throw MotionFailure.invalid }
        self.cover = cover
        self.detail = detail
        self.blur = blur
        gain = 0.96 * (1 - Ambient.scrim(Ambient.meanLuma(detail)))
    }

    // CPU equivalent of AmbientShader.metal's smooth noise and rotating artwork taps.
    private func noise(_ p: Point) -> Double {
        let x = floor(p.x), y = floor(p.y)
        func hash(_ a: Double, _ b: Double) -> Double {
            let n = sin(a * 127.1 + b * 311.7) * 43758.5453
            return n - floor(n)
        }
        let u = smooth(p.x - x), v = smooth(p.y - y)
        let top = hash(x, y) * (1 - u) + hash(x + 1, y) * u
        let bottom = hash(x, y + 1) * (1 - u) + hash(x + 1, y + 1) * u
        return top * (1 - v) + bottom * v
    }

    private func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    private func fbm(_ p: Point) -> Double {
        noise(p) * 0.65 + noise(p * 2.03 + Point(repeating: 17.1)) * 0.35
    }

    private func sample(_ pixels: [UInt8], size: Int, point: Point, angle: Double, scale: Double) -> RGB {
        let s = sin(angle), c = cos(angle)
        let rotated = Point(c * point.x - s * point.y, s * point.x + c * point.y)
        let uv = rotated * (Double(size) / scale) + Point(repeating: Double(size - 1) / 2)
        let x = Int(floor(uv.x)), y = Int(floor(uv.y))
        func pixel(_ col: Int, _ row: Int) -> RGB {
            let offset = (min(size - 1, max(0, row)) * size + min(size - 1, max(0, col))) * 4
            return RGB(Double(pixels[offset]), Double(pixels[offset + 1]), Double(pixels[offset + 2]))
        }
        let u = smooth(uv.x - Double(x)), v = smooth(uv.y - Double(y))
        let top = pixel(x, y) * (1 - u) + pixel(x + 1, y) * u
        let bottom = pixel(x, y + 1) * (1 - u) + pixel(x + 1, y + 1) * u
        return top * (1 - v) + bottom * v
    }

    private func background(_ t: Double) throws -> CGImage {
        let width = 60, height = 80
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { throw MotionFailure.invalid }
        for y in 0..<height {
            for x in 0..<width {
                let p = Point(Double(x) + 0.5 - Double(width) / 2,
                              Double(y) + 0.5 - Double(height) / 2) / (Double(height) / 2)
                let a = fbm(p * 1.3 + Point(repeating: t * 0.11))
                let b = fbm(p * 1.3 + Point(5.2, 1.3) - Point(repeating: t * 0.09))
                var q = p + Point(a - 0.5, b - 0.5) * 0.62
                let c = fbm(q * 2.1 + Point(repeating: 3.7 - t * 0.07))
                let d = fbm(q * 2.1 + Point(repeating: 9.1 + t * 0.08))
                q += Point(c - 0.5, d - 0.5) * 0.372
                let first = sample(detail, size: 16, point: q, angle: t * 0.07, scale: 3.2)
                let second = sample(blur, size: 8, point: q, angle: 1.7 - t * 0.05, scale: 4.4)
                let rgb = Ambient.grade((first + second) / 510) * (gain * 255)
                let i = (y * width + x) * 4
                data[i] = UInt8(rgb.x)
                data[i + 1] = UInt8(rgb.y)
                data[i + 2] = UInt8(rgb.z)
                data[i + 3] = 255
            }
        }
        guard let image = context.makeImage() else { throw MotionFailure.invalid }
        return image
    }

    private func foreground() throws -> CGImage {
        let side: CGFloat = 592
        guard let context = CGContext(data: nil, width: Self.width, height: Self.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MotionFailure.invalid }
        // Preserve the album framing in the original 720 x 960 design space.
        context.scaleBy(x: CGFloat(Self.width) / 720, y: CGFloat(Self.height) / 960)
        let rect = CGRect(x: 64, y: 184, width: side, height: side)
        let path = CGPath(roundedRect: rect, cornerWidth: 36, cornerHeight: 36, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 32)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        context.addPath(path)
        context.clip()
        let scale = side / CGFloat(min(cover.width, cover.height))
        let w = CGFloat(cover.width) * scale, h = CGFloat(cover.height) * scale
        context.interpolationQuality = .high
        context.draw(cover, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
        guard let image = context.makeImage() else { throw MotionFailure.invalid }
        return image
    }

    /// Deliver frame zero without waiting for the entire H.264 loop to encode.
    func preview() throws -> CGImage {
        guard let context = CGContext(data: nil, width: Self.width, height: Self.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MotionFailure.invalid }
        let bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        context.interpolationQuality = .medium
        context.draw(try background(0), in: bounds)
        context.draw(try foreground(), in: bounds)
        guard let image = context.makeImage() else { throw MotionFailure.invalid }
        return image
    }

    private func draw(_ buffer: CVPixelBuffer, from: CGImage, to: CGImage, mix: CGFloat, front: CGImage) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw MotionFailure.invalid }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: address, width: Self.width, height: Self.height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags) else { throw MotionFailure.invalid }
        let bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        context.interpolationQuality = .medium
        context.draw(from, in: bounds)
        context.setAlpha(mix)
        context.draw(to, in: bounds)
        context.setAlpha(1)
        context.draw(front, in: bounds)
    }

    /// Returns the timings of the finished encode, for diagnostics.
    func write(to url: URL) async throws -> String {
        let started = ContinuousClock.now
        var written = 0
        var longestWait = Duration.zero
        var waited = Duration.zero, drawn = Duration.zero, setup = Duration.zero
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000]
        ])
        // On a saturated system the default mode kept the input unready past the stall timeout.
        // Readiness no longer limits the queue in this mode: maxBuffers does.
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width, kCVPixelBufferHeightKey as String: Self.height
        ])
        func summary(_ stage: String) -> String {
            var text = "stage=\(stage) frames=\(written) elapsed=\(started.duration(to: .now)) "
                + "setup=\(setup) drawing=\(drawn) waiting=\(waited) longestWait=\(longestWait) writer=\(writer.status.rawValue) "
                + "thermal=\(ProcessInfo.processInfo.thermalState.rawValue)"
            if let error = writer.error as NSError? {
                text += " error=\(error.domain) \(error.code)"
                if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                    text += " cause=\(cause.domain) \(cause.code)"
                }
            }
            return text
        }
        guard writer.canAdd(input) else { throw Failure(summary: summary("input")) }
        writer.add(input)
        guard writer.startWriting() else { throw Failure(summary: summary("start")) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw Failure(summary: summary("pool")) }
        setup = started.duration(to: .now)
        let front = try foreground()
        let count = Self.fps * Self.seconds
        let step = 5
        let limit = [kCVPixelBufferPoolAllocationThresholdKey as String: Self.maxBuffers] as CFDictionary
        var next = try background(0)
        var previous = next
        for frame in 0..<count {
            try Task.checkCancellation()
            let preparing = ContinuousClock.now
            if frame % step == 0 {
                previous = next
                let angle = 2 * Double.pi * Double(frame + step) / Double(count)
                next = try background((1 - cos(angle)) * Ambient.motionSpeed * 0.7 * Double(Self.seconds) / (2 * .pi))
            }
            // Only time out a stalled encoder. Progress on earlier frames must
            // not consume the timeout for the next buffer on a busy device.
            let waiting = ContinuousClock.now
            drawn += preparing.duration(to: waiting)
            let deadline = waiting.advanced(by: .seconds(15))
            var pixelBuffer: CVPixelBuffer?
            while true {
                try Task.checkCancellation()
                if input.isReadyForMoreMediaData {
                    // Fails once every allowed buffer is still held by the encoder.
                    let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limit, &pixelBuffer)
                    if result == kCVReturnSuccess { break }
                    guard result == kCVReturnWouldExceedAllocationThreshold else {
                        throw Failure(summary: summary("buffer"))
                    }
                }
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    let wait = waiting.duration(to: .now)
                    waited += wait
                    longestWait = max(longestWait, wait)
                    throw Failure(summary: summary(writer.status == .writing ? "stalled" : "writer"))
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            let ready = ContinuousClock.now
            waited += waiting.duration(to: ready)
            longestWait = max(longestWait, waiting.duration(to: ready))
            guard let buffer = pixelBuffer else { throw Failure(summary: summary("buffer")) }
            try autoreleasepool {
                do {
                    try draw(buffer, from: previous, to: next, mix: CGFloat(frame % step) / CGFloat(step), front: front)
                } catch {
                    throw Failure(summary: summary("draw"))
                }
                let time = CMTime(value: Int64(frame), timescale: Int32(Self.fps))
                guard adaptor.append(buffer, withPresentationTime: time) else { throw Failure(summary: summary("append")) }
                written += 1
            }
            drawn += ready.duration(to: .now)
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure(summary: summary("finish")) }
        return summary("done")
    }
}
