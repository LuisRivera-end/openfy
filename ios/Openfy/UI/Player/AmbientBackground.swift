import MetalKit
import SwiftUI

/// A passive background. The artwork task and GPU clock are independent of playback progress.
struct AmbientBackground: View {
    let artwork: String?
    let isPlaying: Bool
    var lyrics: Bool = false

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("openfy.ambientMotion") private var motionEnabled = true
    @State private var cover: AmbientCover?
    @State private var loadedSource: String?

    #if os(macOS)
    /// Compiling waits for the system's shader service. Doing it at launch leaves the picture ready for the first player.
    static func prepare() { AmbientCanvas.prepare() }
    #endif

    private var palette: [String] {
        [colors.seed, colors.rawHex["accent"] ?? colors.seed, colors.rawHex["artworkFallback"] ?? colors.seed]
    }

    var body: some View {
        AmbientSurface(
            cover: cover,
            playing: isPlaying && motionEnabled && !reduceMotion,
            active: scenePhase == .active,
            lyrics: lyrics
        )
        .background(colors.scrim)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: [artwork ?? "", scenePhase == .active ? "active" : "inactive"] + palette) {
            guard scenePhase == .active else {
                if loadedSource != artwork { cover = nil }
                return
            }
            let pixels = await AmbientCover.load(artwork)
            guard !Task.isCancelled else { return }
            let resolved = pixels ?? Ambient.paletteTexture(palette)
            if resolved != cover?.pixels { cover = AmbientCover(pixels: resolved) }
            loadedSource = artwork
        }
    }
}

final class AmbientCover: Sendable {
    let pixels: [UInt8]
    let scrim: Double
    let fallbackRGB: SIMD3<Double>

    init(pixels: [UInt8]) {
        self.pixels = pixels
        scrim = Ambient.scrim(Ambient.meanLuma(pixels))
        var total = SIMD3<Double>.zero
        for i in stride(from: 0, to: pixels.count, by: 4) {
            total += SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
        }
        fallbackRGB = Ambient.grade(total / (Double(pixels.count / 4) * 255)) * (1 - scrim)
    }

    static func load(_ source: String?) async -> [UInt8]? {
        guard let source, !source.isEmpty else { return nil }
        if let image = PlaybackCover(source)?.cached?.cgImage { return sample(image) }
        let cache = ArtworkImageCache.shared
        if source.hasPrefix("https://") || source.hasPrefix("http://") {
            guard let sized = ArtworkUrls.sized(source, px: 128) else { return nil }
            for key in [ArtworkUrls.large(source), sized, source] {
                if let image = cache.image(forKey: key)?.cgImage { return sample(image) }
            }
            for key in [sized, ArtworkUrls.fallback(sized)].compactMap({ $0 }) {
                guard !Task.isCancelled, let url = URL(string: key) else { return nil }
                guard let (data, response) = try? await URLSession.shared.data(from: url),
                      let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let image = PlatformImage(data: data), let cgImage = image.cgImage else { continue }
                cache.insert(image, forKey: key)
                return sample(cgImage)
            }
            return nil
        }

        let file: URL?
        if source.hasPrefix("file://") {
            file = URL(string: source)
        } else if source.hasPrefix("/") {
            file = URL(fileURLWithPath: source)
        } else {
            file = PlatformArtwork.root.appendingPathComponent(source)
        }
        guard let file else { return nil }
        let image = cache.image(forKey: "file:" + file.path) ?? PlatformImage(contentsOfFile: file.path)
        guard let cgImage = image?.cgImage else { return nil }
        return sample(cgImage)
    }

    static func sample(_ image: CGImage, size: Int = Ambient.textureSize) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8,
                    bytesPerRow: size * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return drawn ? pixels : nil
    }
}

