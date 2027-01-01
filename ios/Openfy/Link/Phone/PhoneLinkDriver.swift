import Combine
import Foundation
import Observation
import UIKit

@MainActor
final class PhoneLinkDriver: LinkDriver {
    var onEvent: ((LinkDriverEvent) -> Void)?
    let local: LocalPlayback
    let services: AppServices
    private var sync: SyncCoordinator { services.sync }
    private var player: PlaybackController { services.playback }
    private var library: LibraryRepository { services.library }
    private var name: String {
        let value = LibraryRepository.clampedName(UIDevice.current.name)
        return value.isEmpty ? "iPhone" : value
    }
    private var running = false
    private var foreground = true
    private var peers: [String: PhonePeer] = [:]
    private var routes: [String: String] = [:]
    private var observers = Set<AnyCancellable>()
    private var watching = false
    private var batteryWasEnabled = false
    private var observation = UUID()
    private var lastPlaying = false
    private var recovery = QueueRecovery()
    private var recoveryTask: Task<Void, Never>?
    private var recoveryRevision: Int?
    private var invitation: PairURL?
    private var attempt: PhonePairing?
    private var favoriteWrite: (key: UUID, task: Task<CommandResult, Never>)?
    private var pairing: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private(set) var requestedParts: Set<ImportPart>?
    private var copyDeadline: Task<Void, Never>?
    private(set) var copyPeer: String?
    private var copyTask: Task<Void, Never>?
    private var copy: PhoneImport?
    private var batch = UUID()
    private lazy var handoffs = PhoneHandoffDriver(player: player, route: { [weak self] id, tracks in
        self?.route(id, tracks)
    }, publish: { [weak self] in self?.changed() })

    init(services: AppServices) {
        self.services = services
        local = LocalPlayback(playback: services.playback, library: services.library,
                              musicVideo: services.musicVideo, controlsVolume: false)
    }

    func start() {
        guard !running else { return }
        running = true
        handoffs.privateLists = { [weak self] in Set(self?.library.playlists.filter(\.localOnly).map(\.id) ?? []) }
        sync.onChange = { [weak self] in self?.reconcile() }
        sync.onExchange = { [weak self] id in
            guard let self, let peer = self.peers[id] else { return }
            self.sendPlaylists(peer)
            self.applyPlaylists(peer)
        }
        sync.onOneTap = { [weak self] in self?.pair($0) }
        sync.onLocalEdit = { [weak self] id in
            guard let self, let peer = self.peers[id], peer.online else { return }
            peer.needsPages = true
            peer.libraryChanged = true
            self.publish(peer)
        }
        sync.onMacPaired = { [weak self] item in
            self?.dropCopy()
            self?.copyPeer = item.serviceId
            self?.onEvent?(.pairing(.done))
        }
        reconcile()
    }

