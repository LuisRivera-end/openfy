import Foundation

@MainActor final class SimulatedLinkDriver: LinkDriver {
    var onEvent: ((LinkDriverEvent) -> Void)?
    var peers = [LinkPeer(id: "mac", name: "MacBook Air", system: .mac, status: .online, capabilities: ["localTracks"]),
                 LinkPeer(id: "pc", name: "PC", system: .pc, status: .offline)]
    var state = RemoteState(track: .init(id: "youtube:abcdefghijk", title: "Horizonte", artist: "Openfy"),
                            status: .playing, position: 24, sampledAtMs: 1_794_578_400_000, duration: 180, volume: 0.6)
    private(set) var lastCommand: RemoteCommand?
    private(set) var lastHandoff: (String?,String?)?
    private(set) var running = false
    var result: CommandResult = .accepted

    func start() {
        running = true
        onEvent?(.peers(peers))
        publish()
    }

    func publish() {
        guard running, let peer = peers.first(where: \.canControl) else { return }
        onEvent?(.state(peerId: peer.id, state: state, offsetMs: 0))
    }

    func stop() { running = false; onEvent = nil }

    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult {
        guard running, peer.canControl else { return .unavailable }
        lastCommand = command
        guard result == .accepted else { return result }
        switch command {
        case .play: state.status = .playing
        case .pause: state.status = .paused
        case .toggle: state.status = state.status == .playing ? .paused : .playing
        case .favorite(let value): state.favorite = value
        case .seek(let seconds): state.position = seconds
        case .shuffle(let value): state.shuffle = value
        case .repeatMode(let value): state.repeatMode = value
        case .volume(let value): state.volume = value
        case .mute(let value): state.muted = value
        case .video(let value): state.videoMode = value
        case .bigPictureOpen, .bigPictureScene: state.bigPicture = true
        case .bigPictureClose: state.bigPicture = false
        case .playTracks(let tracks, let index):
            guard tracks.indices.contains(index) else { return .invalid }
            let track = tracks[index]
            state.track = .init(id: track.id, title: track.title, artist: track.artistLine)
            state.status = .playing
            state.position = 0
            state.queueRevision += 1
        case .queueAdd, .queueMove, .queuePlayNext, .queueRemove: state.queueRevision += 1
        case .next, .previous, .jump: state.position = 0
        }
        publish()
        return result
    }

    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws {
        guard running, (source == nil) != (target == nil) else { throw LinkFailure.unavailable }
        lastHandoff = (source?.id,target?.id)
        onEvent?(.localPlaying(target == nil && state.status == .playing))
    }
    func answerPairing(_ accepted: Bool) { onEvent?(.pairing(accepted ? .done : .failed(.rejected))) }
    func cancelPairing() { onEvent?(.pairing(.idle)) }
    func startImport(_ parts: Set<ImportPart>) async {
        if let part = ImportPart.allCases.first(where: parts.contains) {
            onEvent?(.transfer(.init(part: part, total: parts.count)))
        }
    }
    func cancelImport() { onEvent?(.transfer(nil)) }
    func unlink(_ peer: LinkPeer) async {
        peers.removeAll { $0.id == peer.id }
        onEvent?(.peers(peers))
    }
}
