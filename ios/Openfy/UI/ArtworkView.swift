import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import ImageIO

/// Force decoding on the worker that loaded the bytes. Local album covers can
/// be several thousand pixels wide even for a small scrolling song row.
enum ArtworkDecoder {
    static func image(_ data: Data, maxPixelSize: Int? = nil) -> PlatformImage? {
        #if os(macOS)
        let limit: Int? = min(maxPixelSize ?? 2048, 4096)
        #else
        let limit = maxPixelSize
        #endif
        if let maxPixelSize = limit, maxPixelSize > 0,
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceShouldCacheImmediately: true,
               kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
           ] as CFDictionary) {
            return PlatformImage(cgImage: thumbnail)
        }
        #if os(macOS)
        return nil
        #else
        guard let image = PlatformImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
        #endif
    }
}

/// Thread-safe in-memory image cache preventing thumbnail flicker across tab switches and scrolling.
final class ArtworkImageCache: @unchecked Sendable {
    static let shared = ArtworkImageCache()

    private let cache: NSCache<NSString, PlatformImage> = {
        let storage = NSCache<NSString, PlatformImage>()
        storage.countLimit = 240
        #if os(macOS)
        storage.totalCostLimit = 128 * 1024 * 1024
        #else
        storage.totalCostLimit = 64 * 1024 * 1024
        #endif
        return storage
    }()

    /// The last small rendition of each cover, shown while the large one is decoded.
    private let previews: NSCache<NSString, PlatformImage> = {
        let storage = NSCache<NSString, PlatformImage>()
        storage.countLimit = 60
        return storage
    }()

    #if os(macOS)
    private var pressure: DispatchSourceMemoryPressure?
    #endif

    private init() { startMonitoring() }

    func startMonitoring() {
        #if os(macOS)
        guard pressure == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.cache.removeAllObjects()
            self?.previews.removeAllObjects()
        }
        pressure = source
        source.resume()
        #endif
    }

    func close() {
        #if os(macOS)
        pressure?.cancel()
        pressure = nil
        #endif
        cache.removeAllObjects()
        previews.removeAllObjects()
    }

    func preview(for source: String) -> PlatformImage? { previews.object(forKey: source as NSString) }
    func insertPreview(_ image: PlatformImage, for source: String) { previews.setObject(image, forKey: source as NSString) }

    func image(forKey key: String) -> PlatformImage? {
        cache.object(forKey: key as NSString)
    }

    func insert(_ image: PlatformImage, forKey key: String) {
        let cost: Int
        if let cgImage = image.cgImage {
            cost = cgImage.bytesPerRow * cgImage.height
        } else {
            #if os(macOS)
            cost = Int(image.size.width * image.size.height * 4)
            #else
            cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            #endif
        }
        cache.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }
}

/// Remote or local square/circular artwork with in-memory NSCache, smooth fade-in,
/// distinct loading vs. missing-artwork placeholders, and one-time ytimg fallback.
struct ArtworkView: View {
    enum Resolution: Equatable {
        /// Request a rendition sized for `points * displayScale` pixels.
        case sized(CGFloat)
        /// Request the largest available rendition via `ArtworkUrls.large`.
        case large
    }

    private enum LoadState: Equatable {
        case loading
        case loaded
        case missing
    }

    private static let filesRoot: URL? = PlatformArtwork.root

    let source: String?
    let resolution: Resolution
    let cornerRadius: CGFloat?
    let isCircular: Bool
    let aspectRatio: CGFloat

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var loadedImage: PlatformImage?
    @State private var loadedKey: String?
    @State private var loadState: LoadState = .loading
    @State private var imageOpacity: Double = 1

    init(
        source: String?,
        resolution: Resolution,
        cornerRadius: CGFloat? = nil,
        isCircular: Bool = false,
        aspectRatio: CGFloat = 1
    ) {
        self.source = source
        self.resolution = resolution
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
        self.aspectRatio = aspectRatio
    }

    private var effectiveCornerRadius: CGFloat {
        cornerRadius ?? colors.radii.art
    }

    private var borderWidth: CGFloat {
        colors.style == .minimal ? 1.0 / max(displayScale, 1.0) : 0.5
    }

    private var isRemoteSource: Bool {
        guard let source, !source.isEmpty else { return false }
        return source.hasPrefix("https://") || source.hasPrefix("http://")
    }

    private var primaryURLString: String? {
        guard isRemoteSource, let source else { return nil }
        switch resolution {
        case let .sized(points):
            let pixels = max(1, Int((points * displayScale).rounded()))
            return ArtworkUrls.sized(source, px: pixels)
        case .large:
            return ArtworkUrls.large(source)
        }
    }

    private var localFileURL: URL? {
        guard let source, !source.isEmpty, !isRemoteSource else { return nil }
        if source.hasPrefix("file://"), let url = URL(string: source) {
            return url
        }
        if source.hasPrefix("/") {
            return URL(fileURLWithPath: source)
        }
        return Self.filesRoot?.appendingPathComponent(source)
    }

    private var localPixelLimit: Int? {
        guard case let .sized(points) = resolution else { return nil }
        // Allow room to crop a landscape cover to a square without upscaling.
        let pixels = points * displayScale * 2
        return pixels <= 256 ? 256 : pixels <= 512 ? 512 : pixels <= 1024 ? 1024 : nil
    }

