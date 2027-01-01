import Foundation
import GRDB

enum PhonePlayback {
    static func remote(_ track: Track, records: [String: SongRecord], entry: String? = nil) throws -> RemoteTrack {
        let clean = try track.forLink(hash: records[track.songId]?.hash?.lowercased())
        return .init(id: clean.songId, title: clean.title, artist: clean.artistLine, album: clean.album,
                     artwork: clean.artwork, hash: clean.portableHash, entry: entry)
    }

    static func queue(_ tracks: [Track], keys: [String], index: Int, revision: Int,
                      records: [String: SongRecord]) async throws -> RemoteQueue {
        guard !tracks.isEmpty else { return RemoteQueue(revision: revision) }
        guard tracks.indices.contains(index), tracks.count == keys.count else { throw LinkFailure.staleQueue }
        let start = max(0, min(index - LinkLimits.queue / 2, tracks.count - LinkLimits.queue))
        let end = min(tracks.count, start + LinkLimits.queue)
        let entries = try (start..<end).map { try remote(tracks[$0], records: records, entry: keys[$0]) }
        return RemoteQueue(entries: entries, index: index - start, revision: revision)
    }

    static func map(_ command: RemoteCommand, using transform: (Track) throws -> Track) rethrows -> RemoteCommand {
        switch command {
        case .queuePlayNext(let tracks): return .queuePlayNext(try tracks.map(transform))
        case .queueAdd(let tracks): return .queueAdd(try tracks.map(transform))
        case .playTracks(let tracks, let index): return .playTracks(try tracks.map(transform), startAt: index)
        default: return command
        }
    }

    static func resolve(_ command: RemoteCommand, songs: [SongRecord]) async -> RemoteCommand {
        switch command {
        case .queuePlayNext, .queueAdd, .playTracks: break
        default: return command
        }
        var index: [String: SongRecord] = [:]
        for song in songs where song.isLocal {
            if let hash = song.hash { index[hash.lowercased()] = song }
        }
        return map(command) { item in
            guard let hash = item.portableHash, let row = index[hash] else { return item }
            return row.track ?? item
        }
    }

    static func outgoing(_ command: RemoteCommand, records: [String: SongRecord]) async throws -> RemoteCommand {
        let safe = try map(command) { try $0.forLink(hash: records[$0.songId]?.hash?.lowercased()) }
        guard safe.valid else { throw LinkFailure.invalid }
        return safe
    }

    static func lines(_ result: LyricsResult) async -> [LinkLyric] {
        guard result.status != .error else { return [] }
        if result.lines.isEmpty {
            return result.plainText.split(separator: "\n").map { LinkLyric(startMs: 0, text: String($0)) }
        }
        return result.lines.compactMap { line in
            guard let time = Int64(exactly: (line.time * 1000).rounded()) else { return nil }
            return .init(startMs: max(0, time), text: line.text)
        }
    }

    // LocalPlayback's synchronous favorite hook is for UI actions. Link writes through GRDB's async writer.
    static func favorite(_ wanted: Bool, track: Track, database: LibraryDatabase, root: URL) async throws -> Bool {
        try await database.writer.write { db -> Bool in
            var existing = try SongRecord.fetchOne(db, key: track.songId)
            if existing == nil, let hash = track.portableHash {
                existing = try SongRecord.fetchOne(db, sql: "SELECT * FROM songs WHERE source='local' AND lower(hash)=?",
                                                   arguments: [hash])
            }
            guard (existing?.favorite ?? false) != wanted else { return false }
            var row: SongRecord
            if let existing { row = existing }
            else {
                guard track.source == "youtube", ListeningEntryCodec.isValidYouTubeVideoId(track.videoId) else {
                    throw LinkFailure.fileOnOtherDevice
                }
                let value = YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists,
                    album: track.album, artwork: SyncValidation.artwork(track.artwork) ? track.artwork : nil,
                    duration: track.duration)
                row = try LibraryRepository.upsertRemoteSong(value, in: db, filesRoot: root, forceSaved: true)
            }
            row.favorite = wanted
            if wanted { row.saved = true }
            try row.save(db)
            guard !row.isLocal, let song = LibraryRepository.youtubeSong(from: row) else { return false }
            let payload = SyncFavoritePayload(song: song, favorite: wanted)
            try SyncJournal.append(db, kind: .favorite, id: row.id, payload: SyncJournal.encode(payload), now: PhoneTime.now)
            return true
        }
    }
}

