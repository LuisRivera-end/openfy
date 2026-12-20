import Combine
import Foundation
import MediaPlayer
import UIKit

/// Lock screen / Control Center metadata and remote commands.
@MainActor
final class NowPlaying {
    struct Commands {
        var play: () -> Void
        var pause: () -> Void
        var toggle: () -> Void
        var next: () -> Void
        var previous: () -> Void
        var seek: (Double) -> Void
    }

    private var artworkTask: Task<Void, Never>?
    private var artworkSource: String?
    private var artwork: MPMediaItemArtwork?
    private var info: [String: Any] = [:]
    private weak var library: LibraryRepository?
    private var current: Track?
    private var motion: NowPlayingMotion?
    private var settings: AnyCancellable?

    func configure(_ commands: Commands, library: LibraryRepository? = nil) {
        self.library = library
        if #available(iOS 26.0, *) {
            let notifications = NotificationCenter.default
            settings = notifications.publisher(for: UserDefaults.didChangeNotification)
                .merge(with: notifications.publisher(for: UIAccessibility.reduceMotionStatusDidChangeNotification))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, self.current != nil, self.updateMotion() else { return }
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
                }
            // Start monitoring before MediaPlayer can ask for its first frame.
            _ = MotionNetwork.shared
        }
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { _ in commands.play(); return .success }
        center.pauseCommand.addTarget { _ in commands.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { _ in commands.toggle(); return .success }
        center.nextTrackCommand.addTarget { _ in commands.next(); return .success }
        center.previousTrackCommand.addTarget { _ in commands.previous(); return .success }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            commands.seek(event.positionTime)
            return .success
        }
        for command in [center.skipForwardCommand, center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand] {
            command.isEnabled = false
        }
    }

    func update(track: Track?, position: Double, duration: Double, playing: Bool, hasNext: Bool, hasPrevious: Bool) {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = track != nil
        current = track
        if #available(iOS 26.0, *) { _ = updateMotion() }
        guard let track else {
            artworkTask?.cancel()
            artworkSource = nil
            artwork = nil
            info = [:]
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artistLine
        info[MPMediaItemPropertyAlbumTitle] = track.album
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        if let artwork, artworkSource == track.artwork { info[MPMediaItemPropertyArtwork] = artwork } else { info[MPMediaItemPropertyArtwork] = nil }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        loadArtwork(for: track)
    }

    @available(iOS 26.0, *)
    private func updateMotion() -> Bool {
        let enabled = (UserDefaults.standard.object(forKey: "openfy.animatedArtwork") as? Bool ?? true)
            && !UIAccessibility.isReduceMotionEnabled
        let ambient = UserDefaults.standard.object(forKey: "openfy.ambientMotion") as? Bool ?? true
        let request = current.flatMap {
            NowPlayingMotion.selection(track: $0, enabled: enabled,
                                       supported: Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys),
                                       ambient: ambient)
        }
        let cover = ambient && request?.format == .tall ? current?.artwork : nil
        guard request != motion?.request || cover != motion?.coverSource else { return false }
        motion?.cancel()
        motion = nil
        info[MPNowPlayingInfoProperty3x4AnimatedArtwork] = nil
        info[MPNowPlayingInfoProperty1x1AnimatedArtwork] = nil
        if let request {
            let source = NowPlayingMotion(request: request, library: library, coverSource: cover) { [weak self] in
                await self?.artworkTask?.value
                guard let self, self.artworkSource == cover, let image = self.artwork else { return nil }
                return image.image(at: image.bounds.size)?.cgImage
            }
            motion = source
            let key = request.format == .tall ? MPNowPlayingInfoProperty3x4AnimatedArtwork
                                              : MPNowPlayingInfoProperty1x1AnimatedArtwork
            info[key] = source.artwork()
        }
        return true
    }

    private func loadArtwork(for track: Track) {
        guard track.artwork != artworkSource else { return }
        artworkSource = track.artwork
        artwork = nil
        artworkTask?.cancel()
        guard let source = track.artwork, !source.isEmpty else { return }
        if !source.hasPrefix("https://") && !source.hasPrefix("http://") {
            let localURL: URL?
            if source.hasPrefix("file://"), let url = URL(string: source) {
                localURL = url
            } else if source.hasPrefix("/") {
                localURL = URL(fileURLWithPath: source)
            } else {
                localURL = (try? LibraryDatabase.filesRoot())?.appendingPathComponent(source, isDirectory: false)
            }
            guard let filePath = localURL?.path else { return }
            artworkTask = Task { [weak self] in
                let image = await Task.detached(priority: .utility) {
                    UIImage(contentsOfFile: filePath)
                }.value
                guard let image, !Task.isCancelled, let self, self.artworkSource == source else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.artwork = artwork
                self.info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
            }
            return
        }
        let candidates = [ArtworkUrls.large(source)] + [ArtworkUrls.fallback(ArtworkUrls.large(source))].compactMap { $0 }
        artworkTask = Task { [weak self] in
            for candidate in candidates {
                guard let url = URL(string: candidate), ProviderHTTP.isAllowed(url) else { continue }
                guard let (data, response) = try? await URLSession.shared.data(from: url),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let image = UIImage(data: data) else { continue }
                guard !Task.isCancelled, let self, self.artworkSource == source else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.artwork = artwork
                self.info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
                return
            }
        }
    }
}
