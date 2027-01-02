import Foundation

private extension KeyedDecodingContainer {
    /// The session sends some flags only when they are true.
    func flag(_ key: Key) -> Bool { (try? decodeIfPresent(Bool.self, forKey: key)) ?? false }
    func optional<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
}

struct SocialRelation: Decodable, Equatable, Sendable {
    var mine = false, follower = false, follows = false, requested = false, approved = false, friend = false
    private enum CodingKeys: String, CodingKey { case mine = "self", follower, follows, requested, approved, friend }
    init() {}
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mine = values.flag(.mine)
        follower = values.flag(.follower)
        follows = values.flag(.follows)
        requested = values.flag(.requested)
        approved = values.flag(.approved)
        friend = values.flag(.friend)
    }
}

struct SocialMood: Decodable, Equatable, Sendable {
    let color: String
    let effect: String?
    let speed: Double?
    let intensity: Double?
}

struct SocialList: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let count: Int
    let firstVideo: String?
    let link: String?
}

struct SocialPerson: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let handle: String
    let visibility: String?
    let avatar: String?
    let banner: String?
    let frames: Int?
    let online: Bool
    let rel: SocialRelation
    let now: YouTubeSong?
    let last: YouTubeSong?
    let color: String?
    let mood: SocialMood?
    let bio: String?
    let anthem: YouTubeSong?
    let start: Int?
    let followerCount: Int?
    let followingCount: Int?
    let link: String?
    let theme: [String: String]?
    let lists: [SocialList]

    var isPrivate: Bool { visibility == "private" }

    private enum CodingKeys: String, CodingKey {
        case id, name, handle, visibility, avatar, banner, frames, online, rel, now, last, color, mood, bio, anthem, start
        case followerCount, followingCount, link, theme, lists
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        handle = try values.decode(String.self, forKey: .handle)
        visibility = values.optional(.visibility)
        avatar = values.optional(.avatar)
        banner = values.optional(.banner)
        frames = values.optional(.frames)
        online = values.flag(.online)
        rel = values.optional(.rel) ?? SocialRelation()
        now = values.optional(.now)
        last = values.optional(.last)
        color = values.optional(.color)
        mood = values.optional(.mood)
        bio = values.optional(.bio)
        anthem = values.optional(.anthem)
        start = values.optional(.start)
        followerCount = values.optional(.followerCount)
        followingCount = values.optional(.followingCount)
        link = values.optional(.link)
        theme = values.optional(.theme)
        lists = values.optional(.lists) ?? []
    }
}

/// What the session wants on screen. It never carries credentials or the catalog.
struct SocialView: Decodable, Equatable, Sendable {
    static let panels: Set<String> = ["friends", "followers", "following", "incoming", "search", "near", "auth"]
    static let forms: Set<String> = ["auth", "near", "edit", "privacy", "account", "backup", "moderation", "collection",
                                     "playlist", "share"]
    let route: String
    let base: String
    let visit: Int
    let query: String
    let searched: Bool
    let list: String
    let signed: Bool
    let returning: Bool
    let owner: String?
    let lost: Bool
    let error: String
    let notice: String
    let pending: Bool
    let locked: Bool
    let sync: Bool
    let minutes: Int
    let paused: Bool
    let incoming: Int
    let moderator: Bool
    let cached: Bool
    let rows: [SocialPerson]
    let profile: SocialPerson?

    /// Forms that SwiftUI draws. The others still open a temporary page.
    static let nativeForms = ["auth", "edit", "privacy"]
    func drawsForm(_ name: String) -> Bool { Self.nativeForms.contains(name) }

    /// Friends, lists of people, search, nearby and sign-in live in the panel on the right.
    var showsPanel: Bool { Self.panels.contains(route) }
    /// The page that stays behind the panel or the sheet, if there is one.
    var page: String? {
        if showsPanel { return base.isEmpty ? nil : base }
        return route == "share" ? "mine" : route
    }
    var showsProfile: Bool { page == "mine" || page == "profile" }