private struct AmbientSurface: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = AmbientCanvas
    #else
    typealias UIViewType = AmbientCanvas
    #endif

    let cover: AmbientCover?
    let playing: Bool
    let active: Bool
    let lyrics: Bool

    func makePlatformView(context: Context) -> AmbientCanvas {
        #if os(macOS)
        AmbientCanvas.make()
        #else
        AmbientCanvas(frame: .zero, device: MTLCreateSystemDefaultDevice())
        #endif
    }

    func updatePlatformView(_ view: AmbientCanvas, context: Context) {
        view.update(cover: cover, animate: playing, active: active, lyrics: lyrics)
    }

    static func dismantlePlatformView(_ view: AmbientCanvas, coordinator: ()) {
        #if os(macOS)
        view.stop()
        #else
        view.isPaused = true
        #endif
    }
}

/// A single GPU queue orders mipmap uploads before the first render using each texture.
private final class AmbientCanvas: MTKView {
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var cover: AmbientCover?
    private var current: MTLTexture?
    private var previous: MTLTexture?
    private var previousScrim = 0.0
    private var phase = 0.0
    private var elapsed = 0.0
    private var lastFrame: CFTimeInterval?
    private var active = false
    private var lyrics = false

    override init(frame frameRect: CGRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        preferredFramesPerSecond = 30
        autoResizeDrawable = false
        #if os(macOS)
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        isOpaque = false
        #endif
        guard let device else { return }
        #if os(macOS)
        queue = device.makeCommandQueue()
        // Nothing shows until the first picture: the flat color behind it would jump to the blurred cover.
        alphaValue = 0
        waitForPipeline()
        #else
        pipeline = Self.makePipeline(device, format: colorPixelFormat)
        queue = device.makeCommandQueue()
        #endif
    }

    private nonisolated static func makePipeline(_ device: MTLDevice, format: MTLPixelFormat) -> MTLRenderPipelineState? {
        guard let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "ambientVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "ambientFragment")
        descriptor.colorAttachments[0].pixelFormat = format
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }

    required init(coder: NSCoder) { fatalError("AmbientCanvas is created programmatically") }

    #if os(macOS)
    private var drawnBounds = CGSize.zero
    private var animate = false

    private struct Pipeline: @unchecked Sendable { let state: MTLRenderPipelineState? }

    /// One for every canvas, out of the main thread.
    private static let compiled = Task.detached(priority: .userInitiated) {
        Pipeline(state: MTLCreateSystemDefaultDevice().flatMap { AmbientCanvas.makePipeline($0, format: .bgra8Unorm) })
    }

    static func prepare() { _ = compiled }

    private func waitForPipeline() {
        colorPixelFormat = .bgra8Unorm
        Task { [weak self] in
            let ready = await Self.compiled.value
            guard let self else { return }
            self.pipeline = ready.state
            // Without a pipeline the flat color is all there is.
            if ready.state == nil { self.alphaValue = 1 }
            guard self.active else { return }
            self.update(cover: self.cover, animate: self.animate, active: true, lyrics: self.lyrics)
            if self.isPaused { self.setNeedsDisplay() }
        }
    }

