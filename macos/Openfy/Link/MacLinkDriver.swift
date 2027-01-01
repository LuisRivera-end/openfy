import AppKit
import Combine
import Foundation
import Observation
import SwiftUI

@MainActor final class MacLinkDriver: LinkDriver {
    var onEvent: ((LinkDriverEvent) -> Void)?
    /// Set by MacServices when wiring the shared, multi-link coordinator.
    var onServiceId: ((String) -> Void)?
    let services: AppServices
    let local: LocalPlayback
    let store: any SyncHubStore
    private var pairing: PairingService?
    private var server: LinkServer?
    private var advertiser: BonjourAdvertiser?
    private var identity: LinkIdentity?
    private var name = "Mac"
    private var port = 0
    private var visible = false
    private var sleeping = false
    private var renew = false
    private var dirty = false
    private var run = UUID()
    private var running = false
    private var lifecycle: Task<Void, Never>?
    private var renewal: Task<Void, Never>?
    private var shutdown: Task<Void, Never>?
    private var actions: [UUID: Task<Void, Never>] = [:]
    private var observers = Set<AnyCancellable>()
    private var order: [String] = []
    private var refreshID = UUID()
    private var polling: Task<Void, Never>?
    private var lyricsWork: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var recovery = QueueRecovery()
    private var lastState: RemoteState?
    private var lastSent: Int64 = 0
    private var owners: [String: String] = [:]
    private var requested: [String: String] = [:]
    private var loader: LinkResourceLoader?
    private var connections: LinkConnections?
    private(set) var inbox: FileInbox?
    private(set) var peers: [String: MacLinkPeer] = [:]
    var copy = MacFirstCopy()
    var active: Bool { running && !sleeping }

    nonisolated static func needsListener(active: Bool, visible: Bool, pairing: Bool, devices: Int) -> Bool {
        active && (visible || pairing || devices > 0)
    }

    private lazy var transfers: HandoffDriver = {
        let driver = HandoffDriver(player: services.playback, route: { [weak self] id, queue, index in
            await self?.route(queue, index: index, from: id)
        }, publish: { [weak self] in self?.publish(force: true) })
        driver.privateLists = { [weak self] in
            Set(self?.services.library.playlists.filter(\.localOnly).map(\.id) ?? [])
        }
        return driver
    }()

    init(services: AppServices, local: LocalPlayback, store: (any SyncHubStore)? = nil) {
        self.services = services
        self.local = local
        self.store = store ?? SQLiteSyncHubStore(database: services.database, library: services.library)
    }

