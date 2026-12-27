import Foundation

enum HandoffFailure: String, Codable, Error, Sendable {
    case timeout, preparation, disconnected, superseded, cancelled, invalid
}

/// Wire equivalent of the player's snapshot. File references are converted before encoding.
struct LinkSnapshot: Codable, Equatable, Sendable {
    var id: UUID
    var session: PlaybackSession
    var playing: Bool
    var sampledAtMs: Int64
    var videoMode: Bool
    var sleepEndsAtMs: Int64?
    var sleepAtTrackEnd: Bool
    var carriedMs: Int64
    var carriedQualified: Bool

    var valid: Bool {
        let items = session.queue
        guard items.indices.contains(session.index), items.allSatisfy(\.linkSafe),
              session.position.isFinite, session.position >= 0, SyncValidation.safe.contains(carriedMs),
              SyncHistory.sanitizeContext(session.origin, localOnlyPlaylistIds: []) == session.origin,
              SyncValidation.timestamp.contains(sampledAtMs), SyncValidation.timestamp.contains(sleepEndsAtMs ?? 0)
        else { return false }
        if let keys = session.queueEntryKeys {
            let set = Set(keys)
            guard keys.count == items.count, set.count == keys.count,
                  Set(session.manualKeys ?? []).isSubset(of: set), Set(session.addedKeys ?? []).isSubset(of: set)
            else { return false }
        }
        return true
    }

    func messages() throws -> [LinkEnvelope] {
        guard valid else { throw LinkFailure.invalid }
        let offer = LinkEnvelope(type: .handoffOffer, body: .init(handoffId: id, snapshot: self))
        if session.queue.count <= LinkLimits.queue, (try? offer.encoded()) != nil { return [offer] }
        let bytes = try JSONEncoder().encode(self)
        guard bytes.count <= LinkLimits.body else { throw LinkFailure.limit }
        let size = LinkLimits.partSize
        let total = (bytes.count + size - 1) / size
        var parts: [LinkEnvelope] = []
        for index in 0..<total {
            let data = bytes.subdata(in: index * size..<min(bytes.count, (index + 1) * size))
            parts.append(.init(type: .handoffPart, body: .init(handoffId: id, part: index, total: total, data: data)))
        }
        parts.append(.init(type: .handoffOffer, body: .init(handoffId: id, total: total)))
        return parts
    }
}

/// A single bounded assembly per channel. Discard it on cancel, timeout or disconnect.
struct HandoffAssembly {
    private var id: UUID?
    private var count = 0
    private var bytes = 0
    private var parts: [Int: Data] = [:]

    mutating func reset() { self = Self() }

    mutating func accept(_ message: LinkEnvelope) throws -> LinkSnapshot? {
        let body = message.body
        guard let key = body.handoffId else { throw HandoffFailure.invalid }
        if message.type == .handoffOffer, let snapshot = body.snapshot {
            guard snapshot.id == key, snapshot.valid, snapshot.session.queue.count <= LinkLimits.queue else { throw HandoffFailure.invalid }
            reset()
            return snapshot
        }
        guard let total = body.total, (1...LinkLimits.maxParts).contains(total),
              id == nil || (id == key && count == total) else { throw HandoffFailure.invalid }
        if message.type == .handoffPart {
            guard let data = body.data, (1...LinkLimits.partSize).contains(data.count),
                  let part = body.part, (0..<total).contains(part) else { throw HandoffFailure.invalid }
            if let old = parts[part] {
                guard old == data else { throw HandoffFailure.invalid }
                return nil
            }
            guard bytes + data.count <= LinkLimits.body else { throw LinkFailure.limit }
            bytes += data.count
            parts[part] = data
            count = total
            id = key
            return nil
        }
        guard message.type == .handoffOffer, parts.count == total else { throw HandoffFailure.invalid }
        defer { reset() }
        var data = Data(capacity: bytes)
        for index in 0..<total {
            guard let value = parts[index] else { throw HandoffFailure.invalid }
            data.append(value)
        }
        let snapshot = try JSONDecoder().decode(LinkSnapshot.self, from: data)
        guard snapshot.valid, snapshot.id == key else { throw HandoffFailure.invalid }
        return snapshot
    }
}

