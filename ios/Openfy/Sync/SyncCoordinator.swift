import Combine
import Foundation
import SwiftUI

/// High-level LAN sync state surfaced to SwiftUI views.
enum SyncStatus: Equatable, Sendable {
    case unlinked
    case searching
    case pairing
    case linked(pcName: String)
    case syncing(pcName: String)
}

/// Main-actor coordinator connecting `SQLiteSyncStore`, `SyncClient`, `LanDiscovery`,
/// `SyncEvents`, and `LibraryRepository` with debounced triggers and single-flight exchanges.
@MainActor
final class SyncCoordinator: ObservableObject {
    @Published private(set) var status: SyncStatus = .unlinked
    @Published private(set) var link: SyncLink?
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var isLiveConnected: Bool = false
    @Published private(set) var librarySyncEnabled: Bool = true
    @Published private(set) var telemetryEnabled: Bool = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastError: String?

    @Published private(set) var discoveredPCs: [DiscoveredPC] = []
    @Published private(set) var isDiscovering: Bool = false
    @Published private(set) var localNetworkDenied: Bool = false
    @Published private(set) var localNetworkPermissionMessage: String?

    var isLinked: Bool {
        link != nil
    }

    var linkedPCName: String {
        guard let link else { return "" }
        let trimmed = link.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? link.host : trimmed
    }

    var statusSummary: String {
        switch status {
        case .unlinked:
            return "Sin vincular"
        case .searching:
            return "Buscando tu PC…"
        case .pairing:
            return "Vinculando…"
        case .syncing:
            return "Sincronizando…"
        case .linked:
            if isLiveConnected {
                return "Conectado en vivo"
            }
            if lastError != nil {
                return "Sin conexión con tu PC"
            }
            return lastSyncDate != nil ? "Al día" : "Vinculado"
        }
    }

    private let store: SQLiteSyncStore
    private let client: SyncClient
    private let discovery: LanDiscovery
    private let events: SyncEvents

    @Published private(set) var links: [SyncLink] = []
    @Published private(set) var connected = Set<String>()
    @Published private(set) var syncing = Set<String>()
    @Published private(set) var errors: [String: SyncClientError] = [:]
    @Published private(set) var lastSync: [String: Date] = [:]
    var onExchange: ((String) -> Void)?
    var onChange: (() -> Void)?
    var onLocalEdit: ((String) -> Void)?
    var onMacPaired: ((SyncLink) -> Void)?
    var onOneTap: ((DiscoveredPC) -> Void)?
    var localServiceId: String? {
        didSet { discovery.excludedServiceId = localServiceId }
    }

    private final class Session {
        var stream: Task<Void, Never>?
        var debounce: Task<Void, Never>?
        var probe: Task<Void, Never>?
        var exchange: Task<Void, Never>?
        var followUp = false
        var blocked = false
        var awaitingImport = false
        func stopStream() {
            stream?.cancel()
            stream = nil
            debounce?.cancel()
            debounce = nil
            probe?.cancel()
            probe = nil
        }
        func close() {
            stopStream()
            exchange?.cancel()
            exchange = nil
        }
        deinit { close() }
    }

    private var sessions: [String: Session] = [:]
    private var mutations: [String: (UUID, Task<Void, Never>)] = [:]
    private var initial: Task<Void, Never>?
    private var pairingTask: Task<Bool, Never>?
    private var shutdown: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var isAppActive = true
    private var wantsDiscovery = false
    private var stopped = false

    init(store: SQLiteSyncStore, client: SyncClient, discovery: LanDiscovery,
         library: LibraryRepository, events: SyncEvents = SyncEvents()) {
        self.store = store
        self.client = client
        self.discovery = discovery
        self.events = events
        discovery.$services.sink { [weak self] in self?.discoveredPCs = $0 }.store(in: &cancellables)
        discovery.$isSearching.sink { [weak self] searching in
            self?.isDiscovering = searching
            self?.refresh()
        }.store(in: &cancellables)
        discovery.$localNetworkDenied.sink { [weak self] in self?.localNetworkDenied = $0 }.store(in: &cancellables)
        discovery.$permissionMessage.sink { [weak self] in self?.localNetworkPermissionMessage = $0 }.store(in: &cancellables)
        discovery.onServiceResolved = { [weak self] in self?.resolved($0) }
        library.localChanges.debounce(for: .seconds(2), scheduler: RunLoop.main).sink { [weak self] in
            self?.edited(history: false)
        }.store(in: &cancellables)
        library.sessionChanges.debounce(for: .seconds(2), scheduler: RunLoop.main).sink { [weak self] in
            self?.edited(history: true)
        }.store(in: &cancellables)
        initial = Task { [weak self] in
            let saved = await store.links()
            guard let self, !Task.isCancelled else { return }
            for value in saved where self.sessions[value.serviceId] == nil {
                #if os(macOS)
                guard value.kind == .pc, value.serviceId.lowercased() != self.localServiceId?.lowercased() else { continue }
                #endif
                self.install(value)
            }
            self.initial = nil
            self.resume()
        }
    }

