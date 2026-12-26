import CoreGraphics
import Foundation
import MetalKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Palette & Cover Tint (twin of app/lib/scenes-palette.ts and BigPictureScenes.kt)

struct SceneRgb: Equatable, Hashable, Sendable {
    let r: Float
    let g: Float
    let b: Float

    func color(alpha: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double(min(1, max(0, r))),
            green: Double(min(1, max(0, g))),
            blue: Double(min(1, max(0, b))),
            opacity: min(1, max(0, alpha))
        )
    }
}

struct ScenesPalette: Equatable, Hashable, Sendable {
    let tint: SceneRgb
    let accent: SceneRgb
    let vignette: SceneRgb
}

struct WordPulse: Equatable, Sendable {
    let bass: Float
    let mid: Float
    let high: Float

    static let zero = WordPulse(bass: 0, mid: 0, high: 0)
}

enum ScenesPaletteEngine {
    private struct VideoSceneColors {
        let accent: SceneRgb
        let vignette: SceneRgb
    }

    private static let videoColors: [SceneName: VideoSceneColors] = [
        .aurora: VideoSceneColors(accent: parseHex("#c8fa7a")!, vignette: parseHex("#38ae80")!),
        .relief: VideoSceneColors(accent: parseHex("#f6a9ed")!, vignette: parseHex("#e026d6")!),
        .contours: VideoSceneColors(accent: parseHex("#89edf7")!, vignette: parseHex("#454548")!),
    ]

    static let boxInkRgb = parseHex("#09080e")!
    private static let boxInkLuminance = relativeLuminance(boxInkRgb)

    static func parseHex(_ value: String) -> SceneRgb? {
        var clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, clean.allSatisfy(\.isHexDigit),
              let rgb = UInt32(clean, radix: 16) else { return nil }
        return SceneRgb(
            r: Float((rgb >> 16) & 0xFF) / 255.0,
            g: Float((rgb >> 8) & 0xFF) / 255.0,
            b: Float(rgb & 0xFF) / 255.0
        )
    }

    private static func srgbChannelToLinear(_ srgb: Double) -> Double {
        srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
    }

    /// OKLCH chroma is the length of the OKLab a/b vector, measured before grading or lifting.
    static func oklchChroma(_ rgb: SceneRgb) -> Double {
        let r = srgbChannelToLinear(Double(rgb.r))
        let g = srgbChannelToLinear(Double(rgb.g))
        let b = srgbChannelToLinear(Double(rgb.b))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
        let bLab = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
        return hypot(a, bLab)
    }

    static func relativeLuminance(_ rgb: SceneRgb) -> Double {
        Ambient.luma(SIMD3(
            srgbChannelToLinear(Double(rgb.r)),
            srgbChannelToLinear(Double(rgb.g)),
            srgbChannelToLinear(Double(rgb.b))
        ))
    }

    static func contrastRatio(_ a: SceneRgb, _ b: SceneRgb) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func resolve(scene: SceneName, cover: SceneRgb?) -> ScenesPalette {
        let video = videoColors[scene]!
        let tint = cover ?? video.vignette
        let vignette: SceneRgb
        if let cover {
            let graded = Ambient.grade(SIMD3(Double(cover.r), Double(cover.g), Double(cover.b)))
            vignette = SceneRgb(r: Float(graded.x), g: Float(graded.y), b: Float(graded.z))
        } else {
            vignette = tint
        }

        #if os(macOS)
        var accent = (cover.map { oklchChroma($0) } ?? 0) >= 0.08 ? vignette : video.accent
        #else
        var accent = (cover != nil && oklchChroma(cover!) >= 0.08) ? vignette : video.accent
        #endif
        // Lift until bright enough to read over the scene and back dark box ink with > 13:1 contrast (>= 7:1 required).
        var guardCount = 0
        while (relativeLuminance(accent) + 0.05) / (boxInkLuminance + 0.05) < 13.0 && guardCount < 64 {
            guardCount += 1
            accent = SceneRgb(
                r: accent.r + (1.0 - accent.r) * 0.14,
                g: accent.g + (1.0 - accent.g) * 0.14,
                b: accent.b + (1.0 - accent.b) * 0.14
            )
        }
        return ScenesPalette(tint: tint, accent: accent, vignette: vignette)
    }

    /// Derives smooth bass/mid/high impulses from the current word onset in the kinetic contract.
    static func wordOnsetPulse(current: KineticWord?, positionSec: Double) -> WordPulse {
        guard let current else { return .zero }
        let age = max(0.0, positionSec - current.time)
        guard age <= 1.8 else { return .zero }
        let emphasis: Double
        switch current.style {
        case .plain: emphasis = 1.0
        case .accent: emphasis = 1.25
        case .icon: emphasis = 1.38
        case .box: emphasis = 1.45
        }
        let bass = Float(min(1.0, max(0.0, exp(-age * 4.6) * 0.56 * emphasis)))
        let mid = Float(min(1.0, max(0.0, exp(-age * 3.1) * 0.44 * emphasis)))
        let high = Float(min(1.0, max(0.0, exp(-age * 7.8) * 0.52 * emphasis)))
        return WordPulse(bass: bass, mid: mid, high: high)
    }

    /// Saturation-weighted 4096-bucket histogram keeping dark cover borders out of the tint.
    static func sampleTint(from cgImage: CGImage) -> SceneRgb? {
        let size = Ambient.textureSize
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: bytes.baseAddress,
                    width: size,
                    height: size,
                    bitsPerComponent: 8,
                    bytesPerRow: size * 4,
                    space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return nil }

        // Unpremultiply alpha before scoring.
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let a = Int(rgba[offset + 3])
            if a > 0 && a < 255 {
                rgba[offset] = UInt8(min(255, Int(rgba[offset]) * 255 / a))
                rgba[offset + 1] = UInt8(min(255, Int(rgba[offset + 1]) * 255 / a))
                rgba[offset + 2] = UInt8(min(255, Int(rgba[offset + 2]) * 255 / a))
            }
        }

        struct Bucket {
            var score = 0.0
            var count = 0
            var sumR: Int64 = 0
            var sumG: Int64 = 0
            var sumB: Int64 = 0
        }

        var buckets = [Bucket](repeating: Bucket(), count: 4096)
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let a = Int(rgba[offset + 3])
            guard a >= 128 else { continue }
            let r = Int(rgba[offset])
            let g = Int(rgba[offset + 1])
            let b = Int(rgba[offset + 2])
            if Ambient.luma(SIMD3(Double(r), Double(g), Double(b))) < 0.14 * 255.0 { continue }
            let saturation = Double(max(r, max(g, b)) - min(r, min(g, b))) / 255.0
            let key = (r >> 4) * 256 + (g >> 4) * 16 + (b >> 4)
            buckets[key].score += 1.0 + saturation * saturation * 14.0
            buckets[key].count += 1
            buckets[key].sumR += Int64(r)
            buckets[key].sumG += Int64(g)
            buckets[key].sumB += Int64(b)
        }

        var bestIndex = -1
        var bestScore = 0.0
        for index in 0..<4096 where buckets[index].count > 0 && buckets[index].score > bestScore {
            bestScore = buckets[index].score
            bestIndex = index
        }

        guard bestIndex >= 0 else {
            return AlbumTint.dominant(pixels: rgba, width: size, height: size, channels: 4).flatMap(parseHex)
        }

        let winner = buckets[bestIndex]
        let count = Double(winner.count)
        return SceneRgb(
            r: Float(Double(winner.sumR) / count / 255.0),
            g: Float(Double(winner.sumG) / count / 255.0),
            b: Float(Double(winner.sumB) / count / 255.0)
        )
    }
}

