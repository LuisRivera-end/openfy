import AVFoundation
import Foundation

/// Decoding an eight-megabyte multipart session must never block the playback actor.
actor PhoneAssembly {
    private var assembly = HandoffAssembly()
    private var expiry: Task<Void, Never>?
    private var began: Int64?
    func accept(_ message: LinkEnvelope) throws -> LinkSnapshot? {
        let now = PhoneTime.uptime
        if let began, now - began >= 8000 { reset() }
        if began == nil, message.type == .handoffPart {
            began = now
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                await self?.expire(now)
            }
        }
        let result = try assembly.accept(message)
        if result != nil { reset() }
        return result
    }
    private func expire(_ start: Int64) { if began == start { reset() } }
    func reset() {
        expiry?.cancel()
        expiry = nil
        began = nil
        assembly.reset()
    }
    deinit { expiry?.cancel() }
}

@MainActor
final class PhoneHandoffDriver {
    var privateLists: () -> Set<String> = { [] }
    private let player: PlaybackController
    private let active: @MainActor () -> Bool
    private let activate: () throws -> Void
    private let route: (String, [Track]) -> Void
    private let publish: () -> Void
    private var machine: HandoffMachine?
    private var peer: String?
    private var channel: (any LinkTransport)?
    private var task: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var waiter: CheckedContinuation<Void, Error>?
    private var revision = 0
    private var pendingPull: UUID?
    private var released: (peer: String, revision: Int, machine: HandoffMachine)?
    private var started: (peer: String, id: UUID, entry: String?)?
    private var recent: [UUID] = []
    private var offset: Int64 = 0
    private var duration: Double = 0
    private var sourceSnapshot: PlaybackHandoff?
    private var reservedAudio = false
    private var readySent = false
    private var committed: LinkEnvelope?

    init(player: PlaybackController, active: @escaping @MainActor () -> Bool = { PlatformActions.isActive },
         activate: @escaping () throws -> Void = {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }, route: @escaping (String, [Track]) -> Void, publish: @escaping () -> Void) {
        self.player = player
        self.active = active
        self.activate = activate
        self.route = route
        self.publish = publish
    }

    private var entry: String? {
        player.queueEntryKeys.indices.contains(player.index) ? player.queueEntryKeys[player.index] : nil
    }

    func confirmation(for id: String) -> UUID? {
        guard let started, started.peer == id, entry == started.entry else { return nil }
        return started.id
    }