    private func edited(history: Bool) {
        for item in links where history ? item.syncTelemetry : item.syncLibrary {
            guard sessions[item.serviceId]?.awaitingImport == false else { continue }
            if item.kind == .mac {
                guard isAppActive || connected.contains(item.serviceId) else { continue }
                onLocalEdit?(item.serviceId)
            }
            schedule(item.serviceId)
        }
    }

    private func install(_ value: SyncLink, paired: Bool = false) {
        let id = value.serviceId
        sessions[id]?.close()
        let session = Session()
        session.awaitingImport = paired && value.kind == .mac && onMacPaired != nil
        sessions[id] = session
        connected.remove(id)
        syncing.remove(id)
        errors[id] = nil
        lastSync[id] = nil
        links.removeAll { $0.serviceId == id }
        links.append(value)
        refresh()
        if paired {
            if value.kind == .mac { onMacPaired?(value) }
            if isAppActive { listen(value); schedule(id) }
        }
    }

    private func update(_ value: SyncLink) {
        guard let index = links.firstIndex(where: { $0.deviceId == value.deviceId && $0.serviceId == value.serviceId }) else { return }
        links[index] = value
        refresh()
    }

    private func refresh() {
        link = links.first(where: { $0.kind == .pc }) ?? links.first
        isSyncing = !syncing.isEmpty
        isLiveConnected = link.map { connected.contains($0.serviceId) } ?? false
        librarySyncEnabled = link?.syncLibrary ?? true
        telemetryEnabled = link?.syncTelemetry ?? false
        lastSyncDate = link.flatMap { lastSync[$0.serviceId] }
        if pairingTask == nil {
            status = !isLinked ? (isDiscovering ? .searching : .unlinked)
                : (isSyncing ? .syncing(pcName: linkedPCName) : .linked(pcName: linkedPCName))
        }
        onChange?()
    }

    func startDiscovery() {
        guard !stopped else { return }
        wantsDiscovery = true
        probeTask?.cancel()
        probeTask = nil
        if isAppActive && !discovery.isSearching { discovery.start() }
    }

    func stopDiscovery() {
        wantsDiscovery = false
        if probeTask == nil { discovery.stop() }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        guard !stopped else { return }
        switch phase {
        case .active:
            isAppActive = true
            resume()
        case .background:
            isAppActive = false
            probeTask?.cancel()
            probeTask = nil
            for session in sessions.values { session.stopStream() }
            connected = connected.filter { id in links.contains { $0.kind == .mac && $0.serviceId == id } }
            discovery.stop()
            refresh()
        default: break
        }
    }

    private func resume() {
        guard isAppActive else { return }
        if wantsDiscovery { startDiscovery() }
        else if isLinked { probeDiscovery() }
        for item in links {
            listen(item)
            schedule(item.serviceId)
        }
    }

    func clearError() { lastError = nil }

    func pair(service: DiscoveredPC) {
        guard service.kind == .mac, service.supportsLink else { return }
        onOneTap?(service)
    }

    @discardableResult
    func pair(payload: PairingPayload) async -> Bool {
        let kind = discoveredPCs.first { $0.serviceId.lowercased() == payload.id.lowercased() }?.kind ?? .pc
        return await pair(payload: payload, kind: kind)
    }

    @discardableResult
    func pair(payload: PairingPayload, kind: SyncPeerKind) async -> Bool {
        guard payload.id.lowercased() != localServiceId?.lowercased() else { return false }
        return await performPairing { [client] in try await client.pair(payload: payload, kind: kind) }
    }

    @discardableResult
    func pair(service: DiscoveredPC, code: String) async -> Bool {
        guard service.serviceId.lowercased() != localServiceId?.lowercased() else { return false }
        return await performPairing { [client] in
            try await client.pair(host: service.host, port: service.port, code: code,
                                  expectedServiceId: service.serviceId, expectedName: service.name, kind: service.kind)
        }
    }

    @discardableResult
    func pair(address: String, code: String) async -> Bool {
        if let endpoint = ManualSyncAddress.parse(address),
           let peer = discoveredPCs.first(where: { $0.host == endpoint.host && $0.port == endpoint.port }) {
            return await pair(service: peer, code: code)
        }
        return await performPairing { [client] in try await client.pairManual(address: address, code: code) }
    }