@MainActor
final class ScenesTintCache {
    static let shared = ScenesTintCache()

    private var entries: [String: SceneRgb] = [:]
    private var order: [String] = []
    private let capacity = 96

    private init() {}

    func cached(for source: String?) -> SceneRgb? {
        guard let source, !source.isEmpty else { return nil }
        return entries[source]
    }

    func load(source: String?) async -> SceneRgb? {
        guard let source, !source.isEmpty else { return nil }
        if let hit = entries[source] { return hit }

        guard let cgImage = await image(source: source) else { return nil }
        let tint = await Task.detached(priority: .utility) {
            ScenesPaletteEngine.sampleTint(from: cgImage)
        }.value
        guard !Task.isCancelled, let tint else { return nil }
        remember(tint, for: source)
        return tint
    }

    nonisolated func image(source: String) async -> CGImage? {
        let cache = ArtworkImageCache.shared
        let cgImage: CGImage?
        if source.hasPrefix("https://") || source.hasPrefix("http://") {
            let sized = ArtworkUrls.sized(source, px: 128) ?? source
            if let existing = cache.image(forKey: ArtworkUrls.large(source))?.cgImage
                ?? cache.image(forKey: sized)?.cgImage
                ?? cache.image(forKey: source)?.cgImage {
                cgImage = existing
            } else {
                var fetched: CGImage?
                for candidate in [sized, ArtworkUrls.fallback(sized)].compactMap({ $0 }) {
                    guard !Task.isCancelled, let url = URL(string: candidate) else { break }
                    if let (data, response) = try? await URLSession.shared.data(from: url),
                       let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                       let image = PlatformImage(data: data), let cg = image.cgImage {
                        cache.insert(image, forKey: candidate)
                        fetched = cg
                        break
                    }
                }
                cgImage = fetched
            }
        } else {
            let fileURL: URL?
            if source.hasPrefix("file://") {
                fileURL = URL(string: source)
            } else if source.hasPrefix("/") {
                fileURL = URL(fileURLWithPath: source)
            } else {
                fileURL = PlatformArtwork.root.appendingPathComponent(source)
            }
            if let fileURL {
                let image = cache.image(forKey: "file:\(fileURL.path)") ?? PlatformImage(contentsOfFile: fileURL.path)
                cgImage = image?.cgImage
            } else {
                cgImage = nil
            }
        }

        return Task.isCancelled ? nil : cgImage
    }

    private func remember(_ tint: SceneRgb, for key: String) {
        if entries[key] == nil {
            order.append(key)
            if order.count > capacity {
                let evicted = order.removeFirst()
                entries.removeValue(forKey: evicted)
            }
        }
        entries[key] = tint
    }
}

// MARK: - Nunito Black Typography Helper

enum ScenesTypography {
    static let postScriptName = "Nunito-Black"

    static func uiFont(size: CGFloat, choice: AppearancePreferences.FontChoice) -> PlatformFont {
        let clamped = max(1, size)
        if choice != .openfy {
            return AppearancePreferences.uiFont(choice, size: clamped, weight: .bold)
        }
        return PlatformFont(name: postScriptName, size: clamped)
            ?? PlatformFont.systemFont(ofSize: clamped, weight: .black)
    }
}

// MARK: - Shared Runtime State Between Shader and Kinetic Stack

struct ScenesScrimState: Equatable {
    var centerY: Float = 0.5
    var fullRight: Float = 0.56
    var wordRight: Float = 0.0
    var ceiling: Float = 0.36
}

/// Holds non-publishing high-frequency animation parameters sampled directly by the Metal canvas.
final class ScenesShaderRuntime {
    static let staticSceneTime: [SceneName: Float] = [
        .aurora: 11.4,
        .relief: 16.2,
        .contours: 29.8,
    ]

    var fromScene: Int = 0
    var toScene: Int = 0
    var mix: Float = 1.0
    var phase: Float = 11.4
    var fadeMs: Double = Double(KineticLyrics.sceneFadeMs)
    var hasScene = false

    var bass: Float = 0
    var mid: Float = 0
    var high: Float = 0

    var invalidatePausedCanvas: (() -> Void)?
    var scrimCenterY: Float = 0.5
    var scrimRightTarget: Float = 0
    var scrimRightSmoothed: Float = 0
    var scrimCeiling: Float = 0.36

    var vignette: SceneRgb = ScenesPaletteEngine.resolve(scene: .aurora, cover: nil).vignette
    var words: [KineticWord] = []
    var anchorPosition: Double = 0
    var anchorTimestamp: CFTimeInterval = 0
    var isPlayingLive: Bool = false

    func syncAnchor(position: Double, isPlaying: Bool) {
        anchorPosition = position
        anchorTimestamp = CACurrentMediaTime()
        isPlayingLive = isPlaying
    }

    func livePosition(now: CFTimeInterval = CACurrentMediaTime()) -> Double {
        guard isPlayingLive else { return anchorPosition }
        let elapsed = max(0, min(now - anchorTimestamp, 0.75))
        return anchorPosition + elapsed
    }

    func setScene(_ scene: SceneName, instant: Bool) {
        let next = SceneName.allCases.firstIndex(of: scene) ?? 0
        if instant || !hasScene {
            fromScene = next
            toScene = next
            fadeMs = Double(KineticLyrics.sceneFadeMs)
            mix = 1.0
            phase = Self.staticSceneTime[scene] ?? 11.4
            hasScene = true
        } else if toScene != next {
            if fadeMs >= Double(KineticLyrics.sceneFadeMs) / 2.0 {
                fromScene = toScene
            }
            toScene = next
            fadeMs = 0.0
            mix = 0.0
        }
    }
}

// MARK: - Background Layer (Metal single-pass shader with AmbientBackground fallback)

struct BigPictureScenesBackground: View {
    let artwork: String?
    let scene: SceneName
    let palette: ScenesPalette
    let hasWords: Bool
    let isPlaying: Bool
    let animating: Bool
    let trackId: String
    let runtime: ScenesShaderRuntime

