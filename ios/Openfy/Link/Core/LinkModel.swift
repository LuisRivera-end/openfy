import Foundation
import Observation

struct LinkPeer: Identifiable, Hashable, Sendable {
    enum System: String, Codable, Sendable { case mac, iphone, pc, android }
    enum Status: String, Codable, Sendable { case online, offline, connecting, suspended }
    let id: String
    var name: String
    var system: System
    var status: Status
    var capabilities: Set<String> = []
    var preferences = SyncPreferences()
    var canControl: Bool { status == .online && (system == .mac || system == .iphone) }
}

enum PairingState: Equatable, Sendable {
    case idle, waiting, compare(code: String, name: String), done, failed(LinkFailure)
}

struct LinkSuggestion: Equatable, Sendable {
    let peer: LinkPeer
    let track: RemoteTrack
}

/// What the pairing screen shows. The driver renews it before it expires while the screen is open.
struct LinkPairingOffer: Equatable, Sendable {
    let code: String
    let expiresAt: Date
    let iphoneURI: String
    let androidJSON: String
    let serviceName: String
}

/// Each entry carries `entry`, the key that `jump`, `queueMove` and `queueRemove` expect: a queue can repeat a song.
struct RemoteQueue: Equatable, Sendable {
    var entries: [RemoteTrack] = []
    var index = 0
    var revision = 0
}

struct RemoteLyrics: Equatable, Sendable {
    let trackId: String
    let lines: [LinkLyric]

    /// Lyrics without times travel with every line at zero.
    var isPlain: Bool { !lines.isEmpty && lines.allSatisfy { $0.startMs == 0 } }
}

enum ImportPart: String, CaseIterable, Codable, Sendable {
    case favorites, playlists, albums, history, downloads, localFiles, theme, equalizer
}

struct TransferProgress: Equatable, Sendable {
    var part: ImportPart
    var completed: Int = 0
    var total: Int = 0
    var bytes: Int64 = 0
    var totalBytes: Int64 = 0
    var paused = false
}

enum LinkDriverEvent: Sendable {
    case peers([LinkPeer])
    case pairing(PairingState)
    case state(peerId: String, state: RemoteState, offsetMs: Int64)
    case queue(peerId: String, RemoteQueue)
    case lyrics(peerId: String, RemoteLyrics)
    case pairingOffer(LinkPairingOffer?)
    /// Whether other devices can find this one on the network. Only the Mac announces itself.
    case announced(Bool)
    case localPlaying(Bool)
    case transfer(TransferProgress?)
    case failure(LinkFailure)
}

@MainActor protocol LinkDriver: AnyObject {
    var onEvent: ((LinkDriverEvent) -> Void)? { get set }
    func start()
    func stop()
    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult
    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws
    func answerPairing(_ accepted: Bool)
    func cancelPairing()
    func startImport(_ parts: Set<ImportPart>) async
    /// The Mac may be linked to several phones.
    func startImport(_ parts: Set<ImportPart>, from peer: LinkPeer) async
    func cancelImport()
    func unlink(_ peer: LinkPeer) async
    /// Keeps the server and the offer alive while the pairing screen is open. Calling it again renews the code.
    func beginPairing()
    /// The screen was closed. An attempt already waiting for an answer goes on until it ends or expires.
    func endPairing()
    func setPreferences(_ preferences: SyncPreferences, for peer: LinkPeer) async
    func syncNow(_ peer: LinkPeer) async
}

/// Only for previews and tests. Both real drivers implement all of them.
extension LinkDriver {
    func startImport(_ parts: Set<ImportPart>, from peer: LinkPeer) async { await startImport(parts) }
    func beginPairing() {}
    func endPairing() {}
    func setPreferences(_ preferences: SyncPreferences, for peer: LinkPeer) async {}
    func syncNow(_ peer: LinkPeer) async {}
}

@MainActor @Observable final class LinkModel {
    private(set) var peers: [LinkPeer] = []
    private(set) var pairing: PairingState = .idle
    private(set) var remote: RemoteState?
    private(set) var remoteQueue: RemoteQueue?
    private(set) var remoteLyrics: RemoteLyrics?
    private(set) var pairingOffer: LinkPairingOffer?
    private(set) var announced = true
    private(set) var target: LinkPeer?
    private(set) var suggestion: LinkSuggestion?
    private(set) var transfer: TransferProgress?
    private(set) var failure: LinkFailure? { didSet { if failure != nil { failureCount &+= 1 } } }
    /// Observe this one: the same failure can happen twice in a row.
    private(set) var failureCount = 0
    private(set) var offsetMs: Int64 = 0
    private(set) var localPlaying = false
    @ObservationIgnored private let driver: any LinkDriver
    @ObservationIgnored private var states: [String: RemoteState] = [:]
    @ObservationIgnored private var offsets: [String: Int64] = [:]
    @ObservationIgnored private var queues: [String: RemoteQueue] = [:]
    @ObservationIgnored private var lyrics: [String: RemoteLyrics] = [:]
    @ObservationIgnored private var dismissed: [String: String] = [:]
    @ObservationIgnored private var running = false
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private(set) var selection: UInt64 = 0