    @discardableResult
    func pair(address: String, code: String, kind: SyncPeerKind) async -> Bool {
        guard let endpoint = ManualSyncAddress.parse(address) else {
            lastError = SyncClientError.unreachable.errorDescription
            return false
        }
        return await performPairing { [client] in
            try await client.pair(host: endpoint.host, port: endpoint.port, code: code,
                                  expectedServiceId: nil, expectedName: nil, kind: kind)
        }
    }

    func finishPairing(_ response: SyncPairResponse, deviceId: String, service: DiscoveredPC, pin: String) async -> Bool {
        await performPairing { [client] in
            try await client.saveMac(response, deviceId: deviceId, service: service, pin: pin)
        }
    }

    private func performPairing(_ work: @escaping @MainActor () async throws -> SyncLink) async -> Bool {
        guard pairingTask == nil, !stopped else { return false }
        lastError = nil
        status = .pairing
        let task = Task { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.pairingTask = nil; self.refresh() }
            await self.initial?.value
            do {
                if let id = self.localServiceId { await self.client.excludeLocalService(id) }
                let value = try await work()
                guard !self.stopped else { return false }
                self.stopDiscovery()
                self.install(value, paired: true)
                return true
            } catch {
                self.lastError = (error as? SyncClientError ?? .unreachable).errorDescription
                return false
            }
        }
        pairingTask = task
        return await task.value
    }

    func syncNow() async {
        await initial?.value
        let tasks = links.compactMap { schedule($0.serviceId) }
        for task in tasks { await task.value }
    }

    func reloadPreferences(for id: String) async {
        guard let session = sessions[id], let saved = await store.link(id), sessions[id] === session else { return }
        update(saved)
    }

    func syncNow(for id: String) async {
        sessions[id]?.awaitingImport = false
        await schedule(id)?.value
    }

    func remoteChanged(_ id: String) {
        guard let session = sessions[id], !session.awaitingImport else { return }
        session.debounce?.cancel()
        session.debounce = Task { [weak self, weak session] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, let session, self.sessions[id] === session else { return }
            session.debounce = nil
            self.schedule(id)
        }
    }

    @discardableResult
    private func schedule(_ id: String) -> Task<Void, Never>? {
        guard let session = sessions[id], !session.blocked, !session.awaitingImport, !stopped else { return nil }
        if let task = session.exchange { session.followUp = true; return task }
        syncing.insert(id)
        session.exchange = Task { [weak self, weak session, client, store] in
            while !Task.isCancelled, let session, self?.sessions[id] === session {
                session.followUp = false
                do {
                    let result = try await client.syncNow(for: id)
                    guard !Task.isCancelled, let current = await store.link(id),
                          current.deviceId == result.link.deviceId, self?.sessions[id] === session else { break }
                    self?.lastSync[id] = Date()
                    self?.errors[id] = nil
                    if self?.link?.serviceId == id { self?.lastError = nil }
                    self?.update(current)
                    self?.onExchange?(id)
                } catch {
                    guard !Task.isCancelled, self?.sessions[id] === session else { break }
                    self?.failed(error as? SyncClientError ?? .unreachable, id)
                    if !session.followUp || session.blocked { break }
                }
                if !session.followUp { break }
            }
            guard let self, let session, self.sessions[id] === session else { return }
            session.exchange = nil
            self.syncing.remove(id)
            self.refresh()
        }
        refresh()
        return session.exchange
    }

    private func failed(_ error: SyncClientError, _ id: String) {
        errors[id] = error
        if link?.serviceId == id { lastError = error.errorDescription }
        if error == .unauthorized {
            sessions[id]?.blocked = true
            sessions[id]?.stopStream()
            connected.remove(id)
        } else if error == .unreachable || error == .pinMismatch { probeDiscovery() }
        refresh()
    }

    func setLibrarySyncEnabled(_ enabled: Bool) async {
        if let id = link?.serviceId { await setLibrarySyncEnabled(enabled, for: id) }
    }

    func setTelemetryEnabled(_ enabled: Bool) async {
        if let id = link?.serviceId { await setTelemetryEnabled(enabled, for: id) }
    }

    func setLibrarySyncEnabled(_ enabled: Bool, for id: String) async {
        await setPreferences(library: enabled, history: nil, for: id)
    }

    func setTelemetryEnabled(_ enabled: Bool, for id: String) async {
        await setPreferences(library: nil, history: enabled, for: id)
    }

    private func mutate(_ id: String, operation: @escaping @MainActor () async -> Void) async {
        guard !stopped else { return }
        let previous = mutations[id]?.1
        let key = UUID()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard self?.stopped == false else { return }
            await operation()
            if self?.mutations[id]?.0 == key { self?.mutations[id] = nil }
        }
        mutations[id] = (key, task)
        await task.value
    }

    func setPreferences(library: Bool?, history: Bool?, for id: String) async {
        guard let expected = sessions[id] else { return }
        await mutate(id) { [weak self] in
            guard let self, self.sessions[id] === expected else { return }
            await self.savePreferences(library: library, history: history, for: id)
        }
        await sessions[id]?.exchange?.value
    }

    private func savePreferences(library: Bool?, history: Bool?, for id: String) async {
        guard let session = sessions[id] else { return }
        if let library {
            guard let value = await store.setLibrarySyncEnabled(library, for: id), sessions[id] === session else { return }
            update(value)
        }
        if let history {
            guard let value = await store.setTelemetryEnabled(history, for: id), sessions[id] === session else { return }
            update(value)
        }
        session.awaitingImport = false
        schedule(id)
    }

    func unpair() async {
        if let id = link?.serviceId { await unpair(id) }
    }

    func unpair(_ id: String) async {
        guard let expected = sessions[id] else { return }
        await mutate(id) { [weak self] in
            guard let self, self.sessions[id] === expected else { return }
            await self.removePairing(id)
        }
    }

    private func removePairing(_ id: String) async {
        guard let previous = sessions.removeValue(forKey: id) else { return }
        previous.close()
        links.removeAll { $0.serviceId == id }
        connected.remove(id)
        syncing.remove(id)
        errors[id] = nil
        lastSync[id] = nil
        lastError = nil
        if links.isEmpty {
            probeTask?.cancel()
            probeTask = nil
            if !wantsDiscovery { discovery.stop() }
        }
        refresh()
        await client.unlink(id)
    }

    func channel(_ id: String, connected live: Bool, checkRevocation: Bool = false) {
        guard let session = sessions[id], !session.blocked else { return }
        if live {
            connected.insert(id)
            if session.exchange == nil { schedule(id) }
        } else {
            let wasConnected = connected.remove(id) != nil
            session.debounce?.cancel()
            session.debounce = nil
            if wasConnected && checkRevocation && isAppActive { schedule(id) }
        }
        refresh()
    }

    func refreshEndpoint() {
        if probeTask == nil { probeDiscovery() }
    }

    private func probeDiscovery() {
        guard isAppActive, isLinked, !wantsDiscovery, !stopped else { return }
        if !discovery.isSearching { discovery.start() }
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.probeTask = nil
            if self?.wantsDiscovery == false { self?.discovery.stop() }
        }
    }

    private func resolved(_ pc: DiscoveredPC) {
        guard let link = links.first(where: { $0.serviceId.lowercased() == pc.serviceId.lowercased() }),
              let session = sessions[link.serviceId], !session.blocked else { return }
        let id = link.serviceId
        session.probe?.cancel()
        session.probe = Task { [weak self, weak session, client, store] in
            guard await client.updateEndpointIfPinned(pc), !Task.isCancelled,
                  let updated = await store.link(id), updated.deviceId == link.deviceId,
                  let self, let session, self.sessions[id] === session, !Task.isCancelled else { return }
            session.probe = nil
            session.stopStream()
            self.update(updated)
            self.listen(updated)
            self.schedule(id)
        }
    }

    private func listen(_ item: SyncLink) {
        let id = item.serviceId
        guard item.kind == .pc, isAppActive, let session = sessions[id], !session.blocked,
              session.stream == nil else { return }
        session.stream = Task { [weak self, weak session, events] in
            let pipe = events.subscription(host: item.host, port: item.port, pin: item.pin, token: item.token)
            defer { pipe.producer.cancel() }
            for await event in pipe.stream {
                guard let self, let session, self.sessions[id] === session, !Task.isCancelled else { break }
                switch event {
                case .connected(let live):
                    if live { self.connected.insert(id) } else { self.connected.remove(id) }
                    self.refresh()
                case .syncAvailable: self.remoteChanged(id)
                case .unauthorized: self.failed(.unauthorized, id)
                case .pinMismatch: self.failed(.pinMismatch, id)
                }
            }
            if !Task.isCancelled { session?.stream = nil }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        let finishing = mutations.values.map { $0.1 }
        mutations.removeAll()
        shutdown = Task { [client] in
            await client.stopExchanges()
            for task in finishing { await task.value }
        }
        initial?.cancel()
        pairingTask?.cancel()
        probeTask?.cancel()
        discovery.onServiceResolved = nil
        discovery.stop()
        cancellables.removeAll()
        for session in sessions.values { session.close() }
        sessions.removeAll()
        connected.removeAll()
        syncing.removeAll()
        onExchange = nil
        onChange = nil
        onMacPaired = nil
        onLocalEdit = nil
        onOneTap = nil
    }

    deinit {
        initial?.cancel()
        pairingTask?.cancel()
        probeTask?.cancel()
    }
}
