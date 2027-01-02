import Foundation

typealias Fields = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func text(_ name: String) -> String { self[name] as? String ?? "" }
    func flag(_ name: String) -> Bool { self[name] as? Bool == true }
    func int(_ name: String) -> Int { self[name] as? Int ?? 0 }
    func number(_ name: String) -> Double? { (self[name] as? NSNumber)?.doubleValue }
    func object(_ name: String) -> [String: Any]? { self[name] as? [String: Any] }
    func objects(_ name: String) -> [[String: Any]] { self[name] as? [[String: Any]] ?? [] }
}

/// Public presentation of Friends. It never holds credentials or the catalog. Mirrors `view` in
/// social/windows/session.ts and FriendsModel.kt. Optional values are left out of the message.
struct FriendsView: Equatable, Sendable {
    static let drawers: Set<String> = ["friends", "followers", "following", "incoming", "search", "near", "auth"]

    var route = "", base = "", visit = 0, query = "", searched = false, list = "", form = false, native = false, nativeBase = false
    var me: FriendsMe?
    var signed = false, returning = false
    var owner: String?
    var lost = false, error = "", notice = "", pending = false, locked = false, sync = false
    var minutes = 0, paused = false, incoming = 0, moderator = false, cached = false
    var rows: [Person] = []
    var profile: Person?

    init?(_ data: Fields) {
        guard let route = data["route"] as? String, let visit = data["visit"] as? Int else { return nil }
        self.route = route
        self.visit = visit
        base = data.text("base"); query = data.text("query"); list = data.text("list")
        searched = data.flag("searched"); form = data.flag("form")
        native = data.flag("native"); nativeBase = data.flag("nativeBase")
        me = data.object("me").flatMap(FriendsMe.init)
        signed = data.flag("signed"); returning = data.flag("returning")
        owner = data["owner"] as? String
        lost = data.flag("lost"); error = data.text("error"); notice = data.text("notice")
        pending = data.flag("pending"); locked = data.flag("locked"); sync = data.flag("sync")
        minutes = data.int("minutes"); paused = data.flag("paused"); incoming = data.int("incoming")
        moderator = data.flag("moderator"); cached = data.flag("cached")
        rows = data.objects("rows").compactMap(Person.init)
        profile = data.object("profile").flatMap(Person.init)
    }

    var drawer: Bool { Self.drawers.contains(route) }
    /// The page under the side panel, or the page itself. The playlist picker floats over the own profile.
    var page: String {
        if !base.isEmpty { return base }
        if drawer { return "" }
        return route == "share" ? "mine" : route
    }
    /// SwiftUI draws this form. The others still open a temporary page.
    func nativeForm(_ name: String) -> Bool { name == route ? native : name == base && nativeBase }
    var profilePage: Bool { page == "mine" || page == "profile" }
}

struct FriendsMe: Equatable, Sendable {
    let id: String, name: String, avatar: String?, color: String?
    init?(_ data: Fields) {
        guard let id = data["id"] as? String else { return nil }
        self.id = id
        name = data.text("name"); avatar = data["avatar"] as? String; color = data["color"] as? String
    }
}

struct Relation: Equatable, Sendable {
    var me = false, follower = false, follows = false, requested = false, approved = false, friend = false
    init(_ data: Fields) {
        me = data.flag("self"); follower = data.flag("follower"); follows = data.flag("follows")
        requested = data.flag("requested"); approved = data.flag("approved"); friend = data.flag("friend")
    }
}

struct Mood: Equatable, Sendable {
    var color = "#30343b", effect = "still", speed = 1.0, intensity = 65.0
    init() {}
    init(_ data: Fields) {
        color = data["color"] as? String ?? color
        effect = data["effect"] as? String ?? effect
        speed = data.number("speed") ?? speed
        intensity = data.number("intensity") ?? intensity
    }
}

struct Tune: Equatable, Sendable {
    let videoId: String, title: String, artists: [String], artwork: String?, duration: Double?
    init?(_ data: Fields) {
        guard let video = data["videoId"] as? String, let title = data["title"] as? String else { return nil }
        videoId = video
        self.title = title
        artists = data["artists"] as? [String] ?? []
        artwork = data["artwork"] as? String
        duration = data.number("duration")
    }