    @Environment(\.openfyColors) private var colors
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            colors.scrim
            if ScenesMetalShader.isAvailable {
                ScenesMetalSurface(
                    scene: scene,
                    vignette: palette.vignette,
                    hasWords: hasWords,
                    animating: animating,
                    active: scenePhase == .active,
                    trackId: trackId,
                    runtime: runtime
                )
            } else {
                AmbientBackground(artwork: artwork, isPlaying: animating, lyrics: hasWords)
                RadialGradient(
                    colors: [palette.vignette.color(alpha: 0.30), .clear],
                    center: UnitPoint(x: 0.92, y: 0.42),
                    startRadius: 0,
                    endRadius: 420
                )
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ScenesMetalSurface: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = ScenesMetalCanvas
    #else
    typealias UIViewType = ScenesMetalCanvas
    #endif

    let scene: SceneName
    let vignette: SceneRgb
    let hasWords: Bool
    let animating: Bool
    let active: Bool
    let trackId: String
    let runtime: ScenesShaderRuntime

    func makePlatformView(context: Context) -> ScenesMetalCanvas {
        ScenesMetalCanvas(frame: .zero, device: MTLCreateSystemDefaultDevice())
    }

    func updatePlatformView(_ view: ScenesMetalCanvas, context: Context) {
        view.update(
            scene: scene,
            vignette: vignette,
            hasWords: hasWords,
            animating: animating,
            active: active,
            trackId: trackId,
            runtime: runtime
        )
    }

    static func dismantlePlatformView(_ view: ScenesMetalCanvas, coordinator: ()) {
        view.isPaused = true
        #if os(macOS)
        view.stop()
        #endif
    }
}

/// Uniform payload matching `ScenesUniforms` in MSL (4 x float4 = 64 bytes, 16-byte aligned).
private struct ScenesShaderUniforms {
    var params0: SIMD4<Float>
    var params1: SIMD4<Float>
    var params2: SIMD4<Float>
    var params3: SIMD4<Float>
}

enum ScenesMetalShader {
    private static let lock = NSLock()
    private static var cachedLibrary: MTLLibrary?
    private static var attemptedLibrary = false
    private static var cachedPipelines: [MTLPixelFormat: MTLRenderPipelineState] = [:]

    static var isAvailable: Bool {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return pipeline(for: device, pixelFormat: .bgra8Unorm) != nil
    }

    /// Compiles the embedded Metal library (exposed for CI unit verification).
    static func compileLibrary(device: MTLDevice) throws -> MTLLibrary {
        try device.makeLibrary(source: metalSource, options: nil)
    }

    static func pipeline(for device: MTLDevice, pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cachedPipelines[pixelFormat] {
            return existing
        }
        if !attemptedLibrary {
            attemptedLibrary = true
            cachedLibrary = try? compileLibrary(device: device)
        }
        guard let library = cachedLibrary,
              let vertex = library.makeFunction(name: "scenesVertex"),
              let fragment = library.makeFunction(name: "scenesFragment") else {
            return nil
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        guard let state = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        cachedPipelines[pixelFormat] = state
        return state
    }

    /// MSL port of `SCENES_FRAGMENT` (`app/lib/scenes-gl.ts` and `BigPictureScenes.kt`).
    /// `in.uv` is top-down: (0,0) top-left to (1,1) bottom-right.
    static let metalSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct ScenesVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    struct ScenesUniforms {
        float4 params0; // time, width, height, mix
        float4 params1; // bass, mid, high, sceneFrom
        float4 params2; // vignette.r, vignette.g, vignette.b, sceneTo
        float4 params3; // scrimCenter, scrimRight, scrimCeiling, unused
    };

    vertex ScenesVertexOut scenesVertex(uint id [[vertex_id]]) {
        float2 uv = float2((id << 1) & 2, id & 2);
        return { float4(uv * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f), 0.0f, 1.0f), uv };
    }

    static float scenesHash21(float2 p) {
        float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031f);
        p3 += dot(p3, p3.yzx + 33.33f);
        return fract((p3.x + p3.y) * p3.z);
    }

