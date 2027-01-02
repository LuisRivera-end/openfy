import Foundation

/// Values exchanged with the bundled page and with other foreground Openfy devices.
enum SocialWire {
    static let drawerWidth = 408
    static let service = "e8c70319-bc3b-458c-bfc8-1d580e7ffa14"
    static let characteristic = "f56f102a-de51-4d88-9746-3b2fba8729f0"
    static let prefix = "openfy-social:v1:"

    static func socialLink(_ raw: String) -> Bool {
        for prefix in ["openfy-social://profile/", "openfy-social://playlist/"] where raw.hasPrefix(prefix) {
            return token(String(raw.dropFirst(prefix.count))) != nil
        }
        return false
    }

    static func token(_ value: String) -> Data? {
        let bytes = Array(value.utf8)
        guard bytes.count == 32, bytes.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return Data(stride(from: 0, to: 32, by: 2).map { i in
            let pair = bytes[i...i + 1]
            return UInt8(String(decoding: pair, as: UTF8.self), radix: 16) ?? 0
        })
    }

    static func invitation(_ raw: String) -> Bool {
        raw.hasPrefix(prefix) && token(String(raw.dropFirst(prefix.count))) != nil
    }

    static func oauthURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "accounts.google.com" && url.user == nil &&
        url.password == nil && url.port == nil && url.path == "/o/oauth2/v2/auth" && url.query != nil
    }

    static let clipSeconds = 30
    static let progressMs = 125
    static func validCue(_ seconds: Int) -> Bool { (0...(86400 - clipSeconds)).contains(seconds) }

    static func video(_ id: String) -> Bool {
        id.utf8.count == 11 && id.range(of: "^[a-zA-Z0-9_-]{11}$", options: .regularExpression) != nil
    }

    /// Cover hosts accepted for songs that other people share.
    static func cover(_ raw: String) -> Bool {
        guard let url = URLComponents(string: raw), url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        return [".ytimg.com", ".googleusercontent.com", ".ggpht.com"].contains { host.hasSuffix($0) }
    }
    static func cover(video: String?) -> String? {
        guard let video, Self.video(video) else { return nil }
        return "https://i.ytimg.com/vi/" + video + "/hqdefault.jpg"
    }

    static func song(_ track: Track?) -> YouTubeSong? {
        guard let track, track.source == "youtube", video(track.videoId) else { return nil }
        return YouTubeSong(videoId: track.videoId, title: track.title, artists: track.artists,
                           album: track.album, artwork: track.artwork, duration: track.duration)
    }

    static func object(_ data: Data) throws -> Any { try JSONSerialization.jsonObject(with: data) }

    /// Filter again at the native boundary, before exchanging data with the embedded page.
    static func catalog(_ data: Data) throws -> [String: Any] {
        guard let root = try object(data) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        let raw = root["library"] as? [String: Any] ?? root
        func valid(_ song: [String: Any]) -> Bool {
            (song["source"] as? String ?? "youtube") == "youtube" && video(song["videoId"] as? String ?? "")
        }
        let songs = (raw["songs"] as? [[String: Any]] ?? []).filter(valid)
        let allowed = Set(songs.compactMap { ($0["videoId"] as? String).map { "youtube:" + $0 } })
        let playlists: [[String: Any]] = (raw["playlists"] as? [[String: Any]] ?? []).compactMap { list in
            guard let ids = list["trackIds"] as? [String], let id = list["id"] as? String,
                  let name = list["name"] as? String, UUID(uuidString: id) != nil else { return nil }
            let result = ids.filter(allowed.contains)
            guard ids.isEmpty || !result.isEmpty else { return nil }
            return ["id": id, "name": name, "trackIds": result]
        }
        let albums: [[String: Any]] = (raw["savedAlbums"] as? [[String: Any]] ?? []).compactMap { album in
            var output = album
            let tracks = (album["songs"] as? [[String: Any]] ?? []).filter(valid)
            guard !tracks.isEmpty else { return nil }
            output["songs"] = tracks
            return output
        }
        return ["songs": songs, "favorites": (raw["favorites"] as? [String] ?? []).filter(allowed.contains),
                "playlists": playlists, "savedAlbums": albums]
    }
}