@MainActor
final class PhonePeer {
    let link: SyncLink
    let uploader: FileUploader
    let reader: PhoneRangeLoader
    var channel: LinkChannelClient?
    var clock = LinkClock()
    var ping: Int64?
    var online = false
    var capabilities = Set<String>()
    var revision = 0
    var queueSent: Int?
    var lyricsSent: String?
    var loop: Task<Void, Never>?
    var heartbeat: Task<Void, Never>?
    var publisher: Task<Void, Never>?
    var dirty = false
    var libraryChanged = false
    var pages = PhonePlaylistPages()
    var playlistSend: Task<Void, Never>?
    var playlistApply: Task<Void, Never>?
    var applyAgain = false
    var needsPages = true
    var shareLibrary = false

    func stopPages(discard: Bool) {
        playlistSend?.cancel()
        playlistSend = nil
        needsPages = true
        pages.resetPartial()
        if discard {
            playlistApply?.cancel()
            playlistApply = nil
            pages = PhonePlaylistPages()
        }
    }
    var answers: [UUID: CommandResult] = [:]
    var answerOrder: [UUID] = []
    private var pending: [UUID: (CheckedContinuation<CommandResult, Never>, Task<Void, Never>)] = [:]

    init(_ link: SyncLink, database: LibraryDatabase, root: URL) {
        self.link = link
        uploader = FileUploader(database: database, root: root)
        reader = PhoneRangeLoader(link: link)
    }

    func remember(_ result: CommandResult, id: UUID) {
        if answerOrder.count >= 512 { answers[answerOrder.removeFirst()] = nil }
        answerOrder.append(id)
        answers[id] = result
    }

    func command(_ command: RemoteCommand) async -> CommandResult {
        guard online, let channel, pending.count < 32 else { return .unavailable }
        let id = UUID()
        let message = LinkEnvelope(type: .command, body: .init(commandId: id, expectedRevision: revision, command: command))
        return await withCheckedContinuation { continuation in
            let task = Task { [weak self] in
                do {
                    try await channel.send(message)
                    try await Task.sleep(for: .seconds(8))
                } catch {}
                self?.complete(id, .unavailable)
            }
            pending[id] = (continuation, task)
        }
    }

    func complete(_ id: UUID, _ result: CommandResult) {
        if let (reply, timeout) = pending.removeValue(forKey: id) {
            timeout.cancel()
            reply.resume(returning: result)
        }
    }

    private var cancellations: [String: Task<Void, Never>] = [:]

    func cancelFile(_ hash: String) {
        guard let channel, online, cancellations[hash] == nil, cancellations.count < 16 else { return }
        cancellations[hash] = Task { [weak self] in
            try? await channel.send(.init(type: .fileCancel, body: .init(hash: hash)))
            if self?.channel === channel { self?.cancellations[hash] = nil }
        }
    }

    func disconnect() {
        for task in cancellations.values { task.cancel() }
        cancellations.removeAll()
        stopPages(discard: false)
        online = false
        heartbeat?.cancel()
        heartbeat = nil
        publisher?.cancel()
        publisher = nil
        queueSent = nil
        lyricsSent = nil
        ping = nil
        clock = LinkClock()
        uploader.pause()
        channel?.cancel()
        channel = nil
        for id in Array(pending.keys) { complete(id, .unavailable) }
    }

    func close() {
        loop?.cancel()
        loop = nil
        disconnect()
        stopPages(discard: true)
        reader.close()
        uploader.close()
    }
}