    private enum CodingKeys: String, CodingKey {
        case route, base, visit, query, searched, list, signed, returning, owner, lost, error, notice, pending, locked, sync
        case minutes, paused, incoming, moderator, cached, rows, profile
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        route = try values.decode(String.self, forKey: .route)
        visit = try values.decode(Int.self, forKey: .visit)
        base = values.optional(.base) ?? ""
        query = values.optional(.query) ?? ""
        searched = values.flag(.searched)
        list = values.optional(.list) ?? ""
        signed = values.flag(.signed)
        returning = values.flag(.returning)
        owner = values.optional(.owner)
        lost = values.flag(.lost)
        error = values.optional(.error) ?? ""
        notice = values.optional(.notice) ?? ""
        pending = values.flag(.pending)
        locked = values.flag(.locked)
        sync = values.flag(.sync)
        minutes = values.optional(.minutes) ?? 0
        paused = values.flag(.paused)
        incoming = values.optional(.incoming) ?? 0
        moderator = values.flag(.moderator)
        cached = values.flag(.cached)
        rows = values.optional(.rows) ?? []
        profile = values.optional(.profile)
    }
}

/// The signed-in person, for the sidebar.
struct SocialIdentity: Decodable, Equatable, Sendable {
    let owner: String
    let name: String
    let handle: String
    let bio: String?
    let visibility: String?
    let anthem: YouTubeSong?
    let anthemStart: Int?
    let color: String?
    let avatar: String?
    let banner: String?
    let connected: Bool?
    let theme: [String: String]?
}

struct SocialStatus: Equatable, Sendable {
    var signed = false
    var hidden = false
    var enabled = false
    var expires: Double = 0
    var epoch: Int = 0
}

/// Keeps what plays during a private session out of Discord, also after the session ends, until another song starts.
/// Same rules as `SocialSelection` in `desktop/Openfy.Core/SocialContract.cs`.
struct SocialSelection: Equatable, Sendable {
    private var key: String?
    private var hidden = false
    private var epoch = 0
    private(set) var withheld = false

    mutating func privacy(_ active: Bool, epoch current: Int = 0) {
        hidden = active
        let changed = epoch > 0 && current > 0 && epoch != current
        if (active || changed) && key != nil { withheld = true }
        if current > 0 { epoch = current }
    }

    mutating func select(_ track: String?, entry: String) {
        let next = track.map { $0 + "\n" + entry }
        guard next != key else { return }
        key = next
        withheld = hidden
    }

    static func discordAllowed(preference: Bool, status: SocialStatus, now: Double, source: String?) -> Bool {
        preference && source != "local" && (!status.signed || (!status.hidden && status.enabled && status.expires > now))
    }
}

enum SocialRules {
    static let genericError = "No se pudo completar la operación en este equipo."

    static func valid(_ song: YouTubeSong) -> Bool {
        SocialWire.video(song.videoId) && !song.title.isEmpty && song.title.utf16.count <= 300
            && (song.duration.map { $0.isFinite && (0...86_400).contains($0) } ?? true)
    }

    static func cover(_ song: YouTubeSong) -> String {
        let hosts = [".ytimg.com", ".googleusercontent.com", ".ggpht.com"]
        if let raw = song.artwork, let url = URL(string: raw), url.scheme == "https", url.port == nil, url.user == nil,
           let host = url.host?.lowercased(), hosts.contains(where: host.hasSuffix) { return raw }
        return cover(video: song.videoId)
    }

    static func cover(video: String) -> String { "https://i.ytimg.com/vi/\(video)/hqdefault.jpg" }

    /// The button that follows, cancels or stops following, with the command it sends.
    static func follow(_ person: SocialPerson) -> (title: String, command: String) {
        if person.rel.requested { return ("Cancelar solicitud", "unfollow") }
        if person.rel.follower { return ("Dejar de seguir", "unfollow") }
        return (person.isPrivate ? "Solicitar seguimiento" : "Seguir", "follow")
    }
}
