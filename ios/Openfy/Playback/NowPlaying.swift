import Combine
import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#else
import AppKit
#endif

extension RepeatMode {
    var remoteType: MPRepeatType {
        switch self {
        case .off: return .off
        case .one: return .one
        case .all: return .all
        }
    }

    init?(remoteType: MPRepeatType) {
        switch remoteType {
        case .off: self = .off
        case .one: self = .one
        case .all: self = .all
        @unknown default: return nil
        }
    }
}

extension ShuffleMode {
    var remoteType: MPShuffleType { self == .off ? .off : .items }

    func applying(_ type: MPShuffleType) -> Self {
        // MediaPlayer has no smart mode. Preserve it on repeated enable requests.
        type == .off ? .off : (self == .smart ? .smart : .shuffle)
    }
}

extension LibraryRepository {
    func setRemoteFavorite(_ favorite: Bool, for track: Track) throws {
        guard isFavorite(track.songId) != favorite else { return }
        if songsById[track.songId] != nil {
            try toggleFavorite(id: track.songId)
        } else if track.source == "youtube", !track.videoId.isEmpty {
            try toggleFavorite(YouTubeSong(videoId: track.videoId, title: track.title,
                                          artists: track.artists, album: track.album,
                                          artwork: track.artwork, duration: track.duration))
        } else {
            throw LibraryError.notFound
        }
    }
}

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
        var shuffle: (MPShuffleType) -> Void
        var setRepeat: (RepeatMode) -> Void
    }

    private var artworkTask: Task<Void, Never>?
    private var upcoming: (source: String, task: Task<PlatformImage?, Never>)?
    private var artworkSource: String?
    private var artwork: MPMediaItemArtwork?
    private var info: [String: Any] = [:]
    private weak var library: LibraryRepository?
    private var current: Track?
    private var targets: [(MPRemoteCommand, Any)] = []
    #if os(iOS)
    private var motion: NowPlayingMotion?
    private var settings: AnyCancellable?
    #endif
    private var favorites: AnyCancellable?

    func configure(_ commands: Commands, library: LibraryRepository? = nil) {
        removeTargets()
        self.library = library
        favorites = library?.$favoriteIds.sink { [weak self] ids in
            self?.updateFavorite(ids)
        }
        #if os(iOS)
        if #available(iOS 26.0, macOS 26, *) {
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
        #endif
        let center = MPRemoteCommandCenter.shared()
        center.likeCommand.localizedTitle = String(localized: "Favorita")
        register(center.likeCommand) { [weak self] event in
            guard let event = event as? MPFeedbackCommandEvent,
                  let library = self?.library, let track = self?.current else { return .commandFailed }
            do {
                try library.setRemoteFavorite(!event.isNegative, for: track)
                return .success
            } catch {
                return .commandFailed
            }
        }
        register(center.changeShuffleModeCommand) { event in
            guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            commands.shuffle(event.shuffleType)
            return .success
        }
        register(center.changeRepeatModeCommand) { event in
            guard let event = event as? MPChangeRepeatModeCommandEvent,
                  let mode = RepeatMode(remoteType: event.repeatType) else { return .commandFailed }
            commands.setRepeat(mode)
            return .success
        }
        register(center.playCommand) { _ in commands.play(); return .success }
        register(center.pauseCommand) { _ in commands.pause(); return .success }
        register(center.togglePlayPauseCommand) { _ in commands.toggle(); return .success }
        register(center.nextTrackCommand) { _ in commands.next(); return .success }
        register(center.previousTrackCommand) { _ in commands.previous(); return .success }
        register(center.changePlaybackPositionCommand) { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            commands.seek(event.positionTime)
            return .success
        }
        for command in [center.skipForwardCommand, center.skipBackwardCommand, center.seekForwardCommand, center.seekBackwardCommand] {
            command.isEnabled = false
        }
    }

    private func updateFavorite(_ ids: Set<String>) {
        let command = MPRemoteCommandCenter.shared().likeCommand
        let active = current.map { ids.contains($0.songId) } ?? false
        if command.isActive != active { command.isActive = active }
    }

    func updateModes(shuffle: ShuffleMode, repeatMode: RepeatMode) {
        let center = MPRemoteCommandCenter.shared()
        if center.changeShuffleModeCommand.currentShuffleType != shuffle.remoteType {
            center.changeShuffleModeCommand.currentShuffleType = shuffle.remoteType
        }
        if center.changeRepeatModeCommand.currentRepeatType != repeatMode.remoteType {
            center.changeRepeatModeCommand.currentRepeatType = repeatMode.remoteType
        }
    }

    #if os(macOS)
    func setPlaybackState(_ status: PlaybackController.Status) {
        let center = MPNowPlayingInfoCenter.default()
        switch status {
        case .idle, .failed: center.playbackState = .stopped
        case .playing: center.playbackState = .playing
        case .paused, .loading: center.playbackState = .paused
        }
    }
    #endif

    func update(track: Track?, position: Double, duration: Double, playing: Bool, hasNext: Bool, hasPrevious: Bool) {
        let center = MPRemoteCommandCenter.shared()
        if center.nextTrackCommand.isEnabled != hasNext { center.nextTrackCommand.isEnabled = hasNext }
        if center.previousTrackCommand.isEnabled != (track != nil) { center.previousTrackCommand.isEnabled = track != nil }
        if current != track {
            current = track
            #if os(iOS)
            if #available(iOS 26.0, macOS 26, *) { _ = updateMotion() }
            #endif
        }
        let canLike = track.map {
            library != nil && (library?.songsById[$0.songId] != nil || ($0.source == "youtube" && !$0.videoId.isEmpty))
        } ?? false
        if center.likeCommand.isEnabled != canLike { center.likeCommand.isEnabled = canLike }
        updateFavorite(library?.favoriteIds ?? [])
        for command in [center.changeShuffleModeCommand as MPRemoteCommand, center.changeRepeatModeCommand]
            where command.isEnabled != (track != nil) {
            command.isEnabled = track != nil
        }
        guard let track else {
            artworkTask?.cancel()
            upcoming?.task.cancel()
            upcoming = nil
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
        loadArtwork(for: track)
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    private func register(_ command: MPRemoteCommand,
                          handler: @escaping @MainActor (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        let token = command.addTarget { [weak self] event in
            guard self != nil else { return .commandFailed }
            Task { @MainActor [weak self] in
                guard self?.targets.isEmpty == false else { return }
                _ = handler(event)
            }
            return .success
        }
        targets.append((command, token))
    }

    private func removeTargets() {
        for (command, token) in targets { command.removeTarget(token) }
        targets.removeAll()
    }

    func disconnect() {
        removeTargets()
        favorites?.cancel()
        artworkTask?.cancel()
        upcoming?.task.cancel()
        upcoming = nil
        artworkTask = nil
        current = nil
        artworkSource = nil
        artwork = nil
        info = [:]
        #if os(iOS)
        settings?.cancel()
        motion?.cancel()
        motion = nil
        #endif
    }

    func close() {
        disconnect()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    #if os(iOS)
    @available(iOS 26.0, macOS 26, *)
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

    #endif

    func prefetchArtwork(_ source: String?) {
        guard source != upcoming?.source else { return }
        upcoming?.task.cancel()
        upcoming = nil
        guard let source, !source.isEmpty, source != artworkSource,
              let cover = PlaybackCover(source), cover.cached == nil else { return }
        upcoming = (source, Task(priority: .utility) { await cover.load() })
    }

    private func loadArtwork(for track: Track) {
        guard track.artwork != artworkSource else { return }
        artworkSource = track.artwork
        artwork = nil
        artworkTask?.cancel()
        artworkTask = nil
        guard let source = track.artwork, let cover = PlaybackCover(source) else { return }
        let prefetched = upcoming?.source == source ? upcoming?.task : nil
        if prefetched != nil { upcoming = nil }
        // Publish a cached cover in the very same metadata update as the title.
        if let image = cover.cached {
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            return
        }
        if let thumbnail = cover.thumbnail {
            artwork = MPMediaItemArtwork(boundsSize: thumbnail.size) { _ in thumbnail }
        }
        artworkTask = Task { [weak self] in
            var image = await prefetched?.value
            if image == nil, !Task.isCancelled { image = await cover.load() }
            guard let image, !Task.isCancelled, let self, self.artworkSource == source else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.artwork = art
            self.info[MPMediaItemPropertyArtwork] = art
            MPNowPlayingInfoCenter.default().nowPlayingInfo = self.info
        }
    }
}

/// Use the same full-size and thumbnail keys as ArtworkView and AmbientCover.
struct PlaybackCover: Sendable {
    private let file: URL?
    private let source: String
    let key: String

    init?(_ source: String) {
        guard !source.isEmpty else { return nil }
        self.source = source
        if source.hasPrefix("https://") || source.hasPrefix("http://") {
            file = nil
            key = ArtworkUrls.large(source)
        } else {
            let url: URL?
            if source.hasPrefix("file://") { url = URL(string: source) }
            else if source.hasPrefix("/") { url = URL(fileURLWithPath: source) }
            else { url = PlatformArtwork.root.appendingPathComponent(source) }
            guard let url else { return nil }
            file = url
            key = "file:" + url.path
        }
    }

    var cached: PlatformImage? {
        if let image = ArtworkImageCache.shared.image(forKey: key) { return image }
        guard let file else { return nil }
        return ArtworkImageCache.shared.image(forKey: "thumbnail:1536:" + file.path)
    }

    var thumbnail: PlatformImage? {
        for size in [1024, 512, 256, 128] {
            let candidate = file.map { "thumbnail:\(size):" + $0.path } ?? ArtworkUrls.sized(source, px: size)
            if let candidate, let image = ArtworkImageCache.shared.image(forKey: candidate) { return image }
        }
        return nil
    }

    func load() async -> PlatformImage? {
        if let cached { return cached }
        if let file {
            guard !Task.isCancelled, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let image = ArtworkDecoder.image(data, maxPixelSize: 1536) else { return nil }
            ArtworkImageCache.shared.insert(image, forKey: "thumbnail:1536:" + file.path)
            return image
        }
        if let data = OfflineArtwork.data(for: source), let image = ArtworkDecoder.image(data, maxPixelSize: 1536) {
            ArtworkImageCache.shared.insert(image, forKey: key)
            return image
        }
        for candidate in [key, ArtworkUrls.fallback(key)].compactMap({ $0 }) {
            guard !Task.isCancelled, let url = URL(string: candidate), ProviderHTTP.isAllowed(url) else { continue }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled,
                  let image = ArtworkDecoder.image(data, maxPixelSize: 1536) else { continue }
            ArtworkImageCache.shared.insert(image, forKey: key)
            return image
        }
        return nil
    }
}