    init(driver: any LinkDriver) { self.driver = driver }

    func start() {
        guard !running else { return }
        running = true
        generation &+= 1
        let current = generation
        driver.onEvent = { [weak self] event in
            guard let self, self.generation == current else { return }
            self.receive(event)
        }
        driver.start()
    }

    func stop() {
        guard running else { return }
        generation &+= 1
        running = false
        driver.onEvent = nil
        driver.stop()
        states.removeAll()
        offsets.removeAll()
        queues.removeAll()
        lyrics.removeAll()
        pairingOffer = nil
        announced = true
        dismissed.removeAll()
        peers = []
        pairing = .idle
        transfer = nil
        localPlaying = false
        failure = nil
        select(nil)
    }

    private func receive(_ event: LinkDriverEvent) {
        switch event {
        case .peers(let values):
            var ids = Set<String>()
            peers = values.filter { ids.insert($0.id).inserted }
            states = states.filter { ids.contains($0.key) }
            offsets = offsets.filter { ids.contains($0.key) }
            queues = queues.filter { ids.contains($0.key) }
            lyrics = lyrics.filter { ids.contains($0.key) }
            dismissed = dismissed.filter { ids.contains($0.key) }
            if let selected = target {
                let updated = peers.first { $0.id == selected.id }
                if updated == nil || updated?.status != selected.status { selection &+= 1 }
                target = updated
                remote = updated.flatMap { states[$0.id] }
                offsetMs = updated.flatMap { offsets[$0.id] } ?? 0
                refreshDetails()
            }
        case .pairing(let state): pairing = state
        case .pairingOffer(let value): pairingOffer = value
        case .announced(let value): announced = value
        case .queue(let id, let value):
            guard peers.contains(where: { $0.id == id }) else { return }
            queues[id] = value
            if target?.id == id { refreshDetails() }
        case .lyrics(let id, let value):
            guard peers.contains(where: { $0.id == id }) else { return }
            lyrics[id] = value
            if target?.id == id { refreshDetails() }
        case .transfer(let value): transfer = value
        case .failure(let error): failure = error
        case .localPlaying(let value): localPlaying = value
        case .state(let id, let state, let offset):
            guard peers.contains(where: { $0.id == id }) else { return }
            if let track = state.track, state.status == .playing, dismissed[id] != track.id { dismissed[id] = nil }
            states[id] = state
            offsets[id] = offset
            if target?.id == id { remote = state; offsetMs = offset; refreshDetails() }
        }
        refreshSuggestion()
    }

    /// Lyrics of a song that is no longer playing are never shown.
    private func refreshDetails() {
        let queue = target.flatMap { queues[$0.id] }
        if remoteQueue != queue { remoteQueue = queue }
        let words = target.flatMap { lyrics[$0.id] }.flatMap { $0.trackId == remote?.track?.id ? $0 : nil }
        if remoteLyrics != words { remoteLyrics = words }
    }

    private func refreshSuggestion() {
        if !localPlaying && target == nil {
            for peer in peers where peer.canControl {
                if let state = states[peer.id], state.status == .playing, let track = state.track, dismissed[peer.id] != track.id {
                    suggestion = .init(peer: peer, track: track)
                    return
                }
            }
        }
        suggestion = nil
    }

    func select(_ peer: LinkPeer?) {
        if let peer {
            guard let live = peers.first(where: { $0.id == peer.id }), live.canControl else {
                failure = peer.status == .suspended ? .suspended : .unavailable
                return
            }
            target = live
        } else { target = nil }
        selection &+= 1
        remote = target.flatMap { states[$0.id] }
        offsetMs = target.flatMap { offsets[$0.id] } ?? 0
        refreshDetails()
        refreshSuggestion()
    }

    func send(_ command: RemoteCommand) async -> CommandResult {
        guard let peer = target, peer.canControl else { return target?.status == .suspended ? .suspended : .unavailable }
        if command.needsVolumeControl && (peer.system != .mac || remote?.volume == nil) { return .unsupported }
        let current = selection
        let result = await driver.send(command, to: peer)
        guard current == selection, !Task.isCancelled else { return .unavailable }
        if result == .staleQueue { failure = .staleQueue }
        if result == .unavailable || result == .failed { failure = .unavailable }
        if result == .suspended { failure = .suspended }
        return result
    }