    deinit {
        pairing?.cancel()
        expiry?.cancel()
        recoveryTask?.cancel()
        copyTask?.cancel()
        copyDeadline?.cancel()
        let connections = Array(peers.values)
        let watched = watching, wasEnabled = batteryWasEnabled
        let restoreBattery = watched && !wasEnabled
        if !connections.isEmpty || restoreBattery {
            DispatchQueue.main.async {
                for peer in connections { peer.close() }
                if restoreBattery { UIDevice.current.isBatteryMonitoringEnabled = false }
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        PhoneIntents.unbind(self)
        sync.onChange = nil
        sync.onExchange = nil
        sync.onOneTap = nil
        sync.onMacPaired = nil
        sync.onLocalEdit = nil
        sync.stopDiscovery()
        cancelPairing()
        cancelImport()
        handoffs.close()
        stopWatching()
        for peer in peers.values { peer.close() }
        peers.removeAll()
        routes.removeAll()
        onEvent = nil
    }

    private func reconcile() {
        guard running else { return }
        let macs = sync.links.filter { $0.kind == .mac && sync.errors[$0.serviceId] != .unauthorized }
        for (id, peer) in peers where !macs.contains(where: {
            $0.serviceId == id && $0.deviceId == peer.link.deviceId && $0.host == peer.link.host
                && $0.port == peer.link.port && $0.pin == peer.link.pin
        }) {
            handoffs.disconnect(id)
            peer.close()
            peers[id] = nil
            if !macs.contains(where: { $0.serviceId == id && $0.deviceId == peer.link.deviceId }) {
                routes = routes.filter { $0.value != id }
                if copyPeer == id { dropCopy(); copyPeer = nil }
            } else if copyPeer == id { pauseCopy() }
        }
        for link in macs where peers[link.serviceId] == nil {
            let peer = PhonePeer(link, database: services.database, root: services.filesRoot)
            peers[link.serviceId] = peer
            peer.uploader.progress = { [weak self, weak peer] hash, offset, size, paused in
                guard let self, let peer, self.peers[link.serviceId] === peer else { return }
                self.progress(link.serviceId, hash: hash, offset: offset, size: size, paused: paused)
            }
            peer.uploader.failed = { [weak self, weak peer] hash, reason in
                guard let self, let peer, self.peers[link.serviceId] === peer else { return }
                peer.cancelFile(hash)
                self.onEvent?(.failure(reason))
                if self.copyPeer == link.serviceId, self.copy?.current?.hash == hash { self.pauseCopy() }
            }
        }
        for link in macs {
            guard let peer = peers[link.serviceId], peer.shareLibrary != link.syncLibrary else { continue }
            peer.shareLibrary = link.syncLibrary
            if !link.syncLibrary { peer.stopPages(discard: true) }
        }
        if macs.isEmpty { stopWatching() }
        else if !watching { watch() }
        maintain()
        showPeers()
    }

    private func showPeers() {
        let values = sync.links.map { link -> LinkPeer in
            let id = link.serviceId
            let peer = peers[id]
            let live = link.kind == .mac ? peer?.online == true : sync.connected.contains(id)
            let state: LinkPeer.Status = live ? .online : (peer?.channel != nil ? .connecting : .offline)
            return LinkPeer(id: id, name: link.name.isEmpty ? (link.kind == .mac ? "Mac" : "PC") : link.name,
                            system: link.kind == .mac ? .mac : .pc, status: state,
                            capabilities: peer?.capabilities ?? [], preferences: link.preferences)
        }
        onEvent?(.peers(values))
    }

    private func watch() {
        watching = true
        foreground = UIApplication.shared.applicationState != .background
        batteryWasEnabled = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        player.handoffStream = { [weak self] hash in
            guard let self, let id = self.routes[hash], let peer = self.peers[id] else { return nil }
            return peer.reader.asset(hash)
        }
        let center = NotificationCenter.default
        for notification in [UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification,
                             UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            center.publisher(for: notification).receive(on: RunLoop.main).sink { [weak self] note in
                guard let self, self.watching else { return }
                if note.name == UIApplication.didBecomeActiveNotification { self.foreground = true }
                if note.name == UIApplication.didEnterBackgroundNotification { self.foreground = false }
                self.changed()
            }.store(in: &observers)
        }
        library.$songsById.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            for peer in self.peers.values where !peer.pages.complete.isEmpty { self.applyPlaylists(peer) }
        }.store(in: &observers)
        services.lyrics.$state.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            for peer in self.peers.values { self.publish(peer) }
        }.store(in: &observers)
        observe()
        changed()
    }

    private func stopWatching() {
        guard watching else { return }
        watching = false
        observation = UUID()
        recoveryTask?.cancel()
        recoveryTask = nil
        observers.removeAll()
        if !batteryWasEnabled { UIDevice.current.isBatteryMonitoringEnabled = false }
        player.handoffStream = nil
        handoffs.close()
    }

