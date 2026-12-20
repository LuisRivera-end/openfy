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
    private let lease: MotionArtStore.Lease
    private let store: MotionArtStore
    private weak var library: LibraryRepository?
    private var task: Task<Asset?, Never>?
    private var cancelled = false

    init(request: MotionRequest, library: LibraryRepository?, store: MotionArtStore = .shared) {
        self.request = request
        self.library = library
        self.store = store
        lease = MotionArtStore.Lease(request)
    }

    @available(iOS 26.0, *)
    static func selection(track: Track, enabled: Bool, supported: Set<String>) -> MotionRequest? {
        guard enabled, let album = track.album, let artist = track.artists.first else { return nil }
        let format: MotionRequest.Format
        if supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
            format = .tall
        } else if supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            format = .square
        } else {
            return nil
        }
        let request = MotionRequest(artist: artist, album: album, format: format)
        return request.valid ? request : nil
    }

    @available(iOS 26.0, *)
    func artwork() -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: lease.key,
            previewImageRequestHandler: { [weak self] _ in await self?.asset()?.preview },
            videoAssetFileURLRequestHandler: { [weak self] _ in await self?.asset()?.url }
        )
    }

    func cancel() {
        cancelled = true
        task?.cancel()
        task = nil
    }

    func asset(wifi: Bool? = nil) async -> Asset? {
        guard !cancelled else { return nil }
        if let task { return await task.value }
        let allowed = wifi ?? MotionNetwork.shared.allowed
        let songs = library?.songs ?? []
        let load = Task { [store, request, lease] () -> Asset? in
            guard let url = await store.resolve(request, wifi: allowed, songs: songs, lease: lease),
                  !Task.isCancelled else { return nil }
            do {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                let (frame, _) = try await generator.image(at: .zero)
                guard !Task.isCancelled else { return nil }
                let valid = request.format == .tall ? frame.width * 4 == frame.height * 3 : frame.width == frame.height
                guard valid else { throw MotionFailure.invalid }
                return Asset(url: url, preview: UIImage(cgImage: frame))
            } catch {
                if !Task.isCancelled { await store.discard(url) }
                return nil
            }
        }
        task = load
        let result = await load.value
        if result == nil { task = nil }
        return result
    }
}