    private func handoff(_ peer: LinkPeer, here: Bool) async throws {
        guard let live = peers.first(where: { $0.id == peer.id }), live.canControl else { throw LinkFailure.unavailable }
        selection &+= 1
        let current = selection
        let wasPlaying = states[live.id]?.status == .playing
        try await driver.handoff(from: here ? live : nil, to: here ? nil : live)
        guard current == selection, running, !Task.isCancelled, peers.contains(where: { $0.id == live.id && $0.canControl })
        else { throw CancellationError() }
        localPlaying = here && wasPlaying
        select(here ? nil : live)
    }

    func continueHere(from peer: LinkPeer) async throws { try await handoff(peer, here: true) }
    func play(on peer: LinkPeer) async throws { try await handoff(peer, here: false) }
    func dismissSuggestion() {
        if let suggestion { dismissed[suggestion.peer.id] = suggestion.track.id }
        refreshSuggestion()
    }
    func acceptPairing() {
        guard case .compare = pairing else { return }
        pairing = .waiting
        driver.answerPairing(true)
    }
    func rejectPairing() {
        guard case .compare = pairing else { return }
        driver.answerPairing(false)
    }
    func cancelPairing() { pairing = .idle; driver.cancelPairing() }
    func startImport(_ parts: Set<ImportPart>, from peer: LinkPeer? = nil) async {
        guard running, !parts.isEmpty else { return }
        if let peer { await driver.startImport(parts, from: peer) } else { await driver.startImport(parts) }
    }
    func cancelImport() { transfer = nil; driver.cancelImport() }
    func unlink(_ peer: LinkPeer) async {
        guard running, peers.contains(where: { $0.id == peer.id }) else { return }
        if target?.id == peer.id { select(nil) }
        await driver.unlink(peer)
    }

    func beginPairing() { if running { driver.beginPairing() } }
    func endPairing() { if running { driver.endPairing() } }
    func setPreferences(_ preferences: SyncPreferences, for peer: LinkPeer) async {
        guard running, peers.contains(where: { $0.id == peer.id }) else { return }
        await driver.setPreferences(preferences, for: peer)
    }
    func syncNow(_ peer: LinkPeer) async {
        guard running, peers.contains(where: { $0.id == peer.id }) else { return }
        await driver.syncNow(peer)
    }

    static var preview: LinkModel {
        let driver = SimulatedLinkDriver()
        driver.state.sampledAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        let model = LinkModel(driver: driver)
        model.start()
        return model
    }
}

@MainActor @Observable final class PlaybackIntent {
    private let link: LinkModel
    private let localState: () -> RemoteState
    private let localPosition: () -> Double
    private let localAction: (RemoteCommand) -> Void
    private let now: () -> Int64
    @ObservationIgnored private var pending: [(UInt64, RemoteCommand)] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation: UInt64 = 0
    private(set) var lastResult: CommandResult?

    init(link: LinkModel, localState: @escaping () -> RemoteState, localPosition: (() -> Double)? = nil,
         localAction: @escaping (RemoteCommand) -> Void,
         now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.link = link
        self.localState = localState
        self.localPosition = localPosition ?? { localState().position }
        self.localAction = localAction
        self.now = now
    }

    /// Use `position` for the time. Reading it from here would redraw the view on every tick.
    var state: RemoteState {
        guard let peer = link.target else { return localState() }
        var current = link.remote ?? RemoteState(status: .loading)
        if !peer.canControl { current.status = .failed }
        return current
    }

    var position: Double {
        guard link.target != nil else { return localPosition() }
        return state.position(at: now(), offsetMs: link.offsetMs)
    }

    func perform(_ command: RemoteCommand) {
        if link.target == nil { localAction(command); return }
        // A drag sends dozens of values: only the latest one matters while a request is in flight.
        if let last = pending.last, last.0 == link.selection {
            switch (last.1, command) {
            case (.volume, .volume), (.seek, .seek):
                pending[pending.count - 1].1 = command
                return
            default: break
            }
        }
        guard pending.count < 32 else { lastResult = .failed; return }
        pending.append((link.selection,command))
        guard task == nil else { return }
        let epoch = generation
        task = Task { @MainActor [weak self, link] in
            while !Task.isCancelled, let (selection, next) = self?.pop() {
                guard selection == link.selection else { continue }
                let result = await link.send(next)
                if self?.generation == epoch && selection == link.selection { self?.lastResult = result }
            }
            if self?.generation == epoch { self?.task = nil }
        }
    }

    /// Songs chosen in any list go to the selected device.
    func receiveChoices(from playback: PlaybackController) {
        playback.forward = { [weak self] commands in
            guard let self, self.link.target != nil else { return false }
            commands.forEach { self.perform($0) }
            return true
        }
    }

    private func pop() -> (UInt64,RemoteCommand)? { pending.isEmpty ? nil : pending.removeFirst() }

    func stop() {
        generation &+= 1
        task?.cancel()
        task = nil
        pending.removeAll()
    }

    deinit { task?.cancel() }
}