    private func observe() {
        let epoch = observation
        withObservationTracking {
            _ = local.state
        } onChange: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.watching, self.observation == epoch else { return }
                self.observe()
                self.changed()
            }
        }
    }

    private func changed() {
        guard watching else { return }
        onEvent?(.localPlaying(player.isPlaying))
        recoverIfNeeded()
        lastPlaying = player.isPlaying
        maintain()
        let hash = player.isPlaying ? player.current.flatMap { library.songsById[$0.songId]?.hash?.lowercased() ?? $0.portableHash } : nil
        for peer in peers.values {
            peer.uploader.prioritize(hash)
            publish(peer)
        }
    }

    private func recoverIfNeeded() {
        if player.status == .playing {
            if recovery.needsConfirmation, recoveryRevision != player.queueRevision {
                recoveryTask?.cancel()
                recoveryRevision = player.queueRevision
                recoveryTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(QueueRecovery.confirmMs)) } catch { return }
                    if self?.player.status == .playing { self?.recovery.confirmed() }
                }
            }
            return
        }
        guard case .failed = player.status, lastPlaying, let item = player.current, item.portableHash != nil else { return }
        recoveryTask?.cancel()
        let revision = player.queueRevision
        let paused = player.pauseRevision
        let next = recovery.nextIndex(player.index, ids: player.queue.map(\.songId), repeatOne: player.repeatMode == .one)
        let result = recovery.restricted(item.songId, hasNext: next != nil && !player.sleepAtTrackEnd)
        onEvent?(.failure(.fileOnOtherDevice))
        guard let next, let delay = result.delayMs, player.queueEntryKeys.indices.contains(next) else { return }
        let entry = player.queueEntryKeys[next]
        recoveryTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, self.player.queueRevision == revision, self.player.pauseRevision == paused,
                  case .failed = self.player.status else { return }
            guard !self.player.sleepAtTrackEnd else { return }
            self.recovery.changedItem()
            self.player.jump(toEntry: entry)
        }
    }

    private func maintain() {
        guard watching else { return }
        for peer in peers.values {
            if foreground || player.isPlaying {
                if peer.loop == nil { peer.reader.resume(); connect(peer) }
            } else if peer.loop != nil {
                peer.loop?.cancel()
                peer.loop = nil
                peer.reader.suspend()
                disconnect(peer)
            }
        }
    }

    private func connect(_ peer: PhonePeer) {
        let id = peer.link.serviceId
        peer.loop = Task { [weak self, weak peer] in
            var failures = 0
            while !Task.isCancelled, let peer, self?.peers[id] === peer {
                let socket = LinkChannelClient(peer.link)
                peer.channel = socket
                self?.showPeers()
                socket.start(peerToPeer: failures > 0)
                let assembly = PhoneAssembly()
                do {
                    let hello = LinkBody(name: self?.name ?? "iPhone", os: "iphone",
                        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1",
                        capabilities: ["localTracks", "handoff", "queue", "lyrics"])
                    try await socket.send(.init(type: .hello, body: hello))
                    guard !Task.isCancelled, peer.channel === socket else { socket.cancel(); break }
                    self?.heartbeat(peer, socket)
                    for await message in socket.incoming {
                        guard !Task.isCancelled, peer.channel === socket, let self else { break }
                        try await self.receive(message, peer: peer, socket: socket, assembly: assembly)
                    }
                } catch {}
                await assembly.reset()
                await socket.close()
                guard !Task.isCancelled, peer.channel === socket else { break }
                if peer.online { failures = 0 }
                self?.disconnect(peer, checkRevocation: true)
                if failures == 1 || failures == 4 { self?.sync.refreshEndpoint() }
                let delay = LinkChannelClient.retry(failures)
                failures = min(4, failures + 1)
                do { try await Task.sleep(for: .seconds(delay)) } catch { break }
            }
        }
    }

    private func disconnect(_ peer: PhonePeer, checkRevocation: Bool = false) {
        let id = peer.link.serviceId
        handoffs.disconnect(id)
        peer.disconnect()
        if copyPeer == id { pauseCopy() }
        sync.channel(id, connected: false, checkRevocation: checkRevocation && foreground)
    }

    private func heartbeat(_ peer: PhonePeer, _ socket: LinkChannelClient) {
        peer.heartbeat = Task { [weak self, weak peer] in
            var ping = true
            while !Task.isCancelled, let peer, peer.channel === socket {
                do {
                    if ping {
                        let stamp = PhoneTime.now
                        peer.ping = stamp
                        try await socket.send(.init(type: .ping, body: .init(sentAtMs: stamp)))
                    }
                    if self?.player.status == .playing { self?.publish(peer) }
                    ping.toggle()
                    try await Task.sleep(for: .seconds(LinkLimits.stateSeconds))
                } catch { if !Task.isCancelled { socket.cancel() }; return }
            }
        }
    }

    private func publish(_ peer: PhonePeer) {
        guard peer.online, let socket = peer.channel else { return }
        peer.dirty = true
        guard peer.publisher == nil else { return }
        peer.publisher = Task { [weak self, weak peer] in
            guard let peer else { return }
            defer { if peer.channel === socket { peer.publisher = nil } }
            while !Task.isCancelled, peer.dirty, peer.channel === socket, let self {
                peer.dirty = false
                do {
                    var state = self.local.sample()
                    state.volume = nil
                    state.muted = false
                    state.activeHandoff = self.handoffs.confirmation(for: peer.link.serviceId)
                    let records = self.library.songsById
                    state.track = self.player.current.flatMap { try? PhonePlayback.remote($0, records: records) }
                    let tracks = self.player.queue
                    let keys = self.player.queueEntryKeys
                    let index = self.player.index
                    let words = self.services.lyrics.state
                    try await socket.send(.init(type: .state, body: .init(state: state)))
                    guard !Task.isCancelled, peer.channel === socket else { return }
                    if peer.queueSent != state.queueRevision {
                        let queue = try await PhonePlayback.queue(tracks, keys: keys, index: index,
                            revision: state.queueRevision, records: records)
                        try await socket.send(.init(type: .queue, body: .init(entries: queue.entries, index: queue.index,
                                                                             revision: queue.revision)))
                        peer.queueSent = queue.revision
                    }
                    // A failed search is told too, or the other side would keep searching. A later success replaces it.
                    var found: LyricsResult?
                    var failed = false
                    switch words {
                    case .loaded(let result): found = result
                    case .failed: failed = true
                    case .idle, .loading: break
                    }
                    let sent = state.track.map { failed ? $0.id + "!" : $0.id }
                    if peer.lyricsSent != sent {
                        peer.lyricsSent = nil
                        if let id = state.track?.id, found != nil || failed {
                            var lines: [LinkLyric] = []
                            if let found { lines = await PhonePlayback.lines(found) }
                            try await socket.send(.init(type: .lyrics, body: .init(trackId: id, lines: lines)))
                            peer.lyricsSent = sent
                        }
                    }
                    if peer.libraryChanged {
                        peer.libraryChanged = false
                        try await socket.send(.init(type: .libraryChanged))
                    }
                } catch {
                    if !Task.isCancelled, peer.channel === socket { self.onEvent?(.failure(error as? LinkFailure ?? .unavailable)) }
                    return
                }
            }
        }
    }

    private func receive(_ message: LinkEnvelope, peer: PhonePeer, socket: LinkChannelClient,
                         assembly: PhoneAssembly) async throws {
        let id = peer.link.serviceId
        let body = message.body
        guard peer.online || [.hello, .ping, .pong].contains(message.type) else { throw LinkFailure.invalid }
        switch message.type {
        case .hello:
            guard !peer.online, body.os == "mac", (body.capabilities?.count ?? 0) <= 64 else { throw LinkFailure.invalid }
            peer.capabilities = Set(body.capabilities ?? [])
            peer.online = true
            peer.needsPages = true
            let hash = player.current.flatMap { library.songsById[$0.songId]?.hash?.lowercased() ?? $0.portableHash }
            peer.uploader.prioritize(player.isPlaying ? hash : nil)
            peer.uploader.resume(peer.link)
            sync.channel(id, connected: true)
            publish(peer)
            if copyPeer == id { resumeCopy() }
        case .ping:
            try await socket.send(.init(type: .pong, body: .init(sentAtMs: body.sentAtMs, remoteAtMs: PhoneTime.now)))
        case .pong:
            if let sent = body.sentAtMs, sent == peer.ping, let remote = body.remoteAtMs {
                peer.ping = nil
                peer.clock.add(sentAtMs: sent, remoteAtMs: remote, receivedAtMs: PhoneTime.now)
            }
        case .state:
            guard let state = body.state, state.position <= 86_400, state.duration <= 86_400 else { throw LinkFailure.invalid }
            peer.revision = state.queueRevision
            let playing = state.status == .playing || state.status == .loading
            peer.uploader.playingRemotely(playing ? state.track?.hash : nil)
            onEvent?(.state(peerId: id, state: state, offsetMs: peer.clock.offsetMs))
            await handoffs.receive(message, from: id, transport: socket, offsetMs: peer.clock.offsetMs)
        case .queue:
            guard let entries = body.entries, let index = body.index, let revision = body.revision,
                  entries.allSatisfy({ $0.entry?.isEmpty == false }),
                  Set(entries.compactMap(\.entry)).count == entries.count else { throw LinkFailure.invalid }
            peer.revision = revision
            onEvent?(.queue(peerId: id, .init(entries: entries, index: index, revision: revision)))
        case .lyrics:
            if let track = body.trackId, let lines = body.lines {
                guard lines.allSatisfy({ (0...86_400_000).contains($0.startMs) }) else { throw LinkFailure.invalid }
                onEvent?(.lyrics(peerId: id, .init(trackId: track, lines: lines)))
            }
        case .command:
            guard let key = body.commandId, let command = body.command else { throw LinkFailure.invalid }
            let result: CommandResult
            if let previous = peer.answers[key] { result = previous }
            else {
                result = await execute(command, revision: body.expectedRevision, peer: peer, socket: socket)
                peer.remember(result, id: key)
            }
            guard peer.channel === socket else { return }
            try await socket.send(.init(type: .result, body: .init(commandId: key, result: result)))
            if result == .staleQueue { peer.queueSent = nil }
            publish(peer)
        case .result:
            if let key = body.commandId, let result = body.result { peer.complete(key, result) }
        case .fileRequest:
            if let hash = body.hash, let offset = body.offset {
                if copyPeer == id && copy?.current?.hash == hash { copyDeadline?.cancel(); copyDeadline = nil }
                peer.uploader.request(hash, offset: offset)
            }
        case .fileCancel:
            if let hash = body.hash {
                peer.uploader.cancel(hash)
                if id == copyPeer && copy?.current?.hash == hash { pauseCopy() }
            }
        case .libraryChanged:
            if body.trackId != nil {
                guard peer.shareLibrary, peer.capabilities.contains("localTracks") else { return }
                do {
                    if try peer.pages.accept(body) { applyPlaylists(peer) }
                } catch {
                    peer.pages.resetPartial()
                    onEvent?(.failure(.invalid))
                }
            } else if let requested = body.capabilities {
                guard requested.count <= ImportPart.allCases.count else { throw LinkFailure.invalid }
                let parts = Set(requested.compactMap(ImportPart.init(rawValue:)))
                guard parts.count == requested.count else { throw LinkFailure.invalid }
                if parts.isEmpty {
                    if id == copyPeer { dropCopy() }
                } else if copyPeer == id, copy?.parts == parts {
                    resumeCopy()
                } else if copy == nil, copyTask == nil, foreground, copyPeer == nil || copyPeer == id {
                    // A remote request opens the same local choice; only the phone grants consent.
                    copyPeer = id
                    requestedParts = parts
                    onEvent?(.pairing(.done))
                }
            } else { sync.remoteChanged(id) }
        case .settingsSnapshot: break
        case .handoffPart, .handoffOffer, .handoffReady, .handoffCancel, .handoffCommit, .handoffStarted:
            var snapshot: LinkSnapshot?
            if message.type == .handoffPart || message.type == .handoffOffer {
                snapshot = try await assembly.accept(message)
                if message.type == .handoffPart { return }
            } else if message.type == .handoffCancel { await assembly.reset() }
            guard !Task.isCancelled, peer.channel === socket else { return }
            await handoffs.receive(message, snapshot: snapshot, from: id, transport: socket, offsetMs: peer.clock.offsetMs)
        }
    }

    private func route(_ id: String, _ tracks: [Track]) {
        let keep = Set(player.queue.compactMap(\.portableHash))
        routes = routes.filter { keep.contains($0.key) }
        for track in tracks {
            if let hash = track.portableHash { routes[hash] = id }
        }
    }

    private func execute(_ command: RemoteCommand, revision: Int?, peer: PhonePeer,
                         socket: LinkChannelClient) async -> CommandResult {
        guard revision == player.queueRevision else { return .staleQueue }
        if command.needsVolumeControl { return .unsupported }
        if case .seek(let value) = command, value > 86_400 { return .invalid }
        if case .favorite(let wanted) = command {
            guard let track = player.current else { return .unavailable }
            return await writeFavorite(wanted, track: track).value
        }
        let resolved = await PhonePlayback.resolve(command, songs: library.songs)
        guard !Task.isCancelled, peer.channel === socket else { return .unavailable }
        guard revision == player.queueRevision else { return .staleQueue }
        switch resolved {
        case .playTracks(let tracks, _):
            recovery.newQueue()
            route(peer.link.serviceId, tracks)
        case .queueAdd(let tracks), .queuePlayNext(let tracks): route(peer.link.serviceId, tracks)
        default: break
        }
        return local.perform(resolved)
    }

    func performLocal(_ command: RemoteCommand) {
        guard case .favorite(let wanted) = command else { local.perform(command); return }
        guard let track = player.current else { return }
        _ = writeFavorite(wanted, track: track)
    }

    private func writeFavorite(_ wanted: Bool, track: Track) -> Task<CommandResult, Never> {
        let previous = favoriteWrite?.task
        let key = UUID()
        let task = Task { [weak self, services] () -> CommandResult in
            _ = await previous?.value
            defer { if self?.favoriteWrite?.key == key { self?.favoriteWrite = nil } }
            do {
                let changed = try await PhonePlayback.favorite(wanted, track: track, database: services.database,
                                                               root: services.filesRoot)
                if changed { services.library.localChanges.send() }
                return .accepted
            } catch {
                self?.onEvent?(.failure(.unavailable))
                return .failed
            }
        }
        // A committed favorite must survive view dismissal. The finite writer task drains on shutdown.
        favoriteWrite = (key, task)
        return task
    }

    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult {
        guard let connection = peers[peer.id], connection.online else { return .unavailable }
        do {
            let safe = try await PhonePlayback.outgoing(command, records: library.songsById)
            guard peers[peer.id] === connection else { return .unavailable }
            if case .playTracks(let tracks, let index) = safe, tracks.indices.contains(index) {
                connection.uploader.playingRemotely(tracks[index].portableHash)
            }
            return await connection.command(safe)
        } catch { return .invalid }
    }

    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws {
        guard (source == nil) != (target == nil), let id = (source ?? target)?.id,
              let peer = peers[id], peer.online, let socket = peer.channel else { throw LinkFailure.unavailable }
        try await handoffs.begin(peer: id, channel: socket, pull: source != nil)
    }

    func syncNow(_ peer: LinkPeer) async { await sync.syncNow(for: peer.id) }
    func unlink(_ peer: LinkPeer) async { await sync.unpair(peer.id) }
    func setPreferences(_ preferences: SyncPreferences, for peer: LinkPeer) async {
        let changed = preferences.syncTelemetry != peer.preferences.syncTelemetry
            || preferences.telemetryConfirmedAt != peer.preferences.telemetryConfirmedAt
        await sync.setPreferences(library: preferences.syncLibrary != peer.preferences.syncLibrary ? preferences.syncLibrary : nil,
                                  history: changed ? preferences.syncTelemetry : nil, for: peer.id)
    }

    func beginPairing() { sync.startDiscovery() }
    func endPairing() { sync.stopDiscovery() }

    func pair(_ service: DiscoveredPC) {
        guard running, pairing == nil, invitation == nil, attempt == nil else { return }
        onEvent?(.pairing(.waiting))
        pairing = Task { [weak self, name] in
            do {
                let attempt = try await PhonePairing.begin(service, name: name)
                guard let self, !Task.isCancelled else { return }
                self.pairing = nil
                self.attempt = attempt
                self.armExpiry(attempt.deadline)
                self.onEvent?(.pairing(.compare(code: attempt.code, name: service.name)))
            } catch {
                guard !Task.isCancelled else { return }
                self?.pairing = nil
                self?.onEvent?(.pairing(.failed(error as? LinkFailure ?? .unavailable)))
            }
        }
    }

    func confirm(_ invitation: PairURL) {
        guard running, pairing == nil, attempt == nil, self.invitation == nil, invitation.expiresAt > Date() else { return }
        self.invitation = invitation
        armExpiry(ContinuousClock.now.advanced(by: .seconds(max(0, invitation.expiresAt.timeIntervalSinceNow))))
        onEvent?(.pairing(.compare(code: PairingCode.format(invitation.payload.code), name: invitation.payload.name)))
    }

    private func armExpiry(_ deadline: ContinuousClock.Instant) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            self?.cancelPairing()
            self?.onEvent?(.pairing(.failed(.rejected)))
        }
    }

    func answerPairing(_ accepted: Bool) {
        guard pairing == nil, attempt != nil || invitation != nil else { return }
        let ticket = attempt
        let qr = invitation
        attempt = nil
        invitation = nil
        pairing = Task { [weak self, sync] in
            var success = false
            do {
                if let ticket {
                    let response = try await ticket.finish(accepted)
                    try Task.checkCancellation()
                    self?.expiry?.cancel()
                    success = await sync.finishPairing(response, deviceId: ticket.deviceId, service: ticket.service, pin: ticket.pin)
                } else if let qr, accepted, qr.expiresAt > Date() {
                    self?.expiry?.cancel()
                    let kind: SyncPeerKind = qr.kind == .mac ? .mac :
                        sync.discoveredPCs.first { $0.serviceId.lowercased() == qr.payload.id.lowercased() }?.kind ?? .pc
                    success = await sync.pair(payload: qr.payload, kind: kind)
                }
            } catch {}
            guard let self, !Task.isCancelled else { return }
            self.expiry?.cancel()
            self.pairing = nil
            self.onEvent?(.pairing(success ? .done : .failed(.rejected)))
        }
    }

    func cancelPairing() {
        expiry?.cancel()
        expiry = nil
        pairing?.cancel()
        pairing = nil
        invitation = nil
        attempt = nil
        onEvent?(.pairing(.idle))
    }

}

