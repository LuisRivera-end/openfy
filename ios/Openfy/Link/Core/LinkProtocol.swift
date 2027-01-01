import Foundation
import CryptoKit

protocol LinkTransport: AnyObject, Sendable {
    func send(_ envelope: LinkEnvelope) async throws
    var incoming: AsyncStream<LinkEnvelope> { get }
    func close() async
}

enum LinkFailure: Error, Equatable, Sendable {
    case invalid, limit, unavailable, rejected, suspended, staleQueue, fileOnOtherDevice, noSpace
}

enum LinkLimits {
    static let body = 8 * 1024 * 1024, headers = 16 * 1024, readSeconds = 15
    static let message = 256 * 1024, perSecond = 20, chunk = 1024 * 1024
    /// Below `perSecond`: messages sent evenly can arrive together.
    static let sentPerSecond = 15
    /// A page of changes: what one side sends and the most the other accepts, since older servers do not split by size.
    static let page = 4 * 1024 * 1024, answer = 64 * 1024 * 1024
    static let queue = 200, tracks = 500, heartbeatSeconds = 10, stateSeconds = 5, idleSeconds = 25
    static let connections = 32, perDevice = 4
    static let partSize = 160 * 1024, maxParts = (body + partSize - 1) / partSize
    static func hash(_ key: String) -> Bool {
        key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// One gate per connection, supplied with monotonic milliseconds by the transport.
struct LinkGate {
    private var times: [Int64] = []

    mutating func receive(_ data: Data, nowMs: Int64) throws -> LinkEnvelope? {
        guard nowMs >= (times.last ?? 0), data.count <= LinkLimits.message else { throw LinkFailure.limit }
        times.removeAll { nowMs - $0 >= 1000 }
        guard times.count < LinkLimits.perSecond else { throw LinkFailure.limit }
        times.append(nowMs)
        return try LinkEnvelope.decode(data)
    }
}

enum LinkPairing {
    static let lifetimeMs: Int64 = 60_000, blockMs: Int64 = 300_000
    static func commitment(_ nonce: Data) -> Data { Data(SHA256.hash(data: nonce)) }

    static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func code(nonceA: Data, nonceB: Data, pin: String, deviceId: String) throws -> String {
        guard nonceA.count == 32, nonceB.count == 32, LanSyncValidation.isValidSpkiPin(pin),
              UUID(uuidString: deviceId) != nil else { throw LinkFailure.invalid }
        let key = SymmetricKey(data: nonceA + nonceB)
        let bytes = HMAC<SHA256>.authenticationCode(for: Data(("openfy-link-v1" + pin + deviceId).utf8), using: key)
        let prefix = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%06u", prefix % 1_000_000)
    }
}

/// The server owns a single gate. All times are monotonic milliseconds provided by the driver.
struct LinkPairingGate: Sendable {
    struct Start: Codable, Sendable {
        let deviceId: String
        let name: String
        let commit: Data
    }
    struct Challenge: Codable, Sendable {
        let requestId: UUID
        let nonceB: Data
    }
    struct Reveal: Codable, Sendable {
        let requestId: UUID
        let nonceA: Data
    }
    private struct Attempt: Sendable {
        let request: Start
        let challenge: Challenge
        let startedAt: Int64
        var revealed = false
        var acceptedHere = false
        var acceptedThere = false
    }
    private var active: Attempt?
    private var rejections = 0
    private var blockedAt: Int64?

    mutating func expire(nowMs: Int64) {
        if let active, nowMs >= active.startedAt, nowMs - active.startedAt >= LinkPairing.lifetimeMs {
            self.active = nil
        }
        if let blockedAt, nowMs >= blockedAt, nowMs - blockedAt >= LinkPairing.blockMs {
            self.blockedAt = nil
        }
    }

    mutating func start(_ request: Start, nonceB: Data, nowMs: Int64) throws -> Challenge {
        expire(nowMs: nowMs)
        guard active == nil, blockedAt == nil else { throw LinkFailure.limit }
        guard nowMs >= 0, request.commit.count == 32, nonceB.count == 32,
              UUID(uuidString: request.deviceId) != nil, SyncValidation.text(request.name, max: 100)
        else { throw LinkFailure.invalid }
        let challenge = Challenge(requestId: UUID(), nonceB: nonceB)
        active = Attempt(request: request, challenge: challenge, startedAt: nowMs)
        return challenge
    }

    private mutating func reject(nowMs: Int64) {
        active = nil
        rejections += 1
        if rejections == 3 { blockedAt = nowMs; rejections = 0 }
    }

    mutating func reveal(_ reveal: Reveal, pin: String, nowMs: Int64) throws -> String {
        expire(nowMs: nowMs)
        guard let attempt = active, attempt.challenge.requestId == reveal.requestId,
              nowMs >= attempt.startedAt, !attempt.revealed else { throw LinkFailure.invalid }
        guard reveal.nonceA.count == 32,
              LinkPairing.equal(attempt.request.commit, LinkPairing.commitment(reveal.nonceA)) else {
            reject(nowMs: nowMs)
            throw LinkFailure.rejected
        }
        let code = try LinkPairing.code(nonceA: reveal.nonceA, nonceB: attempt.challenge.nonceB,
                                        pin: pin, deviceId: attempt.request.deviceId)
        active?.revealed = true
        return code
    }

    /// A single successful return authorizes the driver to issue one token.
    mutating func answer(requestId: UUID, local: Bool, accepted: Bool, nowMs: Int64) throws -> Start? {
        expire(nowMs: nowMs)
        guard var attempt = active, attempt.challenge.requestId == requestId, nowMs >= attempt.startedAt
        else { throw LinkFailure.invalid }
        guard accepted else { reject(nowMs: nowMs); throw LinkFailure.rejected }
        guard attempt.revealed else { throw LinkFailure.invalid }
        if local { attempt.acceptedHere = true } else { attempt.acceptedThere = true }
        guard attempt.acceptedHere && attempt.acceptedThere else { active = attempt; return nil }
        active = nil
        rejections = 0
        return attempt.request
    }

    mutating func cancel(requestId: UUID) {
        if active?.challenge.requestId == requestId { active = nil }
    }
}

struct LinkClock: Sendable {
    private var samples: [Int64] = []
    var offsetMs: Int64 {
        let ordered = samples.sorted()
        guard !ordered.isEmpty else { return 0 }
        return (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
    }

    mutating func add(sentAtMs: Int64, remoteAtMs: Int64, receivedAtMs: Int64) {
        guard [sentAtMs,remoteAtMs,receivedAtMs].allSatisfy(SyncValidation.timestamp.contains),
              receivedAtMs >= sentAtMs, receivedAtMs - sentAtMs <= 25_000 else { return }
        samples.append(remoteAtMs - (sentAtMs + receivedAtMs) / 2)
        if samples.count > 5 { samples.removeFirst() }
    }

    static func position(_ position: Double, sampledAtMs: Int64, nowMs: Int64, offsetMs: Int64,
                         playing: Bool, duration: Double = 0) -> Double {
        let delta = max(0, Double(nowMs) + Double(offsetMs) - Double(sampledAtMs)) / 1000
        return min(duration > 0 ? duration : .infinity, max(0, position + (playing ? delta : 0)))
    }
}

enum LinkMessageType: String, Codable, CaseIterable, Sendable {
    case hello, ping, pong, state, queue, command, result, lyrics, settingsSnapshot
    case handoffPart = "handoff.part", handoffOffer = "handoff.offer", handoffReady = "handoff.ready"
    case handoffCommit = "handoff.commit", handoffStarted = "handoff.started", handoffCancel = "handoff.cancel"
    case fileRequest = "file.request", fileCancel = "file.cancel", libraryChanged = "library.changed"
}

enum RemoteStatus: String, Codable, Sendable { case idle, loading, playing, paused, failed }
enum CommandResult: String, Codable, Sendable {
    case accepted, staleQueue, unsupported, invalid, unavailable, suspended, failed
}

struct RemoteTrack: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let artist: String
    var album: String?
    var artwork: String?
    var hash: String?
    /// Queue key, present only in `queue` messages.
    var entry: String?
}

struct RemoteState: Codable, Equatable, Sendable {
    var track: RemoteTrack?
    var status: RemoteStatus = .idle
    var position: Double = 0
    var sampledAtMs: Int64 = 0
    var duration: Double = 0
    var shuffle: ShuffleMode = .off
    var repeatMode: RepeatMode = .off
    var favorite = false
    var volume: Float?
    var muted = false
    var videoMode = false
    var bigPicture = false
    var queueRevision = 0
    var activeHandoff: UUID?

    func position(at nowMs: Int64, offsetMs: Int64 = 0) -> Double {
        LinkClock.position(position, sampledAtMs: sampledAtMs, nowMs: nowMs, offsetMs: offsetMs,
                           playing: status == .playing, duration: duration)
    }
}

struct LinkLyric: Codable, Equatable, Sendable {
    let startMs: Int64
    let text: String
}

/// Track identities in a channel are catalog ids or content hashes, never filesystem paths.
extension Track {
    func forLink(hash: String? = nil) throws -> Track {
        let key: String
        if source == "youtube" {
            guard !CollectionRules.portable(["youtube:" + videoId]).isEmpty else { throw LinkFailure.invalid }
            key = "youtube:" + videoId
        } else {
            let digest = hash ?? (songId.hasPrefix("portable:") ? String(songId.dropFirst(9)) : "")
            guard source == "local", LinkLimits.hash(digest) else { throw LinkFailure.fileOnOtherDevice }
            key = "portable:" + digest
        }
        return Track(videoId: source == "youtube" ? videoId : "", title: title, artists: artists, album: album,
                     artwork: SyncValidation.artwork(artwork) ? artwork : nil, duration: duration, songId: key,
                     source: source, videoType: videoType, artistRefs: artistRefs)
    }

    var linkSafe: Bool {
        localPath == nil && (try? forLink()) == self && (0...86400).contains(duration ?? 0)
    }
}

struct LinkBody: Codable, Sendable {
    var name: String?
    var os: String?
    var version: String?
    var capabilities: [String]?
    var sentAtMs: Int64?
    var remoteAtMs: Int64?
    var state: RemoteState?
    var entries: [RemoteTrack]?
    var index: Int?
    var revision: Int?
    var commandId: UUID?
    var expectedRevision: Int?
    var command: RemoteCommand?
    var result: CommandResult?
    var trackId: String?
    var lines: [LinkLyric]?
    var handoffId: UUID?
    var part: Int?
    var total: Int?
    var data: Data?
    var snapshot: LinkSnapshot?
    var position: Double?
    var sampledAtMs: Int64?
    var playing: Bool?
    var reason: HandoffFailure?
    var hash: String?
    var offset: Int64?
    var theme: [String: String]?
    var equalizer: [Double]?
}

struct LinkEnvelope: Codable, Sendable {
    let v: Int
    let id: UUID
    let type: LinkMessageType
    let body: LinkBody

    init(v: Int = 1, id: UUID = UUID(), type: LinkMessageType, body: LinkBody = .init()) {
        self.v = v
        self.id = id
        self.type = type
        self.body = body
    }

    static func decode(_ data: Data) throws -> LinkEnvelope? {
        guard data.count <= LinkLimits.message else { throw LinkFailure.limit }
        struct Header: Decodable { let v: Int; let type: String }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.v == 1 else { throw LinkFailure.invalid }
        guard LinkMessageType(rawValue: header.type) != nil else { return nil }
        let envelope = try decoder.decode(Self.self, from: data)
        try envelope.validate()
        return envelope
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(self)
        guard data.count <= LinkLimits.message else { throw LinkFailure.limit }
        return data
    }

    private func validate() throws {
        let b = body
        guard v == 1, [b.sentAtMs,b.remoteAtMs,b.sampledAtMs].compactMap({ $0 }).allSatisfy(SyncValidation.timestamp.contains),
              b.snapshot?.valid != false, b.command?.valid != false else { throw LinkFailure.invalid }
        func safe(_ track: RemoteTrack) -> Bool {
            !track.id.isEmpty && !track.id.contains("/") && !track.id.contains("\\") && !track.id.hasPrefix("file:")
                && SyncValidation.artwork(track.artwork) && (track.hash.map(LinkLimits.hash) ?? true)
        }
        let valid: Bool
        switch type {
        case .hello: valid = SyncValidation.text(b.name ?? "", max: 100) && b.os != nil && b.version != nil && b.capabilities != nil
        case .ping: valid = b.sentAtMs != nil
        case .pong: valid = b.sentAtMs != nil && b.remoteAtMs != nil
        case .state:
            guard let s = b.state else { throw LinkFailure.invalid }
            valid = s.position >= 0 && s.duration >= 0 && (0...1).contains(s.volume ?? 0) && s.queueRevision >= 0
                && (s.track.map(safe) ?? true) && SyncValidation.timestamp.contains(s.sampledAtMs)
        case .queue:
            guard let entries = b.entries, let index = b.index else { throw LinkFailure.invalid }
            valid = entries.count <= LinkLimits.queue && (entries.isEmpty ? index == 0 : entries.indices.contains(index))
                && entries.allSatisfy(safe) && (b.revision ?? -1) >= 0
        case .command: valid = b.commandId != nil && b.command != nil && (b.expectedRevision ?? -1) >= 0
        case .result: valid = b.commandId != nil && b.result != nil
        case .lyrics: valid = b.trackId != nil && b.lines != nil
        case .handoffPart:
            guard let total = b.total, (1...LinkLimits.maxParts).contains(total), let data = b.data else { throw LinkFailure.invalid }
            valid = b.handoffId != nil && (0..<total).contains(b.part ?? -1) && (1...LinkLimits.partSize).contains(data.count)
        case .handoffOffer:
            if let snapshot = b.snapshot {
                valid = b.total == nil && snapshot.id == b.handoffId && snapshot.session.queue.count <= LinkLimits.queue
            } else { valid = b.handoffId != nil && (1...LinkLimits.maxParts).contains(b.total ?? 0) }
        case .handoffReady, .handoffStarted: valid = b.handoffId != nil
        case .handoffCommit:
            valid = b.handoffId != nil && (b.position ?? -1) >= 0 && b.sampledAtMs != nil && b.playing != nil
        case .handoffCancel: valid = b.handoffId != nil && b.reason != nil
        case .fileRequest: valid = LinkLimits.hash(b.hash ?? "") && SyncValidation.safe.contains(b.offset ?? -1)
        case .fileCancel: valid = LinkLimits.hash(b.hash ?? "")
        case .libraryChanged: valid = true
        case .settingsSnapshot: valid = b.theme != nil || b.equalizer != nil
        }
        guard valid else { throw LinkFailure.invalid }
    }
}