    /// One step for each picture drawn. An animation of the layer runs on its own clock: it showed the whole picture
    /// for one frame before starting, and it skipped ahead or stopped halfway while the window entered full screen.
    private func appear() {
        guard alphaValue < 1 else { return }
        if (window as? PlaybackWindow)?.isEntering != true {
            alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : min(1, alphaValue + 0.1)
        }
        guard isPaused, alphaValue < 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self, self.active, self.isPaused else { return }
            self.setNeedsDisplay()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); resizeCanvas() }
    private func setNeedsDisplay() { needsDisplay = true }

    /// The last canvas that closed. A window keeps the drawables of every canvas it has shown until it closes, and
    /// each new canvas compiles its pipeline on the main thread, so opening the player again reuses this one.
    private static var idle: AmbientCanvas?

    static func make() -> AmbientCanvas {
        defer { idle = nil }
        if let idle, idle.superview == nil { return idle }
        return AmbientCanvas(frame: .zero, device: MTLCreateSystemDefaultDevice())
    }

    func stop() {
        active = false
        isPaused = true
        enableSetNeedsDisplay = true
        current = nil
        previous = nil
        cover = nil
        lastFrame = nil
        phase = 0
        elapsed = 0
        previousScrim = 0
        // The layer still holds the last frame. Nothing shows until the next one.
        alphaValue = 0
        Self.idle = self
    }
    #else
    override func layoutSubviews() { super.layoutSubviews(); resizeCanvas() }
    #endif

    private func resizeCanvas() {
        #if os(macOS)
        // Each size change leaves the previous drawables in the window until it closes, and full screen changes it
        // twice. The image is blurry, so one size stretched by the layer looks the same.
        let target = CGSize(width: 960, height: 600)
        if isPaused && active && drawnBounds != bounds.size { setNeedsDisplay() }
        #else
        // One pixel per point keeps soft edges without paying the full Retina cost.
        let target = CGSize(width: max(1, bounds.width.rounded()),
                            height: max(1, bounds.height.rounded()))
        #endif
        if drawableSize != target {
            drawableSize = target
            if isPaused && active { setNeedsDisplay() }
        }
    }

    func update(cover next: AmbientCover?, animate: Bool, active: Bool, lyrics: Bool) {
        let resumed = active && !self.active
        let changed = next !== cover || resumed || self.lyrics != lyrics
        self.active = active
        self.lyrics = lyrics
        #if os(macOS)
        self.animate = animate
        #endif
        // Background command buffers can be rejected by Metal. Never mark a
        // texture as uploaded until the scene can submit work again.
        guard active else {
            isPaused = true
            enableSetNeedsDisplay = true
            previous = nil
            lastFrame = nil
            return
        }
        if next == nil {
            current = nil
            previous = nil
            cover = nil
        } else if let next, next !== cover || resumed || current == nil {
            previous = animate && !resumed ? current : nil
            previousScrim = cover?.scrim ?? next.scrim
            cover = next
            current = makeTexture(next.pixels)
            elapsed = 0
            let rgb = next.fallbackRGB
            #if os(macOS)
            clearColor = MTLClearColor(red: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1)
            layer?.backgroundColor = NSColor(red: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1).cgColor
            #else
            backgroundColor = UIColor(red: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
            #endif
        }
        let pause = !animate || current == nil || pipeline == nil
        let pauseChanged = pause != isPaused
        if !animate { previous = nil }
        if pauseChanged {
            lastFrame = nil
            isPaused = pause
            enableSetNeedsDisplay = pause
        }
        if (changed || pauseChanged) && active && pause { setNeedsDisplay() }
    }

    private func makeTexture(_ pixels: [UInt8]) -> MTLTexture? {
        let size = Ambient.textureSize
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true
        )
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device?.makeTexture(descriptor: descriptor),
              let command = queue?.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else { return nil }
        #if os(macOS)
        let copied = pixels.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                            withBytes: base, bytesPerRow: size * 4)
            return true
        }
        guard copied else { return nil }
        #else
        pixels.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: size * 4)
        }
        #endif
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        command.commit()
        return texture
    }

    override func draw(_ rect: CGRect) {
        guard active, let current, let pipeline, let command = queue?.makeCommandBuffer(),
              let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let now = CACurrentMediaTime()
        if !isPaused {
            let dt = min(0.1, max(0, now - (lastFrame ?? now)))
            elapsed += dt
            phase += dt * Ambient.motionSpeed * 0.7
            lastFrame = now
        }
        let fade = previous == nil ? 1 : Ambient.fade(elapsed)
        let scrim = previousScrim + ((cover?.scrim ?? previousScrim) - previousScrim) * fade
        #if os(macOS)
        drawnBounds = bounds.size
        #endif
        var look = SIMD4<Float>(Float(bounds.width / max(1, bounds.height)),
                                Float(phase), Float(fade), Float(scrim))
        var grading = SIMD4<Float>(Float(Ambient.lumaFloor), Float(Ambient.lumaCeiling),
                                   Float(Ambient.saturation), lyrics ? Float(Ambient.lyricsScrim) : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(previous ?? current, index: 0)
        encoder.setFragmentTexture(current, index: 1)
        encoder.setFragmentBytes(&look, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&grading, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
        #if os(macOS)
        appear()
        #endif
        if fade >= 1 { previous = nil }
    }
}