extension PhoneLinkDriver {
    /// What the running or paused copy includes. Resuming must never add something the person left out.
    var copyParts: Set<ImportPart>? { copy?.parts }

    func prepareCopy(for id: String) -> Set<ImportPart> {
        let asked = copyPeer == id ? requestedParts : nil
        if copy == nil, copyTask == nil, peers[id] != nil { copyPeer = id }
        return asked ?? Set(ImportPart.allCases)
    }

    /// The choice was closed without copying: another Mac may ask again.
    func releaseCopy() {
        guard copy == nil, copyTask == nil else { return }
        copyPeer = nil
        requestedParts = nil
    }

    func estimateImport(_ parts: Set<ImportPart>) async throws -> (songs: Int, bytes: Int64) {
        let files = try await PhoneFile.catalog(database: services.database, root: services.filesRoot, parts: parts)
        let plan = try PhoneImport(parts: parts, files: files)
        let count = try await plan.songCount(database: services.database)
        return (count, plan.totalBytes)
    }

    func startImport(_ parts: Set<ImportPart>) async {
        guard running, !parts.isEmpty, copyTask == nil else { return }
        if let plan = copy, plan.parts == parts, let id = copyPeer {
            if sync.errors[id] != nil { await sync.syncNow(for: id) }
            guard sync.errors[id] == nil else { onEvent?(.failure(.unavailable)); return }
            resumeCopy()
            return
        }
        guard let id = copyPeer ?? (peers.count == 1 ? peers.keys.first : nil), let peer = peers[id] else {
            onEvent?(.failure(.unavailable))
            return
        }
        dropCopy()
        requestedParts = nil
        copyPeer = id
        let epoch = batch
        let link = peer.link
        let database = services.database
        let root = services.filesRoot
        if let part = ImportPart.allCases.first(where: parts.contains) {
            onEvent?(.transfer(.init(part: part)))
        }
        // The app owns this transaction even if the presenting sheet goes away.
        copyTask = Task { [weak self, sync] in
            do {
                let files = try await PhoneFile.catalog(database: database, root: root, parts: parts)
                let plan = try PhoneImport(parts: parts, files: files)
                try Task.checkCancellation()
                try await PhoneImport.select(parts, link: link, database: database)
                guard self?.batch == epoch, !Task.isCancelled else { return }
                await sync.reloadPreferences(for: id)
                guard self?.batch == epoch, !Task.isCancelled else { return }
                await sync.syncNow(for: id)
                guard let self, self.batch == epoch, !Task.isCancelled else { return }
                self.copyTask = nil
                self.copy = plan
                if sync.errors[id] != nil {
                    self.pauseCopy()
                    self.onEvent?(.failure(.unavailable))
                } else { self.resumeCopy() }
            } catch {
                guard let self, self.batch == epoch else { return }
                self.copyTask = nil
                self.onEvent?(.transfer(nil))
                self.onEvent?(.failure(error as? LinkFailure ?? .unavailable))
            }
        }
        await copyTask?.value
    }