    var caption: String { artists.isEmpty ? title : title + " · " + artists.joined(separator: ", ") }
    /// Seconds of the profile song that play, like `clipLength` in social/shared/anthem.ts.
    var clip: String {
        let limit = Double(SocialWire.clipSeconds)
        let seconds = min(duration.flatMap { $0 > 0 ? $0 : nil } ?? limit, limit)
        return seconds == seconds.rounded() ? String(Int(seconds)) : String(seconds)
    }
    var cover: String? {
        if let artwork, SocialWire.cover(artwork) { return artwork }
        return SocialWire.cover(video: videoId)
    }
}

struct SharedList: Equatable, Sendable, Identifiable {
    let id: String, name: String, count: Int, link: String, firstVideo: String?
    init?(_ data: Fields) {
        guard let id = data["id"] as? String else { return nil }
        self.id = id
        name = data.text("name"); count = data.int("count"); link = data.text("link"); firstVideo = data["firstVideo"] as? String
    }
}

struct Person: Equatable, Sendable, Identifiable {
    let id: String, name: String, handle: String, visibility: String, avatar: String?, online: Bool
    let rel: Relation, now: Tune?, last: Tune?, color: String?
    let banner: String?, frames: Int, mood: Mood?, bio: String?, anthem: Tune?
    let followerCount: Int, followingCount: Int, link: String, theme: [String: String]?, lists: [SharedList]

    init?(_ data: Fields) {
        guard let id = data["id"] as? String else { return nil }
        self.id = id
        name = data.text("name"); handle = data.text("handle"); visibility = data.text("visibility")
        avatar = data["avatar"] as? String; online = data.flag("online")
        rel = Relation(data.object("rel") ?? [:])
        now = data.object("now").flatMap(Tune.init); last = data.object("last").flatMap(Tune.init)
        color = data["color"] as? String; banner = data["banner"] as? String; frames = data.int("frames")
        mood = data.object("mood").map(Mood.init); bio = data["bio"] as? String
        anthem = data.object("anthem").flatMap(Tune.init)
        followerCount = data.int("followerCount"); followingCount = data.int("followingCount")
        link = data.text("link")
        theme = data["theme"] as? [String: String]
        lists = data.objects("lists").compactMap(SharedList.init)
    }

    var isPrivate: Bool { visibility == "private" }
    var status: String {
        if let now { return now.caption }
        if let last { return "Última escucha · " + last.title }
        return online ? "En línea" : "@" + handle
    }
    var followLabel: String {
        if rel.requested { return "Cancelar solicitud" }
        if rel.follower { return "Dejar de seguir" }
        return isPrivate ? "Solicitar seguimiento" : "Seguir"
    }
    var followCommand: String { rel.follower || rel.requested ? "unfollow" : "follow" }
    var initial: String { Self.initial(name) }

    static func initial(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).first.map { String($0).uppercased() } ?? "♪"
    }
}

/// Compressed frames of a photo or a short clip. They stay compressed until they are shown.
struct FriendsImage: Sendable, Equatable {
    let parts: [Data], fps: Double, still: Bool
    private let id = UUID()

    /// Never compares the bytes, which can be a megabyte.
    static func == (a: FriendsImage, b: FriendsImage) -> Bool { a.id == b.id }

    init?(_ data: Fields) {
        let encoded = (data["parts"] as? [String] ?? []).prefix(60)
        guard !encoded.isEmpty, encoded.reduce(0, { $0 + $1.utf8.count }) <= 1_500_000 else { return nil }
        let parts = encoded.compactMap { Data(base64Encoded: $0) }
        guard parts.count == encoded.count else { return nil }
        self.parts = parts
        fps = min(10, max(1, data.number("fps") ?? 1))
        still = data.flag("still")
    }
}

/// Art of one profile. A different picture of the same person is a different key.
struct FriendsArt<Value: Equatable & Sendable>: Equatable, Sendable {
    let key: String, value: Value
}
