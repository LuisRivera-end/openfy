import Foundation

enum RemoteCommand: Codable, Equatable, Sendable {
    case play, pause, toggle, next, previous
    case seek(Double), shuffle(ShuffleMode), repeatMode(RepeatMode), favorite(Bool)
    case jump(String), queueMove(id: String, before: String?), queueRemove(String)
    case queuePlayNext([Track]), queueAdd([Track]), playTracks([Track], startAt: Int)
    case volume(Float), mute(Bool), video(Bool)
    case bigPictureOpen, bigPictureClose, bigPictureScene(String)

    var needsVolumeControl: Bool {
        switch self {
        case .volume, .mute: return true
        default: return false
        }
    }

    var valid: Bool {
        switch self {
        case .volume(let v): return (0...1).contains(v)
        case .seek(let seconds): return seconds.isFinite && seconds >= 0
        case .jump(let id), .queueRemove(let id), .bigPictureScene(let id): return !id.isEmpty
        case .queueMove(let id, let before): return !id.isEmpty && before != id && before != ""
        case .queuePlayNext(let tracks), .queueAdd(let tracks), .playTracks(let tracks, _):
            if case .playTracks(_, let start) = self, !tracks.indices.contains(start) { return false }
            return (1...LinkLimits.tracks).contains(tracks.count) && tracks.allSatisfy(\.linkSafe)
        default: return true
        }
    }

    enum Kind: String, Codable, CaseIterable {
        case play, pause, toggle, next, previous, seek, shuffle, repeatMode = "repeat", favorite, jump
        case queueMove = "queue.move", queueRemove = "queue.remove", queuePlayNext = "queue.playNext", queueAdd = "queue.add"
        case playTracks, volume, mute, video
        case bigPictureOpen = "bigPicture.open", bigPictureClose = "bigPicture.close", bigPictureScene = "bigPicture.scene"
    }
    private enum Key: CodingKey { case kind, value, id, before, tracks, startAt }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        switch try box.decode(Kind.self, forKey: .kind) {
        case .play: self = .play
        case .pause: self = .pause
        case .toggle: self = .toggle
        case .next: self = .next
        case .previous: self = .previous
        case .seek: self = .seek(try box.decode(Double.self, forKey: .value))
        case .shuffle: self = .shuffle(try box.decode(ShuffleMode.self, forKey: .value))
        case .repeatMode: self = .repeatMode(try box.decode(RepeatMode.self, forKey: .value))
        case .favorite: self = .favorite(try box.decode(Bool.self, forKey: .value))
        case .jump: self = .jump(try box.decode(String.self, forKey: .id))
        case .queueMove: self = .queueMove(id: try box.decode(String.self, forKey: .id), before: try box.decodeIfPresent(String.self, forKey: .before))
        case .queueRemove: self = .queueRemove(try box.decode(String.self, forKey: .id))
        case .queuePlayNext: self = .queuePlayNext(try box.decode([Track].self, forKey: .tracks))
        case .queueAdd: self = .queueAdd(try box.decode([Track].self, forKey: .tracks))
        case .playTracks: self = .playTracks(try box.decode([Track].self, forKey: .tracks), startAt: try box.decode(Int.self, forKey: .startAt))
        case .volume: self = .volume(try box.decode(Float.self, forKey: .value))
        case .mute: self = .mute(try box.decode(Bool.self, forKey: .value))
        case .video: self = .video(try box.decode(Bool.self, forKey: .value))
        case .bigPictureOpen: self = .bigPictureOpen
        case .bigPictureClose: self = .bigPictureClose
        case .bigPictureScene: self = .bigPictureScene(try box.decode(String.self, forKey: .id))
        }
        guard valid else { throw LinkFailure.invalid }
    }

    func encode(to encoder: Encoder) throws {
        guard valid else { throw LinkFailure.invalid }
        var box = encoder.container(keyedBy: Key.self)
        let kind: Kind
        switch self {
        case .play: kind = .play
        case .pause: kind = .pause
        case .toggle: kind = .toggle
        case .next: kind = .next
        case .previous: kind = .previous
        case .seek(let v): kind = .seek; try box.encode(v, forKey: .value)
        case .shuffle(let v): kind = .shuffle; try box.encode(v, forKey: .value)
        case .repeatMode(let v): kind = .repeatMode; try box.encode(v, forKey: .value)
        case .favorite(let v): kind = .favorite; try box.encode(v, forKey: .value)
        case .jump(let id): kind = .jump; try box.encode(id, forKey: .id)
        case .queueMove(let id, let before):
            kind = .queueMove
            try box.encode(id, forKey: .id)
            try box.encodeIfPresent(before, forKey: .before)
        case .queueRemove(let id): kind = .queueRemove; try box.encode(id, forKey: .id)
        case .queuePlayNext(let tracks): kind = .queuePlayNext; try box.encode(tracks, forKey: .tracks)
        case .queueAdd(let tracks): kind = .queueAdd; try box.encode(tracks, forKey: .tracks)
        case .playTracks(let tracks, let index):
            kind = .playTracks
            try box.encode(tracks, forKey: .tracks)
            try box.encode(index, forKey: .startAt)
        case .volume(let v): kind = .volume; try box.encode(v, forKey: .value)
        case .mute(let v): kind = .mute; try box.encode(v, forKey: .value)
        case .video(let v): kind = .video; try box.encode(v, forKey: .value)
        case .bigPictureOpen: kind = .bigPictureOpen
        case .bigPictureClose: kind = .bigPictureClose
        case .bigPictureScene(let id): kind = .bigPictureScene; try box.encode(id, forKey: .id)
        }
        try box.encode(kind, forKey: .kind)
    }
}

/// Owned by one peer. A duplicate returns its first result, even if the queue has advanced.
struct CommandHistory {
    private var results: [UUID: CommandResult] = [:]
    private var order: [UUID] = []

    mutating func perform(_ body: LinkBody, revision: Int, volumeAvailable: Bool,
                          execute: (RemoteCommand) -> CommandResult) -> CommandResult {
        guard let id = body.commandId, let command = body.command else { return .invalid }
        if let previous = results[id] { return previous }
        let result: CommandResult
        if !command.valid { result = .invalid }
        else if body.expectedRevision != revision { result = .staleQueue }
        else if command.needsVolumeControl, !volumeAvailable { result = .unsupported }
        else { result = execute(command) }
        if order.count >= 512 { results.removeValue(forKey: order.removeFirst()) }
        results[id] = result
        order.append(id)
        return result
    }
}