struct HandoffMachine {
    enum Role { case source, target }
    enum Event {
        case start, received(LinkEnvelope), prepared, prepareFailed, startedPlaying, tick(nowMs: Int64), disconnected
    }
    enum Effect: Equatable {
        case send(LinkMessageType), prepare, commit, release, cancel(HandoffFailure), finish
    }
    private enum Phase { case idle, offered, preparing, ready, committing, committed, finished, cancelled, cancelledAfterCommit }
    private var phase: Phase = .idle
    private var now: Int64
    private var entered: Int64
    private(set) var role: Role
    private(set) var id: UUID

    init(role: Role, id: UUID, nowMs: Int64 = 0) {
        self.role = role
        self.id = id
        now = max(0, nowMs)
        entered = now
    }

    private mutating func cancel(_ reason: HandoffFailure, notify: Bool = true) -> [Effect] {
        phase = role == .source && phase == .committed ? .cancelledAfterCommit : .cancelled
        var effects: [Effect] = notify ? [.send(.handoffCancel)] : []
        effects.append(contentsOf: [.cancel(reason), .finish])
        return effects
    }

    /// The driver supplies monotonic ticks before events, including at the deadline.
    mutating func handle(_ event: Event) -> [Effect] {
        if phase == .cancelledAfterCommit {
            // The driver already finished the attempt. Only a matching state can confirm a lost start.
            guard case .received(let message) = event, message.v == 1, message.type == .state,
                  message.body.state?.activeHandoff == id else { return [] }
            phase = .finished
            return [.release]
        }
        if phase == .cancelled { return [] }
        if phase == .finished {
            if role == .target, case .received(let message) = event,
               message.body.handoffId == id, message.type == .handoffCommit { return [.send(.handoffStarted)] }
            return []
        }
        switch event {
        case .start:
            guard phase == .idle, role == .source else { return [] }
            entered = now
            phase = .offered
            return [.send(.handoffOffer)]
        case .tick(let time):
            now = max(now, time)
            guard phase != .idle || role == .target else { return [] }
            let timeout: Int64 = phase == .idle || phase == .offered || phase == .preparing ? 8000 : 4000
            return now - entered >= timeout ? cancel(.timeout) : []
        case .disconnected: return cancel(.disconnected, notify: false)
        case .prepared:
            guard phase == .preparing else { return [] }
            phase = .ready
            entered = now
            return [.send(.handoffReady)]
        case .prepareFailed:
            guard phase == .preparing || phase == .committing else { return [] }
            return cancel(.preparation)
        case .startedPlaying:
            guard phase == .committing else { return [] }
            phase = .finished
            return [.send(.handoffStarted), .finish]
        case .received(let message):
            guard message.v == 1 else { return [] }
            if message.type == .state {
                guard role == .source, phase == .committed, message.body.state?.activeHandoff == id else { return [] }
                phase = .finished
                return [.release, .finish]
            }
            guard let key = message.body.handoffId else { return [] }
            if message.type == .handoffOffer, role == .source, phase == .offered, key.uuidString < id.uuidString {
                role = .target
                id = key
                phase = .preparing
                entered = now
                return [.cancel(.superseded), .prepare]
            }
            guard key == id else { return [] }
            switch (role,phase,message.type) {
            case (.target,.idle,.handoffOffer):
                entered = now
                phase = .preparing
                return [.prepare]
            case (.target,.ready,.handoffOffer): return [.send(.handoffReady)]
            case (.source,.offered,.handoffReady):
                entered = now
                phase = .committed
                return [.send(.handoffCommit)]
            case (.source,.committed,.handoffReady): return [.send(.handoffCommit)]
            case (.target,.ready,.handoffCommit):
                entered = now
                phase = .committing
                return [.commit]
            case (.source,.committed,.handoffStarted):
                phase = .finished
                return [.release, .finish]
            case (_,_,.handoffCancel): return cancel(message.body.reason ?? .cancelled, notify: false)
            default: return []
            }
        }
    }
}