    func begin(peer id: String, channel: any LinkTransport, pull: Bool) async throws {
        guard peer == nil else { throw LinkFailure.unavailable }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            peer = id
            self.channel = channel
            waiter = reply
            if pull {
                let key = UUID()
                pendingPull = key
                send([LinkEnvelope(type: .handoffReady, body: .init(handoffId: key))])
                arm(milliseconds: 8000)
            } else { offer() }
        }
    }

    private func offer() {
        guard player.current != nil else { finish(.preparation); return }
        let snapshot = player.handoffSnapshot()
        sourceSnapshot = snapshot
        revision = player.queueRevision
        released = nil
        machine = HandoffMachine(role: .source, id: snapshot.id, nowMs: PhoneTime.uptime)
        advance(.start)
    }

    nonisolated static func messages(_ offer: PlaybackHandoff, privateLists: Set<String> = []) async throws -> [LinkEnvelope] {
        var session = offer.session
        let origin = SyncHistory.sanitizeContext(session.origin, localOnlyPlaylistIds: privateLists)
        if origin != session.origin { session.queueContext = nil }
        session.origin = origin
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
        return try LinkSnapshot(id: offer.id, session: session, playing: offer.playing, sampledAtMs: offer.sampledAtMs,
                                videoMode: offer.videoMode, sleepEndsAtMs: offer.sleepEndsAtMs,
                                sleepAtTrackEnd: offer.sleepAtTrackEnd, carriedMs: offer.carriedMs,
                                carriedQualified: offer.carriedQualified).messages()
    }

    nonisolated static func playback(_ value: LinkSnapshot, offset: Int64) throws -> PlaybackHandoff {
        guard value.valid, value.session.position <= 86_400 else { throw HandoffFailure.invalid }
        let end = try value.sleepEndsAtMs.map { stamp -> Int64 in
            let (local, overflow) = stamp.subtractingReportingOverflow(offset)
            guard !overflow else { throw HandoffFailure.invalid }
            return max(0, local)
        }
        let offer = PlaybackHandoff(id: value.id, session: value.session, playing: value.playing,
            sampledAtMs: value.sampledAtMs, videoMode: value.videoMode, sleepEndsAtMs: end,
            sleepAtTrackEnd: value.sleepAtTrackEnd, carriedMs: value.carriedMs, carriedQualified: value.carriedQualified)
        guard offer.isValid else { throw HandoffFailure.invalid }
        return offer
    }

    nonisolated private static func checkedPlayback(_ snapshot: LinkSnapshot, offset: Int64) async throws -> PlaybackHandoff {
        try Task.checkCancellation()
        return try playback(snapshot, offset: offset)
    }

    func receive(_ message: LinkEnvelope, snapshot: LinkSnapshot? = nil, from id: String,
                 transport: any LinkTransport, offsetMs: Int64) async {
        if message.type == .state, var late = released, late.peer == id,
           late.machine.handle(.received(message)).contains(.release) {
            released = nil
            if player.queueRevision == late.revision { player.releaseForHandoff(); publish() }
            return
        }
        if message.type == .handoffCommit, let key = message.body.handoffId, confirmation(for: id) == key {
            try? await transport.send(.init(type: .handoffStarted, body: .init(handoffId: key)))
            return
        }
        if message.type == .handoffReady, peer == nil, let key = message.body.handoffId, !recent.contains(key) {
            remember(key)
            guard player.current != nil else {
                notify(transport, .init(type: .handoffCancel, body: .init(handoffId: key, reason: .preparation)))
                return
            }
            peer = id
            channel = transport
            offer()
            return
        }
        if let snapshot {
            if recent.contains(snapshot.id) { return }
            if let current = machine, current.id != snapshot.id {
                guard peer == id, committed == nil else {
                    notify(transport, .init(type: .handoffCancel, body: .init(handoffId: snapshot.id, reason: .superseded)))
                    return
                }
                guard current.role == .source, snapshot.id.uuidString < current.id.uuidString else {
                    try? await transport.send(.init(type: .handoffCancel, body: .init(handoffId: snapshot.id, reason: .superseded)))
                    return
                }
                finish(.superseded)
            }
            guard peer == nil || peer == id else { return }
            if machine == nil {
                if let pendingPull { remember(pendingPull) }
                pendingPull = nil
                peer = id
                channel = transport
                released = nil
                machine = HandoffMachine(role: .target, id: snapshot.id, nowMs: PhoneTime.uptime)
            }
        }
        guard peer == id else { return }
        offset = offsetMs
        if message.type == .handoffCancel, let pendingPull, message.body.handoffId == pendingPull { finish(.cancelled); return }
        advance(.received(message), snapshot: snapshot)
    }

    private func advance(_ event: HandoffMachine.Event, snapshot: LinkSnapshot? = nil) {
        guard var current = machine, let peer, let channel else { return }
        var effects = current.handle(.tick(nowMs: PhoneTime.uptime))
        if effects.isEmpty { effects = current.handle(event) }
        machine = current
        let key = current.id
        for effect in effects {
            switch effect {
            case .send(.handoffOffer):
                guard let sourceSnapshot else { finish(.invalid); return }
                arm(milliseconds: 8000)
                let hidden = privateLists()
                task = Task { [weak self] in
                    do {
                        let messages = try await Self.messages(sourceSnapshot, privateLists: hidden)
                        for message in messages {
                            try Task.checkCancellation()
                            try await channel.send(message)
                        }
                    } catch { self?.failed(key) }
                }
            case .prepare:
                guard let snapshot, active() else { advance(.prepareFailed); return }
                arm(milliseconds: 8000)
                task?.cancel()
                task = Task { [weak self] in
                    guard let self, !Task.isCancelled, self.machine?.id == key, self.peer == peer else { return }
                    guard self.active() else { self.advance(.prepareFailed); return }
                    do {
                        let offer = try await Self.checkedPlayback(snapshot, offset: self.offset)
                        guard !Task.isCancelled, self.machine?.id == key else { return }
                        guard self.active() else { self.advance(.prepareFailed); return }
                        try self.activate()
                        self.reservedAudio = !self.player.isPlaying
                        self.duration = offer.session.queue[offer.session.index].duration ?? 0
                        self.route(peer, offer.session.queue)
                        try await self.player.prepareHandoff(offer)
                        guard !Task.isCancelled, self.machine?.id == key else { return }
                        self.advance(self.active() ? .prepared : .prepareFailed)
                    } catch { if !Task.isCancelled, self.machine?.id == key { self.advance(.prepareFailed) } }
                }
            case .send(.handoffReady):
                if !readySent { arm(milliseconds: 4000); readySent = true }
                send([.init(type: .handoffReady, body: .init(handoffId: key))])
            case .send(.handoffCommit):
                guard player.queueRevision == revision else { abort(.superseded); return }
                if let committed { send([committed]); return }
                let sample = player.handoffSnapshot()
                arm(milliseconds: 4000)
                let commit = LinkEnvelope(type: .handoffCommit, body: .init(handoffId: key, position: sample.session.position,
                    sampledAtMs: sample.sampledAtMs, playing: sample.playing))
                committed = commit
                send([commit])
            case .commit:
                guard case .received(let envelope) = event, let position = envelope.body.position,
                      position <= 86_400, let at = envelope.body.sampledAtMs, SyncValidation.timestamp.contains(at),
                      let playing = envelope.body.playing, active() else { advance(.prepareFailed); return }
                let target = LinkClock.position(position, sampledAtMs: at, nowMs: PhoneTime.now,
                                                offsetMs: offset, playing: playing, duration: duration)
                arm(milliseconds: 4000)
                task?.cancel()
                task = Task { [weak self, player] in
                    do {
                        try Task.checkCancellation()
                        try await player.commitHandoff(position: target, playing: playing)
                        guard !Task.isCancelled, let self, self.machine?.id == key else { return }
                        self.started = (peer, key, self.entry)
                        self.advance(.startedPlaying)
                        self.publish()
                    } catch { if !Task.isCancelled, self?.machine?.id == key { self?.advance(.prepareFailed) } }
                }
            case .send(.handoffStarted):
                notify(channel, .init(type: .handoffStarted, body: .init(handoffId: key)))
            case .send(.handoffCancel):
                let reason = effects.compactMap { effect -> HandoffFailure? in
                    if case .cancel(let reason) = effect { return reason }
                    return nil
                }.first ?? .cancelled
                notify(channel, .init(type: .handoffCancel, body: .init(handoffId: key, reason: reason)))
            case .send: break
            case .release:
                if player.queueRevision == revision { player.releaseForHandoff(); started = nil; publish() }
            case .cancel(let reason):
                if current.role == .source { released = (peer, revision, current) }
                finish(reason)
                return
            case .finish: finish(nil)
            }
        }
    }

    private var notifications: [UUID: Task<Void, Never>] = [:]
    private func notify(_ transport: any LinkTransport, _ message: LinkEnvelope) {
        guard notifications.count < 16 else { return }
        notifications[message.id] = Task { [weak self] in
            try? await transport.send(message)
            self?.notifications[message.id] = nil
        }
    }

    private func send(_ messages: [LinkEnvelope]) {
        guard let channel else { return }
        task?.cancel()
        let key = machine?.id ?? pendingPull
        task = Task { [weak self] in
            do {
                for message in messages { try Task.checkCancellation(); try await channel.send(message) }
            } catch { if let key { self?.failed(key) } }
        }
    }

    private func failed(_ id: UUID) {
        if !Task.isCancelled, machine?.id == id || pendingPull == id { disconnect(peer) }
    }

    private func arm(milliseconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(milliseconds)) } catch { return }
            if self?.pendingPull != nil { self?.finish(.timeout) }
            else { self?.advance(.tick(nowMs: PhoneTime.uptime)) }
        }
    }

    private func remember(_ key: UUID) {
        if recent.count >= 64 { recent.removeFirst() }
        recent.append(key)
    }

    private func abort(_ failure: HandoffFailure) {
        if let channel, let id = machine?.id {
            notify(channel, .init(type: .handoffCancel, body: .init(handoffId: id, reason: failure)))
        }
        finish(failure)
    }

    private func finish(_ failure: HandoffFailure?) {
        if let id = machine?.id { remember(id) }
        if let pendingPull { remember(pendingPull) }
        committed = nil
        readySent = false
        task?.cancel()
        timer?.cancel()
        task = nil
        timer = nil
        if failure != nil, machine?.role == .target { player.cancelHandoff() }
        if reservedAudio && !player.isPlaying { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        reservedAudio = false
        machine = nil
        channel = nil
        peer = nil
        sourceSnapshot = nil
        pendingPull = nil
        let reply = waiter
        waiter = nil
        if let failure { reply?.resume(throwing: failure) } else { reply?.resume() }
    }

    func disconnect(_ id: String?) {
        guard peer == id else { return }
        if machine != nil { advance(.disconnected) } else { finish(.disconnected) }
    }

    deinit {
        timer?.cancel()
        task?.cancel()
        for operation in notifications.values { operation.cancel() }
        waiter?.resume(throwing: HandoffFailure.cancelled)
    }

    func close() {
        finish(.cancelled)
        for task in notifications.values { task.cancel() }
        notifications.removeAll()
        released = nil
        started = nil
    }
}
