import Foundation
import GRDB

/// Supplements the shared YouTube-only journal. The journal remains authoritative for
/// identity, name, deletion and order of YouTube songs. No local row id crosses the wire.
struct MacPlaylistPages: Sendable {
    struct Page: Sendable {
        let id: String
        let revision: Int
        let count: Int
        var keys: [String]
    }

    private var partial: Page?
    private(set) var complete: [String: Page] = [:]
    private var entries = 0

    mutating func resetPartial() { partial = nil }

    mutating func accept(_ body: LinkBody) throws -> Bool {
        guard let id = body.trackId, UUID(uuidString: id) != nil,
              let revision = body.revision, revision >= 0,
              let index = body.index, let total = body.total, (1...20_000).contains(total),
              let rows = body.entries, (1...LinkLimits.queue).contains(rows.count),
              (0...total).contains(index), rows.count <= total - index else { throw LinkFailure.invalid }
        if index == 0 { partial = Page(id: id, revision: revision, count: total, keys: []) }
        guard partial?.id == id, partial?.revision == revision, partial?.count == total,
              partial?.keys.count == index else { throw LinkFailure.invalid }
        for row in rows {
            if let hash = row.hash, LinkLimits.hash(hash), row.id == "portable:" + hash {
                partial?.keys.append(row.id)
            } else if row.id.hasPrefix("youtube:"), ListeningEntryCodec.isValidYouTubeVideoId(String(row.id.dropFirst(8))) {
                partial?.keys.append(row.id)
            } else { partial = nil; throw LinkFailure.invalid }
        }
        guard let page = partial, page.keys.count == total else { return false }
        partial = nil
        let next = entries - (complete[id]?.count ?? 0) + total
        guard next <= 40_000, complete.count < 500 || complete[id] != nil else { throw LinkFailure.limit }
        entries = next
        complete[id] = page
        return true
    }

    mutating func applied(_ page: Page) {
        guard let current = complete[page.id], current.revision == page.revision,
              current.keys == page.keys else { return }
        entries -= current.count
        complete[page.id] = nil
    }

    static func apply(_ page: Page, database: LibraryDatabase, device: String) async throws -> LinkedPlaylist.Outcome {
        try await database.writer.write { db in
            try Task.checkCancellation()
            guard try Int.fetchOne(db, sql: "SELECT 1 FROM sync_devices WHERE id=? AND revoked=0 AND syncLibrary=1",
                                   arguments: [device]) != nil else { return .waiting }
            return try LinkedPlaylist.apply(db, id: page.id, keys: page.keys, peer: device)
        }
    }

    static func send(_ lists: [PlaylistRecord], records: [String: SongRecord], known: Set<String> = [], socket: LinkChannelServer) async throws {
        for list in lists where !list.localOnly {
            try Task.checkCancellation()
            let keys = list.entryIds
            guard keys.count <= 20_000, known.contains(list.id) || keys.contains(where: { records[$0]?.isLocal == true }),
                  let revision = Int(exactly: list.revision) else { continue }
            var index = 0
            while index < keys.count {
                try Task.checkCancellation()
                let end = min(index + LinkLimits.queue, keys.count)
                var rows = [RemoteTrack]()
                for key in keys[index..<end] {
                    guard let song = records[key], let track = song.track,
                          let row = try? MacRemotePlayback.track(track, records: records) else { break }
                    rows.append(row)
                }
                guard rows.count == end - index else { break }
                var message: LinkEnvelope
                repeat {
                    message = LinkEnvelope(type: .libraryChanged, body: .init(entries: rows, index: index,
                        revision: revision, trackId: list.id, total: keys.count))
                    if (try? message.encoded()) != nil { break }
                    rows.removeLast((rows.count + 1) / 2)
                } while !rows.isEmpty
                guard !rows.isEmpty else { break }
                socket.enqueue(message)
                index += rows.count
                try await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

extension MacLinkDriver {
    func sendPlaylists(to peer: MacLinkPeer) {
        peer.playlistSend?.cancel()
        guard active, peer.value.canControl, peer.value.preferences.syncLibrary,
              peer.value.capabilities.contains("localTracks"), let socket = peer.channel else { return }
        let lists = services.library.playlists
        let records = services.library.songsById
        let database = services.database
        let device = peer.value.id
        peer.playlistSend = Task {
            do {
                let known = try await database.writer.read { try LinkedPlaylist.known($0, peer: device) }
                try await MacPlaylistPages.send(lists, records: records, known: known, socket: socket)
            }
            catch { return }
        }
    }

    func applyPlaylists(_ peer: MacLinkPeer) {
        guard active, peer.value.preferences.syncLibrary, !peer.pages.complete.isEmpty else { return }
        if peer.playlistApply != nil { peer.applyAgain = true; return }
        let database = services.database
        let device = peer.value.id
        peer.playlistApply = Task { [weak peer, weak self] in
            guard let peer else { return }
            defer { peer.playlistApply = nil }
            var changed = false
            repeat {
                peer.applyAgain = false
                for page in peer.pages.complete.values {
                    guard !Task.isCancelled, self?.active == true, peer.value.preferences.syncLibrary else { return }
                    do {
                        let outcome = try await MacPlaylistPages.apply(page, database: database, device: device)
                        if outcome != .waiting { peer.pages.applied(page) }
                        if outcome == .changed { changed = true }
                    } catch { if !Task.isCancelled { self?.onEvent?(.failure(.unavailable)) } }
                }
            } while peer.applyAgain
            // The other device learns what both have now. Its answer changes nothing here, so this ends.
            if changed { self?.sendPlaylists(to: peer) }
        }
    }
}