    static float scenesVnoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0f - 2.0f * f);
        float a = scenesHash21(i);
        float b = scenesHash21(i + float2(1.0f, 0.0f));
        float c = scenesHash21(i + float2(0.0f, 1.0f));
        float d = scenesHash21(i + float2(1.0f, 1.0f));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    static float scenesFbm3(float2 p) {
        float v = 0.0f;
        float a = 0.54f;
        v += a * scenesVnoise(p); p = p * 2.04f + float2(13.7f, 7.1f); a *= 0.5f;
        v += a * scenesVnoise(p); p = p * 2.03f + float2(5.3f, 19.4f); a *= 0.5f;
        v += a * scenesVnoise(p);
        return v;
    }

    static float scenesFbm2(float2 p) {
        return scenesVnoise(p) * 0.66f + scenesVnoise(p * 2.07f + float2(11.3f, 6.7f)) * 0.34f;
    }

    static float scenesSmax(float a, float b, float k) {
        float h = clamp(0.5f + 0.5f * (b - a) / k, 0.0f, 1.0f);
        return mix(a, b, h) + k * h * (1.0f - h);
    }

    static float3 scenesAuroraGreen() {
        return float3(0.22f, 0.88f, 0.62f);
    }

    static float scenesSeaHeight(float2 p, float t, float bass) {
        float2 q = p + float2(0.0f, t * 0.46f);
        float2 warp = float2(
            scenesFbm2(q * 0.73f + float2(1.7f, 3.2f)),
            scenesFbm2(q * 0.73f + float2(8.3f, 2.8f))
        ) - 0.5f;
        float ridges = scenesFbm3(q * 0.87f + warp * 1.48f);
        float2 cell = fract((q + warp * 1.30f) * 0.22f + 0.5f) - 0.5f;
        float dist2 = dot(cell, cell);
        float eddy = (1.0f - smoothstep(0.22f, 0.48f, sqrt(dist2)))
                   * exp(-dist2 * 10.0f) * 0.22f * cos(sqrt(dist2) * 25.0f);
        return (ridges + eddy) * (1.0f + bass * 0.20f);
    }

    static float3 scenesEvalAuroraSky(float2 uv, float skyY, float t, float bass, float mid, float high) {
        float3 night = float3(0.010f, 0.014f, 0.026f);
        float3 ag = scenesAuroraGreen();

        float sway = sin(uv.x * 3.8f + t * 0.22f) * 0.18f + cos(uv.x * 2.1f - t * 0.15f) * 0.12f;
        float n1 = scenesFbm3(float2(uv.x * 4.4f + sway + t * 0.06f, skyY * 0.24f - t * 0.025f));
        float n2 = scenesFbm2(float2(uv.x * 10.5f - t * 0.09f + n1 * 0.85f, skyY * 0.18f + 3.1f));

        float shaftA = 0.55f + 0.45f * sin(uv.x * 34.0f + n1 * 8.5f + t * 0.50f);
        float shaftB = 0.65f + 0.35f * sin(uv.x * 62.0f - n2 * 6.0f - t * 0.35f);
        float curtain = smoothstep(0.14f, 0.86f, n1 * 0.66f + n2 * 0.44f) * shaftA * shaftB;

        float darkPocket = 1.0f - 0.85f * smoothstep(0.48f, 0.88f, uv.x) * smoothstep(0.08f, 0.70f, skyY);

        float3 lowBand = mix(float3(0.50f, 1.0f, 0.20f), ag * float3(1.32f, 1.06f, 0.66f), 0.64f);
        float3 midBand = mix(float3(0.20f, 0.88f, 0.86f), ag * 0.72f + float3(0.08f, 0.16f, 0.30f), 0.55f);
        float3 highBand = mix(float3(0.72f, 0.16f, 0.89f), ag.rbg * 0.52f + float3(0.30f, 0.03f, 0.30f), 0.32f);

        float horizonGlow = exp(-skyY * (3.15f - bass * 0.28f));
        float midDistance = (skyY - 0.43f + sway * 0.22f) * 3.15f;
        float midMask = exp(-midDistance * midDistance);
        float upperMask = smoothstep(0.42f, 0.97f, skyY + sway * 0.32f);

        float3 col = night;
        col += lowBand * horizonGlow * (0.75f + 0.48f * curtain) * (1.0f + bass * 0.16f);
        col += midBand * midMask * (0.38f + 0.85f * curtain) * (0.89f + mid * 0.18f) * darkPocket;
        col += highBand * upperMask * (0.35f + 0.90f * curtain) * (1.0f + high * 0.22f) * darkPocket;

        col *= mix(1.0f, 0.66f, smoothstep(0.90f, 1.0f, skyY));
        return col;
    }

    static float3 scenesAurora(float2 uv, float2 res, float aspect, float t, float bass, float mid, float high) {
        float horizon = 0.45f;
        float3 ag = scenesAuroraGreen();

        if (uv.y < horizon) {
            float skyY = clamp((horizon - uv.y) / horizon, 0.0f, 1.0f);
            float3 sky = scenesEvalAuroraSky(uv, skyY, t, bass, mid, high);
            float rim = smoothstep(0.0f, 0.018f, skyY);
            return sky * mix(0.18f, 1.0f, rim);
        }

        float seaY = clamp((uv.y - horizon) / (1.0f - horizon), 0.0f, 1.0f);
        float depth = 1.0f / (seaY + 0.068f);
        float2 p = float2((uv.x - 0.5f) * aspect * depth * 1.22f + 2.40f, depth * 1.55f);

        float reflFade = exp(-seaY * 4.2f);
        float waterRipple = sin(p.x * 3.4f + p.y * 5.6f + t * 1.3f) * 0.016f;
        float3 reflSky = scenesEvalAuroraSky(
            float2(clamp(uv.x + waterRipple, 0.0f, 1.0f), 0.0f),
            clamp(seaY * 0.52f, 0.0f, 1.0f),
            t, bass, mid, high
        );
        float3 seaBase = float3(0.014f, 0.017f, 0.028f) + reflSky * reflFade * 0.28f;

        float depthStep = 1.0f / (seaY + 0.068f + 1.0f / (res.y * (1.0f - horizon))) - depth;
        float2 pxX = float2(aspect * depth * 1.22f / res.x, 0.0f);
        float2 pxY = float2((uv.x - 0.5f) * aspect * 1.22f, 1.55f) * depthStep;
        float level = scenesSeaHeight(p, t, bass) * 19.5f;
        float levelX = scenesSeaHeight(p + pxX, t, bass) * 19.5f;
        float levelY = scenesSeaHeight(p + pxY, t, bass) * 19.5f;
        float footprint = length(float2(levelX - level, levelY - level));
        float dist = abs(fract(level + 0.5f) - 0.5f);
        float width = clamp(footprint * 0.92f + 0.031f, 0.031f, 0.39f);
        float resolved = 1.0f - smoothstep(width * 0.25f, width, dist);
        float line = mix(resolved, 0.12f, smoothstep(0.27f, 0.74f, footprint));
        float major = 1.0f - step(0.1f, fract(floor(level + 0.5f) * 0.25f));

        float horizonMask = smoothstep(0.012f, 0.14f, seaY);
        float nearFade = 0.52f + 0.48f * smoothstep(0.06f, 0.68f, seaY);

        float3 lineCol = mix(float3(0.68f, 0.61f, 0.74f), ag * 0.38f + float3(0.54f, 0.58f, 0.71f), 0.46f);
        float3 col = seaBase + lineCol * line * (0.74f + major * 0.25f) * horizonMask * nearFade * (0.94f + high * 0.28f);

        col *= mix(0.20f, 1.0f, smoothstep(0.0f, 0.016f, seaY));
        return col;
    }

    static float scenesReliefHeight(float2 p, float t, float bass) {
        float2 q = p + float2(t * 0.12f, -t * 0.08f);
        float n1 = 1.0f - abs(scenesVnoise(q * 2.6f) * 2.0f - 1.0f);
        float n2 = 1.0f - abs(scenesVnoise(q * 5.8f + float2(7.3f, 4.1f)) * 2.0f - 1.0f);
        float n3 = 1.0f - abs(scenesVnoise(q * 11.4f + float2(2.1f, 11.4f)) * 2.0f - 1.0f);
        float ridge = n1 * n1 * 0.52f + n2 * n2 * 0.32f + n3 * 0.18f;
        float edgeX = smoothstep(-0.74f, -0.22f, p.x) * (1.0f - 0.76f * smoothstep(0.36f, 0.74f, p.x));
        float ridgeBias = smoothstep(0.0f, 0.58f, p.y) * (1.0f - 0.61f * smoothstep(0.68f, 1.0f, p.y));
        return ridge * edgeX * ridgeBias * (0.78f + bass * 0.30f);
    }

    static float3 scenesRelief(float2 uv, float aspect, float t, float bass, float mid, float high, float3 uVignette) {
        float2 d = (uv - 0.5f) * 2.0f;
        float superR = pow(
            max(pow(max(abs(d.x), 0.0001f), 3.4f) + pow(max(abs(d.y), 0.0001f), 3.4f), 0.0001f),
            1.0f / 3.4f
        );
        float vig = smoothstep(0.74f, 1.16f, superR);
        float rightGlow = smoothstep(0.44f, 1.0f, d.x) * (1.0f - smoothstep(0.16f, 0.94f, abs(d.y - 0.21f)));
        float horizontalGlow = smoothstep(0.73f, 1.0f, abs(d.y)) * (1.0f - smoothstep(0.02f, 0.81f, abs(d.x + 0.23f)));
        float rim = smoothstep(0.969f, 1.0f, max(abs(d.x), abs(d.y)));

        float3 magenta = float3(0.88f, 0.15f, 0.84f);
        float3 vigColor = mix(magenta, uVignette, 0.44f);
        float3 col = float3(0.012f, 0.009f, 0.016f);
        col += vigColor * (vig * vig * (0.10f + mid * 0.08f) + rightGlow * rightGlow * 0.47f
                         + horizontalGlow * horizontalGlow * 0.34f + rim * 0.13f);

        float x = (uv.x - 0.5f) * clamp(aspect / 1.78f, 0.95f, 1.14f) + 0.5f;
        float y = uv.y;

        float minY = 10.0f;
        float3 terrainAcc = float3(0.0f, 0.0f, 0.0f);
        float terrainAlpha = 0.0f;

        for (int i = 0; i < 42; i++) {
            float rowT = float(i) / 41.0f;
            float width = mix(0.80f, 0.75f, rowT);
            float across = (x - (0.035f + rowT * 0.10f)) / width;
            if (across < 0.0f || across > 1.0f) continue;
            float depthRise = mix(0.18f, 0.42f, smoothstep(0.0f, 0.36f, across));
            float baseY = 0.55f + across * 0.30f - rowT * depthRise;
            if (y > baseY + 0.009f || y < baseY - 0.30f) continue;

            float u = (across - 0.5f) * 1.48f;
            float h = scenesReliefHeight(float2(u, rowT), t, bass);
            float crestY = baseY - h * 0.32f;

            if (y <= minY + 0.006f) {
                float colCoord = u * 74.0f;
                float colFrac = abs(fract(colCoord + 0.5f) - 0.5f);
                float colDot = 1.0f - smoothstep(0.10f, 0.38f, colFrac);

                float colId = floor(colCoord + 0.5f);
                float sparkle = 0.68f + 0.32f * scenesHash21(float2(colId, float(i) * 1.7f));

                float crestDist = abs(y - crestY);
                float crestDot = (1.0f - smoothstep(0.0015f, 0.0086f, crestDist)) * colDot;

                float onSlope = step(crestY, y) * step(y, min(minY, baseY + 0.003f));
                float slopeDepth = clamp((y - crestY) * 10.5f, 0.0f, 1.0f);
                float vBead = 1.0f - smoothstep(0.14f, 0.44f, abs(fract((y - crestY) * 153.0f + sparkle) - 0.5f));
                float slopeDots = onSlope * colDot * vBead * exp(-slopeDepth * 0.67f);

                if (y >= crestY && y <= baseY) {
                    terrainAlpha = max(terrainAlpha, 0.96f);
                }

                float intensity = max(crestDot, slopeDots) * sparkle;
                if (intensity > 0.005f) {
                    float depthFade = mix(1.0f, 0.81f, rowT);
                    float peakGlow = 0.91f + 0.69f * smoothstep(0.04f, 0.50f, h);
                    float3 dotColor = mix(
                        float3(0.98f, 0.98f, 1.0f),
                        magenta * 0.40f + float3(0.74f, 0.74f, 0.74f),
                        0.14f + 0.14f * smoothstep(0.38f, 0.80f, h)
                    );
                    terrainAcc = max(terrainAcc, dotColor * intensity * depthFade * peakGlow * (1.06f + high * 0.34f));
                }
            }

            minY = min(minY, crestY);
        }

        col = mix(col, float3(0.015f, 0.011f, 0.019f), terrainAlpha);
        col += terrainAcc;
        return col;
    }

    static float scenesContourField(float2 uv, float aspect, float t, float bass) {
        float2 q = float2(uv.x + 0.03f, (1.0f - uv.y) + 0.03f);

        float rightMask = smoothstep(0.12f, 0.64f, uv.x);
        float w1 = sin(uv.x * 11.5f + t * 2.1f + sin(uv.y * 5.4f - t * 0.78f) * 1.25f);
        float w2 = sin(uv.x * 23.0f + t * 3.2f - uv.y * 7.8f + scenesFbm2(float2(uv.x * 4.2f + t * 0.52f, uv.y * 4.6f)) * 2.8f);
        float w3 = (scenesFbm2(float2(uv.x * 5.8f + t * 0.68f, uv.y * 6.2f)) - 0.5f) * 2.0f;

        float amp = (0.035f + bass * 0.025f) * rightMask;
        float waveX = (w1 * 0.44f + w2 * 0.28f + w3 * 0.56f) * amp;
        float waveY = (w1 * 0.24f - w3 * 0.26f) * amp * 0.36f;

        float ax = (q.x + waveX) * mix(0.88f, 1.0f, clamp(aspect / 1.777f, 0.7f, 1.15f));
        float ay = (q.y + waveY) * 1.04f;
        float d = scenesSmax(ax, ay, 0.024f);
        return pow(max(d, 0.002f), 2.34f) * 78.0f;
    }

    static float3 scenesContours(float2 uv, float2 res, float aspect, float t, float bass, float mid, float high) {
        float f = scenesContourField(uv, aspect, t, bass);
        float epsX = 1.3f / max(1.0f, res.x);
        float epsY = 1.3f / max(1.0f, res.y);
        float fx = scenesContourField(uv + float2(epsX, 0.0f), aspect, t, bass);
        float fy = scenesContourField(uv + float2(0.0f, epsY), aspect, t, bass);
        float gradPx = length(float2(fx - f, fy - f));

        float dist = abs(fract(f + 0.5f) - 0.5f);
        float halfWidth = clamp(gradPx * 0.90f + 0.042f, 0.042f, 0.44f);
        float line = 1.0f - smoothstep(halfWidth * 0.30f, halfWidth, dist);

        float crestWave = sin(uv.x * 11.5f + t * 2.1f + sin(uv.y * 5.6f - t * 0.85f) * 1.4f);
        float crestWave2 = cos(uv.x * 6.5f + t * 1.4f - uv.y * 4.2f);
        float shimmer = pow(max(clamp(0.5f + 0.5f * crestWave * crestWave2, 0.0f, 1.0f), 0.0001f), 2.4f)
                      * smoothstep(0.36f, 0.94f, uv.x)
                      * (0.38f + high * 0.36f);

        float3 grey = float3(0.97f, 0.97f, 0.97f);
        float3 bg = float3(0.016f, 0.016f, 0.016f) + grey * shimmer * 0.28f;
        float3 col = bg + grey * line * (0.88f + shimmer * 0.46f + mid * 0.08f);
        return col;
    }

    static float3 scenesRenderScene(int idx, float2 uv, float2 res, float aspect, float t, float bass, float mid, float high, float3 uVignette) {
        if (idx == 1) return scenesRelief(uv, aspect, t, bass, mid, high, uVignette);
        float3 col = idx == 0
            ? scenesAurora(uv, res, aspect, t, bass, mid, high)
            : scenesContours(uv, res, aspect, t, bass, mid, high);
        float2 edge = smoothstep(float2(0.62f, 0.62f), float2(1.0f, 1.0f), abs(uv * 2.0f - 1.0f));
        float vignette = max(edge.x, edge.y);
        return mix(col, uVignette * 0.48f, vignette * vignette * 0.34f);
    }

    static float3 scenesDarkenBehindLyrics(float3 col, float2 uv, float3 lyricScrim) {
        if (lyricScrim.y <= 0.0f) return col;
        float2 offset = (uv - float2(0.10f, lyricScrim.x)) / float2(max(0.18f, lyricScrim.y - 0.10f), 0.34f);
        float2 squared = offset * offset;
        float mask = 1.0f - smoothstep(1.02f, 1.36f, sqrt(length(squared)));
        float level = sqrt(dot(col * col, float3(0.2126f, 0.7152f, 0.0722f)));
        float knee = 0.23f;
        float range = max(lyricScrim.z - knee, 0.001f);
        float excess = max(0.0f, level - knee);
        float compressed = level - excess + range * (1.0f - exp(-excess / range));
        return col * mix(1.0f, compressed / max(level, 0.001f), mask);
    }

    fragment float4 scenesFragment(
        ScenesVertexOut in [[stage_in]],
        constant ScenesUniforms &u [[buffer(0)]]
    ) {
        float2 res = max(u.params0.yz, float2(1.0f, 1.0f));
        float2 uv = in.uv;
        float aspect = res.x / res.y;

        float uTime = u.params0.x;
        float uMix = clamp(u.params0.w, 0.0f, 1.0f);
        float uBass = u.params1.x;
        float uMid = u.params1.y;
        float uHigh = u.params1.z;
        int fromIdx = int(u.params1.w + 0.5f);
        int toIdx = int(u.params2.w + 0.5f);
        float3 uVignette = u.params2.xyz;
        float3 uLyricScrim = u.params3.xyz;

        float3 col;
        if (fromIdx == toIdx || uMix <= 0.001f) {
            col = scenesRenderScene(fromIdx, uv, res, aspect, uTime, uBass, uMid, uHigh, uVignette);
        } else if (uMix >= 0.999f) {
            col = scenesRenderScene(toIdx, uv, res, aspect, uTime, uBass, uMid, uHigh, uVignette);
        } else {
            float k = uMix * uMix * (3.0f - 2.0f * uMix);
            float3 a = scenesRenderScene(fromIdx, uv, res, aspect, uTime, uBass, uMid, uHigh, uVignette);
            float3 b = scenesRenderScene(toIdx, uv, res, aspect, uTime, uBass, uMid, uHigh, uVignette);
            col = mix(a, b, k);
        }

        col = scenesDarkenBehindLyrics(saturate(col), uv, uLyricScrim);

        float2 pixel = uv * res;
        float dither = (scenesHash21(pixel) + scenesHash21(pixel + float2(19.19f, 7.31f)) - 1.0f) / 255.0f;
        return float4(saturate(col + dither), 1.0f);
    }
    """
}

private final class ScenesMetalCanvas: MTKView {
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var runtime: ScenesShaderRuntime?
    private var lastTrackId: String?
    private var lastScene: SceneName?
    private var lastAnimating = false
    private var active = false
    private var hasWords = false
    private var lastFrame: CFTimeInterval?

    override init(frame frameRect: CGRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        #if os(macOS)
        preferredFramesPerSecond = SceneStudioContract.clockHz
        #else
        preferredFramesPerSecond = 30
        #endif
        autoResizeDrawable = false
        #if os(iOS)
        isUserInteractionEnabled = false
        isOpaque = true
        #endif
        clearColor = MTLClearColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1.0)
        if let device {
            pipeline = ScenesMetalShader.pipeline(for: device, pixelFormat: colorPixelFormat)
            queue = device.makeCommandQueue()
        }
    }

    required init(coder: NSCoder) {
        fatalError("ScenesMetalCanvas is created programmatically")
    }

    #if os(macOS)
    func stop() {
        active = false
        runtime?.invalidatePausedCanvas = nil
        runtime = nil
        releaseDrawables()
    }

    override func layout() { super.layout(); resizeCanvas() }
    private func setNeedsDisplay() { needsDisplay = true }
    #else
    override func layoutSubviews() { super.layoutSubviews(); resizeCanvas() }
    #endif

    private func resizeCanvas() {
        let target = CGSize(
            width: max(1, (bounds.width * 0.75).rounded()),
            height: max(1, (bounds.height * 0.75).rounded())
        )
        if drawableSize != target {
            drawableSize = target
            if isPaused && active {
                setNeedsDisplay()
            }
        }
    }

    func update(
        scene: SceneName,
        vignette: SceneRgb,
        hasWords: Bool,
        animating: Bool,
        active: Bool,
        trackId: String,
        runtime: ScenesShaderRuntime
    ) {
        let trackChanged = lastTrackId != trackId
        let sceneChanged = lastScene != scene
        let animatingChanged = lastAnimating != animating
        let changed = trackChanged || sceneChanged || animatingChanged || self.active != active
            || self.hasWords != hasWords || runtime.vignette != vignette
        runtime.invalidatePausedCanvas = { [weak self] in
            guard let self, self.active, self.isPaused else { return }
            self.setNeedsDisplay()
        }

        self.runtime = runtime
        self.active = active
        self.hasWords = hasWords
        self.lastTrackId = trackId
        self.lastScene = scene
        self.lastAnimating = animating

        runtime.vignette = vignette
        if trackChanged || sceneChanged || !runtime.hasScene {
            let instant = trackChanged || !animating || !runtime.hasScene
            runtime.setScene(scene, instant: instant)
        }
        if !animating {
            runtime.bass = 0
            runtime.mid = 0
            runtime.high = 0
            runtime.scrimRightSmoothed = runtime.scrimRightTarget
        }

        let pause = !active || !animating || pipeline == nil
        let pauseChanged = pause != isPaused
        if pauseChanged {
            lastFrame = nil
            isPaused = pause
            enableSetNeedsDisplay = pause
        }
        if (changed || pauseChanged) && active && pause {
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard active,
              let runtime,
              let pipeline,
              let command = queue?.makeCommandBuffer(),
              let pass = currentRenderPassDescriptor,
              let drawable = currentDrawable,
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }

        let now = CACurrentMediaTime()
        if !isPaused {
            let dt = min(0.1, max(0, now - (lastFrame ?? now)))
            lastFrame = now
            runtime.phase += Float(dt * 0.72)
            if runtime.fadeMs < Double(KineticLyrics.sceneFadeMs) {
                runtime.fadeMs = min(Double(KineticLyrics.sceneFadeMs), runtime.fadeMs + dt * 1000.0)
                runtime.mix = Float(min(1.0, max(0.0, runtime.fadeMs / Double(KineticLyrics.sceneFadeMs))))
                if runtime.mix >= 1.0 {
                    runtime.fromScene = runtime.toScene
                }
            }
            if !runtime.words.isEmpty {
                let position = runtime.livePosition(now: now)
                let activeWord = KineticLyrics.kineticStack(words: runtime.words, position: position).current
                let pulse = ScenesPaletteEngine.wordOnsetPulse(current: activeWord, positionSec: position)
                runtime.bass = pulse.bass
                runtime.mid = pulse.mid
                runtime.high = pulse.high
            } else {
                runtime.bass = 0
                runtime.mid = 0
                runtime.high = 0
            }
            runtime.scrimRightSmoothed = max(runtime.scrimRightTarget, runtime.scrimRightSmoothed - 0.018)
        }

        let scrimCenter: Float = hasWords ? runtime.scrimCenterY : 0
        let scrimRight: Float = hasWords ? (isPaused ? runtime.scrimRightTarget : runtime.scrimRightSmoothed) : 0
        let scrimCeiling: Float = hasWords ? runtime.scrimCeiling : 0

        var uniforms = ScenesShaderUniforms(
            params0: SIMD4(runtime.phase, Float(max(1, drawableSize.width)), Float(max(1, drawableSize.height)), runtime.mix),
            params1: SIMD4(runtime.bass, runtime.mid, runtime.high, Float(runtime.fromScene)),
            params2: SIMD4(runtime.vignette.r, runtime.vignette.g, runtime.vignette.b, Float(runtime.toScene)),
            params3: SIMD4(scrimCenter, scrimRight, scrimCeiling, 0)
        )

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ScenesShaderUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }
}

// MARK: - Kinetic Word Stack (3-row stack, Nunito Black, WCAG-verified contrast)

struct BigPictureScenesStack: View {
    @Environment(\.openfyFontChoice) private var fontChoice
    let stack: KineticStack
    let fullLine: String?
    let palette: ScenesPalette
    let isLandscape: Bool
    let reducedWords: Bool
    let runtime: ScenesShaderRuntime

    @Environment(\.openfyColors) private var colors

    // Scale before measuring, so the fitted typeface and the actual glyphs use the same metrics.
    @ScaledMetric(relativeTo: .title) private var wordScale: CGFloat = 1
    private var boxInset: CGFloat { 14 }

    var body: some View {
        GeometryReader { proxy in
            let stageWidth = max(1, proxy.size.width)
            let stageHeight = max(1, proxy.size.height)
            let columnWidth = isLandscape ? stageWidth * 0.56 : stageWidth
            let availableWidth = max(1, columnWidth - boxInset * 2)
            let rowGap = min(16, max(6, stageHeight * 0.018))

            // Landscape targets ~22% of stage height; portrait targets ~14% so long words remain balanced.
            let heightBudget = isLandscape ? stageHeight * 0.22 : min(stageHeight * 0.14, 72)
            let maxForThreeRows = max(26, (stageHeight - rowGap * 2) * 0.42)
            let targetCurrentSize = max(26, min(heightBudget * wordScale, maxForThreeRows))

            let currentFit: WordFit = {
                guard let current = stack.current else { return WordFit(fontSize: targetCurrentSize, totalWidth: 0) }
                return fitWord(
                    text: current.text,
                    baseSize: targetCurrentSize,
                    availableWidth: availableWidth,
                    style: current.style,
                    trackingRatio: -0.025
                )
            }()

            let neighborBase = max(min(14 * wordScale, maxForThreeRows * 0.36), currentFit.fontSize * 0.28)
            let prevFit: WordFit = {
                guard let prev = stack.prev else { return WordFit(fontSize: neighborBase, totalWidth: 0) }
                return fitWord(
                    text: prev.text,
                    baseSize: neighborBase,
                    availableWidth: availableWidth / 1.16,
                    style: .plain,
                    trackingRatio: -0.015
                )
            }()
            let nextFit: WordFit = {
                guard let next = stack.next else { return WordFit(fontSize: neighborBase, totalWidth: 0) }
                return fitWord(
                    text: next.text,
                    baseSize: neighborBase,
                    availableWidth: availableWidth,
                    style: .plain,
                    trackingRatio: -0.015
                )
            }()

            let neighborSlotHeight = neighborBase * 1.14
            let accentColor = palette.accent.color()
            let maxWordRight = max(
                stack.current != nil ? boxInset + currentFit.totalWidth : 0,
                max(
                    stack.prev != nil ? boxInset + prevFit.totalWidth * 1.16 : 0,
                    stack.next != nil ? boxInset + nextFit.totalWidth : 0
                )
            )

            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: rowGap) {
                    // Row 1: previous word
                    ZStack(alignment: .leading) {
                        if let prev = stack.prev {
                            KineticNeighborWordView(
                                word: prev,
                                fontSize: prevFit.fontSize,
                                isPrev: true,
                                reduced: reducedWords
                            )
                            .id("prev:\(prev.line):\(prev.word)")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: neighborSlotHeight, alignment: .leading)

                    // Row 2: current hero word
                    ZStack(alignment: .leading) {
                        if let current = stack.current {
                            KineticCurrentWordView(
                                word: current,
                                fontSize: currentFit.fontSize,
                                accentColor: accentColor,
                                boxInset: boxInset,
                                reduced: reducedWords
                            )
                            .id("curr:\(current.line):\(current.word)")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: targetCurrentSize * 1.04, alignment: .leading)

                    // Row 3: upcoming word
                    ZStack(alignment: .leading) {
                        if let next = stack.next {
                            KineticNeighborWordView(
                                word: next,
                                fontSize: nextFit.fontSize,
                                isPrev: false,
                                reduced: reducedWords
                            )
                            .id("next:\(next.line):\(next.word)")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: neighborSlotHeight, alignment: .leading)
                }
                .padding(.leading, boxInset)
                .frame(width: columnWidth, height: stageHeight, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Screen readers receive the full current line (not word by word) without liveRegion chatter.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(fullLine ?? "")
            .accessibilityIdentifier("openfy.bigPicture.scenes.lyrics")
            .onAppear {
                updateScrim(stageWidth: stageWidth, maxWordRight: maxWordRight)
            }
            .onChange(of: maxWordRight) { _, _ in
                updateScrim(stageWidth: stageWidth, maxWordRight: maxWordRight)
            }
            .onChange(of: stack.current) { _, _ in
                updateScrim(stageWidth: stageWidth, maxWordRight: maxWordRight)
            }
            .onChange(of: proxy.size) { _, newSize in
                updateScrim(stageWidth: max(1, newSize.width), maxWordRight: maxWordRight)
            }
        }
    }

    private func updateScrim(stageWidth: CGFloat, maxWordRight: CGFloat) {
        let rightNorm: Float = maxWordRight > 0
            ? min(1.0, max(0.0, Float(maxWordRight / stageWidth) + 0.04))
            : 0.0
        runtime.scrimCenterY = 0.5
        runtime.scrimRightTarget = rightNorm
        runtime.scrimRightSmoothed = max(runtime.scrimRightSmoothed, rightNorm)
        let style = stack.current?.style
        runtime.scrimCeiling = (style == .accent || style == .icon) ? 0.32 : 0.36
        runtime.invalidatePausedCanvas?()
    }

    private struct WordFit {
        let fontSize: CGFloat
        let totalWidth: CGFloat
    }

    private func fitWord(
        text: String,
        baseSize: CGFloat,
        availableWidth: CGFloat,
        style: WordStyle,
        trackingRatio: CGFloat
    ) -> WordFit {
        guard !text.isEmpty else { return WordFit(fontSize: baseSize, totalWidth: 0) }
        let uiFont = ScenesTypography.uiFont(size: baseSize, choice: fontChoice)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: uiFont,
            .kern: baseSize * trackingRatio,
        ]
        let measured = max(1, (text as NSString).size(withAttributes: attributes).width)
        let chromeWidth: CGFloat
        switch style {
        case .icon: chromeWidth = baseSize * (0.72 + 0.17)
        case .box: chromeWidth = baseSize * 0.34
        case .plain, .accent: chromeWidth = 0
        }
        let totalBase = measured + chromeWidth + 6
        let ratio = min(1.0, availableWidth / totalBase)
        let fitted = max(1, baseSize * ratio)
        return WordFit(fontSize: fitted, totalWidth: totalBase * ratio)
    }
}

private struct KineticNeighborWordView: View {
    @Environment(\.openfyFontChoice) private var fontChoice
    let word: KineticWord
    let fontSize: CGFloat
    let isPrev: Bool
    let reduced: Bool

    @Environment(\.openfyColors) private var colors
    @State private var entered = false

    var body: some View {
        Text(word.text)
            .font(Font(ScenesTypography.uiFont(size: fontSize, choice: fontChoice)))
            .tracking(fontSize * -0.015)
            .foregroundStyle(colors.overlay.opacity(0.90))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .opacity(effectiveOpacity)
            .scaleEffect(effectiveScale, anchor: .leading)
            .offset(y: effectiveOffsetY)
            .onAppear {
                if reduced {
                    withAnimation(.easeOut(duration: 0.12)) {
                        entered = true
                    }
                } else {
                    let duration = isPrev ? Double(KineticLyrics.wordInMs) / 1000.0 : 0.14
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: duration)) {
                        entered = true
                    }
                }
            }
    }

    private var effectiveOpacity: Double {
        if reduced { return entered ? 1.0 : 0.0 }
        if isPrev { return 1.0 }
        return entered ? 1.0 : 0.35
    }

    private var effectiveScale: CGFloat {
        if reduced || !isPrev { return 1.0 }
        return entered ? 1.0 : 1.16
    }

    private var effectiveOffsetY: CGFloat {
        if reduced || !isPrev { return 0 }
        return entered ? 0 : 6
    }
}

private struct KineticCurrentWordView: View {
    @Environment(\.openfyFontChoice) private var fontChoice
    let word: KineticWord
    let fontSize: CGFloat
    let accentColor: Color
    let boxInset: CGFloat
    let reduced: Bool

    @Environment(\.openfyColors) private var colors
    @State private var entered = false

    var body: some View {
        wordContent
            .opacity(reduced ? (entered ? 1.0 : 0.0) : 1.0)
            .scaleEffect(reduced ? 1.0 : (entered ? 1.0 : 0.92), anchor: .leading)
            .offset(y: reduced ? 0 : (entered ? 0 : 12))
            .onAppear {
                if reduced {
                    withAnimation(.easeOut(duration: 0.12)) {
                        entered = true
                    }
                } else {
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: Double(KineticLyrics.wordInMs) / 1000.0)) {
                        entered = true
                    }
                }
            }
    }

    @ViewBuilder
    private var wordContent: some View {
        switch word.style {
        case .box:
            let padX = fontSize * 0.16
            let padTop = fontSize * 0.04
            let padBottom = fontSize * 0.10
            let radius = fontSize * 0.14
            let shiftLeft = min(padX, boxInset)
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

            Text(word.text)
                .font(Font(ScenesTypography.uiFont(size: fontSize, choice: fontChoice)))
                .tracking(fontSize * -0.025)
                .foregroundStyle(colors.scrim)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, padX)
                .padding(.top, padTop)
                .padding(.bottom, padBottom)
                .background(shape.fill(accentColor))
                .shadow(color: colors.scrim.opacity(0.30), radius: 6, x: 0, y: 3)
                .offset(x: -shiftLeft)

        case .icon:
            HStack(alignment: .center, spacing: fontSize * 0.17) {
                SemanticLyricIconView(
                    icon: word.icon ?? .star,
                    size: fontSize * 0.72,
                    color: accentColor
                )
                Text(word.text)
                    .font(Font(ScenesTypography.uiFont(size: fontSize, choice: fontChoice)))
                    .tracking(fontSize * -0.025)
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

        case .accent:
            Text(word.text)
                .font(Font(ScenesTypography.uiFont(size: fontSize, choice: fontChoice)))
                .tracking(fontSize * -0.025)
                .foregroundStyle(accentColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

        case .plain:
            Text(word.text)
                .font(Font(ScenesTypography.uiFont(size: fontSize, choice: fontChoice)))
                .tracking(fontSize * -0.025)
                .foregroundStyle(colors.overlay)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// Crisp 24x24 solid vector silhouette rendered from `LyricIconVector` (never system emojis).
struct SemanticLyricIconView: View {
    let icon: LyricIcon
    let size: CGFloat
    let color: Color

    var body: some View {
        let paths = LyricIconVector.paths(for: icon)
        let tilt = LyricIconVector.tiltDegrees(for: icon)

        Canvas { context, canvasSize in
            let scaleX = canvasSize.width / 24.0
            let scaleY = canvasSize.height / 24.0
            context.translateBy(x: canvasSize.width / 2.0, y: canvasSize.height / 2.0)
            context.rotate(by: .degrees(tilt))
            context.translateBy(x: -canvasSize.width / 2.0, y: -canvasSize.height / 2.0)
            context.scaleBy(x: scaleX, y: scaleY)
            for path in paths {
                context.fill(path, with: .color(color), style: FillStyle(eoFill: true))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Scenes Compact Song Info Block

struct ScenesCompactSongBlock: View {
    let track: Track
    let isFavorite: Bool
    let position: Double
    let duration: Double
    let isIdle: Bool
    let reducedMotion: Bool
    let onOpenArtist: (() -> Void)?
    let onToggleFavorite: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: Theme.Spacing.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .appFont(.init(size: 17, relativeTo: .headline, emphasis: .semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(2)
                        .accessibilityIdentifier("openfy.bigPicture.scenes.songTitle")

                    if !track.artistLine.isEmpty {
                        Group {
                            if let onOpenArtist {
                                Button(action: onOpenArtist) {
                                    Text(track.artistLine)
                                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Ir al artista \(track.artistLine)")
                            } else {
                                Text(track.artistLine)
                            }
                        }
                            .appFont(.init(size: 13, relativeTo: .footnote, emphasis: .regular))
                            .foregroundStyle(colors.text.opacity(0.78))
                            .lineLimit(1)
                            .accessibilityIdentifier("openfy.bigPicture.scenes.songArtist")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(isFavorite ? colors.accentText : colors.text)
                        .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                        .contentShape(Circle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(isFavorite ? "Quitar de favoritas" : "Añadir a favoritas")
                .accessibilityAddTraits(isFavorite ? .isSelected : [])
                .accessibilityIdentifier("openfy.bigPicture.scenes.favorite")
            }

            if isIdle {
                BigPictureMiniProgress(position: position, duration: duration)
                    .transition(reducedMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 460)
        .background {
            // Soft elliptical dark scrim keeping title, artist, favorite, and mini timeline >= 4.5:1 legible over bright scenes.
            Ellipse()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: colors.scrim.opacity(0.76), location: 0.0),
                            .init(color: colors.scrim.opacity(0.50), location: 0.68),
                            .init(color: .clear, location: 1.0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 220
                    )
                )
                .padding(.horizontal, -28)
                .padding(.vertical, -16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.bigPicture.scenes.songInfo")
    }
}

/// Minimal 2pt timeline shown when Big Picture controls auto-hide.
struct BigPictureMiniProgress: View {
    let position: Double
    let duration: Double

    @Environment(\.openfyColors) private var colors

    private var fraction: CGFloat {
        guard duration > 0, position.isFinite else { return 0 }
        return CGFloat(min(1, max(0, position / duration)))
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(colors.overlay.opacity(0.24))
                    Capsule()
                        .fill(colors.overlay)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 2.5)

            HStack {
                Text(Theme.TimeFormat.mmss(position))
                Spacer(minLength: 8)
                Text(Theme.TimeFormat.mmss(duration))
            }
            .openfyFont(.labelSmall, monospacedDigits: true)
            .foregroundStyle(colors.text.opacity(0.76))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Posición de reproducción")
        .accessibilityValue("\(Theme.TimeFormat.mmss(position)) de \(Theme.TimeFormat.mmss(duration))")
        .accessibilityIdentifier("openfy.bigPicture.miniProgress")
    }
}
