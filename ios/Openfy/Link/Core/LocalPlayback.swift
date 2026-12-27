import Combine
import Foundation

/// The only translation between the player of this device and the state and commands Openfy Link shares.
@MainActor
@Observable
final class LocalPlayback {
    // Position is read apart, so a view that shows the song does not redraw on every tick.
    var state: RemoteState { snapshot(position: 0, sampledAtMs: 0) }
    var position: Double { playback.songPosition }
    var isBigPictureOpen = false

    /// Scenes and full screen belong to each app's windows.
    @ObservationIgnored var onBigPicture: ((RemoteCommand) -> Bool)?
    /// A phone whose volume only its buttons can change reports nil.
    @ObservationIgnored private let controlsVolume: Bool
    @ObservationIgnored private let playback: PlaybackController
    @ObservationIgnored private let library: LibraryRepository
    @ObservationIgnored private let musicVideo: MusicVideoPlayer
    @ObservationIgnored private var changes: Set<AnyCancellable> = []
    private var favorites: Set<String> = []
    private var volume: Float = 1
    private var muted = false
    private var videoMode = false

    init(playback: PlaybackController, library: LibraryRepository, musicVideo: MusicVideoPlayer, controlsVolume: Bool) {
        self.playback = playback
        self.library = library
        self.musicVideo = musicVideo
        self.controlsVolume = controlsVolume
        library.$favoriteIds.removeDuplicates().sink { [weak self] in self?.favorites = $0 }.store(in: &changes)
        playback.$volume.removeDuplicates().sink { [weak self] in self?.volume = $0 }.store(in: &changes)
        playback.$isMuted.removeDuplicates().sink { [weak self] in self?.muted = $0 }.store(in: &changes)
        musicVideo.$isEnabled.removeDuplicates().sink { [weak self] in self?.videoMode = $0 }.store(in: &changes)
    }

    /// What the other device receives: a position with the moment it was read.
    func sample(now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> RemoteState {
        snapshot(position: position, sampledAtMs: now)
    }

    private func snapshot(position: Double, sampledAtMs: Int64) -> RemoteState {
        var state = RemoteState()
        if let track = playback.current {
            state.track = RemoteTrack(id: track.songId, title: track.title, artist: track.artistLine,
                                      album: track.album, artwork: track.artwork)
            state.favorite = favorites.contains(track.songId)
        }
        switch playback.status {
        case .idle: state.status = .idle
        case .loading: state.status = .loading
        case .playing: state.status = .playing
        case .paused: state.status = .paused
        case .failed: state.status = .failed
        }
        state.position = position
        state.sampledAtMs = sampledAtMs
        state.duration = playback.duration
        state.shuffle = playback.shuffleMode
        state.repeatMode = playback.repeatMode
        state.volume = controlsVolume ? volume : nil
        state.muted = muted
        state.videoMode = videoMode
        state.bigPicture = isBigPictureOpen
        state.queueRevision = playback.queueRevision
        return state
    }

    @discardableResult
    func perform(_ command: RemoteCommand) -> CommandResult {
        guard !command.needsVolumeControl || controlsVolume else { return .unsupported }
        switch command {
        case .play: playback.play()
        case .pause: playback.pause()
        case .toggle: playback.togglePlayPause()
        case .next: playback.next()
        case .previous: playback.previous()
        case .seek(let seconds): playback.seek(to: seconds)
        case .shuffle(let mode): playback.setShuffleMode(mode)
        case .repeatMode(let mode): playback.setRepeatMode(mode)
        case .favorite(let wanted): return setFavorite(wanted)
        case .jump(let id):
            guard playback.queueEntryKeys.contains(id) else { return .staleQueue }
            playback.jump(toEntry: id)
        case .queueMove(let id, let before):
            let upcoming = playback.upcoming
            guard let from = upcoming.firstIndex(where: { $0.id == id }) else { return .staleQueue }
            let destination = before.map { target in upcoming.firstIndex { $0.id == target } } ?? upcoming.count
            guard let destination else { return .staleQueue }
            playback.moveUpcoming(fromOffsets: IndexSet(integer: from), toOffset: destination)
        case .queueRemove(let id):
            guard playback.upcoming.contains(where: { $0.id == id }) else { return .staleQueue }
            playback.removeUpcoming(id: id)
        case .queuePlayNext(let tracks): playback.locally { playback.playNext(tracks) }
        case .queueAdd(let tracks): playback.locally { playback.addToQueue(tracks) }
        case .playTracks(let tracks, let start):
            guard tracks.indices.contains(start) else { return .invalid }
            playback.locally { playback.play(tracks, startAt: start) }
        case .volume(let value): playback.setVolume(value)
        case .mute(let value): playback.setMuted(value)
        case .video(let value): musicVideo.setEnabled(value)
        case .bigPictureOpen, .bigPictureClose, .bigPictureScene:
            return onBigPicture?(command) == true ? .accepted : .unsupported
        }
        return .accepted
    }

    private func setFavorite(_ wanted: Bool) -> CommandResult {
        guard let track = playback.current else { return .unavailable }
        do {
            try library.setRemoteFavorite(wanted, for: track)
            return .accepted
        } catch {
            return .failed
        }
    }
}