    func start() {
        guard !running else { return }
        running = true
        sleeping = false
        services.sync.handleScenePhase(.active)
        let epoch = UUID()
        run = epoch
        pairing = PairingService(store: store) { [weak self] state in await self?.pairState(state, epoch: epoch) }
        let inbox = FileInbox(root: services.filesRoot, database: services.database, library: services.library) { [weak self] id, hash, bytes, total in
            await self?.progress(id, hash: hash, bytes: bytes, total: total, epoch: epoch)
        }
        self.inbox = inbox
        loader = LinkResourceLoader(inbox: inbox)
        services.playback.handoffStream = { [weak self] hash in
            guard let self, let id = self.owners[hash] else { return nil }
            self.request(hash, from: id)
            return self.loader?.asset(hash)
        }
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.publisher(for: NSWorkspace.willSleepNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sleep(true) }.store(in: &observers)
        notifications.publisher(for: NSWorkspace.didWakeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sleep(false) }.store(in: &observers)
        services.library.localChanges.merge(with: services.library.sessionChanges)
            .throttle(for: .milliseconds(500), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.connections?.changed() }.store(in: &observers)
        services.library.localChanges
            .debounce(for: .milliseconds(700), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                for peer in self.peers.values { self.sendPlaylists(to: peer) }
            }.store(in: &observers)
        services.lyrics.$state.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sendLyrics() }.store(in: &observers)
        observePlayback(epoch)
        schedule()
    }

    private func observePlayback(_ epoch: UUID) {
        guard run == epoch else { return }
        let state = withObservationTracking {
            local.state
        } onChange: { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.observePlayback(epoch) }
        }
        guard active else { return }
        onEvent?(.localPlaying(state.status == .playing || state.status == .loading))
        if state.status != lastState?.status || state.track?.id != lastState?.track?.id {
            monitorRecovery()
        }
        if !peers.values.contains(where: { $0.value.canControl }) {
            lastState = state
            return
        }
        var sample = state
        sample.position = local.position
        sample.sampledAtMs = LinkTime.now
        publish(sample: sample)
    }

    private func sleep(_ value: Bool) {
        guard running, sleeping != value else { return }
        sleeping = value
        services.sync.handleScenePhase(value ? .background : .active)
        if value {
            transfers.close()
            pauseCopy()
            recoveryTask?.cancel()
            lyricsWork?.cancel()
            for peer in peers.values { peer.playlistSend?.cancel() }
            withdraw()
        } else {
            if let id = copy.device, peers[id]?.value.canControl == true { resumeCopy(id) }
            publish(force: true)
        }
        renew = visible
        schedule()
    }

    private func schedule() {
        dirty = true
        guard running, lifecycle == nil else { return }
        let epoch = run
        lifecycle = Task { [weak self, shutdown] in
            await shutdown?.value
            while !Task.isCancelled, let self, self.run == epoch, self.dirty {
                self.dirty = false
                await self.reconcile(epoch)
            }
            if self?.run == epoch { self?.lifecycle = nil }
        }
    }

    private func reconcile(_ epoch: UUID) async {
        guard let pairing, let inbox else { return }
        await inbox.pause(sleeping)
        await refresh(epoch)
        guard run == epoch else { return }
        if !visible { await pairing.hide() }
        let busy = await pairing.busy
        guard run == epoch else { return }
        guard Self.needsListener(active: active, visible: visible, pairing: busy, devices: peers.count) else {
            withdraw()
            let old = server
            server = nil
            connections = nil
            port = 0
            await old?.stop()
            return
        }
        do {
            if server == nil {
                let (identity, name) = try await Self.configuration(root: services.filesRoot)
                guard active, epoch == run, visible || !peers.isEmpty || busy else { return }
                self.identity = identity
                self.name = name
                onServiceId?(identity.serviceId)
                await pairing.configure(identity, name: name)
                guard active, epoch == run, visible || !peers.isEmpty || busy else { return }
                let events = LinkConnections { [weak self] id in
                    DispatchQueue.main.async { [weak self] in self?.updateStream(id, epoch: epoch) }
                }
                let routes = SyncRoutes(store: store, pairing: pairing, files: .init(inbox: inbox), events: events,
                    update: { [weak self] in
                        // Its own task: the request that asks for it may already be cancelled.
                        await Task { await self?.refresh(epoch) }.value
                    },
                    connected: { [weak self] in await self?.connect($0, epoch: epoch, events: events) },
                    received: { [weak self] in await self?.receive($0, message: $1, snapshot: $2) },
                    disconnected: { [weak self] in await self?.disconnect($0) })
                let new = LinkServer(routes: routes)
                connections = events
                server = new
                let bound = try await new.listen(identity: identity)
                guard epoch == run, server === new else { await new.stop(); return }
                port = bound
            }
            guard active, let identity, port > 0 else { return }
            if advertiser == nil {
                let service = await Self.advertise(identity.serviceId, name: name, port: port, announced: { [weak self] value in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.run == epoch else { return }
                        self.onEvent?(.announced(value))
                    }
                }, changed: { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.networkChanged(epoch) }
                })
                guard epoch == run, active else { service.stop(); return }
                advertiser = service
            }
            if visible, renew {
                renew = false
                do {
                    let ips = await Self.addresses()
                    guard active, visible, epoch == run else { return }
                    let offer = try await pairing.offer(ips: ips, port: port)
                    guard active, visible, epoch == run else { return }
                    onEvent?(.pairingOffer(offer))
                    renewAfter(270)
                } catch {
                    guard epoch == run, visible else { return }
                    onEvent?(.pairingOffer(nil))
                    onEvent?(.pairing(.failed(.unavailable)))
                    renewAfter(3)
                }
            }
        } catch {
            guard run == epoch else { return }
            server = nil
            connections = nil
            // Retry quietly in the background; only the pairing screen needs to know right away.
            if visible { onEvent?(.failure(.unavailable)) }
            renewAfter(visible ? 2 : 30)
        }
    }

    nonisolated private static func configuration(root: URL) async throws -> (LinkIdentity, String) {
        var name = PlatformActions.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf8.count > 56 { name.removeLast() }
        return (try LinkIdentity.load(root: root), name.isEmpty ? "Mac" : name)
    }

    nonisolated private static func addresses() async -> [String] { BonjourAdvertiser.addresses() }

    nonisolated private static func advertise(_ id: String, name: String, port: Int,
                                               announced: @escaping @Sendable (Bool) -> Void,
                                               changed: @escaping @Sendable () -> Void) async -> BonjourAdvertiser {
        BonjourAdvertiser(id: id, name: name, port: port, announced: announced, changed: changed)
    }

    private func networkChanged(_ epoch: UUID) {
        guard run == epoch, active else { return }
        withdraw()
        renew = visible
        schedule()
    }

    private func withdraw() {
        advertiser?.stop()
        advertiser = nil
        renewal?.cancel()
        renewal = nil
        onEvent?(.pairingOffer(nil))
    }

    private func renewAfter(_ seconds: Int) {
        renewal?.cancel()
        renewal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.renew = true
            self?.schedule()
        }
    }

    private func pairState(_ state: PairingState, epoch: UUID) async {
        guard epoch == run else { return }
        onEvent?(.pairing(state))
        if state == .done {
            await refresh(epoch)
            guard epoch == run else { return }
            renew = visible
        }
        if state == .done || !visible { schedule() }
    }

    func beginPairing() {
        guard running else { return }
        visible = true
        renew = true
        schedule()
    }

    func endPairing() {
        visible = false
        renewal?.cancel()
        onEvent?(.pairingOffer(nil))
        schedule()
    }

    @discardableResult
    func action(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard running, actions.count < 64 else { onEvent?(.failure(.limit)); return nil }
        let key = UUID()
        let task = Task { [weak self] in
            defer { self?.actions[key] = nil }
            guard !Task.isCancelled else { return }
            await operation()
        }
        actions[key] = task
        return task
    }

    func answerPairing(_ accepted: Bool) {
        action { [pairing] in await pairing?.answer(accepted) }
    }

    func cancelPairing() {
        action { [weak self, pairing] in await pairing?.cancel(); self?.schedule() }
    }

    private func refresh(_ epoch: UUID) async {
        guard run == epoch else { return }
        let key = UUID()
        refreshID = key
        // Without an answer nothing changes: taking it for an empty list would unlink every device.
        guard let devices = try? await store.devices() else { return }
        guard run == epoch, key == refreshID else { return }
        let ids = Set(devices.map(\.id))
        for id in Array(peers.keys) where !ids.contains(id) {
            if copy.device == id { cancelImport() }
            requested = requested.filter { $0.value != id }
            connections?.revoke(id)
            if let socket = peers[id]?.channel { transfers.disconnected(socket) }
            peers.removeValue(forKey: id)?.close()
            services.preferencesDefaults.removeObject(forKey: "link.iphone." + id)
            owners = owners.filter { $0.value != id }
            action { [inbox] in await inbox?.cancel(id, discard: true) }
        }
        order = devices.map(\.id)
        for device in devices {
            let peer = peers[device.id] ?? MacLinkPeer(device)
            if services.preferencesDefaults.bool(forKey: "link.iphone." + device.id) { peer.value.system = .iphone }
            if peer.channel == nil, peer.value.system == .android {
                peer.value.status = connections?.hasStream(device.id) == true ? .online : .offline
            }
            let enabled = peer.value.preferences.syncLibrary != device.syncLibrary
            peer.value.preferences = device.preferences
            peers[device.id] = peer
            if enabled { sendPlaylists(to: peer) }
            if device.syncLibrary { applyPlaylists(peer) }
            else {
                peer.playlistApply?.cancel()
                peer.pages = MacPlaylistPages()
            }
        }
        emitPeers()
    }

    private func emitPeers() { onEvent?(.peers(order.compactMap { peers[$0]?.value })) }

    private func updateStream(_ id: String, epoch: UUID) {
        guard run == epoch, let peer = peers[id], peer.channel == nil, peer.value.system == .android else { return }
        peer.value.status = connections?.hasStream(id) == true ? .online : .offline
        emitPeers()
    }

    func unlink(_ peer: LinkPeer) async {
        guard peers[peer.id] != nil else { return }
        connections?.revoke(peer.id)
        await action { [weak self, store, run] in
            await store.revoke(peer.id)
            await self?.refresh(run)
            guard self?.run == run else { return }
            if self?.peers[peer.id] != nil { self?.onEvent?(.failure(.unavailable)) }
            self?.schedule()
        }?.value
    }

    func setPreferences(_ preferences: SyncPreferences, for peer: LinkPeer) async {
        guard let current = peers[peer.id]?.value.preferences else { return }
        await action { [weak self, store, run] in
            do {
                try await store.update(peer.id, syncLibrary: current.syncLibrary == preferences.syncLibrary ? nil : preferences.syncLibrary,
                    syncTelemetry: current.syncTelemetry == preferences.syncTelemetry &&
                        current.telemetryConfirmedAt == preferences.telemetryConfirmedAt ? nil : preferences.syncTelemetry)
                await self?.refresh(run)
                guard self?.run == run else { return }
                self?.connections?.changed(only: peer.id)
            } catch { self?.onEvent?(.failure(.unavailable)) }
        }?.value
    }

    func syncNow(_ peer: LinkPeer) async {
        if peer.system == .pc { await services.sync.syncNow() }
        else if peers[peer.id] != nil { connections?.changed(only: peer.id) }
    }

    func stop() {
        guard running else { return }
        running = false
        services.sync.handleScenePhase(.background)
        visible = false
        run = UUID()
        withdraw()
        observers.removeAll()
        let previousLifecycle = lifecycle
        previousLifecycle?.cancel()
        lifecycle = nil
        polling?.cancel()
        polling = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        lyricsWork?.cancel()
        lyricsWork = nil
        for task in actions.values { task.cancel() }
        actions.removeAll()
        transfers.close()
        services.playback.handoffStream = nil
        loader?.close()
        loader = nil
        for peer in peers.values { peer.close() }
        peers.removeAll()
        owners.removeAll()
        requested.removeAll()
        lastState = nil
        identity = nil
        connections = nil
        port = 0
        let epoch = run
        shutdown = Task { [weak self, pairing, server, inbox, shutdown] in
            await shutdown?.value
            await pairing?.stop()
            await server?.stop()
            await previousLifecycle?.value
            await inbox?.close()
            if self?.run == epoch { self?.shutdown = nil }
        }
        pairing = nil
        server = nil
        inbox = nil
        copy.timeout?.cancel()
        copy = MacFirstCopy()
    }

    /// Called from applicationShouldTerminate before replying to AppKit.
    func finishShutdown() async {
        stop()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while shutdown != nil, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func connect(_ socket: LinkChannelServer, epoch: UUID, events: LinkConnections) async {
        let id = socket.device.id
        if peers[id] == nil { await refresh(epoch) }
        guard active, run == epoch, connections === events, events.current(socket),
              let peer = peers[id] else { socket.close(); return }
        if let old = peer.channel { disconnect(old) }
        peer.channel = socket
        peer.value.status = .connecting
        emitPeers()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        socket.enqueue(.init(type: .hello, body: .init(name: name, os: "mac", version: version,
            capabilities: ["localTracks", "volume", "bigPicture", "lyrics", "queue", "handoff"])))
    }

    private func disconnect(_ socket: LinkChannelServer) {
        let id = socket.device.id
        guard let peer = peers[id], peer.channel === socket else { return }
        requested = requested.filter { $0.value != id }
        transfers.disconnected(socket)
        peer.disconnect()
        if copy.device == id { pauseCopy() }
        if !peers.values.contains(where: { $0.channel != nil }) {
            polling?.cancel()
            polling = nil
            lyricsWork?.cancel()
            lastState = nil
        }
        emitPeers()
    }

    private func receive(_ socket: LinkChannelServer, message: LinkEnvelope, snapshot: LinkSnapshot?) async {
        let id = socket.device.id
        guard active, let peer = peers[id], peer.channel === socket, connections?.current(socket) == true else { return }
        let body = message.body
        if message.type == .pong, let sent = body.sentAtMs, let remote = body.remoteAtMs {
            peer.clock.add(sentAtMs: sent, remoteAtMs: remote, receivedAtMs: LinkTime.now)
            return
        }
        if message.type == .hello {
            guard !peer.value.canControl, let os = body.os?.lowercased(), ["iphone", "ios"].contains(os),
                  let capabilities = body.capabilities, capabilities.count <= 64 else { socket.close(); return }
            peer.value.system = .iphone
            services.preferencesDefaults.set(true, forKey: "link.iphone." + id)
            peer.value.status = .online
            peer.value.capabilities = Set(capabilities)
            emitPeers()
            sendPlaylists(to: peer)
            publish(force: true)
            sendLyrics()
            resumeCopy(id)
            if let hash = services.playback.current?.portableHash, owners[hash] == id,
               copy.item?.hash != hash { request(hash, from: id) }
            if polling == nil {
                polling = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                        self?.checkPosition()
                    }
                }
            }
            return
        }
        guard peer.value.canControl else { socket.close(); return }
        switch message.type {
        case .state:
            guard var state = body.state, state.duration <= 86_400, state.position <= 86_400 else { socket.close(); return }
            state.volume = nil
            peer.revision = state.queueRevision
            onEvent?(.state(peerId: id, state: state, offsetMs: peer.clock.offsetMs))
            transfers.receive(message, from: socket, snapshot: nil, offset: peer.clock.offsetMs)
        case .queue:
            guard let entries = body.entries, let index = body.index, let revision = body.revision,
                  Set(entries.compactMap(\.entry)).count == entries.count,
                  entries.allSatisfy({ $0.entry?.isEmpty == false }) else { socket.close(); return }
            peer.revision = revision
            onEvent?(.queue(peerId: id, .init(entries: entries, index: index, revision: revision)))
        case .lyrics:
            if let track = body.trackId, let lines = body.lines {
                guard lines.allSatisfy({ (0...86_400_000).contains($0.startMs) }) else { socket.close(); return }
                onEvent?(.lyrics(peerId: id, .init(trackId: track, lines: lines)))
            }
        case .command:
            guard let key = body.commandId else { return }
            let result = await execute(body, peer: peer, socket: socket)
            guard peer.channel === socket else { return }
            socket.enqueue(.init(type: .result, body: .init(commandId: key, result: result)))
            if result == .staleQueue { peer.sentRevision = nil }
            publish(force: true)
        case .result:
            if let key = body.commandId, let result = body.result { peer.complete(key, result) }
        case .handoffOffer, .handoffReady, .handoffCommit, .handoffStarted, .handoffCancel:
            transfers.receive(message, from: socket, snapshot: snapshot, offset: peer.clock.offsetMs)
        case .settingsSnapshot, .libraryChanged:
            if message.type == .libraryChanged, body.trackId != nil {
                guard peer.value.preferences.syncLibrary, peer.value.capabilities.contains("localTracks") else { return }
                do {
                    if try peer.pages.accept(body) { applyPlaylists(peer) }
                } catch { peer.pages.resetPartial(); onEvent?(.failure(.invalid)) }
            } else { await importMessage(message, from: id) }
        case .fileCancel:
            if let hash = body.hash {
                if requested[hash] == id { requested[hash] = nil }
                await inbox?.cancel(id, hash: hash)
                fileFailed(hash, from: id)
            }
        default: break
        }
    }

    private func execute(_ body: LinkBody, peer: MacLinkPeer, socket: LinkChannelServer) async -> CommandResult {
        guard let id = body.commandId, let command = body.command else { return .invalid }
        let player = services.playback
        var probe = peer.history
        var fresh = false
        let checked = probe.perform(body, revision: player.queueRevision, volumeAvailable: true) { _ in
            fresh = true
            return .accepted
        }
        guard fresh else { peer.history = probe; return checked }
        if case .favorite(let wanted) = command {
            if let task = peer.favoriteWork[id] { return await task.value }
            guard let track = player.current else {
                return peer.history.perform(body, revision: player.queueRevision, volumeAvailable: true) { _ in .unavailable }
            }
            let revision = player.queueRevision
            let task = Task { [services] () -> CommandResult in
                do {
                    let changed = try await MacRemotePlayback.favorite(wanted, track: track,
                        database: services.database, root: services.filesRoot)
                    if changed { services.library.localChanges.send() }
                    return .accepted
                } catch { return .failed }
            }
            peer.favoriteWork[id] = task
            let result = await task.value
            peer.favoriteWork[id] = nil
            return peer.history.perform(body, revision: revision, volumeAvailable: true) { _ in result }
        }
        var resolved = command
        switch command {
        case .playTracks, .queueAdd, .queuePlayNext:
            resolved = await MacRemotePlayback.resolve(command, songs: services.library.songs)
            guard peer.channel === socket, player.queueRevision == body.expectedRevision else {
                return peer.history.perform(body, revision: player.queueRevision, volumeAvailable: true) { _ in .unavailable }
            }
            switch resolved {
            case .playTracks(let tracks, let index):
                recovery.newQueue()
                await route(tracks, index: index, from: peer.value.id)
            case .queueAdd(let tracks), .queuePlayNext(let tracks):
                await route(tracks, index: 0, from: peer.value.id)
            default: break
            }
        case .seek(let position) where position > 86_400:
            return peer.history.perform(body, revision: player.queueRevision, volumeAvailable: true) { _ in .invalid }
        default: break
        }
        guard active, peer.channel === socket else { return .unavailable }
        return peer.history.perform(body, revision: player.queueRevision, volumeAvailable: true) { _ in
            local.perform(resolved)
        }
    }

    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult {
        guard active, let destination = peers[peer.id], let channel = destination.channel else { return .unavailable }
        guard !command.needsVolumeControl else { return .unsupported }
        do {
            let value = try await MacRemotePlayback.outgoing(command, records: services.library.songsById)
            guard destination.channel === channel else { return .unavailable }
            return await destination.send(value)
        } catch { return .invalid }
    }

    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws {
        guard active, (source == nil) != (target == nil), let id = (source ?? target)?.id,
              let peer = peers[id], peer.value.canControl, let socket = peer.channel else { throw LinkFailure.unavailable }
        try await transfers.begin(socket, pull: source != nil)
    }

    private func checkPosition() {
        guard active, let previous = lastState else { return }
        let playing = previous.status == .playing
        if (playing && LinkTime.uptime - lastSent >= 5000) ||
            abs(previous.position(at: LinkTime.now) - local.position) > (playing ? 1 : 0.01) {
            publish()
        }
    }

    private func publish(force: Bool = false, sample: RemoteState? = nil) {
        guard active else { return }
        let player = services.playback
        if !peers.values.contains(where: { $0.channel != nil }) && !player.queue.contains(where: { $0.portableHash != nil }) {
            owners.removeAll()
            polling?.cancel()
            polling = nil
            lastState = nil
            return
        }
        let now = LinkTime.uptime
        var state = sample ?? local.sample()
        let old = lastState
        var comparison = state
        if let old {
            comparison.position = old.position
            comparison.sampledAtMs = old.sampledAtMs
        }
        let playing = state.status == .playing
        let delta = old.map { abs($0.position(at: state.sampledAtMs) - state.position) } ?? 0
        guard force || comparison != old || delta > (playing ? 1 : 0.01) ||
              (playing && now - lastSent >= 5000) else { return }
        lastState = state
        lastSent = now
        onEvent?(.localPlaying(playing || state.status == .loading))
        if let track = player.current {
            state.track = try? MacRemotePlayback.track(track, records: services.library.songsById)
        }
        if sample == nil, state.status != old?.status || player.current?.songId != old?.track?.id { monitorRecovery() }
        var queue: LinkEnvelope?
        for peer in peers.values where peer.value.canControl {
            guard let socket = peer.channel else { continue }
            state.activeHandoff = transfers.confirmation(for: peer.value.id)
            socket.enqueue(.init(type: .state, body: .init(state: state)))
            if peer.sentRevision != state.queueRevision {
                if queue == nil {
                    queue = try? MacRemotePlayback.queue(player.queue, keys: player.queueEntryKeys, index: player.index,
                                                         revision: state.queueRevision, records: services.library.songsById)
                }
                if let queue { socket.enqueue(queue); peer.sentRevision = state.queueRevision }
            }
        }
    }

    private func sendLyrics() {
        lyricsWork?.cancel()
        // A failed search is told too, or the phone would keep searching. A later success replaces it.
        let words: LyricsResult
        let failed: Bool
        switch services.lyrics.state {
        case .loaded(let result):
            words = result
            failed = false
        case .failed:
            words = LyricsResult(status: .error)
            failed = true
        case .idle, .loading: return
        }
        guard active, let track = services.playback.current,
              let id = try? MacRemotePlayback.track(track, records: services.library.songsById).id else { return }
        let sent = failed ? id + "!" : id
        guard peers.values.contains(where: { $0.value.canControl && $0.sentLyrics != sent }) else { return }
        lyricsWork = Task { [weak self] in
            guard let message = await MacRemotePlayback.lyrics(words, id: id), !Task.isCancelled,
                  let self, self.services.playback.current?.songId == track.songId else { return }
            for peer in self.peers.values where peer.value.canControl && peer.sentLyrics != sent {
                peer.channel?.enqueue(message)
                peer.sentLyrics = sent
            }
        }
    }

    private func route(_ tracks: [Track], index: Int, from id: String) async {
        guard let inbox, let socket = peers[id]?.channel else { return }
        let current = Set(services.playback.queue.compactMap(\.portableHash))
        owners = owners.filter { current.contains($0.key) }
        requested = requested.filter { current.contains($0.key) }
        for item in tracks {
            if let hash = item.portableHash { owners[hash] = id }
        }
        guard tracks.indices.contains(index), let hash = tracks[index].portableHash else { return }
        do {
            if try await inbox.source(hash) != nil { return }
            let offset = try await inbox.request(hash, from: id, track: tracks[index])
            guard active, peers[id]?.channel === socket, requested[hash] != id else { return }
            requested[hash] = id
            socket.enqueue(.init(type: .fileRequest, body: .init(hash: hash, offset: offset)))
        } catch { onEvent?(.failure(.fileOnOtherDevice)) }
    }

    private func request(_ hash: String, from id: String) {
        guard let socket = peers[id]?.channel, let inbox, requested[hash] != id else { return }
        let track = services.playback.queue.first { $0.portableHash == hash }
        action { [weak self] in
            do {
                guard try await inbox.source(hash) == nil else { return }
                let offset = try await inbox.request(hash, from: id, track: track)
                guard let self, self.peers[id]?.channel === socket, self.requested[hash] != id else { return }
                self.requested[hash] = id
                socket.enqueue(.init(type: .fileRequest, body: .init(hash: hash, offset: offset)))
            } catch { self?.onEvent?(.failure(.fileOnOtherDevice)) }
        }
    }

    private func monitorRecovery() {
        recoveryTask?.cancel()
        let player = services.playback
        if player.status == .playing {
            recoveryTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(QueueRecovery.confirmMs)) } catch { return }
                self?.recovery.confirmed()
            }
            return
        }
        guard case .failed = player.status, let track = player.current, track.portableHash != nil else { return }
        onEvent?(.failure(.fileOnOtherDevice))
        let revision = player.queueRevision
        let pause = player.pauseRevision
        let next = recovery.nextIndex(player.index, ids: player.queue.map(\.songId), repeatOne: player.repeatMode == .one)
        let notice = recovery.restricted(track.songId, hasNext: next != nil && !player.sleepAtTrackEnd)
        guard let delay = notice.delayMs, let next, player.queueEntryKeys.indices.contains(next) else { return }
        let key = player.queueEntryKeys[next]
        recoveryTask = Task { [weak self, weak player] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let player, case .failed = player.status, player.queueRevision == revision,
                  player.pauseRevision == pause, !player.sleepAtTrackEnd else { return }
            self?.recovery.changedItem()
            player.jump(toEntry: key)
        }
    }

    private func progress(_ id: String, hash: String, bytes: Int64, total: Int64, epoch: UUID) async {
        guard run == epoch else { return }
        if bytes == total {
            requested[hash] = nil
            if let peer = peers[id] { applyPlaylists(peer) }
        }
        await copyProgress(id, hash: hash, bytes: bytes, total: total)
    }
}