    private func waitForFile(_ hash: String) {
        copyDeadline?.cancel()
        copyDeadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard self?.copy?.current?.hash == hash else { return }
            self?.pauseCopy()
            self?.onEvent?(.failure(.suspended))
        }
    }

    private func pauseCopy() {
        copyDeadline?.cancel()
        copyDeadline = nil
        guard let copy else { return }
        copyTask?.cancel()
        copyTask = nil
        onEvent?(.transfer(copy.progress(paused: true)))
    }

    private func resumeCopy() {
        guard let copy, let id = copyPeer, copyTask == nil else { return }
        guard let peer = peers[id], peer.online, let socket = peer.channel else { pauseCopy(); return }
        guard copy.current == nil || peer.capabilities.contains("localTracks") else {
            pauseCopy()
            onEvent?(.failure(.fileOnOtherDevice))
            return
        }
        let epoch = batch
        let theme = services.themeStore
        let settings = LinkBody(theme: copy.parts.contains(.theme) ? [
            "style": theme.style.rawValue, "mode": theme.mode.rawValue,
            "colors": ThemeStore.serializeThemeColors(theme.colors)
        ] : nil, equalizer: copy.parts.contains(.equalizer) ? EqualizerSettings.shared.gains : nil)
        copyTask = Task { [weak self] in
            do {
                if !copy.settingsSent && (settings.theme != nil || settings.equalizer != nil) {
                    try await socket.send(.init(type: .settingsSnapshot, body: settings))
                }
                guard self?.batch == epoch, !Task.isCancelled else { return }
                self?.copy?.settingsSent = true
                if let current = copy.current {
                    let entry = RemoteTrack(id: current.track.songId, title: current.track.title,
                        artist: current.track.artistLine, album: current.track.album, artwork: current.track.artwork,
                        hash: current.hash)
                    self?.waitForFile(current.hash)
                    try await socket.send(.init(type: .libraryChanged, body: .init(entries: [entry],
                        index: copy.index, total: copy.files.count, hash: current.hash, offset: current.size)))
                } else {
                    try await socket.send(.init(type: .libraryChanged, body: .init(total: 0)))
                }
                guard let self, self.batch == epoch, !Task.isCancelled else { return }
                self.copyTask = nil
                if self.copy?.index != copy.index { self.resumeCopy(); return }
                if let current = self.copy { self.onEvent?(.transfer(current.progress(paused: false))) }
                if copy.current == nil { self.copy = nil; self.copyPeer = nil }
            } catch {
                guard !Task.isCancelled, self?.batch == epoch else { return }
                self?.pauseCopy()
                self?.onEvent?(.failure(.unavailable))
            }
        }
    }

    private func progress(_ id: String, hash: String, offset: Int64, size: Int64, paused: Bool) {
        guard id == copyPeer, var plan = copy, let file = plan.current, file.hash == hash,
              offset >= 0, offset <= file.size, size == file.size || paused else { return }
        plan.offset = offset
        if !paused, offset == file.size {
            plan.index += 1
            plan.bytes += offset
            plan.offset = 0
        }
        copy = plan
        onEvent?(.transfer(plan.progress(paused: paused)))
        if plan.index == plan.files.count { copy = nil; copyPeer = nil }
        else if plan.offset == 0 && !paused { resumeCopy() }
    }

    func cancelImport() {
        let socket = copy == nil ? nil : copyPeer.flatMap { peers[$0]?.channel }
        dropCopy()
        // The Mac would keep waiting for the next song of a copy that no longer exists.
        if let socket { Task { try? await socket.send(.init(type: .libraryChanged, body: .init(total: 0))) } }
    }

    private func dropCopy() {
        batch = UUID()
        copyDeadline?.cancel()
        copyDeadline = nil
        requestedParts = nil
        copyTask?.cancel()
        copyTask = nil
        if let id = copyPeer, let peer = peers[id], let hash = copy?.current?.hash {
            peer.uploader.cancel(hash)
            peer.cancelFile(hash)
        }
        copy = nil
        copyPeer = nil
        onEvent?(.transfer(nil))
    }
}

