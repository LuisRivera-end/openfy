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

    func configure(_ commands: Commands) {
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
        guard let track else {
            info = [:]
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }
        info[MPMediaItemPropertyTitle] = track.title
        info[MPMediaItemPropertyArtist] = track.artistLine
        info[MPMediaItemPropertyAlbumTitle] = track.album
        info[MPMediaItemPropertyPlaybackDuration] = duration > 0 ? duration : (track.duration ?? 0)
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        if let artwork, artworkSource == track.artwork { info[MPMediaItemPropertyArtwork] = artwork } else { info[MPMediaItemPropertyArtwork] = nil }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
        loadArtwork(for: track)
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
