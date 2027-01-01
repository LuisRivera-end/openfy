import Foundation
import GRDB

enum MacRemotePlayback {
    static func track(_ item: Track, records: [String: SongRecord], entry: String? = nil) throws -> RemoteTrack {
        let value = try item.forLink(hash: records[item.songId]?.hash?.lowercased())
        return .init(id: value.songId, title: value.title, artist: value.artistLine, album: value.album,
                     artwork: value.artwork, hash: value.portableHash, entry: entry)
    }

    static func queue(_ items: [Track], keys: [String], index: Int, revision: Int,
                      records: [String: SongRecord]) throws -> LinkEnvelope {
        guard items.count == keys.count, items.isEmpty ? index == 0 : items.indices.contains(index) else {
            throw LinkFailure.staleQueue
        }
        let first = max(0, min(index - LinkLimits.queue / 2, items.count - LinkLimits.queue))
        let last = min(items.count, first + LinkLimits.queue)
        let entries = try (first..<last).map { try track(items[$0], records: records, entry: keys[$0]) }
        return .init(type: .queue, body: .init(entries: entries, index: items.isEmpty ? 0 : index - first,
                                             revision: revision))
    }

    static func map(_ command: RemoteCommand, _ transform: (Track) throws -> Track) rethrows -> RemoteCommand {
        switch command {
        case .playTracks(let tracks, let start): return .playTracks(try tracks.map(transform), startAt: start)
        case .queueAdd(let tracks): return .queueAdd(try tracks.map(transform))
        case .queuePlayNext(let tracks): return .queuePlayNext(try tracks.map(transform))
        default: return command
        }
    }

    static func resolve(_ command: RemoteCommand, songs: [SongRecord]) async -> RemoteCommand {
        var records: [String: SongRecord] = [:]
        for song in songs where song.isLocal {
            if let hash = song.hash { records[hash.lowercased()] = song }
        }
        return map(command) { track in
            guard let hash = track.portableHash else { return track }
            return records[hash]?.track ?? track
        }
    }

    static func outgoing(_ command: RemoteCommand, records: [String: SongRecord]) async throws -> RemoteCommand {
        let result = try map(command) { try $0.forLink(hash: records[$0.songId]?.hash?.lowercased()) }
        guard result.valid else { throw LinkFailure.invalid }
        _ = try MacLinkWire.encode(.init(type: .command, body: .init(commandId: UUID(), expectedRevision: Int.max,
                                                                     command: result)))
        return result
    }

    static func lyrics(_ words: LyricsResult, id: String) async -> LinkEnvelope? {
        let lines: [LinkLyric]
        if words.status == .error {
            lines = []
        } else if words.lines.isEmpty {
            lines = words.plainText.split(separator: "\n").map { .init(startMs: 0, text: String($0)) }
        } else {
            lines = words.lines.compactMap {
                guard let time = Int64(exactly: ($0.time * 1000).rounded()), time <= 86_400_000 else { return nil }
                return LinkLyric(startMs: max(0, time), text: $0.text)
            }
        }
        let message = LinkEnvelope(type: .lyrics, body: .init(trackId: id, lines: lines))
        return (try? message.encoded()) == nil ? nil : message
    }

    /// The UI favorite API writes synchronously. Use the same projection and journal on GRDB's writer instead.
    static func favorite(_ wanted: Bool, track: Track, database: LibraryDatabase, root: URL) async throws -> Bool {
        try await database.writer.write { db in
            var row = try SongRecord.fetchOne(db, key: track.songId)
            if row == nil, let hash = track.portableHash {
                row = try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE hash=?", arguments: [hash])
            }
            guard (row?.favorite ?? false) != wanted else { return false }
            if row == nil, !track.isLocal, ListeningEntryCodec.isValidYouTubeVideoId(track.videoId) {
                let song = YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists,
                    album: track.album, artwork: SyncValidation.artwork(track.artwork) ? track.artwork : nil,
                    duration: track.duration)
                row = try LibraryRepository.upsertRemoteSong(song, in: db, filesRoot: root)
            }
            guard var record = row else { throw LinkFailure.fileOnOtherDevice }
            record.favorite = wanted
            if wanted { record.saved = true }
            try record.save(db)
            guard !record.isLocal, let song = LibraryRepository.youtubeSong(from: record) else { return false }
            let payload = SyncFavoritePayload(song: song, favorite: wanted)
            try SyncJournal.append(db, kind: .favorite, id: record.id,
                                   payload: SyncJournal.encode(payload), now: LinkTime.now)
            return true
        }
    }
}

@MainActor final class MacLinkPeer {
    var value: LinkPeer
    var channel: LinkChannelServer?
    var clock = LinkClock()
    var revision = 0
    var sentRevision: Int?
    var sentLyrics: String?
    var history = CommandHistory()
    var favoriteWork: [UUID: Task<CommandResult, Never>] = [:]
    var pages = MacPlaylistPages()
    var playlistApply: Task<Void, Never>?
    var playlistSend: Task<Void, Never>?
    var applyAgain = false
    private var awaiting: [UUID: (CheckedContinuation<CommandResult, Never>, Task<Void, Never>)] = [:]

    init(_ device: SyncDevice) {
        value = .init(id: device.id, name: device.name, system: .android, status: .offline,
                      preferences: device.preferences)
    }

    func send(_ command: RemoteCommand) async -> CommandResult {
        guard let channel, value.canControl, awaiting.count < 32 else { return .unavailable }
        let id = UUID()
        let message = LinkEnvelope(type: .command, body: .init(commandId: id, expectedRevision: revision, command: command))
        return await withCheckedContinuation { reply in
            let timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                self?.complete(id, .unavailable)
            }
            awaiting[id] = (reply, timeout)
            channel.enqueue(message)
        }
    }

    func complete(_ id: UUID, _ result: CommandResult) {
        if let (reply, timeout) = awaiting.removeValue(forKey: id) {
            timeout.cancel()
            reply.resume(returning: result)
        }
    }

    func disconnect() {
        playlistSend?.cancel()
        playlistSend = nil
        pages.resetPartial()
        for id in Array(awaiting.keys) { complete(id, .unavailable) }
        channel = nil
        value.status = value.system == .iphone ? .suspended : .offline
        clock = LinkClock()
        sentRevision = nil
        sentLyrics = nil
    }

    func close() {
        playlistApply?.cancel()
        playlistApply = nil
        channel?.close()
        disconnect()
        for work in favoriteWork.values { work.cancel() }
        favoriteWork.removeAll()
    }
}
