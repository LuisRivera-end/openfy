import AVFoundation
import MediaPlayer
import UIKit

/// One lazy load per album, shared by the two independent MediaPlayer callbacks.
@MainActor
final class NowPlayingMotion {
    struct Asset {
        let url: URL
        let preview: UIImage
    }

    let request: MotionRequest
    let coverSource: String?
    private let loadCover: @MainActor () async -> CGImage?
    private let lease: MotionArtStore.Lease
    private let store: MotionArtStore
    private weak var library: LibraryRepository?
    private var task: Task<Asset?, Never>?
    private var cancelled = false
    private var still: UIImage?

    init(request: MotionRequest, library: LibraryRepository?, store: MotionArtStore = .shared,
         coverSource: String? = nil, loadCover: @escaping @MainActor () async -> CGImage? = { nil }) {
        self.request = request
        self.library = library
        self.store = store
        self.coverSource = coverSource
        self.loadCover = loadCover
        lease = MotionArtStore.Lease(request, cover: coverSource)
    }

    @available(iOS 26.0, *)
    static func selection(track: Track, enabled: Bool, supported: Set<String>, ambient: Bool = true) -> MotionRequest? {
        guard enabled else { return nil }
        let format: MotionRequest.Format
        if supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
            format = .tall
        } else if supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            format = .square
        } else {
            return nil
        }
        let request = MotionRequest(artist: track.artists.first ?? "", album: track.album, format: format)
        let canRender = ambient && format == .tall && track.artwork?.isEmpty == false
        return request.valid || canRender ? request : nil
    }

    @available(iOS 26.0, *)
    func artwork() -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: lease.key + (lease.ambientKey ?? ""),
            previewImageRequestHandler: { [weak self] _ in await self?.preview() },
            videoAssetFileURLRequestHandler: { [weak self] _ in await self?.asset()?.url }
        )
    }

    /// A cached editorial video has its own first frame. Otherwise provide the
    /// cover immediately, independently of catalog lookup and video encoding.
    func preview() async -> UIImage? {
        guard !cancelled else { return nil }
        if let still { return still }
        if lease.ambientKey != nil, request.format == .tall, !(await store.hasVideo(request)),
           let cover = await loadCover(), !cancelled,
           let frame = await Task.detached(priority: .userInitiated, operation: {
               try? LockScreenAmbient(cover: cover).preview()
           }).value {
            guard !cancelled else { return nil }
            if let still { return still }
            let image = UIImage(cgImage: frame)
            still = image
            return image
        }
        return await asset()?.preview
    }

    func cancel() {
        still = nil
        cancelled = true
        task?.cancel()
        task = nil
    }

    func asset(wifi: Bool? = nil) async -> Asset? {
        guard !cancelled else { return nil }
        if let task { return await task.value }
        let allowed = wifi ?? MotionNetwork.shared.allowed
        let songs = library?.songs ?? []
        let load = Task { [store, request, lease, loadCover] () -> Asset? in
            if let url = await store.resolve(request, wifi: allowed, songs: songs, lease: lease),
               let asset = await Self.read(url, format: request.format, store: store) {
                return asset
            }
            guard !Task.isCancelled, lease.ambientKey != nil, request.format == .tall,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled,
                  ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
                  let cover = await loadCover(),
                  let url = await store.ambient(lease: lease, cover: cover, songs: songs) else { return nil }
            return await Self.read(url, format: .tall, store: store)
        }
        task = load
        let result = await load.value
        guard !cancelled else { return nil }
        if let result { still = result.preview } else { task = nil }
        return result
    }

    private static func read(_ url: URL, format: MotionRequest.Format, store: MotionArtStore) async -> Asset? {
        guard !Task.isCancelled else { return nil }
        do {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            let (frame, _) = try await generator.image(at: .zero)
            guard !Task.isCancelled else { return nil }
            let valid = format == .tall ? frame.width * 4 == frame.height * 3 : frame.width == frame.height
            guard valid else { throw MotionFailure.invalid }
            return Asset(url: url, preview: UIImage(cgImage: frame))
        } catch {
            if !Task.isCancelled {
                await store.discard(url)
                await store.report("Video frame read failed", error: error)
            }
            return nil
        }
    }
}