    private var cacheKey: String? {
        if let primary = primaryURLString {
            return primary
        }
        if let fileURL = localFileURL {
            if let localPixelLimit { return "thumbnail:\(localPixelLimit):\(fileURL.path)" }
            return "file:\(fileURL.path)"
        }
        return nil
    }

    /// Synchronously resolves cached artwork to avoid flashing a placeholder on tab switches.
    private var displayedImage: PlatformImage? {
        guard let key = cacheKey else { return nil }
        if let cached = ArtworkImageCache.shared.image(forKey: key) {
            return cached
        }
        if loadedKey == key, let loadedImage {
            return loadedImage
        }
        return preview
    }

    /// Changing song would otherwise leave the large cover empty next to its own thumbnail.
    private var preview: PlatformImage? {
        guard resolution == .large, let source else { return nil }
        return ArtworkImageCache.shared.preview(for: source)
    }

    private func keepPreview(_ image: PlatformImage) {
        guard resolution != .large, let source else { return }
        ArtworkImageCache.shared.insertPreview(image, for: source)
    }

    var body: some View {
        let content = Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                artworkContent
            }
            .clipped()

        Group {
            if isCircular {
                content
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(colors.line, lineWidth: borderWidth)
                    )
            } else {
                content
                    .clipShape(RoundedRectangle(cornerRadius: effectiveCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: effectiveCornerRadius, style: .continuous)
                            .strokeBorder(colors.line, lineWidth: borderWidth)
                    )
            }
        }
        .accessibilityHidden(true)
        .task(id: cacheKey) {
            await loadArtwork()
        }
    }

    @ViewBuilder
    private var artworkContent: some View {
        if let image = displayedImage {
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
                .opacity(imageOpacity)
                // The image fades in over its placeholder: alone, it would leave a hole first.
                .background { if loadedKey == cacheKey { loadingPlaceholder } }
        } else if cacheKey == nil || loadState == .missing {
            missingPlaceholder
        } else {
            loadingPlaceholder
        }
    }

    /// Quiet surface shown while an image is actively fetching (never flashes a musical note).
    private var loadingPlaceholder: some View {
        colors.artworkFallback
    }

    /// Explicit placeholder shown only when no artwork URL exists or loading fails.
    private var missingPlaceholder: some View {
        ZStack {
            colors.artworkFallback
            Image(systemName: "music.note")
                .font(placeholderIconFont)
                .foregroundStyle(colors.secondaryForeground)
        }
    }

    private var placeholderIconFont: Font {
        switch resolution {
        case .sized:
            return .body
        case .large:
            return .largeTitle
        }
    }

    @MainActor
    private func loadArtwork() async {
        guard let key = cacheKey else {
            loadedImage = nil
            loadedKey = nil
            loadState = .missing
            imageOpacity = 1
            return
        }

        if let cached = ArtworkImageCache.shared.image(forKey: key) {
            keepPreview(cached)
            loadedImage = cached
            loadedKey = key
            loadState = .loaded
            imageOpacity = 1
            return
        }

        if loadedKey != key {
            loadedImage = nil
            loadedKey = nil
            imageOpacity = 1
        }
        loadState = .loading

        let fetched: PlatformImage?
        if let primary = primaryURLString {
            var limit: Int?
            if case let .sized(points) = resolution { limit = max(1, Int((points * displayScale).rounded())) }
            let offline = await Task.detached(priority: .utility) { [source, limit] in
                source.flatMap { OfflineArtwork.data(for: $0) }.flatMap { ArtworkDecoder.image($0, maxPixelSize: limit) }
            }.value
            if let offline { fetched = offline } else { fetched = await fetchRemoteImage(primary: primary) }
        } else if let fileURL = localFileURL {
            let limit = localPixelLimit
            fetched = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
                return ArtworkDecoder.image(data, maxPixelSize: limit)
            }.value
        } else {
            fetched = nil
        }

        guard !Task.isCancelled else { return }

        if let fetched {
            ArtworkImageCache.shared.insert(fetched, forKey: key)
            keepPreview(fetched)
            if reduceMotion || preview != nil {
                loadedImage = fetched
                loadedKey = key
                loadState = .loaded
                imageOpacity = 1
            } else {
                imageOpacity = 0
                loadedImage = fetched
                loadedKey = key
                loadState = .loaded
                withAnimation(.easeOut(duration: 0.18)) {
                    imageOpacity = 1
                }
            }
        } else {
            loadedImage = nil
            loadedKey = nil
            loadState = .missing
            imageOpacity = 1
        }
    }

    private func fetchRemoteImage(primary: String) async -> PlatformImage? {
        if let image = await downloadImage(urlString: primary) {
            return image
        }
        guard !Task.isCancelled,
              let fallback = ArtworkUrls.fallback(primary),
              fallback != primary else {
            return nil
        }
        return await downloadImage(urlString: fallback)
    }

    private func downloadImage(urlString: String) async -> PlatformImage? {
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard !Task.isCancelled else { return nil }
            let limit = localPixelLimit
            return await Task.detached(priority: .utility) {
                ArtworkDecoder.image(data, maxPixelSize: limit)
            }.value
        } catch {
            return nil
        }
    }
}