extension PhoneLinkDriver {
    private func sendPlaylists(_ peer: PhonePeer) {
        guard peer.online, peer.shareLibrary, peer.needsPages, peer.capabilities.contains("localTracks"),
              let socket = peer.channel else { return }
        peer.playlistSend?.cancel()
        peer.needsPages = false
        let database = services.database
        let records = library.songsById
        peer.playlistSend = Task { [weak self, weak peer, link = peer.link] in
            do {
                let lists = try await PhonePlaylistPages.shared(database: database, link: link)
                let known = try await database.writer.read { try LinkedPlaylist.known($0, peer: link.serviceId) }
                try await PhonePlaylistPages.send(lists, records: records, known: known, socket: socket)
            } catch {
                guard !Task.isCancelled else { return }
                peer?.needsPages = true
                self?.onEvent?(.failure(.unavailable))
            }
            if !Task.isCancelled { peer?.playlistSend = nil }
        }
    }

    private func applyPlaylists(_ peer: PhonePeer) {
        guard peer.shareLibrary, !peer.pages.complete.isEmpty else { return }
        if peer.playlistApply != nil { peer.applyAgain = true; return }
        let database = services.database
        peer.playlistApply = Task { [weak self, weak peer] in
            guard let peer else { return }
            defer { if !Task.isCancelled { peer.playlistApply = nil } }
            var changed = false
            repeat {
                peer.applyAgain = false
                for page in peer.pages.complete.values {
                    guard !Task.isCancelled, peer.shareLibrary else { return }
                    do {
                        let outcome = try await PhonePlaylistPages.apply(page, database: database, link: peer.link)
                        if outcome != .waiting && !Task.isCancelled { peer.pages.applied(page) }
                        if outcome == .changed { changed = true }
                    } catch {
                        if !Task.isCancelled { self?.onEvent?(.failure(.unavailable)) }
                    }
                }
            } while peer.applyAgain
            // The Mac learns what both have now. Its answer changes nothing here, so this ends.
            if changed && !Task.isCancelled {
                peer.needsPages = true
                self?.sendPlaylists(peer)
            }
        }
    }
}
