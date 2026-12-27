import Foundation

/// One player, hence one active negotiation even when more than one phone is connected.
@MainActor final class HandoffDriver {
    private let player: PlaybackController
    private let route: (String, [Track], Int) async -> Void
    private let publish: () -> Void
    private var socket: LinkChannelServer?
    private var machine: HandoffMachine?
    private var pull: UUID?
    private var readySent = false
    private var committed: LinkEnvelope?
    private var waiter: CheckedContinuation<Void, Error>?
    private var operation: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var revision = 0
    private var duration: Double = 0
    private var offset: Int64 = 0
    private var recent: [UUID] = []
    private var late: (device: String, revision: Int, machine: HandoffMachine)?
    private var started: (device: String, entry: String?, id: UUID)?

    init(player: PlaybackController, route: @escaping (String, [Track], Int) async -> Void,
         publish: @escaping () -> Void) {
        self.player = player
        self.route = route
        self.publish = publish
    }

    private var entry: String? {
        player.queueEntryKeys.indices.contains(player.index) ? player.queueEntryKeys[player.index] : nil
    }

    func confirmation(for device: String) -> UUID? {
        guard let started, started.device == device, started.entry == entry else { return nil }
        return started.id
    }

    func begin(_ socket: LinkChannelServer, pull: Bool) async throws {
        guard self.socket == nil else { throw LinkFailure.limit }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            self.socket = socket
            waiter = reply
            if pull {
                // An unsolicited ready asks the other end to become the source with a fresh offer id.
                let key = UUID()
                self.pull = key
                socket.enqueue(.init(type: .handoffReady, body: .init(handoffId: key)))
                arm(8000)
            } else { offer() }
        }
    }

    nonisolated static func messages(_ handoff: PlaybackHandoff, privateLists: Set<String>) async throws -> [LinkEnvelope] {
        var session = handoff.session
        session.origin = SyncHistory.sanitizeContext(session.origin, localOnlyPlaylistIds: privateLists)
        switch session.origin {
        case .album(let id, let title, let subtitle, let artwork):
            session.origin = .album(id: id, title: title, subtitle: subtitle,
                                    artwork: SyncValidation.artwork(artwork) ? artwork : nil)
        case .artist(let id, let title, let subtitle, let artwork):
            session.origin = .artist(id: id, title: title, subtitle: subtitle,
                                     artwork: SyncValidation.artwork(artwork) ? artwork : nil)
        default: break
        }
        session.queue = try session.queue.map { try $0.forLink() }
        let snapshot = LinkSnapshot(id: handoff.id, session: session, playing: handoff.playing,
            sampledAtMs: handoff.sampledAtMs, videoMode: handoff.videoMode, sleepEndsAtMs: handoff.sleepEndsAtMs,
            sleepAtTrackEnd: handoff.sleepAtTrackEnd, carriedMs: handoff.carriedMs, carriedQualified: handoff.carriedQualified)
        return try snapshot.messages()
    }

    nonisolated static func playback(_ value: LinkSnapshot, offset: Int64) throws -> PlaybackHandoff {
        guard value.valid else { throw HandoffFailure.invalid }
        let end = value.sleepEndsAtMs.map { max(0, $0 - offset) }
        let result = PlaybackHandoff(id: value.id, session: value.session, playing: value.playing,
            sampledAtMs: value.sampledAtMs, videoMode: value.videoMode, sleepEndsAtMs: end,
            sleepAtTrackEnd: value.sleepAtTrackEnd, carriedMs: value.carriedMs, carriedQualified: value.carriedQualified)
        guard result.isValid else { throw HandoffFailure.invalid }
        return result
    }

    var privateLists: () -> Set<String> = { [] }

    private func offer() {
        guard player.current != nil, let socket else { finish(.preparation); return }
        // PlaybackController promotes the incoming deck before exposing an active transition.
        let snapshot = player.handoffSnapshot()
        revision = player.queueRevision
        late = nil
        machine = HandoffMachine(role: .source, id: snapshot.id, nowMs: LinkTime.uptime)
        guard machine?.handle(.start) == [.send(.handoffOffer)] else { finish(.invalid); return }
        arm(8000)
        let excluded = privateLists()
        operation = Task { [weak self] in
            do {
                let parts = try await Self.messages(snapshot, privateLists: excluded)
                guard !Task.isCancelled, self?.machine?.id == snapshot.id else { return }
                for message in parts { socket.enqueue(message) }
            } catch { if self?.machine?.id == snapshot.id { self?.finish(.invalid) } }
        }
    }

    func receive(_ message: LinkEnvelope, from channel: LinkChannelServer, snapshot: LinkSnapshot?, offset: Int64) {
        let device = channel.device.id
        if message.type == .state, var pending = late, pending.device == device,
           pending.machine.handle(.received(message)).contains(.release) {
            late = nil
            if player.queueRevision == pending.revision { player.releaseForHandoff(); publish() }
            return
        }
        if message.type == .handoffCommit, let key = message.body.handoffId, key == confirmation(for: device) {
            channel.enqueue(.init(type: .handoffStarted, body: .init(handoffId: key)))
            return
        }
        if message.type == .handoffReady, socket == nil, let key = message.body.handoffId, !recent.contains(key) {
            remember(key)
            socket = channel
            if player.current == nil {
                channel.enqueue(.init(type: .handoffCancel, body: .init(handoffId: key, reason: .preparation)))
            }
            offer()
            return
        }
        if let snapshot {
            guard !recent.contains(snapshot.id) else { return }
            if let current = machine, socket === channel, current.id != snapshot.id,
               current.role == .source, snapshot.id.uuidString < current.id.uuidString {
                finish(.superseded)
            }
            guard (socket == nil || socket === channel), machine == nil || machine?.id == snapshot.id else {
                channel.enqueue(.init(type: .handoffCancel, body: .init(handoffId: snapshot.id, reason: .superseded)))
                return
            }
            if machine == nil {
                socket = channel
                pull = nil
                late = nil
                machine = HandoffMachine(role: .target, id: snapshot.id, nowMs: LinkTime.uptime)
            }
        }
        guard socket === channel else { return }
        self.offset = offset
        if message.type == .handoffCancel, pull != nil { finish(.cancelled); return }
        advance(.received(message), snapshot: snapshot)
    }

    private func advance(_ event: HandoffMachine.Event, snapshot: LinkSnapshot? = nil) {
        guard var current = machine, let socket else { return }
        var effects = current.handle(.tick(nowMs: LinkTime.uptime))
        if effects.isEmpty { effects = current.handle(event) }
        machine = current
        let key = current.id
        for effect in effects {
            switch effect {
            case .prepare:
                guard let snapshot else { advance(.prepareFailed); return }
                arm(8000)
                operation = Task { [weak self, player, route, offset] in
                    do {
                        let offer = try Self.playback(snapshot, offset: offset)
                        let index = offer.session.index
                        guard offer.session.queue.indices.contains(index) else { throw HandoffFailure.invalid }
                        self?.duration = offer.session.queue[index].duration ?? 0
                        await route(socket.device.id, offer.session.queue, index)
                        guard !Task.isCancelled, self?.machine?.id == key else { return }
                        try await player.prepareHandoff(offer)
                        guard !Task.isCancelled, self?.machine?.id == key else { return }
                        self?.advance(.prepared)
                    } catch { if !Task.isCancelled, self?.machine?.id == key { self?.advance(.prepareFailed) } }
                }
            case .send(.handoffReady):
                if !readySent { readySent = true; arm(4000) }
                socket.enqueue(.init(type: .handoffReady, body: .init(handoffId: key)))
            case .send(.handoffCommit):
                guard player.queueRevision == revision else {
                    socket.enqueue(.init(type: .handoffCancel, body: .init(handoffId: key, reason: .superseded)))
                    finish(.superseded)
                    return
                }
                if let committed { socket.enqueue(committed); continue }
                let sample = player.handoffSnapshot()
                arm(4000)
                let command = LinkEnvelope(type: .handoffCommit, body: .init(handoffId: key,
                    position: sample.session.position, sampledAtMs: sample.sampledAtMs, playing: sample.playing))
                committed = command
                socket.enqueue(command)
            case .commit:
                guard case .received(let message) = event, let at = message.body.sampledAtMs,
                      let position = message.body.position, position <= 86_400, let playing = message.body.playing else {
                    advance(.prepareFailed)
                    return
                }
                let target = LinkClock.position(position, sampledAtMs: at, nowMs: LinkTime.now,
                                                offsetMs: offset, playing: playing, duration: duration)
                arm(4000)
                operation?.cancel()
                operation = Task { [weak self, player] in
                    do {
                        try Task.checkCancellation()
                        try await player.commitHandoff(position: target, playing: playing)
                        guard let self, !Task.isCancelled, self.machine?.id == key else { return }
                        self.started = (socket.device.id, self.entry, key)
                        self.advance(.startedPlaying)
                        self.publish()
                    } catch { if !Task.isCancelled, self?.machine?.id == key { self?.advance(.prepareFailed) } }
                }
            case .send(.handoffStarted):
                socket.enqueue(.init(type: .handoffStarted, body: .init(handoffId: key)))
            case .send(.handoffCancel):
                let failure = effects.compactMap { value -> HandoffFailure? in
                    if case .cancel(let reason) = value { return reason }
                    return nil
                }.first ?? .cancelled
                socket.enqueue(.init(type: .handoffCancel, body: .init(handoffId: key, reason: failure)))
            case .send: break
            case .release:
                if player.queueRevision == revision { player.releaseForHandoff(); started = nil; publish() }
            case .cancel(let reason):
                if current.role == .source { late = (socket.device.id, revision, current) }
                finish(reason)
                return
            case .finish: finish(nil)
            }
        }
    }

    private func arm(_ milliseconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds + 1)) } catch { return }
            if self?.pull != nil { self?.finish(.timeout) }
            else { self?.advance(.tick(nowMs: LinkTime.uptime)) }
        }
    }

    private func remember(_ key: UUID) {
        if recent.count >= 64 { recent.removeFirst() }
        recent.append(key)
    }

    private func finish(_ failure: HandoffFailure?) {
        timer?.cancel()
        operation?.cancel()
        timer = nil
        operation = nil
        if let machine {
            remember(machine.id)
            if failure != nil, machine.role == .target { player.cancelHandoff() }
        }
        if let pull { remember(pull) }
        machine = nil
        committed = nil
        readySent = false
        socket = nil
        pull = nil
        let reply = waiter
        waiter = nil
        if let failure { reply?.resume(throwing: failure) } else { reply?.resume() }
    }

    func disconnected(_ channel: LinkChannelServer) {
        guard socket === channel else { return }
        if machine == nil { finish(.disconnected) } else { advance(.disconnected) }
    }

    func close() {
        finish(.cancelled)
        late = nil
        started = nil
    }
}
